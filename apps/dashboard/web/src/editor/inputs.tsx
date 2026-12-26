// The boxes of the editor that need more than a plain text box. The browser owns what is typed in them: a box is drawn
// again only for its own changes, and starts again with a new key when its value changed behind its back.
import { useId, useRef, useState, type ReactNode } from 'react';
import { flushSync } from 'react-dom';
import { Button, Chip, Icon, IconButton, Select, TextInput } from '../controls.tsx';
import { colorDigits, exactText, parseNumber, readDate, type Json } from '../rules.ts';
import { pickColor } from './color-picker.tsx';
import { numberText } from './json.ts';
// The Who-sees-it page uses these boxes too, with their look.
import './editor.css';

/** What the field around a box says about its value. */
export interface Box { describedBy?: string; 'aria-invalid'?: true }
interface Common extends Box { label: string; hint?: string | undefined; help?: ReactNode }
const placeholder = (hint?: string) => (hint ? `Empty: ${hint}` : undefined);

/** One value out of `choices`, or nothing. A value that is not allowed is shown as such. */
export function ChoiceBox({ label, hint, help, value, choices, onValue, ...box }: Common & { value: unknown; choices: readonly (readonly [unknown, string])[]; onValue: (value: unknown) => void }) {
  const OTHER = 'other';
  const at = choices.findIndex(([choice]) => choice === value);
  const selected = value == null ? '' : at >= 0 ? String(at) : OTHER;
  const options: [string, string][] = [['', hint ? `Not set: ${hint}` : 'Not set'], ...choices.map(([, text], i): [string, string] => [String(i), text])];
  if (selected === OTHER) options.push([OTHER, `${exactText(value)} (not allowed)`]);
  return <Select label={label} help={help} options={options} value={selected} onChange={(chosen) => chosen !== OTHER && onValue(chosen === '' ? null : choices[Number(chosen)]![0])} {...box} />;
}

/** Keeps text that is no number apart, and says so, while the message keeps its last good value. */
export function NumberBox({ label, hint, help, value, whole = false, canBeEmpty = true, held, onValue, onHeld, ...box }: Common & {
  value: number | undefined; whole?: boolean; canBeEmpty?: boolean;
  /** Text from before that is no number. */
  held?: unknown;
  onValue: (number: number | null) => void; onHeld: (text: string) => void;
}) {
  const [text, setText] = useState(() => (typeof held === 'string' ? held : value === undefined ? '' : numberText(value)));
  const [touched, setTouched] = useState(typeof held === 'string');
  const isBad = touched && !(text === '' && canBeEmpty) && parseNumber(text, whole) === null;
  const error = isBad ? `Not a ${whole ? 'whole ' : ''}number apps can read, so it is not used. ${value === undefined ? 'The field counts as empty.' : `The value stays ${numberText(value)}.`}` : undefined;
  return (
    <TextInput label={label} help={help} error={error} placeholder={placeholder(hint)} inputMode={whole ? 'numeric' : undefined} defaultValue={text} {...box} onChange={(e) => {
      const typed = e.target.value;
      setText(typed);
      setTouched(true);
      const number = parseNumber(typed, whole);
      if (number !== null || (typed === '' && canBeEmpty)) onValue(number);
      else onHeld(typed);
    }} />
  );
}

// A click that is under way ends on what was under the pointer when it started. Changing the page in between
// would move that away, so the change waits for the end of the click.
const afterClick = (change: () => void) => (document.documentElement.matches(':active') ? addEventListener('pointerup', () => setTimeout(change), { once: true }) : change());

/** A list of texts as chips. Text that is typed but not added yet already counts, so saving cannot lose it. */
export function ListBox({ label, hint, help, suggestions = [], value, onValue, ...box }: Common & { suggestions?: readonly string[] | undefined; value: readonly unknown[]; onValue: (list: unknown[] | null) => void }) {
  const [items, setItems] = useState(value);
  const input = useRef<HTMLInputElement>(null);
  const publish = (list: readonly unknown[]) => {
    const typed = input.current?.value.trim() ?? '';
    const all = typed && !list.includes(typed) ? [...list, typed] : list;
    onValue(all.length ? [...all] : null);
  };
  const change = (list: readonly unknown[]) => (setItems(list), publish(list));
  const add = () => {
    if (!input.current) return;
    const typed = input.current.value.trim();
    input.current.value = '';
    change(typed && !items.includes(typed) ? [...items, typed] : items);
  };
  const shown = suggestions.filter((text) => !items.includes(text));
  return (
    <>
      <TextInput ref={input} label={label} help={help} placeholder={items.length ? undefined : placeholder(hint)} {...box}
        onChange={() => publish(items)}
        onKeyDown={(e) => e.key === 'Enter' && !e.nativeEvent.isComposing && (e.preventDefault(), add())}
        onBlur={() => input.current!.value.trim() && afterClick(add)}
        after={<IconButton icon="add" label={`Add to ${label}`} onMouseDown={(e) => e.preventDefault()} onClick={() => (add(), input.current!.focus())} />} />
      {(items.length > 0 || shown.length > 0) && (
        <div className="row editor-chips">
          {items.map((item, i) => {
            const text = typeof item === 'string' ? item : exactText(item);
            return (
              <span key={i} className={typeof item === 'string' ? 'editor-tag' : 'editor-tag error'}>
                {typeof item === 'string' ? text : `${text} ⚠`}
                <IconButton icon="close" label={`Remove ${text}`} onClick={() => (change(items.filter((_, at) => at !== i)), input.current!.focus())} />
              </span>
            );
          })}
          {shown.map((text) => <Chip key={text} icon="add" onClick={() => change([...items, text])}>{text}</Chip>)}
        </div>
      )}
    </>
  );
}

