// The form of the message editor. Each part reads only the values it shows from the store, so a key press draws its
// own field again and nothing else.
import { Component, createContext, createRef, useContext, useId, useLayoutEffect, useRef, useSyncExternalStore, type ReactNode } from 'react';
import { flushSync } from 'react-dom';
import { Button, Chip, Fold, Icon, Switch, TextArea, TextInput } from '../controls.tsx';
import { confirm } from '../dialogs.tsx';
import { count } from '../format.ts';
import { exactText, fieldAt, parseNumber, type FieldInfo, type Json, type LabelledIssue, type Path } from '../rules.ts';
import { Section } from '../ui.tsx';
import { ChoiceBox, ColorBox, DateBox, ListBox, NumberBox, ParamsBox, type Box } from './inputs.tsx';
import { getAt, isInside, isObject, numberText, parsePath, pathText } from './json.ts';
import { ADVANCED, LOOK, type EditorStore } from './store.ts';

export const EditorContext = createContext<EditorStore | null>(null);
const useStore = () => useContext(EditorContext)!;
/** One value of the store. `read` must give the same value, or the same object, while nothing it reads changed. */
const useEditor = <T,>(read: (store: EditorStore) => T): T => {
  const store = useStore();
  return useSyncExternalStore(store.subscribe, () => read(store));
};
const reasonAt = (store: EditorStore, path: string) => (Object.hasOwn(store.reasons, path) ? store.reasons[path] : undefined);

/** Opens what hides the field at `path`, shows it and puts the keyboard there. */
export function goTo(store: EditorStore, path: string, block: ScrollLogicalPosition = 'start') {
  flushSync(() => store.reveal(path));
  let place: HTMLElement | undefined;
  // Paths hold names people typed, so they are compared here and never put into a selector.
  for (const element of document.querySelectorAll<HTMLElement>('.editor-form [data-path]')) {
    const at = element.dataset.path!;
    if (isInside(path, at) && (!place || at.length > place.dataset.path!.length)) place = element;
  }
  if (!place) return;
  place.scrollIntoView({ block });
  place.querySelector<HTMLElement>('input:enabled, select:enabled, textarea:enabled, button:enabled')?.focus({ preventScroll: true });
}

/** Whether apps can use `value` for this field. Null and missing values fit everything. */
function fits(info: FieldInfo, value: unknown) {
  if (value == null) return true;
  switch (info.type) {
    case 'text': case 'color': case 'date': return typeof value === 'string';
    case 'bool': return typeof value === 'boolean';
    case 'number': case 'whole': return typeof value === 'number' && Number.isFinite(value);
    case 'choice': return info.choices!.some(([choice]) => choice === value);
    case 'texts': case 'objects': return Array.isArray(value);
    default: return isObject(value);
  }
}
const lines = (...texts: (string | undefined)[]) => {
  const shown = texts.filter(Boolean);
  return shown.length ? shown.map((text, i) => <span key={i} className="editor-line">{text}</span>) : undefined;
};

export function IssueText({ issue, name }: { issue: LabelledIssue; name?: string }) {
  const isError = issue.level === 'error';
  return <span className={`editor-issue ${issue.level}`}><Icon name={isError ? 'error' : 'warning'} label={isError ? 'Problem' : 'Warning'} /><span>{name && <b>{name}. </b>}{issue.message}</span></span>;
}

/** Where `goTo` finds the field or group at `path`. Shows a value of the wrong type, and the problems of the field below it. */
function Place({ path, group, label, narrow, children }: { path: Path; group?: boolean; label?: string; narrow?: boolean; children: ReactNode | ((box: Box) => ReactNode) }) {
  const store = useStore();
  const text = pathText(path);
  const id = useId();
  const info = fieldAt(path);
  const misfit = useEditor((s) => {
    const value = s.at(path);
    return info && !fits(info, value) ? value : undefined;
  });
  const issues = useEditor((s) => s.issuesAt(text, group));
  const hasNotes = misfit !== undefined || issues.length > 0;
  const box: Box = hasNotes ? { describedBy: id, ...((misfit !== undefined || issues.some((issue) => issue.level === 'error')) && { 'aria-invalid': true }) } : {};
  return (
    <div data-path={text} className={group ? 'editor-group' : narrow ? 'editor-place narrow' : 'editor-place'} {...(group && label && { role: 'group', 'aria-label': label })}>
      {typeof children === 'function' ? children(box) : children}
      {hasNotes && (
        <div id={id} className="editor-notes">
          {misfit !== undefined && <p className="error">The message has {exactText(misfit)} here, which does not work. A new value replaces it. <Button kind="text" onClick={() => store.remove(path)}>Remove it</Button></p>}
          {issues.map((issue, i) => <IssueText key={i} issue={issue} />)}
        </div>
      )}
    </div>
  );
}

