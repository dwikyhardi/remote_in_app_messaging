// Who is logged in, which page is open, and what the server last said. One store for the whole page.
import { useCallback, useEffect, useRef, useState, useSyncExternalStore } from 'react';
import { hrefOf, parseAddress, type Address } from './address.ts';
import { api, ApiError, envApi, setLoginRequired, type AppInfo, type Draft, type EnvApi, type EnvInfo, type Session } from './api.ts';
import { attempt, confirm, notify } from './dialogs.tsx';
import type { MessageFilter } from './messages.ts';

interface EnvState { draft?: Draft; error?: Error }
interface State {
  /** Null until the server answered. */
  session: Session | null;
  startError: Error | null;
  address: Address;
  /** Counts page openings, so that opening a page always starts it again. */
  visit: number;
  /** The login ended while a page was open, so that page stays below the login screen. */
  keepPage: boolean;
  /** Last known, so that pages show at once and then load again. */
  apps: AppInfo[] | null;
  appsError: Error | null;
  envs: Record<string, EnvState>;
}

let state: State = { session: null, startError: null, address: parseAddress(location.hash), visit: 0, keepPage: false, apps: null, appsError: null, envs: {} };
const listeners = new Set<() => void>();
const set = (change: Partial<State>) => {
  state = { ...state, ...change };
  for (const listener of listeners) listener();
};
const subscribe = (listener: () => void) => (listeners.add(listener), () => void listeners.delete(listener));
export const useDashboard = () => useSyncExternalStore(subscribe, () => state);

/** What the message list was searching for, per environment. */
export const filters = new Map<string, MessageFilter>();
const loaded = new Map<string, unknown>();

// ---- Unsaved work -----------------------------------------------------

interface Guard { isUnsaved: () => boolean; text: string }
const guards = new Set<Guard>();
const unsaved = () => [...guards].find((guard) => guard.isUnsaved());
/** Asks before the page goes away while `isUnsaved` says yes. `text` says what would be lost. */
export function useUnsaved(isUnsaved: () => boolean, text: string) {
  const latest = useRef(isUnsaved);
  useEffect(() => void (latest.current = isUnsaved));
  useEffect(() => {
    const guard = { isUnsaved: () => latest.current(), text };
    guards.add(guard);
    return () => void guards.delete(guard);
  }, [text]);
}
addEventListener('beforeunload', (event) => {
  if (unsaved()) event.preventDefault();
});

let asking = false;
async function mayLeave(): Promise<boolean> {
  const guard = unsaved();
  if (!guard) return true;
  if (asking) return false;
  asking = true;
  try {
    return await confirm({ title: 'Leave without saving?', text: guard.text, action: 'Leave without saving', cancel: 'Stay' });
  } finally {
    asking = false;
  }
}

// ---- Addresses --------------------------------------------------------

// The place in the browser's history, to know which way back and forward went.
let place: number = history.state?.place ?? 0;
history.replaceState({ place }, '', hrefOf(state.address));
const show = (address: Address) => set({ address, visit: state.visit + 1, ...(!state.session?.user && { keepPage: false }) });

/** Opens `target` without asking. */
export function open(target: Address) {
  const href = hrefOf(target);
  if (href === location.hash) history.replaceState({ place }, '', href);
  else history.pushState({ place: ++place }, '', href);
  show(target);
}
/** Opens `target`, asking first when that would lose unsaved changes. */
export const go = async (target: Address) => void ((await mayLeave()) && open(target));
/** Loads the open page again. */
export const reload = () => go(state.address);

let passing: (() => void) | undefined;
const travel = (by: number) => new Promise<void>((done) => {
  passing = done;
  history.go(by);
});
addEventListener('popstate', async (event) => {
  if (passing) return (passing(), void (passing = undefined));
  const target = parseAddress(location.hash);
  const to: number | undefined = event.state?.place;
  const arrive = () => {
    place = to ?? place + 1; // Without a place, people typed the address.
    history.replaceState({ place }, '', hrefOf(target));
    show(target);
  };
  if (!unsaved()) return arrive();
  const by = to === undefined ? 1 : to - place;
  // The address bar must keep telling which page is open while we ask.
  await travel(-by);
  if (!(await mayLeave())) return;
  if (to === undefined) return open(target);
  await travel(by);
  arrive();
});

// ---- Login ------------------------------------------------------------

export async function start() {
  set({ startError: null });
  try {
    set({ session: await api.session() });
  } catch (error) {
    set({ startError: error as Error });
  }
}
export function loggedIn(session: Session) {
  // A page with unsaved changes stays as it is; any other loads again.
  set({ session, keepPage: false, ...(!unsaved() && { visit: state.visit + 1 }) });
}
setLoginRequired(() => {
  if (state.session?.user) set({ keepPage: true, session: { ...state.session, user: null } });
});
export async function logOut() {
  if (!(await mayLeave()) || !(await attempt(api.logout))) return;
  filters.clear();
  loaded.clear();
  set({ session: { ...state.session!, user: null }, keepPage: false, apps: null, envs: {} });
}

