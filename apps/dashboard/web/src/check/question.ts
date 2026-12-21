// What the form of "Who sees it" holds, and the question it puts to the package's own engine.
import { parseNumber, type Json, type Question } from '../rules.ts';

export type Trigger = Question['happened']['type'];
export type Kind = 'text' | 'number' | 'flag' | 'empty';
/** One detail of the event. `text` stays while the kind changes. `key` is only for drawing it. */
export interface Detail { key: number; name: string; kind: Kind; text: string; flag: boolean }
export interface Past { impressions: number; dismissed: boolean }

/** Changed in place by the boxes, so that typing draws nothing again. */
export interface Form {
  trigger: Trigger;
  route: string;
  event: string;
  details: Detail[];
  userId: string;
  platform: string;
  env: string;
  version: string;
  organization: string;
  roles: string[];
  /** By name. Maps, because the names come from messages and may be `__proto__`. */
  attributes: Map<string, string[]>;
  /** Milliseconds. Undefined means now, null a date that is not complete. */
  when: number | null | undefined;
  /** What earlier messages did to this person, by message id. */
  history: Map<string, Past>;
}

/** What the app of a new person most likely reports. `env` is the short name of this environment. */
export const newForm = (env: string): Form => ({
  trigger: 'on_launch', route: '', event: '', details: [],
  userId: 'user-1', platform: 'android', env, version: '1.0.0', organization: '', roles: [], attributes: new Map(),
  when: undefined, history: new Map(),
});

export const isUsable = (detail: Detail) => detail.kind !== 'number' || parseNumber(detail.text) !== null;

const valueOf = ({ kind, text, flag }: Detail) => (kind === 'text' ? text : kind === 'number' ? parseNumber(text) : kind === 'flag' ? flag : null);

/** Null while a box is marked wrong. */
export function questionOf(form: Form, messages: Json[], now = Date.now()): Question | null {
  const { trigger, details } = form;
  if (form.when === null || (trigger === 'on_event' && !details.every(isUsable))) return null;
  const organization = form.organization.trim();
  return {
    messages,
    happened: trigger === 'on_route' ? { type: trigger, name: form.route.trim() }
      : trigger === 'on_event' ? { type: trigger, name: form.event.trim(), params: Object.fromEntries(details.filter((detail) => detail.name.trim()).map((detail) => [detail.name.trim(), valueOf(detail)])) }
      : { type: 'on_launch' },
    person: {
      userId: form.userId.trim(), platform: form.platform.trim(), env: form.env.trim(), appVersion: form.version.trim(),
      organizationId: organization || null, roles: form.roles, attributes: Object.fromEntries(form.attributes),
    },
    now: form.when ?? now,
    history: Object.fromEntries(form.history),
  };
}