const YES_NO = [[true, 'Yes'], [false, 'No']] as const;
const PROSE = new Set<unknown>(['label', 'closeButtonTooltip']);

/** The right box for one field, or a group of them for an object. `note` says why it has no effect; `quiet` leaves that to the group. */
function Field({ path, note, quiet }: { path: Path; note?: string; quiet?: boolean | undefined }) {
  const store = useStore();
  const info = fieldAt(path)!;
  const text = pathText(path);
  const why = useEditor((s) => (quiet ? undefined : (note ?? reasonAt(s, text))));
  const stored = useEditor((s) => s.at(path));
  const epoch = useEditor((s) => s.epoch);
  const loads = useEditor((s) => s.loads);
  if (info.type === 'object') return <Group path={path} info={info} why={why} quiet={quiet} />;
  const value = fits(info, stored) ? (stored ?? undefined) : undefined;
  const help = lines(info.help, why);
  const hint = info.hint && `Empty: ${info.hint}`;
  const set = (next: unknown) => store.set(path, next);
  const narrow = info.type === 'date' || info.type === 'texts' || info.type === 'free' ? false : info.type === 'choice' || info.type === 'text' ? !!info.short || path.includes('style') : true;
  const isProse = !!info.lines || PROSE.has(path.at(-1));
  const field = (box: Box): ReactNode => {
    switch (info.type) {
      case 'choice': case 'bool':
        return <ChoiceBox label={info.label} hint={info.hint} help={help} value={stored} choices={info.type === 'bool' ? YES_NO : info.choices!} onValue={set} {...box} />;
      case 'number': case 'whole':
        return <NumberBox key={epoch} label={info.label} hint={info.hint} help={help} value={value as number | undefined} whole={info.type === 'whole'} held={store.unused.get(text)} onValue={set} onHeld={(typed) => store.hold(path, typed)} {...box} />;
      case 'color':
        return <ColorBox key={epoch} label={info.label} hint={info.hint} help={help} value={value as string | undefined} onValue={set} {...box} />;
      case 'date':
        return <DateBox key={loads} label={info.label} hint={info.hint} value={value as string | undefined} isEnd={path.at(-1) === 'endAt'} onValue={set} onHeld={(input) => store.hold(path, input)} {...box} />;
      case 'texts':
        return <ListBox key={epoch} label={info.label} hint={info.hint} help={help} suggestions={info.suggestions} value={(value as unknown[] | undefined) ?? []} onValue={set} {...box} />;
      case 'free':
        return <>
          <h3>{info.label}</h3>
          <ParamsBox key={epoch} value={(value as Json | undefined) ?? {}} held={store.unused.get(text)} onChange={(map, rows) => store.set(path, map, rows)} onAdd={(rows) => store.hold(path, rows)} />
          {help && <small>{help}</small>}
        </>;
      default: {
        const common = { label: info.label, help, placeholder: hint, defaultValue: (value as string | undefined) ?? '', ...(!isProse && { autoCapitalize: 'none', autoCorrect: 'off', spellCheck: false }), ...box };
        return info.lines
          ? <TextArea key={epoch} rows={info.lines} {...common} onChange={(e) => set(e.target.value || null)} />
          : <TextInput key={epoch} {...common} onChange={(e) => set(e.target.value || null)} />;
      }
    }
  };
  return <Place path={path} narrow={narrow}>{field}</Place>;
}