const two = (number: number) => String(number).padStart(2, '0');
/** The stored date as the texts of a date box and a time box, in the time zone of this browser. */
function boxesOf(value: string | undefined): [string, string] {
  const info = value === undefined ? null : readDate(value);
  if (!info) return ['', ''];
  const date = new Date(info.milliseconds);
  return [`${String(date.getFullYear()).padStart(4, '0')}-${two(date.getMonth() + 1)}-${two(date.getDate())}`, `${two(date.getHours())}:${two(date.getMinutes())}${date.getSeconds() ? `:${two(date.getSeconds())}` : ''}`];
}

/** A point in time, picked in the time zone of this browser and written in UTC. A stored text stays as it is until another time is picked. */
export function DateBox({ label, hint, value, isEnd, onValue, onHeld, ...box }: Common & { value: string | undefined; isEnd: boolean; onValue: (text: string | null) => void; onHeld: (input: string) => void }) {
  const day = useRef<HTMLInputElement>(null);
  const time = useRef<HTMLInputElement>(null);
  const [half, setHalf] = useState(false);
  const [shownDay, shownTime] = boxesOf(value);
  const write = (text: string | null) => (setHalf(false), (text !== (value ?? null) || half) && onValue(text));
  // Runs on every key too: some browsers say nothing while a date is half typed.
  const read = () => {
    const [d, t] = [day.current!, time.current!];
    if (d.value === shownDay && t.value === shownTime) return write(value ?? null);
    if (d.value && d.validity.valid && !t.value && !t.validity.badInput) t.value = isEnd ? '23:59' : '00:00';
    if (!d.value && !t.value && !d.validity.badInput && !t.validity.badInput) return write(null);
    if (d.value && d.validity.valid && t.value && t.validity.valid) return write(new Date(`${d.value}T${t.value}`).toISOString().replace(/\.0+Z$/, 'Z'));
    setHalf(true);
    onHeld(`${d.value} ${t.value}`);
  };
  const clear = () => {
    day.current!.value = time.current!.value = '';
    write(null);
  };
  const info = value === undefined ? null : readDate(value);
  const line = half
    ? `Not a complete date from 2000 to 2100, so it is not used. ${value === undefined ? 'The field counts as empty.' : `The value stays ${info?.text ?? value}.`}`
    : value === undefined ? placeholder(hint) : (info?.text ?? value);
  const lineId = useId();
  const described = { describedBy: [lineId, box.describedBy].filter(Boolean).join(' '), ...((half || box['aria-invalid']) && { 'aria-invalid': true as const }) };
  return (
    <>
      <div className="row editor-date">
        <TextInput ref={day} type="date" label={label} min="2000-01-01" max="2100-12-31" defaultValue={shownDay} onChange={read} onBlur={read} onKeyUp={read} {...described} />
        <TextInput ref={time} type="time" label={<>Time<span className="sr"> of {label}</span></>} defaultValue={shownTime} onChange={read} onBlur={read} onKeyUp={read} {...described} />
        {(value !== undefined || half) && <Button kind="text" aria-label={`Clear ${label}`} onClick={clear}>Clear</Button>}
      </div>
      <small id={lineId} className={half ? 'error' : undefined}>{line}</small>
    </>
  );
}

/** Builds the swatch only from checked digits, never from the stored text. */
export function Swatch({ digits, big }: { digits: string | null; big?: boolean }) {
  const color = digits && /^[0-9A-F]{8}$/.test(digits) ? `#${digits.slice(2)}${digits.slice(0, 2)}` : null;
  return <span className={big ? 'editor-swatch big' : 'editor-swatch'} style={color ? { background: color } : undefined}>{!color && <Icon name="palette" size={16} />}</span>;
}

