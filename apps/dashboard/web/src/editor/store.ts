// The message the editor works on, and everything that follows from it. No React here: each field reads its own values
// with useSyncExternalStore, so a key press draws only that field again, and the checks run once typing pauses.
import { exactText, fieldLabel, findLoss, inspect, type Json, type LabelledIssue, type Path } from '../rules.ts';
import { getAt, isInside, isObject, parsePath, pathText, prettyText, removeAt, setAt, syntaxProblem } from './json.ts';

/** The parts of the look of one variant, closed at first. The fields are paths inside the content. */
export const LOOK: readonly (readonly [string, readonly string[]])[] = [
  ['Layout and background', ['style.backgroundColor', 'style.crossAxisAlignment', 'style.textAlign', 'style.scrollable', 'style.padding', 'style.imageBottomSpacing', 'style.titleBottomSpacing', 'style.bodyBottomSpacing', 'style.primaryCtaBottomSpacing']],
  ['Title text', ['style.titleStyle']],
  ['Text below the title', ['style.bodyStyle']],
  ['Image', ['style.imageFit', 'style.imageHeight', 'style.imageWidth', 'style.imageBorderRadius']],
  ['Close button', ['style.closeIconColor', 'style.closeButtonBackgroundColor', 'style.closeButtonTooltip', 'style.showCloseButton', 'style.closeButtonAlignment']],
  ['Every button', ['style.ctaMinimumSize', 'style.ctaBorderRadius']],
  ['First button', ['primaryCta.style']],
  ['Second button', ['secondaryCta.style']],
  ['First button, when it has no look of its own', ['style.primaryCtaStyle']],
  ['Second button, when it has no look of its own', ['style.secondaryCtaStyle']],
];
export const ADVANCED = 'Advanced: the message as JSON';
/** How long typing must pause before the checks run. */
const PAUSE = 100;

const DOTS = 'An id cannot be "." or "..", because web addresses leave those out. Choose a different one.';
const isDots = (id: unknown) => id === '.' || id === '..';
const variantsOf = (message: Json): unknown[] => (Array.isArray(message.variants) ? message.variants : []);
const sameIssues = (a: readonly LabelledIssue[], b: readonly LabelledIssue[]) => a.length === b.length && a.every((issue, i) => issue.message === b[i]!.message && issue.level === b[i]!.level && issue.label === b[i]!.label);

export class EditorStore {
  readonly initial: Json;
  private now: { message: Json; variant: number };
  private savedText: string | undefined;
  /** Ids of the other messages of the drafts, and of published messages that are gone from them. */
  private taken: ReadonlySet<string>;
  private published: ReadonlySet<string>;
  private listeners = new Set<() => void>();
  private timer: ReturnType<typeof setTimeout> | undefined;

  /** What the boxes hold that cannot be part of the message, by path. Saving waits until it is gone. */
  unused = new Map<string, unknown>();
  issues: readonly LabelledIssue[] = [];
  /** Why a field of the open variant does nothing, by path. */
  reasons: Readonly<Record<string, string>> = {};
  /** Grows with every check, so that the summary can keep the field people type in where it is. */
  checks = 0;
  /** The names of the open parts. */
  open = new Set<string>();
  /** Grows when values change behind the boxes' back, so that they start again. */
  epoch = 0;
  /** Grows when the whole message is replaced. Boxes that keep half-typed input start again only then. */
  loads = 0;
  /** The JSON text under Advanced while it differs from the message, and the message it was made from. */
  rawTyped: string | null = null;
  rawProblem: string | null = null;
  private rawSource: Json;
  private pretty = { of: null as Json | null, text: '' };
  /** Saved or dropped: nothing is unsaved any more. */
  done = false;
  private found = new Map<string, readonly LabelledIssue[]>();

  constructor(initial: Json, taken: ReadonlySet<string>, published: ReadonlySet<string>) {
    this.initial = this.rawSource = initial;
    this.now = { message: initial, variant: 0 };
    this.taken = taken;
    this.published = published;
    this.refresh();
  }

  // ---- Reading ----------------------------------------------------------

  /** What the phone shows. Keeps its object until the message or the variant changes. */
  get = () => this.now;
  subscribe = (listener: () => void) => (this.listeners.add(listener), () => void this.listeners.delete(listener));
  get message() { return this.now.message; }
  get variant() { return this.now.variant; }
  at = (path: Path) => getAt(this.now.message, path);