function Group({ path, info, why, quiet }: { path: Path; info: FieldInfo; why: string | undefined; quiet: boolean | undefined }) {
  return (
    <Place path={path} group label={info.label}>
      <h3>{info.label}</h3>
      {why && <small>{why}</small>}
      {info.help && <small>{info.help}</small>}
      <div className="editor-fields">{Object.keys(info.fields!).map((name) => <Field key={name} path={[...path, name]} quiet={quiet || why !== undefined} />)}</div>
    </Place>
  );
}

/** All fields of an object, without a title. */
function ObjectFields({ path }: { path: Path }) {
  const fields = Object.entries(fieldAt(path)!.fields!).filter(([, field]) => field.type !== 'objects');
  return <Place path={path} group><div className="editor-fields">{fields.map(([name]) => <Field key={name} path={[...path, name]} />)}</div></Place>;
}

function SwitchField({ name }: { name: string }) {
  const store = useStore();
  const isOn = useEditor((s) => s.at([name]) !== false);
  return <Place path={[name]}>{(box) => <Switch checked={isOn} aria-describedby={box.describedBy} onChange={(e) => store.set([name], e.target.checked)}>{fieldAt([name])!.label}</Switch>}</Place>;
}

// ---- When it shows ------------------------------------------------------

/** A field of the trigger that only one kind of trigger uses. */
function TriggerField({ name, wanted }: { name: string; wanted: string }) {
  const type = useEditor((s) => s.at(['trigger', 'type']) ?? 'on_launch');
  const isEmpty = useEditor((s) => s.at(['trigger', name]) == null && !s.unused.has(`trigger.${name}`));
  if (type === wanted) return <Field path={['trigger', name]} />;
  return isEmpty ? null : <Field path={['trigger', name]} note="Not used: the message does not wait for this." />;
}

// ---- Rules people make themselves ---------------------------------------

const RULES = ['targeting', 'rules'];
function Rules() {
  const store = useStore();
  const info = fieldAt(RULES)!;
  const length = useEditor((s) => {
    const stored = s.at(RULES);
    return Array.isArray(stored) ? stored.length : 0;
  });
  const add = () => {
    const stored = store.at(RULES);
    const at = Array.isArray(stored) ? stored.length : 0;
    store.add([...RULES, at], { attribute: '', op: 'any_of' });
    goTo(store, pathText([...RULES, at, 'attribute']), 'nearest');
  };
  return (
    <Place path={RULES} group label={info.label}>
      <h3>{info.label}</h3>
      <small>{info.help}</small>
      {Array.from({ length }, (_, i) => <Rule key={i} index={i} length={length} />)}
      <div><Button kind="text" icon="add" onClick={add}>Add a rule</Button></div>
    </Place>
  );
}

function Rule({ index, length }: { index: number; length: number }) {
  const store = useStore();
  const path = [...RULES, index];
  const values = [...path, 'values'];
  const op = useEditor((s) => s.at([...path, 'op']));
  const stored = useEditor((s) => s.at(values));
  const epoch = useEditor((s) => s.epoch);
  const number = Array.isArray(stored) && stored.length === 1 && typeof stored[0] === 'string' ? parseNumber(stored[0]) : null;
  // What an earlier comparison left behind, such as "gold, silver".
  const leftover = Array.isArray(stored) && stored.length && number === null ? stored.map((value) => (typeof value === 'string' ? value : exactText(value))).join(', ') : undefined;
  const needsNone = op === 'is_set' || op === 'is_not_set';
  return (
    <Place path={path} group label={`Rule ${index + 1}`}>
      <div className="editor-fields">
        <Field path={[...path, 'attribute']} />
        <Field path={[...path, 'op']} />
        {op === 'at_least' || op === 'at_most'
          ? <Place path={values} narrow>{(box) => <NumberBox key={`${epoch} number`} label="Number" value={number ?? undefined} held={store.unused.get(pathText(values)) ?? leftover} onValue={(n) => store.set(values, n === null ? null : [numberText(n)])} onHeld={(typed) => store.hold(values, typed)} {...box} />}</Place>
          : !needsNone || stored != null ? <Field path={values} /> : null}
      </div>
      <div><Button kind="text" icon="trash" onClick={() => store.removeItem(RULES, index, length === 1)}>Remove rule {index + 1}</Button></div>
    </Place>
  );
}

