// Every button, box, switch and fold of the page, so each has one shape. Pages use these and no raw <button>, <input>,
// <select> or <textarea>; tests/controls.test.ts checks that. Their sizes are tokens in styles.css.
import { useId, useRef, useState, type AnchorHTMLAttributes, type ButtonHTMLAttributes, type InputHTMLAttributes, type ReactNode, type Ref, type SelectHTMLAttributes, type TextareaHTMLAttributes } from 'react';

const ICONS = {
  add: 'M12 5v14M5 12h14', refresh: 'M20 11a8 8 0 0 0-14-4L4 9M4 4v5h5M4 13a8 8 0 0 0 14 4l2-2M20 20v-5h-5', account: 'M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 20c1-4 4-5 8-5s7 1 8 5',
  messages: 'M4 5h16v11H9l-5 4z', check: 'M5 13l4 4L19 7', person: 'M10 11a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7zM3 20c.5-4 3-5.500 7-5.500M17 20a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM19.500 19.500L22 22', publish: 'M4 4h16M12 20V9M7 13l5-5 5 5',
  history: 'M4 12a8 8 0 1 0 3-6.200L4 8M4 4v4h4M12 8v4.500l3 2', cloud: 'M7 19a4.500 4.500 0 0 1-.500-9A6 6 0 0 1 18 9.500 4.800 4.800 0 0 1 17.500 19z', settings: 'M4 7h10M18 7h2M4 17h2M10 17h10M16 5v4M8 15v4',
  up: 'M12 20V5M6 11l6-6 6 6', down: 'M12 4v15M6 13l6 6 6-6', more: 'M13 5a1 1 0 1 1-2 0 1 1 0 1 1 2 0M13 12a1 1 0 1 1-2 0 1 1 0 1 1 2 0M13 19a1 1 0 1 1-2 0 1 1 0 1 1 2 0', close: 'M6 6l12 12M18 6L6 18', left: 'M15 5l-7 7 7 7', right: 'M9 5l7 7-7 7', open: 'M5 9l7 7 7-7', menu: 'M4 6h16M4 12h16M4 18h16',
  copy: 'M9 9h11v11H9zM5 15H4V4h11v1', trash: 'M5 7h14M10 7V4h4v3M7 7l1 13h8l1-13', edit: 'M4 20l1-4L16 5l3 3L8 19zM14 7l3 3', search: 'M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14zM20 20l-4-4',
  error: 'M12 7v6M12 16.500h.01M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18z', warning: 'M12 4l9 16H3L12 4zM12 10v4M12 17h.01', info: 'M12 11v6M12 7.500h.01M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18z',
  clock: 'M12 7v5l3 2M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18z', live: 'M12 13a1 1 0 1 0 0-2 1 1 0 0 0 0 2zM8 16a5.500 5.500 0 0 1 0-8M16 8a5.500 5.500 0 0 1 0 8M5 19a10 10 0 0 1 0-14M19 5a10 10 0 0 1 0 14', draft: 'M4 6h12M4 11h8M4 16h5M13 19l.5-2.500L19 11l2 2-5.500 5.500z', ended: 'M5 6h14v14H5zM5 10h14M9 3v4M15 3v4M10 13l4 4M14 13l-4 4', off: 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM10 9v6M14 9v6',
  phone: 'M8 3h8v18H8zM11 18h2', eye: 'M2 12c3-5 6-7 10-7s7 2 10 7c-3 5-6 7-10 7s-7-2-10-7zM12 15a3 3 0 1 0 0-6 3 3 0 0 0 0 6z', hidden: 'M4 4l16 16M9.500 5.300A10 10 0 0 1 12 5c4 0 7 2 10 7a18 18 0 0 1-3 3.700M6 7a17 17 0 0 0-4 5c3 5 6 7 10 7a10 10 0 0 0 4-.800', block: 'M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM6 6l12 12',
  key: 'M8 16a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM12 12h9v3M17 12v3', upload: 'M12 15V4M7 9l5-5 5 5M4 20h16', palette: 'M12 3a9 9 0 1 0 0 18c2 0 2-1.500 1.500-2.500S14 16 15.500 16H18a3 3 0 0 0 3-3c0-6-4-10-9-10zM7.500 12h.01M10 7.500h.01M15 8h.01',
  modal: 'M4 6h16v12H4zM8 14h8M8 10h8', sheet: 'M4 4h16v16H4zM4 13h16M9 16.500h6', full: 'M4 9V4h5M15 4h5v5M20 15v5h-5M9 20H4v-5', image: 'M4 5h16v14H4zM4 16l5-5 4 4 3-3 4 4M15 9h.01', toggle: 'M8 7h8a5 5 0 0 1 0 10H8A5 5 0 0 1 8 7zM8 14a2 2 0 1 0 0-4 2 2 0 0 0 0 4z',
} as const;
export type IconName = keyof typeof ICONS;
/** Give it a `label` only when nothing next to it says the same. */
export const Icon = ({ name, size = 18, label }: { name: IconName; size?: number; label?: string }) => (
  <svg className="icon" width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" {...(label ? { role: 'img', 'aria-label': label } : { 'aria-hidden': true })}><path d={ICONS[name]} /></svg>
);