  /** The problems of the field at `path`; of a group only those of the group itself. The same array while they stay the same. */
  issuesAt(path: string, isGroup = false): readonly LabelledIssue[] {
    const key = `${isGroup ? 'group' : 'field'} ${path}`;
    let found = this.found.get(key);
    if (!found) this.found.set(key, (found = this.issues.filter((issue) => issue.path === path || (!isGroup && isInside(issue.path, path)))));
    return found;
  }
  countIn = (paths: readonly string[]) => this.issues.filter((issue) => paths.some((path) => isInside(issue.path, path))).length;

  isDirty() {
    if (this.done) return false;
    if (this.rawTyped !== null || this.unused.size) return true;
    return this.now.message !== this.initial && exactText(this.now.message) !== (this.savedText ??= exactText(this.initial));
  }

  /** The text under Advanced. */
  rawText() {
    if (this.rawTyped !== null) return this.rawTyped;
    if (this.pretty.of !== this.rawSource) this.pretty = { of: this.rawSource, text: prettyText(this.rawSource) };
    return this.pretty.text;
  }

  // ---- Checks -----------------------------------------------------------

  /** Runs the checks now, and tells everyone. */
  refresh = () => {
    clearTimeout(this.timer);
    this.timer = undefined;
    const { message, variant } = this.now;
    const own = (level: 'error' | 'warning', code: string, text: string): LabelledIssue[] => [{ level, code, path: 'id', label: fieldLabel('id'), message: text }];
    const { id } = message;
    const { issues, reasons } = inspect(message, variant);
    const all = [
      ...(typeof id === 'string' && this.taken.has(id) ? own('error', 'id_taken', 'Another message already has this id. Choose a different one.')
        : isDots(id) ? own('error', 'id_dots', DOTS)
        : typeof id === 'string' && this.published.has(id) ? own('warning', 'id_used_before', 'This id was used before, by a message that is published. Phones that saw that one count it for this message too, so some people may never see this one. Choose a new id to start from zero.')
        : []),
      ...issues,
    ];
    if (!sameIssues(this.issues, all)) this.issues = all;
    this.reasons = reasons;
    // Fields whose problems stay the same keep their array, so they are not drawn again.
    const before = this.found;
    this.found = new Map();
    for (const [key, old] of before) {
      const [kind, path] = key.split(/ (.*)/s) as [string, string];
      const now = this.issuesAt(path, kind === 'group');
      if (sameIssues(old, now)) this.found.set(key, old);
    }
    if (this.rawTyped === null) this.rawSource = message;
    this.checks++;
    this.notify();
  };
  /** Runs what is waiting for a pause in typing. */
  flush() {
    if (this.timer !== undefined) this.refresh();
  }
  dispose() {
    clearTimeout(this.timer);
    this.timer = undefined;
  }
  /** The draft changed under the editor. */
  setIds(taken: ReadonlySet<string>, published: ReadonlySet<string>) {
    const same = (a: ReadonlySet<string>, b: ReadonlySet<string>) => a.size === b.size && [...a].every((id) => b.has(id));
    if (same(taken, this.taken) && same(published, this.published)) return;
    this.taken = taken;
    this.published = published;
    this.refresh();
  }

  private notify() {
    for (const listener of this.listeners) listener();
  }

  // ---- Changing ---------------------------------------------------------

  /** `now` runs the checks at once instead of after the typing pause. */
  private change(message: Json, { variant = this.now.variant, restart = false, now = restart }: { variant?: number; restart?: boolean; now?: boolean } = {}) {
    const last = variantsOf(message).length - 1;
    variant = Math.max(0, Math.min(variant, last));
    if (message !== this.now.message || variant !== this.now.variant) this.now = { message, variant };
    if (restart) this.epoch++;
    if (now) return this.refresh();
    clearTimeout(this.timer);
    this.timer = setTimeout(this.refresh, PAUSE);
    this.notify();
  }