// ---- Variants -----------------------------------------------------------

const variantsOf = (message: Json): unknown[] => (Array.isArray(message.variants) ? message.variants : []);
function weightOf(variant: unknown) {
  const weight = getAt(variant, ['weight']);
  return weight == null ? 1 : typeof weight === 'number' && Number.isFinite(weight) && weight >= 1 ? Math.trunc(weight) : 0;
}
/** How often each variant is shown, such as `50%`, with a space between them. */
function sharesOf(message: Json) {
  const weights = variantsOf(message).map(weightOf);
  const all = weights.reduce((sum, weight) => sum + weight, 0);
  return weights.map((weight) => (all === 0 ? '0%' : `${Math.round((weight * 100) / all)}%`)).join(' ');
}

function Variants() {
  const store = useStore();
  const shares = useEditor((s) => sharesOf(s.message));
  const variant = useEditor((s) => s.variant);
  const length = useEditor((s) => variantsOf(s.message).length);
  const remove = async () => {
    if (await confirm({ title: `Delete variant ${variant + 1}?`, text: 'Its content is removed from this message.', action: 'Delete', cancel: 'Keep it' })) store.removeItem(['variants'], store.variant);
  };
  const add = () => {
    const weight = store.at(['variants', variant, 'weight']);
    store.insertVariant({ ...(typeof weight === 'number' && { weight }), content: {} }, length);
  };
  return (
    <>
      <div className="row">{shares && shares.split(' ').map((share, i) => <Chip key={i} aria-pressed={i === variant} onClick={() => store.showVariant(i)}>Variant {i + 1} · {share}</Chip>)}</div>
      <div className="row">
        <Button kind="text" icon="add" onClick={add}>Add variant</Button>
        {length > 0 && <>
          <Button kind="text" icon="copy" onClick={() => store.insertVariant(store.at(['variants', variant]) ?? {}, variant + 1)}>Duplicate</Button>
          <Button kind="text" icon="trash" onClick={remove}>Delete variant</Button>
        </>}
      </div>
    </>
  );
}

function Share({ variant }: { variant: number }) {
  const share = useEditor((s) => sharesOf(s.message).split(' ')[variant]);
  return <small>Shown to about {share} of people. A variant with twice the weight is shown twice as often.</small>;
}

function Content() {
  const variant = useEditor((s) => s.variant);
  const length = useEditor((s) => variantsOf(s.message).length);
  return (
    <>
      <Place path={['variants']} group>
        <p>Make more than one variant to show different content to different people. Everyone keeps seeing the same one.</p>
        <Variants />
      </Place>
      {length > 0 && <VariantForm key={variant} variant={variant} />}
    </>
  );
}

function VariantForm({ variant }: { variant: number }) {
  const path = ['variants', variant];
  const content = [...path, 'content'];
  return (
    <Place path={path} group label={`Variant ${variant + 1}`}>
      <div className="editor-fields"><Field path={[...path, 'weight']} /></div>
      <Share variant={variant} />
      <Place path={content} group>
        <Field path={[...content, 'title']} />
        <Field path={[...content, 'body']} />
        <Field path={[...content, 'imageUrl']} />
        <ButtonPart path={[...content, 'primaryCta']} />
        <ButtonPart path={[...content, 'secondaryCta']} />
        <div className="editor-fields"><Field path={[...content, 'backgroundColor']} /><Field path={[...content, 'textColor']} /></div>
        <h3 className="editor-look">Look</h3>
        <small>Everything here is optional. Empty fields use the default shown in the field.</small>
        <Place path={[...content, 'style']} group>
          {LOOK.map(([name, fields]) => <LookPart key={name} name={name} fields={fields.map((field) => [...content, ...parsePath(field)])} />)}
        </Place>
      </Place>
    </Place>
  );
}

