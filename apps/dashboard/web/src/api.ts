// Talks to the dashboard server. `docs/api.md` is the contract.
import { exactText, type Issue, type Json } from './rules.ts';

/** A request that did not work. The message is a sentence for the user. */
export class ApiError extends Error {
  /** A code from the contract, or `offline` / `bad_answer`. */
  readonly code: string;
  readonly issues: Issue[];
  constructor(code: string, message: string, issues: Issue[] = []) {
    super(message);
    this.code = code;
    this.issues = issues;
  }
}

export interface Session { setupRequired: boolean; user: { username: string } | null; version: string }
export interface EnvInfo { slug: string; name: string; requireToken: boolean; publishedNumber: number | null; messageCount: number; readPath: string }
export interface AppInfo { slug: string; name: string; envs: EnvInfo[] }
export interface DraftMessage { id: string; rev: number; json: Json; issues: Issue[] }
/** `document` is either `{"messages": [...]}` or a bare list. */
export interface Published { number: number; publishedAt: string; document: unknown }
export interface Draft {
  draftRev: number;
  /** Everything outside `messages`; null when the file is a bare list. */
  settings: Json | null;
  messages: DraftMessage[];
  published: Published | null;
}
export interface Version {
  number: number; kind: 'publish' | 'rollback'; sourceNumber: number | null; note: string; createdAt: string; createdBy: string; messageCount: number; current: boolean;
  /** Only there when one version was asked for. */
  document?: unknown;
}
export interface ReadToken {
  id: number; name: string; createdAt: string;
  /** The secret itself, only there right after it was made. */
  token?: string;
}
export interface RemoteConfig { keys: { name: string; projectId: string }[]; settings: { key: string; parameter: string } | null; lastPush: { number: number; pushedAt: string; pushedBy: string } | null }
export interface RemotePreview {
  key: string; parameter: string; etag: string; parameterExists: boolean; group: string | null; before: string | null; after: string; conditions: string[]; totalChars: number; limitChars: number;
}

interface Request { query?: Record<string, string>; body?: unknown; /** Sent untouched, because decoding could change numbers. */ text?: string }

let onLoginRequired = () => {};
/** Called when the server says the login is gone. */
export const setLoginRequired = (call: () => void) => void (onLoginRequired = call);

function readError(status: number, answer: string): ApiError {
  try {
    const { code, message, issues } = JSON.parse(answer).error;
    if (typeof code === 'string' && typeof message === 'string') return new ApiError(code, message, Array.isArray(issues) ? issues : []);
  } catch {
    // Not from our server: for example an error page of a proxy before it.
  }
  return new ApiError('bad_answer', `The server answered with an error (${status}). Try again in a moment.`);
}

async function send(method: string, path: readonly string[], { query, body, text }: Request = {}): Promise<string> {
  // Browsers drop these from an address, which would then mean another one.
  const lost = path.find((part) => part === '.' || part === '..');
  if (lost !== undefined) {
    throw new ApiError('invalid', `The id "${lost}" does not work in web addresses, so this message cannot be changed here. Download the drafts under Settings, give it another id in the file, then import the file.`);
  }
  const content = text ?? (body === undefined ? undefined : exactText(body));
  let response: Response;
  let answer: string;
  try {
    response = await fetch(`/api/${path.map(encodeURIComponent).join('/')}${query ? `?${new URLSearchParams(query)}` : ''}`, {
      method,
      headers: { 'X-Requested-With': 'iam-dashboard', ...(content !== undefined && { 'Content-Type': 'application/json' }) },
      ...(content !== undefined && { body: content }),
    });
    answer = await response.text();
  } catch {
    throw new ApiError('offline', 'The server cannot be reached. Check your connection and try again.');
  }
  if (response.ok) return answer;
  const error = readError(response.status, answer);
  if (error.code === 'login_required') onLoginRequired();
  throw error;
}

async function json<T>(method: string, path: readonly string[], request?: Request): Promise<T> {
  const answer = await send(method, path, request);
  try {
    return JSON.parse(answer) as T;
  } catch {
    throw new ApiError('bad_answer', 'The server sent an answer this page does not understand. Reload the page and try again.');
  }
}
const nothing = async (method: string, path: readonly string[], request?: Request) => void (await send(method, path, request));