/** `primary` is the one thing to do here, `plain` has a box, and `text` has none. */
interface Look { kind?: 'plain' | 'primary' | 'tonal' | 'text'; icon?: IconName }
const look = (kind: Look['kind'] = 'plain', more = '') => `btn ${kind} ${more}`.trim();
export function Button({ kind, icon, children, className, ...rest }: ButtonHTMLAttributes<HTMLButtonElement> & Look & { ref?: Ref<HTMLButtonElement> }) {
  return <button type="button" {...rest} className={look(kind, className)}>{icon && <Icon name={icon} />}{children}</button>;
}
/** A button that is only an icon. `label` is its name and its tooltip. */
export const IconButton = ({ icon, label, className = '', ...rest }: ButtonHTMLAttributes<HTMLButtonElement> & { icon: IconName | ReactNode; label: string; ref?: Ref<HTMLButtonElement> }) => (
  <button type="button" title={label} {...rest} aria-label={label} className={`btn icon-only ${className}`}>{typeof icon === 'string' && icon in ICONS ? <Icon name={icon as IconName} /> : icon}</button>
);
/** A link that looks like a button. */
export const LinkButton = ({ kind, icon, children, className, ...rest }: AnchorHTMLAttributes<HTMLAnchorElement> & Look) => <a {...rest} className={look(kind, className)}>{icon && <Icon name={icon} />}{children}</a>;
/** One of a few quick choices; `aria-pressed` fills it. */
export const Chip = ({ icon, children, ...rest }: ButtonHTMLAttributes<HTMLButtonElement> & { icon?: IconName }) => <button type="button" {...rest} className="chip">{icon && <Icon name={icon} size={16} />}{children}</button>;

interface Around {
  label: ReactNode;
  /** A short text below the box. */
  help?: ReactNode;
  /** What is wrong with the value. */
  error?: ReactNode;
  /** Buttons inside the box, at its end. */
  after?: ReactNode;
  /** Other lines that belong to the box. */
  describedBy?: string | undefined;
}
/** The label above a box and the lines below it. Gives the box its id and what describes it. */
export function Labelled({ label, help, error, after, describedBy, children, className = '' }: Around & { className?: string; children: (box: { id: string; 'aria-describedby'?: string; 'aria-invalid'?: true }) => ReactNode }) {
  const id = useId();
  const described = [help && `${id}-help`, error && `${id}-error`, describedBy].filter(Boolean).join(' ');
  return (
    <div className={`field ${className}`.trim()}>
      <label htmlFor={id}>{label}</label>
      <span className="box">{children({ id, ...(described && { 'aria-describedby': described }), ...(error && { 'aria-invalid': true }) })}{after}</span>
      {help && <small id={`${id}-help`}>{help}</small>}
      {error && <small id={`${id}-error`} className="error" role="alert">{error}</small>}
    </div>
  );
}
/** A box for one line of text. `options` are offered while typing; any other text stays possible. */
export function TextInput({ label, help, error, after, describedBy, options, ...rest }: InputHTMLAttributes<HTMLInputElement> & Around & { options?: readonly string[]; ref?: Ref<HTMLInputElement> }) {
  const list = useId();
  return (
    <Labelled {...{ label, help, error, after, describedBy }}>{(box) => <>
      <input type="text" autoComplete="off" {...(options?.length && { list })} {...rest} {...box} />
      {!!options?.length && <datalist id={list}>{options.map((option) => <option key={option} value={option} />)}</datalist>}
    </>}</Labelled>
  );
}
/** A box for more lines. It grows with its text up to a limit. */
export const TextArea = ({ label, help, error, after, describedBy, ...rest }: TextareaHTMLAttributes<HTMLTextAreaElement> & Around & { ref?: Ref<HTMLTextAreaElement> }) => (
  <Labelled {...{ label, help, error, after, describedBy }}>{(box) => <textarea rows={3} {...rest} {...box} />}</Labelled>
);
/** `options` are [value, name] pairs. */
export function Select<T extends string>({ label, help, error, describedBy, options, value, onChange, ...rest }: Omit<SelectHTMLAttributes<HTMLSelectElement>, 'value' | 'onChange'> & Omit<Around, 'after'> & { options: readonly (readonly [T, string])[]; value: T; onChange: (value: T) => void }) {
  return (
    <Labelled {...{ label, help, error, describedBy }} after={<span className="sign"><Icon name="open" size={16} /></span>}>{(box) => (
      <select {...rest} {...box} value={value} onChange={(e) => onChange(e.target.value as T)}>{options.map(([id, name]) => <option key={id} value={id}>{name}</option>)}</select>
    )}</Labelled>
  );
}