function ButtonPart({ path }: { path: Path }) {
  const store = useStore();
  const { label } = fieldAt(path)!;
  const name = label.toLowerCase();
  const exists = useEditor((s) => s.at(path) != null);
  const action = useEditor((s) => s.at([...path, 'action']) ?? 'close');
  const hasUrl = useEditor((s) => s.at([...path, 'url']) != null);
  const why = useEditor((s) => reasonAt(s, pathText(path)));
  if (!exists) {
    const add = () => {
      store.add(path, { label: '', action: 'close' }, true);
      goTo(store, pathText([...path, 'label']), 'nearest');
    };
    return <div><Button kind="text" icon="add" onClick={add}>Add the {name}</Button></div>;
  }
  return (
    <Place path={path} group label={label}>
      <h3>{label}</h3>
      {why && <small>{why}</small>}
      <Field path={[...path, 'label']} />
      <Field path={[...path, 'action']} />
      {(action !== 'close' || hasUrl) && <Field path={[...path, 'url']} {...(action === 'close' && { note: 'Not used: this button only closes the message.' })} />}
      <div><Button kind="text" icon="trash" onClick={() => store.remove(path)}>Remove the {name}</Button></div>
    </Place>
  );
}

/** A part that is closed at first. Its title counts the problems inside. */
function Part({ name, fields, children }: { name: string; fields: readonly Path[]; children: ReactNode }) {
  const store = useStore();
  const texts = fields.map(pathText);
  const isOpen = useEditor((s) => s.open.has(name));
  const problems = useEditor((s) => s.countIn(texts));
  const isUsed = useEditor((s) => fields.some((field) => s.at(field) != null));
  // The line is always there, so that the fields below never move when it changes.
  return <Fold title={name} note={problems ? `${problems} to look at` : isUsed ? 'Changed' : '\u00a0'} open={isOpen} onToggle={(open) => store.toggle(name, open)}>{children}</Fold>;
}

function LookPart({ name, fields }: { name: string; fields: Path[] }) {
  return <Part name={name} fields={fields}><LookFields fields={fields} /></Part>;
}

function LookFields({ fields }: { fields: Path[] }) {
  const button = fields[0]!.slice(0, -1);
  const needsButton = button.at(-1) === 'primaryCta' || button.at(-1) === 'secondaryCta';
  const hasButton = useEditor((s) => isObject(s.at(button)));
  // One reason for every field is said once, above them.
  const shared = useEditor((s) => {
    const reasons = new Set(fields.map((field) => reasonAt(s, pathText(field))));
    return reasons.size === 1 ? [...reasons][0] : undefined;
  });
  if (needsButton && !hasButton) return <p>Add this button first, see above.</p>;
  return <>
    {shared && <small>{shared}</small>}
    <div className="editor-fields">{fields.map((field) => <Field key={pathText(field)} path={field} quiet={shared !== undefined} />)}</div>
  </>;
}

// ---- The whole message as JSON ------------------------------------------

function RawJson() {
  const store = useStore();
  const text = useEditor((s) => s.rawText());
  const isEdited = useEditor((s) => s.rawTyped !== null);
  const problem = useEditor((s) => s.rawProblem);
  const box = useRef<HTMLTextAreaElement>(null);
  // The box keeps its place and size when the message changes in the form.
  useLayoutEffect(() => {
    if (box.current && box.current.value !== text) box.current.value = text;
  }, [text]);
  const apply = async () => {
    const message = store.readRaw();
    if (!message) return;
    if (store.formChanged() && !(await confirm({
      title: 'Replace your changes in the form?',
      text: 'You changed fields of the form after you started to change the JSON. The JSON does not have those changes, so they will be lost.',
      action: 'Replace them',
      cancel: 'Keep my changes',
    }))) return;
    store.replace(message);
  };
  return <>
    <p>Everything in this message, also fields this form does not know. Changes here count after you apply them.</p>
    <Place path={[ADVANCED]}>{(described) => <TextArea ref={box} label="Message as JSON" className="editor-code" rows={8} defaultValue={text} autoCapitalize="none" autoCorrect="off" spellCheck={false} onChange={(e) => store.typeRaw(e.target.value)} {...described} />}</Place>
    {problem && <p className="error" role="alert">{problem}</p>}
    <div className="row">
      <Button kind="tonal" disabled={!isEdited} onClick={apply}>Apply JSON</Button>
      <Button kind="text" disabled={!isEdited} onClick={() => store.undoRaw()}>Undo JSON changes</Button>
    </div>
  </>;
}

// ---- Problems -----------------------------------------------------------