export function ColorBox({ label, hint, help, value, onValue, ...box }: Common & { value: string | undefined; onValue: (text: string | null) => void }) {
  const input = useRef<HTMLInputElement>(null);
  const [text, setText] = useState(value ?? '');
  const digits = colorDigits(text);
  const pick = async () => {
    const picked = await pickColor(label, digits, text.replace('#', '').trim().length === 8);
    if (picked === undefined || !input.current) return;
    input.current.value = picked;
    setText(picked);
    onValue(picked);
  };
  return (
    <TextInput ref={input} label={label} help={help} placeholder={placeholder(hint)} maxLength={40} defaultValue={value ?? ''} autoCapitalize="none" spellCheck={false} {...box}
      onChange={(e) => (setText(e.target.value), onValue(e.target.value || null))}
      after={<IconButton icon={<Swatch digits={digits} />} label={`Pick ${label}`} onClick={pick} />} />
  );
}

// ---- Event details --------------------------------------------------------

const KINDS = [['text', 'Text'], ['number', 'Number'], ['yesNo', 'True or false'], ['empty', 'Empty']] as const;
type Kind = (typeof KINDS)[number][0] | 'nested';
const kindOf = (value: unknown): Kind => (typeof value === 'string' ? 'text' : typeof value === 'number' ? 'number' : typeof value === 'boolean' ? 'yesNo' : value === null ? 'empty' : 'nested');

/** One detail. `unused` is text in the value that is no number. */
export interface Param { key: number; name: string; value: unknown; unused?: string; canBeNameless: boolean }
let keys = 0;

/** Free names with a text, number, true/false or empty value. Rows that cannot be part of the message are kept apart. */
export function ParamsBox({ value, held, onChange, onAdd }: { value: Json; held: unknown; onChange: (map: Json | null, rows: Param[] | undefined) => void; onAdd: (rows: Param[]) => void }) {
  const [rows, setRows] = useState<Param[]>(() => (Array.isArray(held) ? held : Object.entries(value).map(([name, value]) => ({ key: keys++, name, value, canBeNameless: name === '' }))));
  const list = useRef<HTMLDivElement>(null);
  const problem = (row: Param, all: Param[]) => {
    if (!row.name && !row.canBeNameless) return 'Give this detail a name. Until then it is left out.';
    return all.find((other) => other.name === row.name) === row ? undefined : 'This name is already used above, so this detail is left out.';
  };
  const change = (next: Param[]) => {
    setRows(next);
    const map = Object.fromEntries(next.filter((row) => !problem(row, next)).map((row) => [row.name, row.value]));
    onChange(Object.keys(map).length ? map : null, next.some((row) => row.unused !== undefined || problem(row, next)) ? next : undefined);
  };
  const update = (row: Param, changes: Partial<Param>) => change(rows.map((other) => (other === row ? { ...row, ...changes } : other)));
  const changeKind = (row: Param, kind: Kind) => {
    const { value } = row;
    const next = kind === 'text' ? (value === null ? '' : typeof value === 'number' ? numberText(value) : String(value))
      : kind === 'number' ? (parseNumber(String(value)) ?? 0) : kind === 'yesNo' ? value !== 'false' : null;
    update(row, { value: next, unused: undefined });
  };
  return (
    <div ref={list} className="stack editor-params">
      {rows.map((row, i) => {
        const kind = kindOf(row.value);
        const n = i + 1;
        const wrong = problem(row, rows);
        return (
          <div key={row.key} className="editor-param">
            <div className="row">
              {kind === 'nested' ? <p className="grow">"{row.name}" is {exactText(row.value)}. Apps cannot compare this, so the message never shows. It can only be removed here.</p> : <>
                <TextInput label={`Name ${n}`} defaultValue={row.name} autoCapitalize="none" spellCheck={false} onChange={(e) => update(row, { name: e.target.value })} />
                <Select label={`Type ${n}`} options={KINDS} value={kind} onChange={(chosen) => changeKind(row, chosen)} />
                {kind === 'yesNo' ? <Select label={`Value ${n}`} options={[['true', 'True'], ['false', 'False']]} value={String(row.value) as 'true' | 'false'} onChange={(chosen) => update(row, { value: chosen === 'true' })} />
                  : kind === 'number' ? <NumberBox key="number" label={`Value ${n}`} value={row.value as number} canBeEmpty={false} held={row.unused} onValue={(number) => update(row, { value: number, unused: undefined })} onHeld={(text) => update(row, { unused: text })} />
                  : kind === 'text' ? <TextInput key="text" label={`Value ${n}`} defaultValue={row.value as string} onChange={(e) => update(row, { value: e.target.value })} /> : null}
              </>}
              <IconButton icon="trash" label={`Remove detail ${n}`} onClick={() => change(rows.filter((other) => other !== row))} />
            </div>
            {wrong && <small className="error">{wrong}</small>}
          </div>
        );
      })}
      <div><Button kind="text" icon="add" onClick={() => {
        const next = [...rows, { key: keys++, name: '', value: '', canBeNameless: false }];
        // Drawn at once, so that the keys typed right after the click go into its name.
        flushSync(() => setRows(next));
        onAdd(next);
        [...(list.current?.querySelectorAll('.editor-param') ?? [])].at(-1)?.querySelector('input')?.focus();
      }}>Add a detail</Button></div>
    </div>
  );
}