export const api = {
  session: () => json<Session>('GET', ['session']),
  setup: (token: string, username: string, password: string) => json<Session>('POST', ['setup'], { body: { token, username, password } }),
  login: (username: string, password: string) => json<Session>('POST', ['login'], { body: { username, password } }),
  logout: () => nothing('POST', ['logout']),
  changePassword: (current: string, next: string) => nothing('POST', ['password'], { body: { current, next } }),
  apps: () => json<AppInfo[]>('GET', ['apps']),
  createApp: (slug: string, name: string, envs: { slug: string; name: string }[]) => nothing('POST', ['apps'], { body: { slug, name, envs } }),
  renameApp: (app: string, name: string) => nothing('PATCH', ['apps', app], { body: { name } }),
  deleteApp: (app: string, confirm: string) => nothing('DELETE', ['apps', app], { body: { confirm } }),
  createEnv: (app: string, slug: string, name: string) => nothing('POST', ['apps', app, 'envs'], { body: { slug, name } }),
};

/** The requests for one environment. */
export function envApi(app: string, env: string) {
  const at = (...more: (string | number)[]) => ['apps', app, 'envs', env, ...more.map(String)];
  return {
    update: (change: { name?: string; requireToken?: boolean }) => nothing('PATCH', at(), { body: change }),
    delete: (confirm: string) => nothing('DELETE', at(), { body: { confirm } }),
    draft: () => json<Draft>('GET', at('draft')),
    addMessage: (message: Json) => nothing('POST', at('draft', 'messages'), { body: { json: message } }),
    saveMessage: (id: string, rev: number, message: Json) => nothing('PUT', at('draft', 'messages', id), { body: { rev, json: message } }),
    deleteMessage: (id: string, rev: number) => nothing('DELETE', at('draft', 'messages', id), { query: { rev: String(rev) } }),
    reorder: (draftRev: number, ids: string[]) => json<Draft>('PUT', at('draft', 'order'), { body: { draftRev, ids } }),
    discardDraft: (draftRev: number) => json<Draft>('POST', at('draft', 'discard'), { body: { draftRev } }),
    import: (text: string, { replace, draftRev }: { replace: boolean; draftRev: number }) => json<Draft>('POST', at('import'), { query: { mode: replace ? 'replace' : 'append', draftRev: String(draftRev) }, text }),
    /** The file's text, untouched. */
    export: (source: 'draft' | 'published') => send('GET', at('export'), { query: { source } }),
    publish: (body: { draftRev: number; publishedNumber: number | null; note: string }) => json<Version>('POST', at('publish'), { body }),
    versions: () => json<Version[]>('GET', at('versions')),
    version: (number: number) => json<Version>('GET', at('versions', number)),
    rollback: (number: number, publishedNumber: number) => json<Version>('POST', at('versions', number, 'rollback'), { body: { publishedNumber } }),
    copyToDraft: (number: number, draftRev: number) => json<Draft>('POST', at('versions', number, 'to-draft'), { body: { draftRev } }),
    tokens: () => json<ReadToken[]>('GET', at('tokens')),
    createToken: (name: string) => json<ReadToken>('POST', at('tokens'), { body: { name } }),
    deleteToken: (id: number) => nothing('DELETE', at('tokens', id)),
    remoteConfig: () => json<RemoteConfig>('GET', at('remote-config')),
    saveRemoteConfig: (key: string, parameter: string) => json<RemoteConfig>('PUT', at('remote-config'), { body: { key, parameter } }),
    deleteRemoteConfig: () => nothing('DELETE', at('remote-config')),
    previewPush: (number: number) => json<RemotePreview>('POST', at('remote-config', 'preview'), { body: { number } }),
    /** Sends what `shown` showed, or nothing when that is out of date. */
    push: (number: number, { etag, key, parameter }: RemotePreview) => nothing('POST', at('remote-config', 'push'), { body: { number, etag, key, parameter } }),
  };
}
export type EnvApi = ReturnType<typeof envApi>;