interface Anchor { element: HTMLElement; top: number; height: number }
/** What people work on: the focused field, or else what is under the pointer. */
function anchor(): HTMLElement | null {
  const focused = document.activeElement;
  if (focused instanceof HTMLElement && focused.closest('.editor-form')) return focused;
  const hovered = document.querySelectorAll<HTMLElement>('.editor-form :hover');
  return hovered[hovered.length - 1] ?? null;
}

/**
 * The problems at the top. When they change, the page scrolls by as much as they grew or shrank, so the field people
 * type in stays where it is. Where the page cannot scroll that far, the summary keeps its height until the focus
 * leaves the form.
 */
class Summary extends Component<{ issues: readonly LabelledIssue[]; onGo: (path: string) => void }, { kept: number }> {
  override state = { kept: 0 };
  private box = createRef<HTMLDivElement>();
  private release = (event: FocusEvent) => {
    if (this.state.kept && !(event.relatedTarget instanceof Element && event.relatedTarget.closest('.editor-form'))) this.setState({ kept: 0 });
  };
  override componentDidMount() {
    document.addEventListener('focusout', this.release);
  }
  override componentWillUnmount() {
    document.removeEventListener('focusout', this.release);
  }
  override getSnapshotBeforeUpdate(): Anchor | null {
    const element = anchor();
    return element && { element, top: element.getBoundingClientRect().top, height: this.box.current!.offsetHeight };
  }
  override componentDidUpdate(props: Summary['props'], _: unknown, before: Anchor | null) {
    // Keeping or releasing the height moves nothing that needs to be made up for.
    if (props.issues === this.props.issues || !before?.element.isConnected) return;
    const moved = () => before.element.getBoundingClientRect().top - before.top;
    if (Math.abs(moved()) >= 1) scrollBy(0, moved());
    if (moved() <= -1 && before.height > this.state.kept) this.setState({ kept: before.height });
  }
  override render() {
    const { issues, onGo } = this.props;
    const { kept } = this.state;
    const errors = issues.filter((issue) => issue.level === 'error').length;
    const headline = !issues.length ? 'The message can be published.'
      : errors ? `Apps would skip this message, or refuse what it asks for: ${count(errors, 'problem')}. You can save it as a draft, but not publish it.`
      : `${count(issues.length, 'warning')}. The message can be published.`;
    return (
      <div ref={this.box} className="editor-summary" style={kept ? { minHeight: kept } : undefined}>
        {(issues.length > 0 || kept > 0) && (
          <Section>
            <p role="status" className="editor-headline">{headline}</p>
            {issues.length > 0 && <div className="editor-problems">{issues.map((issue, i) => <Button key={i} kind="text" onClick={() => onGo(issue.path)}><IssueText issue={issue} name={issue.label} /></Button>)}</div>}
          </Section>
        )}
      </div>
    );
  }
}

function Problems() {
  const store = useStore();
  const issues = useEditor((s) => s.issues);
  return <Summary issues={issues} onGo={(path) => goTo(store, path)} />;
}

export function EditorForm() {
  return (
    <>
      <Problems />
      <Section title="Basics">
        <Field path={['id']} />
        <SwitchField name="enabled" />
        <Field path={['layout']} />
        <SwitchField name="showCloseButton" />
      </Section>
      <Section title="When it shows">
        <Place path={['trigger']} group>
          <Field path={['trigger', 'type']} />
          <TriggerField name="routePath" wanted="on_route" />
          <TriggerField name="eventName" wanted="on_event" />
          <TriggerField name="eventParamsMatch" wanted="on_event" />
          <div className="editor-fields"><Field path={['trigger', 'delayMs']} /></div>
        </Place>
        <Field path={['startAt']} />
        <Field path={['endAt']} />
      </Section>
      <Section title="Who sees it">
        <p>An empty field means everyone. When several are filled in, all of them must fit.</p>
        <ObjectFields path={['targeting']} />
        <Rules />
      </Section>
      <Section title="How often"><ObjectFields path={['frequency']} /></Section>
      <Section title="Content"><Content /></Section>
      <Section><Part name={ADVANCED} fields={[]}><RawJson /></Part></Section>
    </>
  );
}