// ---- Apps and environments --------------------------------------------

// An answer that was asked for before a newer one arrived is dropped.
let appsTurn = 0;
async function loadApps() {
  const turn = ++appsTurn;
  try {
    const apps = await api.apps();
    if (turn === appsTurn) set({ apps, appsError: null });
  } catch (error) {
    if (turn === appsTurn) set({ appsError: error as Error });
    throw error;
  }
}
/** The apps, loaded again whenever a page that uses this opens. */
export function useApps() {
  const { apps, appsError } = useDashboard();
  const load = useCallback(() => void loadApps().catch(() => {}), []);
  useEffect(load, [load]);
  return { apps, error: appsError, reload: load };
}

const keyOf = ({ app, env }: Address) => `${app}/${env}`;
const turns = new Map<string, number>();
const nextTurn = (key: string) => {
  const turn = (turns.get(key) ?? 0) + 1;
  turns.set(key, turn);
  return turn;
};
const setEnv = (key: string, env: EnvState) => set({ envs: { ...state.envs, [key]: env } });
async function loadEnv(address: Address, envs: EnvApi) {
  const key = keyOf(address);
  const turn = nextTurn(key);
  try {
    const [, draft] = await Promise.all([loadApps(), envs.draft()]);
    // Nothing changed: the known draft keeps what was worked out from it, and nothing is drawn again.
    const old = state.envs[key]?.draft;
    const isSame = old?.draftRev === draft.draftRev && old.published?.number === draft.published?.number;
    if (turn === turns.get(key)) setEnv(key, { draft: isSame ? old : draft });
  } catch (error) {
    if (turn !== turns.get(key)) return;
    // Keeps the page, and with it whatever the user typed. The login screen says it itself.
    if (!state.envs[key]?.draft) setEnv(key, { error: error as Error });
    else if ((error as ApiError).code === 'not_found') setEnv(key, { error: error as Error });
    else if ((error as ApiError).code !== 'login_required') notify((error as Error).message, true);
  }
}

/** What every page of an environment works with. */
export interface EnvData {
  address: Address;
  /** Names the environment in `useLoad` and `filters`. */
  key: string;
  api: EnvApi;
  app: AppInfo;
  env: EnvInfo;
  draft: Draft;
  /** Where apps read the published messages. */
  readAddress: string;
  /** Loads the app list and the draft again. The old ones stay on screen. */
  refresh: () => Promise<void>;
  /** Shows a draft the server just answered with. */
  use: (draft: Draft) => void;
  /** Another page of this environment. */
  to: (page: Address['page'], item?: string) => Address;
}
/** The open environment: shows what is known at once and loads it again on every visit. */
export function useEnv(address: Address, visit: number): { data: EnvData | null; error: Error | null; retry: () => void } {
  const { apps, envs } = useDashboard();
  const { app, env } = address;
  const key = keyOf(address);
  const [requests] = useState(() => new Map<string, EnvApi>());
  if (!requests.has(key)) requests.set(key, envApi(app, env));
  const requestsHere = requests.get(key)!;
  const refresh = useCallback(() => loadEnv({ app, env, page: '' }, requestsHere), [app, env, requestsHere]);
  useEffect(() => void refresh(), [refresh, visit]);
  const { draft, error = null } = envs[key] ?? {};
  const appInfo = apps?.find((one) => one.slug === app);
  const envInfo = appInfo?.envs.find((one) => one.slug === env);
  const data = draft && envInfo ? {
    address, key, api: requestsHere, app: appInfo!, env: envInfo, draft, refresh, readAddress: new URL(envInfo.readPath, location.origin).href,
    use: (next: Draft) => (nextTurn(key), setEnv(key, { draft: next })),
    to: (page: Address['page'], item?: string): Address => ({ app, env, page, ...(item !== undefined && { item }) }),
  } : null;
  return { data, error: data ? null : error, retry: () => (setEnv(key, {}), void refresh()) };
}

/** Anything else a page loads. Shows what came last time at once and loads it again. `key` must name the request exactly. */
export function useLoad<T>(key: string, load: () => Promise<T>) {
  const [, setCount] = useState(0);
  const [error, setError] = useState<Error | null>(null);
  const turn = useRef(0);
  const latest = useRef(load);
  useEffect(() => void (latest.current = load));
  const reload = useCallback(async () => {
    const mine = ++turn.current;
    try {
      const data = await latest.current();
      if (mine !== turn.current) return;
      loaded.set(key, data);
      setError(null);
      setCount((n) => n + 1);
    } catch (failure) {
      if (mine === turn.current) setError(failure as Error);
    }
  }, [key]);
  useEffect(() => {
    setError(null);
    void reload();
    return () => void turn.current++;
  }, [reload]);
  return { data: loaded.get(key) as T | undefined, error, reload };
}
