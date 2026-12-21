// The message editor: the form, a bar with its buttons at the bottom, and the phone beside it.
import { useEffect, useRef, useState } from 'react';
import { flushSync } from 'react-dom';
import { Button } from '../controls.tsx';
import { useUnsaved } from '../dashboard.ts';
import { confirm } from '../dialogs.tsx';
import { usePreview } from '../preview/host.tsx';
import type { Json } from '../rules.ts';
import { EditorContext, EditorForm, goTo } from './form.tsx';
import type { EditorStore } from './store.ts';
import './editor.css';

/** `onSave` throws with a sentence for the user when it fails; the editor shows it and keeps the changes. `onClose` leaves without asking. */
export function Editor({ store, title, onSave, onClose }: { store: EditorStore; title: string; onSave: (message: Json) => Promise<void>; onClose: () => void }) {
  const [isSaving, setIsSaving] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);
  const [hasPreview, setHasPreview] = useState(false);
  const [isPreviewOpen, setIsPreviewOpen] = useState(false);
  const root = useRef<HTMLDivElement>(null);
  const busy = useRef(false);
  useUnsaved(() => store.isDirty(), 'You changed this message and did not save it. Leaving drops those changes.');
  useEffect(() => () => store.dispose(), [store]);
  usePreview(hasPreview ? store : null, isPreviewOpen, () => setIsPreviewOpen(false));
  useEffect(() => {
    const frame = requestAnimationFrame(() => requestAnimationFrame(() => setHasPreview(true)));
    return () => cancelAnimationFrame(frame);
  }, []);

  const save = async () => {
    if (busy.current || store.done) return;
    store.flush();
    const refused = store.refusal();
    if (refused) {
      setProblem(refused.text);
      return goTo(store, refused.path);
    }
    busy.current = true;
    const focused = document.activeElement;
    setIsSaving(true);
    setProblem(null);
    try {
      await onSave(store.message);
      store.done = true;
      onClose();
    } catch (error) {
      setProblem(`Not saved. ${(error as Error).message}`);
      // The form could not be used while saving, so the focus left it.
      flushSync(() => setIsSaving(false));
      if (focused instanceof HTMLElement && focused.isConnected) focused.focus({ preventScroll: true });
    } finally {
      busy.current = false;
      setIsSaving(false);
    }
  };
  const cancel = async () => {
    if (busy.current || store.done) return;
    busy.current = true;
    try {
      if (store.isDirty() && !(await confirm({ title: 'Leave without saving?', text: 'Your changes to this message will be lost.', action: 'Leave without saving', cancel: 'Stay' }))) return;
    } finally {
      busy.current = false;
    }
    store.done = true;
    onClose();
  };

  const latest = useRef(save);
  useEffect(() => void (latest.current = save));
  useEffect(() => {
    // Wherever the focus is, so that the browser never saves its own page.
    const onKey = (event: KeyboardEvent) => {
      const isS = event.key.toLowerCase() === 's' || (event.code === 'KeyS' && !/^[a-z]$/i.test(event.key));
      if (!isS || !(event.ctrlKey || event.metaKey) || event.altKey) return;
      event.preventDefault();
      // Not below a question, nor below the login screen.
      if (!event.repeat && !document.querySelector('dialog[open]') && root.current?.checkVisibility()) void latest.current();
    };
    addEventListener('keydown', onKey, true);
    return () => removeEventListener('keydown', onKey, true);
  }, []);

  return (
    <EditorContext value={store}>
      <div ref={root} className="editor">
        <div className="editor-main">
          <h1 className="sr">{title}</h1>
          {/* What is typed while saving would not be part of the save. */}
          <div className="editor-form" inert={isSaving}><EditorForm /></div>
          <div className="editor-bar">
            {problem && <p className="error editor-problem" role="alert">{problem}</p>}
            <div className="row end">
              <span className="editor-show"><Button kind="text" icon="phone" onClick={() => setIsPreviewOpen(true)}>Show preview</Button></span>
              <Button kind="text" disabled={isSaving} onClick={cancel}>Cancel</Button>
              <Button kind="primary" disabled={isSaving} onClick={save}>{isSaving ? 'Saving…' : 'Save draft'}</Button>
            </div>
          </div>
        </div>
      </div>
    </EditorContext>
  );
}