  /** Sets one field; null removes it. `held` is what its box holds besides, which cannot be part of the message. */
  set(path: Path, value: unknown, held?: unknown) {
    const text = pathText(path);
    this.unused.delete(text);
    // Another comparison does not take what was typed for the last one.
    if (path.at(-1) === 'op') this.unused.delete(pathText([...path.slice(0, -1), 'values']));
    if (held !== undefined) this.unused.set(text, held);
    const { message } = this.now;
    this.change(value == null ? removeAt(message, path) : (setAt(message, path, value) as Json));
  }
  /** Keeps what a box holds that cannot be part of the message. */
  hold(path: Path, input: unknown) {
    this.unused.set(pathText(path), input);
    this.notify();
  }
  /** Removes the part at `path` with everything that was typed in it. */
  remove(path: Path) {
    const text = pathText(path);
    for (const key of this.unused.keys()) if (isInside(key, text)) this.unused.delete(key);
    this.change(removeAt(this.now.message, path), { restart: true });
  }
  /** Removes item `index` of a list; with `whole`, the list itself. What was typed in later items moves with them. */
  removeItem(list: Path, index: number, whole = false) {
    this.remove(whole ? list : [...list, index]);
    this.moveUnused(list, index + 1, -1);
    this.notify();
  }
  /** Adds a part that has no value yet, such as a button. */
  add(path: Path, value: unknown, restart = false) {
    this.change(setAt(this.now.message, path, value) as Json, { restart });
  }
  insertVariant(variant: unknown, at: number) {
    const list = variantsOf(this.now.message);
    this.moveUnused(['variants'], at, 1);
    this.change(setAt(this.now.message, ['variants'], [...list.slice(0, at), variant, ...list.slice(at)]) as Json, { variant: at, restart: true });
  }
  showVariant(variant: number) {
    this.change(this.now.message, { variant, now: true });
  }
  toggle(part: string, isOpen: boolean) {
    this.open = new Set(this.open);
    if (isOpen) this.open.add(part);
    else this.open.delete(part);
    this.notify();
  }
  /** Opens what hides the field at `path`: its variant and its part of the look. */
  reveal(path: string) {
    const [first, index] = parsePath(path);
    if (first === 'variants' && typeof index === 'number' && index < variantsOf(this.now.message).length && index !== this.now.variant) this.showVariant(index);
    const content = `variants[${this.now.variant}].content`;
    for (const [name, fields] of LOOK) if (fields.some((field) => isInside(path, `${content}.${field}`)) && !this.open.has(name)) this.toggle(name, true);
  }

  /** What was typed stays with its item when the items of `list` from `first` on move `by` places. */
  private moveUnused(list: Path, first: number, by: number) {
    const outer = pathText(list);
    const move = (path: string) => {
      if (!isInside(path, outer)) return path;
      const [index, ...rest] = parsePath(path).slice(list.length);
      return typeof index === 'number' && index >= first ? pathText([...list, index + by, ...rest]) : path;
    };
    this.unused = new Map([...this.unused].map(([path, input]) => [move(path), input]));
  }

  // ---- The JSON text ----------------------------------------------------

  typeRaw(text: string) {
    this.rawTyped = null;
    this.rawTyped = text === this.rawText() ? null : text;
    this.rawProblem = null;
    this.notify();
  }
  undoRaw() {
    this.rawTyped = this.rawProblem = null;
    this.rawSource = this.now.message;
    this.notify();
  }
  /** The message in the JSON text, or null after saying why it cannot be used. */
  readRaw(): Json | null {
    const text = this.rawText();
    let value: unknown;
    try {
      value = JSON.parse(text);
    } catch {
      const problem = syntaxProblem(text);
      return this.refuseRaw(`This is not valid JSON${problem ? ` near line ${problem.line}: ${problem.reason}` : ''}. Nothing was changed.`);
    }
    if (!isObject(value)) return this.refuseRaw('A message starts with { and ends with }.');
    const loss = findLoss(text);
    return loss ? this.refuseRaw(`${loss} Nothing was changed.`) : value;
  }
  private refuseRaw(problem: string) {
    this.rawProblem = problem;
    this.notify();
    return null;
  }
  /** Whether the form has changes that the JSON text does not have. */
  formChanged() {
    this.flush();
    return this.unused.size > 0 || (this.now.message !== this.rawSource && prettyText(this.now.message) !== prettyText(this.rawSource));
  }
  /** Puts another message in place of this one, such as the applied JSON. */
  replace(message: Json) {
    this.rawTyped = this.rawProblem = null;
    this.unused.clear();
    this.loads++;
    this.change(message, { restart: true });
  }

  // ---- Saving -----------------------------------------------------------

  /** Why the message cannot be saved now, and the path of the field to correct, or null. */
  refusal(): { text: string; path: string } | null {
    const { id } = this.now.message;
    if (typeof id !== 'string' || !id || this.taken.has(id)) return { text: 'Not saved. The message needs an id of its own.', path: 'id' };
    if (isDots(id)) return { text: `Not saved. ${DOTS}`, path: 'id' };
    const [held] = this.unused.keys();
    if (held !== undefined) return { text: `Not saved. Correct or empty this field first: "${fieldLabel(held)}". What is in it now cannot be used.`, path: held };
    if (this.rawTyped !== null) {
      this.toggle(ADVANCED, true);
      return { text: 'Not saved. You changed the JSON under Advanced: apply or undo that first.', path: ADVANCED };
    }
    return null;
  }
}
