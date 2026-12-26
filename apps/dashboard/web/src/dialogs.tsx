// Questions, forms and short notices on top of the page. Any code can open one; <Dialogs /> and <Notices /> draw them.
import { useEffect, useId, useLayoutEffect, useRef, useState, useSyncExternalStore, type FormEvent, type ReactNode } from 'react';
import { ApiError } from './api.ts';
import { Button, IconButton, TextInput } from './controls.tsx';
import { slugOf } from './format.ts';
import { Notice } from './ui.tsx';

function store<T>(value: T) {
  const listeners = new Set<() => void>();
  return {
    get: () => value,
    set: (next: T) => {
      value = next;
      for (const listener of listeners) listener();
    },
    use: () => useSyncExternalStore((listener) => (listeners.add(listener), () => void listeners.delete(listener)), () => value),
  };
}

// ---- Dialogs ----------------------------------------------------------

const dialogs = store<readonly { id: number; node: ReactNode }[]>([]);
let lastId = 0;
/** Opens a dialog and waits until `close` is called. `render` must return a <Dialog>. */
export function showDialog<T = void>(render: (close: (answer?: T) => void) => ReactNode): Promise<T | undefined> {
  return new Promise((resolve) => {
    const id = ++lastId;
    const close = (answer?: T) => {
      dialogs.set(dialogs.get().filter((dialog) => dialog.id !== id));
      resolve(answer);
    };
    dialogs.set([...dialogs.get(), { id, node: render(close) }]);
  });
}
export const Dialogs = () => <>{dialogs.use().map(({ id, node }) => <div key={id}>{node}</div>)}</>;

/** A double click on a button of a dialog would also click whatever lies below once the dialog is gone. */
function dropSecondClick() {
  const drop = (event: MouseEvent) => event.detail > 1 && (event.preventDefault(), event.stopPropagation());
  addEventListener('click', drop, true);
  setTimeout(() => removeEventListener('click', drop, true), 500);
}

/** Escape calls `onClose`, and so does a click beside it unless `sticky`. `data-first` marks what gets the keyboard focus. */
export function Dialog({ title, onClose, actions, wide, sticky, className = 'dialog', children }: { title: ReactNode; onClose: () => void; actions?: ReactNode; wide?: boolean; sticky?: boolean; className?: string; children: ReactNode }) {
  const ref = useRef<HTMLDialogElement>(null);
  const id = useId();
  useLayoutEffect(() => {
    const dialog = ref.current!;
    if (!dialog.open) dialog.showModal();
    dialog.querySelector<HTMLElement>('[data-first]')?.focus();
    // Closing before React removes the element lets the browser hand the focus back.
    return () => (dialog.close(), dropSecondClick());
  }, []);
  return (
    <dialog ref={ref} className={`${className}${wide ? ' wide' : ''}`} aria-labelledby={id} onCancel={(e) => (e.stopPropagation(), e.preventDefault(), onClose())} onMouseDown={(e) => !sticky && e.target === ref.current && e.detail < 2 && onClose()}>
      <div className="dialog-body">
        <h2 id={id}>{title}</h2>
        {children}
        {actions && <div className="row end">{actions}</div>}
      </div>
    </dialog>
  );
}

/** Asks a yes-or-no question. Escape and a click beside it mean no. */
export const confirm = async ({ title, text, action, cancel = 'Cancel' }: { title: string; text: string; action: string; cancel?: string }) =>
  !!(await showDialog<boolean>((close) => (
    <Dialog title={title} onClose={() => close(false)} actions={<><Button kind="text" data-first onClick={() => close(false)}>{cancel}</Button><Button kind="primary" onClick={() => close(true)}>{action}</Button></>}>
      <p>{text}</p>
    </Dialog>
  )));

// ---- Notices ----------------------------------------------------------

const notices = store<{ id: number; text: string; isError: boolean } | null>(null);
/** A short notice at the bottom. Errors stay until they are closed. */
export const notify = (text: string, isError = false) => notices.set({ id: ++lastId, text, isError });
export function Notices() {
  const notice = notices.use();
  const ref = useRef<HTMLDivElement>(null);
  useEffect(() => {
    if (!notice) return;
    // Again for every notice, so that it lies above a dialog that opened meanwhile.
    ref.current!.hidePopover();
    ref.current!.showPopover();
    if (notice.isError) return;
    const timer = setTimeout(() => notices.set(null), 5000);
    return () => clearTimeout(timer);
  }, [notice]);
  return (
    <div ref={ref} popover="manual" className="notices">
      <div role={notice?.isError ? 'alert' : 'status'}>{notice && <p key={notice.id} className={notice.isError ? 'toast error' : 'toast'}>{notice.text}</p>}</div>
      {notice && <IconButton icon="close" label="Close this notice" onClick={() => notices.set(null)} />}
    </div>
  );
}

