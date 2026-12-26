// The rules the server and the Flutter package have too. They are written in Dart (../../flutter/lib/rules.dart),
// compiled to /rules.js and called here, so the page can never disagree with the server.

export type Json = Record<string, unknown>;
export type Path = readonly (string | number)[];

export interface Issue { level: 'error' | 'warning'; code: string; path: string; message: string }
/** `label` is the path in the words of the form. */
export interface LabelledIssue extends Issue { label: string }
export type MessageStatus = 'draft' | 'scheduled' | 'live' | 'ended' | 'off';

/** One field of a message: what it may hold and what the form says about it. */
export interface FieldInfo {
  type: 'text' | 'color' | 'date' | 'bool' | 'number' | 'whole' | 'choice' | 'texts' | 'free' | 'object' | 'objects';
  label: string;
  /** What happens when the field is empty. */
  hint?: string;
  help?: string;
  lines?: number;
  /** Needs only a narrow box. */
  short?: boolean;
  suggestions?: string[];
  /** Allowed values with their words. */
  choices?: [string, string][];
  /** Of an object, or of every object in a list. */
  fields?: Record<string, FieldInfo>;
}

export interface Change { label: string; before: unknown; after: unknown; added: boolean; removed: boolean }
export interface Diff { added: string[]; removed: string[]; changed: { id: string; changes: Change[] }[]; reordered: boolean; settings: Change[] }
export interface DateInfo {
  milliseconds: number;
  /** Such as `UTC+7`. */
  offset: string;
  /** Such as `2026-01-31 16:00 (WIB, UTC+07:00)`. */
  text: string;
  /** Such as `31 Jan 2026, 16:00 (UTC+7)`. */
  sentence: string;
}

export interface Known {
  /** Of the messages apps can read. */
  ids: string[];
  routes: string[]; events: string[]; params: string[]; paramTexts: string[]; platforms: string[]; envs: string[]; organizations: string[]; roles: string[]; userIds: string[];
  /** What rules ask for, with the values they name. */
  attributes: [string, string[]][];
}
export interface Question {
  messages: Json[];
  happened: { type: 'on_launch' } | { type: 'on_route'; name: string } | { type: 'on_event'; name: string; params: Json };
  person: { userId: string; platform: string; env: string; appVersion: string; organizationId: string | null; roles: string[]; attributes: Record<string, string[]> };
  /** In milliseconds. */
  now: number;
  history: Record<string, { impressions: number; dismissed: boolean }>;
}
export interface MessageAnswer { name: string; title: string; fits: boolean; shows: boolean; reasons: string[] }
export interface Answer {
  messages: MessageAnswer[];
  /** Null when no message shows. `index` is null when only the phone knows it. */
  variant: { index: number | null; total: number; title: string; delay: number } | null;
}

interface DartRules {
  fields(): string;
  inspect(message: string, variant: number): string;
  checkAll(messages: string): string;
  statuses(published: string, now: number): string;
  diff(before: string, after: string): string;
  equals(a: string, b: string): boolean;
  label(path: string): string;
  parseNumber(text: string, whole: boolean): number | null | undefined;
  findLoss(text: string): string | null | undefined;
  date(text: string): string | null | undefined;
  color(text: string): string | null | undefined;
  known(messages: string): string;
  audience(question: string): Promise<string>;
}
declare global {
  var iamRules: DartRules | undefined;
}
const dart = (): DartRules => {
  if (!globalThis.iamRules) throw new Error('The page could not be loaded completely. Reload it.');
  return globalThis.iamRules;
};

const ENDLESS = '\u0001endless';
/** JSON text that keeps a number such as 1e999, which JSON.stringify would turn into null. */
export function exactText(value: unknown): string {
  let endless = false;
  const text = JSON.stringify(value, (_, v) => (v === Infinity || v === -Infinity ? ((endless = true), (v < 0 ? '-' : '') + ENDLESS) : v)) ?? 'null';
  return endless ? text.replaceAll(JSON.stringify(ENDLESS), '1e999').replaceAll(JSON.stringify(`-${ENDLESS}`), '-1e999') : text;
}

let fields: FieldInfo | undefined;
/** All fields of a message. */
export const messageFields = (): FieldInfo => (fields ??= JSON.parse(dart().fields()) as FieldInfo);

/** The field at a path, or undefined when the package has no such field. */
export function fieldAt(path: Path): FieldInfo | undefined {
  let field: FieldInfo | undefined = messageFields();
  for (const part of path) {
    if (field?.type === 'objects' && typeof part === 'number') field = { ...field, type: 'object' };
    else if (field?.type === 'object' && typeof part === 'string' && field.fields && Object.hasOwn(field.fields, part)) field = field.fields[part];
    else return undefined;
  }
  return field;
}

/** The problems of one message, and by path why fields in the content of one variant do nothing. */
export const inspect = (message: Json, variant: number) => JSON.parse(dart().inspect(exactText(message), variant)) as { issues: LabelledIssue[]; reasons: Record<string, string> };
/** Checks a whole list, including ids used twice. */
export const checkAll = (messages: unknown[]) => JSON.parse(dart().checkAll(exactText(messages))) as LabelledIssue[];
/** What published messages do for app users at `now`. */
export const statuses = (published: Json[], now: number) => JSON.parse(dart().statuses(exactText(published), now)) as MessageStatus[];
/** Compares two files; null means that nothing is published yet. */
export const diff = (before: unknown, after: unknown) => JSON.parse(dart().diff(exactText(before ?? null), exactText(after ?? null))) as Diff;
/** Deep equality. The order of keys does not count. */
export const jsonEquals = (a: unknown, b: unknown) => dart().equals(exactText(a ?? null), exactText(b ?? null));
/** The words of the form for a path such as `frequency.maxImpressions`. */
export const fieldLabel = (path: string) => dart().label(path);
/** Null when the text is not a number apps can read exactly. */
export const parseNumber = (text: string, whole = false) => dart().parseNumber(text, whole) ?? null;
/** Says where JSON.parse would change this valid JSON without a word, or null. */
export const findLoss = (text: string) => dart().findLoss(text) ?? null;
/** A date the way apps read it, or null when they cannot. */
export const readDate = (text: string) => JSON.parse(dart().date(text) ?? 'null') as DateInfo | null;
/** `AARRGGBB`, or null when apps ignore the color. */
export const colorDigits = (text: string) => dart().color(text)?.toUpperCase() ?? null;
export const knownValues = (messages: Json[]) => JSON.parse(dart().known(exactText(messages))) as Known;
/** Asks the package's own engine which message shows, and why the others do not. */
export const checkAudience = async (question: Question) => JSON.parse(await dart().audience(exactText(question))) as Answer;
