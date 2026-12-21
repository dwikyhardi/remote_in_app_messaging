// Reads and changes raw messages without touching them: a change copies only the objects on its way, so everything
// else stays the same object and a field can tell at once whether its own value changed.
import type { Json, Path } from '../rules.ts';

export const isObject = (value: unknown): value is Json => typeof value === 'object' && value !== null && !Array.isArray(value);

/** The same form the checks use for `Issue.path`, such as `variants[0].content.title`. */
export const pathText = (path: Path) => path.reduce<string>((text, part) => (typeof part === 'number' ? `${text}[${part}]` : text ? `${text}.${part}` : part), '');
export const parsePath = (text: string): Path => [...text.matchAll(/\[(\d+)\]|[^.[\]]+/g)].map(([part, index]) => (index === undefined ? part : Number(index)));
/** Whether the path `path` is `outer` or lies inside it. */
export const isInside = (path: string, outer: string) => path === outer || path.startsWith(`${outer}.`) || path.startsWith(`${outer}[`);

export function getAt(root: unknown, path: Path): unknown {
  let value = root;
  for (const part of path) {
    if (typeof part === 'string' && isObject(value) && Object.hasOwn(value, part)) value = value[part];
    else if (typeof part === 'number' && Array.isArray(value) && part < value.length) value = value[part];
    else return undefined;
  }
  return value;
}

// The order the keys of an object had in the file, so a key that was cleared and filled in again goes back to its place.
const fileOrder = new WeakMap<object, readonly string[]>();
const orderOf = (object: Json) => fileOrder.get(object) ?? Object.keys(object);
const ordered = (object: Json, order: readonly string[]) => (fileOrder.set(object, order), object);

function put(object: Json, key: string, value: unknown): Json {
  const order = orderOf(object);
  const next: Json = { ...object, [key]: value };
  if (Object.hasOwn(object, key) || !order.includes(key)) return ordered(next, order);
  return ordered(Object.fromEntries([...order, ...Object.keys(next)].filter((name) => Object.hasOwn(next, name)).map((name) => [name, next[name]])), order);
}

/** Sets one value. Objects missing on the way are added, and a value of the wrong type on the way is replaced. */
export function setAt(root: unknown, path: Path, value: unknown): unknown {
  const [part, ...rest] = path;
  if (part === undefined) return value;
  if (typeof part === 'number') {
    const list = Array.isArray(root) ? [...root] : [];
    list[part] = setAt(list[part], rest, value);
    return list;
  }
  const object = isObject(root) ? root : {};
  return put(object, part, setAt(getAt(object, [part]), rest, value));
}

// An empty button or variant content still means something.
const KEEP = new Set<unknown>(['content', 'primaryCta', 'secondaryCta']);
/** Removes one value, and every object this leaves empty. */
export function removeAt(root: Json, path: Path): Json {
  const parentPath = path.slice(0, -1);
  const last = path.at(-1);
  const parent = getAt(root, parentPath);
  if (Array.isArray(parent)) return setAt(root, parentPath, parent.filter((_, i) => i !== last)) as Json;
  if (!isObject(parent) || typeof last !== 'string' || !Object.hasOwn(parent, last)) return root;
  const rest = ordered(Object.fromEntries(Object.entries(parent).filter(([key]) => key !== last)), orderOf(parent));
  if (!parentPath.length) return rest;
  if (Object.keys(rest).length || typeof parentPath.at(-1) === 'number' || KEEP.has(parentPath.at(-1))) return setAt(root, parentPath, rest) as Json;
  return removeAt(root, parentPath);
}

const ENDLESS = '\u0001endless';
/** Indented JSON text. A number such as 1e999 stays as it is written, where JSON.stringify would make it null. */
export function prettyText(value: unknown): string {
  const text = JSON.stringify(value, (_, v) => (v === Infinity || v === -Infinity ? `${v < 0 ? '-' : ''}${ENDLESS}` : v), 2) ?? 'null';
  return text.replaceAll(JSON.stringify(ENDLESS), '1e999').replaceAll(JSON.stringify(`-${ENDLESS}`), '-1e999');
}

/** `16`, `0.5`. */
export const numberText = (number: number) => String(number);

const SPACE = /[ \t\n\r]*/y;
const STRING = /"(?:[^"\\\u0000-\u001f]|\\(?:["\\/bfnrt]|u[\da-fA-F]{4}))*/y;
const TOKEN = /[{}[\],:]|true|false|null|-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?|"(?:[^"\\\u0000-\u001f]|\\(?:["\\/bfnrt]|u[\da-fA-F]{4}))*"/y;
const sticky = (pattern: RegExp, text: string, at: number) => ((pattern.lastIndex = at), pattern.exec(text)?.[0]);

/**
 * Where JSON.parse fails on `text`, and why, or null when it does not. Every browser says this in its own words and
 * Safari does not say where, so the page finds it itself.
 */
export function syntaxProblem(text: string): { line: number; column: number; reason: string } | null {
  const open: string[] = [];
  // What may come next. `fresh` means that a list or object just opened and may close at once.
  let wanted: 'value' | 'key' | ':' | 'next' = 'value';
  let fresh = false;
  let at = 0;
  const fail = (reason: string) => {
    const before = text.slice(0, at).split('\n');
    return { line: before.length, column: before.at(-1)!.length + 1, reason };
  };
  for (;;) {
    at += sticky(SPACE, text, at)!.length;
    if (at === text.length) return wanted === 'next' && !open.length ? null : fail('Unexpected end of input');
    const token = sticky(TOKEN, text, at);
    if (token === undefined) {
      if (text[at] !== '"') return fail('Unexpected character');
      at += sticky(STRING, text, at)!.length;
      return fail(at === text.length ? 'Unterminated string' : text[at] === '\\' ? 'Unrecognized string escape' : 'Control character in string');
    }
    const closing = open.at(-1) === '{' ? '}' : ']';
    if (fresh && token === closing) {
      open.pop();
      wanted = 'next';
    } else if (wanted === 'value' && (token === '{' || token === '[')) {
      open.push(token);
      wanted = token === '{' ? 'key' : 'value';
    } else if (wanted === 'value' && !'}],:'.includes(token)) {
      wanted = 'next';
    } else if (wanted === 'key' && token.startsWith('"')) {
      wanted = ':';
    } else if (wanted === ':' && token === ':') {
      wanted = 'value';
    } else if (wanted === 'next' && open.length && token === ',') {
      wanted = closing === '}' ? 'key' : 'value';
    } else if (wanted === 'next' && open.length && token === closing) {
      open.pop();
    } else {
      return fail('Unexpected character');
    }
    fresh = token === '{' || token === '[';
    at += token.length;
  }
}