/** Runs `action`. Shows `done` when it worked, or else what went wrong. */
export async function attempt(action: () => Promise<unknown>, done?: string): Promise<boolean> {
  try {
    await action();
  } catch (error) {
    // The login screen that is open now already says it.
    if (!(error instanceof ApiError && error.code === 'login_required')) notify((error as Error).message, true);
    return false;
  }
  if (done) notify(done);
  return true;
}

// ---- Forms ------------------------------------------------------------

/** One box of a form. */
export interface FormField {
  label: string;
  initial?: string;
  help?: string;
  /** Such as `username`, so that password managers work. */
  autoComplete?: string;
  isPassword?: boolean;
  /** The short name used in addresses. Follows the first box until the user types one. */
  isSlug?: boolean;
  /** Returns what is wrong, or nothing. Gets all values of the form too. */
  check?: (value: string, all: string[]) => string | undefined;
}
/** Asks for `name` to be typed before something is deleted. */
export const typeToConfirm = (name: string): FormField => ({ label: `Type ${name} to confirm`, check: (value) => (value === name ? undefined : `Type exactly: ${name}`) });


/** Boxes with a submit button. Shows an error thrown by `onSubmit` and keeps what was typed. */
export function FieldsForm({ fields, action, onSubmit, intro, onCancel }: { fields: readonly FormField[]; action: string; onSubmit: (values: string[]) => Promise<unknown>; intro?: string; onCancel?: () => void }) {
  const [typed, setTyped] = useState(() => fields.map((field) => field.initial ?? ''));
  const [slugTyped, setSlugTyped] = useState(false);
  const [tried, setTried] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const form = useRef<HTMLFormElement>(null);
  // Passwords count as typed, spaces included.
  const values = typed.map((text, i) => (fields[i]!.isPassword ? text : text.trim()));
  const problems = fields.map((field, i) => {
    const value = values[i]!;
    if (!value) return 'Fill this in.';
    if (field.isSlug && !/^[a-z0-9][a-z0-9-]{0,62}$/.test(value)) return 'Use small letters, numbers and dashes, 63 at most.';
    return field.check?.(value, values);
  });
  const change = (at: number, text: string) => {
    if (fields[at]!.isSlug) setSlugTyped(true);
    setTyped((all) => all.map((old, i) => (i === at ? text : at === 0 && fields[i]!.isSlug && !slugTyped ? slugOf(text) : old)));
  };
  const submit = async (event: FormEvent) => {
    event.preventDefault();
    if (busy) return;
    setTried(true);
    const wrong = problems.findIndex(Boolean);
    if (wrong >= 0) return form.current!.querySelectorAll('input')[wrong]!.focus();
    setBusy(true);
    setError('');
    try {
      await onSubmit(values);
    } catch (failure) {
      setError((failure as Error).message);
    }
    setBusy(false);
  };
  return (
    <form ref={form} noValidate onSubmit={submit} className="stack" onKeyDown={(e) => {
      // As before: Enter goes on to the next box, and only the last one sends.
      const boxes = [...form.current!.querySelectorAll('input')];
      const at = boxes.indexOf(e.target as HTMLInputElement);
      if (e.key !== 'Enter' || at < 0 || at === boxes.length - 1) return;
      e.preventDefault();
      boxes[at + 1]!.focus();
    }}>
      {intro && <p>{intro}</p>}
      {fields.map((field, i) => (
        <TextInput key={field.label} label={field.label} help={field.help} error={tried && problems[i]} type={field.isPassword ? 'password' : 'text'} autoComplete={field.autoComplete ?? 'off'}
          autoCapitalize="none" autoCorrect="off" spellCheck={false} value={typed[i]} onChange={(e) => change(i, e.target.value)} {...(i === 0 && { 'data-first': true, autoFocus: true })} />
      ))}
      {error && <Notice isError>{error}</Notice>}
      <div className="row end">
        {onCancel && <Button kind="text" onClick={onCancel}>Cancel</Button>}
        <Button type="submit" kind="primary" disabled={busy}>{busy ? 'One moment...' : action}</Button>
      </div>
    </form>
  );
}
/** Shows a form in a dialog. True when `onSubmit` worked. */
export const showForm = async ({ title, onSubmit, ...form }: { title: string; fields: readonly FormField[]; action: string; intro?: string; onSubmit: (values: string[]) => Promise<unknown> }) =>
  !!(await showDialog<boolean>((close) => (
    <Dialog title={title} onClose={() => close(false)}>
      <FieldsForm {...form} onCancel={() => close(false)} onSubmit={async (values) => (await onSubmit(values), close(true))} />
    </Dialog>
  )));
