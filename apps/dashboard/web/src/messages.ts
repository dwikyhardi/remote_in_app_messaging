// Helpers that read raw messages. A draft may hold anything, so nothing here assumes that a field exists or has the right type.
import type { Draft } from './api.ts';
import { diff, fieldAt, statuses, type Diff, type Json, type MessageStatus } from './rules.ts';

const isObject = (value: unknown): value is Json => typeof value === 'object' && value !== null && !Array.isArray(value);

const choices = (...path: string[]) => fieldAt(path)!.choices!;
/** The same words as in the editor, as [value, name]. */
export const layoutNames = () => choices('layout');
export const triggerNames = () => choices('trigger', 'type');
export const statusNames: [MessageStatus, string][] = [['draft', 'Draft'], ['scheduled', 'Scheduled'], ['live', 'Live'], ['ended', 'Ended'], ['off', 'Off']];
/** The name of a value, or undefined when it has none. */
export const nameOf = (names: readonly (readonly [string, string])[], value: unknown) => names.find(([key]) => key === value)?.[1];

/** The messages of a published file, which is an object or a bare list. */
export function messagesOf(document: unknown): Json[] {
  const list = isObject(document) ? document.messages : document;
  return Array.isArray(list) ? list.filter(isObject) : [];
}
export const messagesById = (document: unknown) => new Map(messagesOf(document).flatMap((message) => (typeof message.id === 'string' ? [[message.id, message] as const] : [])));

const contentsOf = (message: Json): Json[] => (Array.isArray(message.variants) ? message.variants.flatMap((variant) => (isObject(variant) && isObject(variant.content) ? [variant.content] : [])) : []);

/** What to call a message in a list: its first title, or else its text. */
export function titleOf(message: Json): string {
  for (const field of ['title', 'body']) {
    for (const content of contentsOf(message)) {
      const text = content[field];
      if (typeof text === 'string' && text.trim()) return text.trim();
    }
  }
  return '';
}

// What the package uses when a field is missing or null. A value of the wrong type stays as it is.
export const layoutOf = (message: Json): unknown => message.layout ?? 'modal';
/** Null when the trigger is not an object. */
export const triggerOf = ({ trigger }: Json): unknown => (trigger == null ? 'on_launch' : isObject(trigger) ? (trigger.type ?? 'on_launch') : null);
export const isOn = (message: Json) => message.enabled !== false;

/** What the user looks for in the message list. Empty texts mean everything. */
export interface MessageFilter { text: string; status: MessageStatus | ''; layout: string; trigger: string }
export const noFilter: MessageFilter = { text: '', status: '', layout: '', trigger: '' };
export const isEmptyFilter = (filter: MessageFilter) => !filter.text.trim() && !filter.status && !filter.layout && !filter.trigger;
export function fitsFilter(filter: MessageFilter, message: Json, status: MessageStatus): boolean {
  if (filter.status && filter.status !== status) return false;
  if (filter.layout && layoutOf(message) !== filter.layout) return false;
  if (filter.trigger && triggerOf(message) !== filter.trigger) return false;
  const wanted = filter.text.trim().toLowerCase();
  return !wanted || [message.id, ...contentsOf(message).flatMap((content) => [content.title, content.body])].some((part) => typeof part === 'string' && part.toLowerCase().includes(wanted));
}

/** The whole file the way publishing would write it, with `more` at the end. */
export function documentOf(draft: Draft, more: unknown[] = []): unknown {
  const messages = [...draft.messages.map((message) => message.json), ...more];
  return draft.settings ? { ...draft.settings, messages } : messages;
}

export interface DraftFacts {
  /** What app users get now, by id. */
  published: Map<string, Json>;
  diff: Diff;
  /** How many things publishing would change. Zero means everything is published. */
  changes: number;
  /** Ids of messages that differ from their published copy. */
  changed: Set<string>;
  /** By id, of every published message. Any other message is a draft. */
  statuses: Map<string, MessageStatus>;
}
const facts = new WeakMap<Draft, DraftFacts & { at: number }>();
/** Everything that follows from a draft. Computed once a minute at most for each, because it compares whole files; the statuses follow the clock. */
export function factsOf(draft: Draft): DraftFacts {
  const known = facts.get(draft);
  if (known && Date.now() - known.at < 60_000) return known;
  const published = messagesById(draft.published?.document);
  const changes = diff(draft.published?.document, documentOf(draft));
  const names = statuses([...published.values()], Date.now());
  const made = {
    at: Date.now(),
    published,
    diff: changes,
    changes: changes.added.length + changes.removed.length + changes.changed.length + (changes.reordered ? 1 : 0) + (changes.settings.length ? 1 : 0),
    changed: new Set(changes.changed.map((message) => message.id)),
    statuses: new Map([...published.keys()].map((id, i) => [id, names[i]!])),
  };
  facts.set(draft, made);
  return made;
}

/** Every id that is taken, in the drafts or in what apps read now. Phones remember messages by id, so a new message must not reuse a published one. */
export const takenIds = (draft: Draft) => new Set([...draft.messages.map((message) => message.id), ...factsOf(draft).published.keys()]);
/** Published ids that are free in the drafts. Phones that saw such a message would take a new one with the same id for the old one. */
export function publishedOnlyIds(draft: Draft): Set<string> {
  const drafts = new Set(draft.messages.map((message) => message.id));
  return new Set([...factsOf(draft).published.keys()].filter((id) => !drafts.has(id)));
}
/** `wanted`, or `wanted` with the first free number behind it. */
export function freeId(wanted: string, taken: Set<string>): string {
  if (!taken.has(wanted)) return wanted;
  let number = 2;
  while (taken.has(`${wanted}-${number}`)) number++;
  return `${wanted}-${number}`;
}

/** A small message that works, to start from. */
export const newMessage = (layout: string, id: string): Json => ({
  id,
  enabled: true,
  layout,
  trigger: { type: 'on_launch' },
  frequency: { maxImpressions: 1, dismissBehavior: 'do_not_show_again' },
  variants: [{
    weight: 100,
    content: layout === 'image_only_modal'
      ? { imageUrl: '' } // Left empty so that the checks ask for a picture.
      : { title: 'Title of your message', body: 'Say in one or two sentences what is new.', primaryCta: { label: 'OK', action: 'close' } },
  }],
});