export const Check = ({ children, ...rest }: InputHTMLAttributes<HTMLInputElement>) => <label className="tick"><input type="checkbox" {...rest} /><span>{children}</span></label>;
/** Something that is on or off at once. `note` says what that means now. */
export function Switch({ children, note, ...rest }: InputHTMLAttributes<HTMLInputElement> & { note?: ReactNode }) {
  const id = useId();
  return <label className="switch"><span>{children}{note && <small id={id}>{note}</small>}</span><input type="checkbox" role="switch" {...rest} {...(note && { 'aria-describedby': id })} /></label>;
}
/** One answer out of a few that are all visible. `buttons` puts them next to each other. */
export function Choice<T extends string>({ legend, quiet, buttons, value, options, onChange }: { legend: string; /** Only for screen readers. */ quiet?: boolean; buttons?: boolean; value: T; options: readonly (readonly [T, string, boolean?])[]; onChange: (value: T) => void }) {
  const name = useId();
  return (
    <fieldset className={buttons ? 'segments' : 'choice'}>
      <legend className={quiet ? 'sr' : undefined}>{legend}</legend>
      {options.map(([id, text, disabled]) => <label key={id} className={buttons ? undefined : 'tick'}><input type="radio" name={name} checked={value === id} disabled={disabled} onChange={() => onChange(id)} /><span>{text}</span></label>)}
    </fieldset>
  );
}
export const Slider = ({ label, ...rest }: InputHTMLAttributes<HTMLInputElement> & { label: string }) => <label className="slider"><span>{label}</span><input type="range" {...rest} /></label>;

/** A part that is closed at first. What is inside exists only while it is open. Without `open` it looks after itself. */
export function Fold({ title, note, open, onToggle, children }: { title: ReactNode; note?: ReactNode; open?: boolean; onToggle?: (open: boolean) => void; children: ReactNode }) {
  const [own, setOwn] = useState(false);
  const id = useId();
  const isOpen = open ?? own;
  return (
    <div className="fold">
      <button type="button" aria-expanded={isOpen} aria-controls={id} onClick={() => (setOwn(!isOpen), onToggle?.(!isOpen))}><span>{title}{note && <small>{note}</small>}</span><Icon name="open" /></button>
      <div id={id} hidden={!isOpen}>{isOpen && children}</div>
    </div>
  );
}

export interface MenuItem { label: string; onChoose: () => void; icon?: IconName; /** A line above it. */ apart?: boolean }
/** A button that opens a list of actions. `note` is a line of text at its top. */
export function Menu({ label, items, note, children, icon }: { /** Name and tooltip of the button. */ label: string; items: readonly MenuItem[]; note?: ReactNode; /** What the button shows instead of `icon`. */ children?: ReactNode; icon?: IconName }) {
  const id = useId();
  const button = useRef<HTMLButtonElement>(null);
  const list = useRef<HTMLDivElement>(null);
  const [isOpen, setIsOpen] = useState(false);
  const entries = () => [...list.current!.querySelectorAll<HTMLElement>('[role=menuitem]')];
  const place = () => {
    const at = button.current!.getBoundingClientRect();
    const { offsetWidth: width, offsetHeight: height } = list.current!;
    const left = children ? at.left : at.right - width;
    const below = at.bottom + 4 + height <= innerHeight || at.top < innerHeight - at.bottom;
    Object.assign(list.current!.style, { left: `${Math.max(8, Math.min(left, innerWidth - width - 8))}px`, top: `${below ? at.bottom + 4 : Math.max(8, at.top - 4 - height)}px` });
  };
  const choose = (item: MenuItem) => {
    list.current!.hidePopover();
    button.current!.focus();
    item.onChoose();
  };
  return (
    <>
      <button type="button" ref={button} className={children ? 'btn text' : 'btn icon-only'} title={label} {...(!children && { 'aria-label': label })} aria-haspopup="menu" aria-expanded={isOpen} popoverTarget={id}>{children ?? <Icon name={icon ?? 'more'} />}</button>
      <div ref={list} id={id} popover="auto" role="menu" aria-label={label} className="menu" onToggle={(e) => {
        setIsOpen(e.newState === 'open');
        if (e.newState === 'open') (place(), entries()[0]?.focus());
      }} onKeyDown={(e) => {
        const all = entries();
        const at = all.indexOf(document.activeElement as HTMLElement);
        const next = { ArrowDown: (at + 1) % all.length, ArrowUp: (at - 1 + all.length) % all.length, Home: 0, End: all.length - 1 }[e.key];
        if (e.key === 'Tab') list.current!.hidePopover();
        if (next === undefined) return;
        e.preventDefault();
        all[next]!.focus();
      }}>
        {isOpen && <>
          {note && <p>{note}</p>}
          {items.map((item, i) => <button key={i} type="button" role="menuitem" tabIndex={-1} className={item.apart ? 'apart' : undefined} onClick={() => choose(item)}>{item.icon && <Icon name={item.icon} />}<span>{item.label}</span></button>)}
        </>}
      </div>
    </>
  );
}
