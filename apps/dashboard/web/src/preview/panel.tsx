// The phone preview beside the form. The phone itself is a small Flutter app (../../../flutter/lib/main.dart) that draws
// the message with the package's own renderers. It runs in a frame without `allow-same-origin`: the browser gives it a
// process of its own, so its drawing never delays a key in the form, and a message can reach neither the login nor the
// API. Everything around the phone is written here, from the plain facts the frame sends.
import { useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore } from 'react';
import { Button, Chip } from '../controls.tsx';
import { exactText, type Json } from '../rules.ts';
import { ErrorBox } from '../ui.tsx';
import './panel.css';

/** What the phone shows. The editor changes it on every key press, so the panel listens instead of being drawn again. */
export interface PreviewSource {
  get: () => { message: Json; variant: number };
  subscribe: (listener: () => void) => () => void;
}

const PREVIEW = '/preview/index.html';
/** After typing stops, so the phone does not redraw on every key. */
const TYPING_MS = 150;
/** Enough for the files on a slow line; afterwards the panel says that it waits. */
const START_MS = 30_000;
const wide = matchMedia('(min-width: 1000px)');
const useWide = () => useSyncExternalStore((change) => (wide.addEventListener('change', change), () => wide.removeEventListener('change', change)), () => wide.matches);

type Stage = 'waiting' | 'loading' | 'ready' | 'missing' | 'failed' | 'silent';
const PROBLEMS: Partial<Record<Stage, string>> = {
  missing: 'The preview is not part of the files of this server, so it cannot be shown. The form works without it.',
  failed: 'The preview cannot start in this browser. The form works without it.',
  silent: 'The preview did not start within 30 seconds. The network may be slow, or this browser or an extension blocks it. The form works without it.',
};

/** What the frame says about the phone. Nothing in it is trusted to be of the right type. */
interface Facts { instead: string[] | null; isClosed: boolean; tapped: string | null; notes: string[] }
const texts = (value: unknown) => (Array.isArray(value) ? value.map(String) : []);
function readFacts(data: Record<string, unknown>): Facts {
  return { instead: Array.isArray(data.instead) ? texts(data.instead) : null, isClosed: data.isClosed === true, tapped: typeof data.tapped === 'string' ? data.tapped : null, notes: texts(data.notes) };
}

/** The phone next to the form. Below 1000 pixels of width it covers the page while `isOpen`. `isAway` hides it on pages without a form. */
export function PreviewPanel({ source, isOpen, onClose, isAway = false }: { source: PreviewSource; isOpen: boolean; onClose: () => void; isAway?: boolean }) {
  const isWide = useWide();
  const covers = isOpen && !isWide;
  const [stage, setStage] = useState<Stage>('waiting');
  const [attempt, setAttempt] = useState(0);
  const [facts, setFacts] = useState<Facts | null>(null);
  const [isSmall, setIsSmall] = useState(false);
  const [isDark, setIsDark] = useState(false);
  const panel = useRef<HTMLElement>(null);
  const frame = useRef<HTMLIFrameElement>(null);
  const back = useRef<HTMLButtonElement>(null);
  const onCloseRef = useRef(onClose);
  onCloseRef.current = onClose;
  const isReady = useRef(false);
  const options = useRef({ isSmall, isDark, again: 0 });
  options.current.isSmall = isSmall;
  options.current.isDark = isDark;

  const send = () => {
    if (!isReady.current) return;
    // As text, so 1.0 stays a decimal number and 1e999 is kept; the frame reads it the way apps do.
    frame.current?.contentWindow?.postMessage(exactText({ ...source.get(), ...options.current }), '*');
  };
  useEffect(send, [isSmall, isDark]);

  // Starts once the form can be used. A new attempt starts again.
  useEffect(() => {
    let isOver = false;
    isReady.current = false;
    setFacts(null);
    setStage('waiting');
    const start = async () => {
      try {
        // A missing build would only show as a frame that never answers.
        const answer = await fetch(PREVIEW, { method: 'HEAD' });
        if (!isOver) setStage(answer.ok ? 'loading' : 'missing');
      } catch {
        if (!isOver) setStage('failed');
      }
    };
    // Safari has no requestIdleCallback.
    const hasIdle = 'requestIdleCallback' in window;
    const idle = hasIdle ? requestIdleCallback(() => void start(), { timeout: 2000 }) : window.setTimeout(() => void start(), 300);
    return () => {
      isOver = true;
      (hasIdle ? cancelIdleCallback : clearTimeout)(idle);
    };
  }, [attempt]);

  useEffect(() => {
    if (stage !== 'loading') return;
    const timer = setTimeout(() => setStage('silent'), START_MS);
    return () => clearTimeout(timer);
  }, [stage]);

  useEffect(() => {
    let typing: ReturnType<typeof setTimeout> | undefined;
    const hear = (event: MessageEvent) => {
      // The frame's origin is opaque, so only its window tells that a message comes from it.
      if (!frame.current || event.source !== frame.current.contentWindow || typeof event.data !== 'string') return;
      let data: Record<string, unknown>;
      try {
        data = JSON.parse(event.data);
      } catch {
        return;
      }
      if (typeof data !== 'object' || !data) return;
      if (data.ready === true) {
        isReady.current = true;
        setStage('ready');
        send();
      } else if ('failed' in data) setStage('failed');
      else setFacts(readFacts(data));
    };
    const changed = () => {
      clearTimeout(typing);
      typing = setTimeout(send, TYPING_MS);
    };
    addEventListener('message', hear);
    const stop = source.subscribe(changed);
    return () => {
      clearTimeout(typing);
      removeEventListener('message', hear);
      stop();
    };
  }, [source]);

  // The phone does not take the keyboard in Chrome (see main.dart). Should a browser give it the keyboard anyway, it goes
  // back to where it was, so typing goes on.
  useEffect(() => {
    let last: HTMLElement | null = null;
    const remember = (event: FocusEvent) => {
      if (event.target instanceof HTMLElement && event.target !== frame.current) last = event.target;
    };
    const giveBack = () => setTimeout(() => {
      if (document.activeElement !== frame.current) return;
      if (last?.isConnected) last.focus({ preventScroll: true });
      else frame.current?.blur();
    });
    document.addEventListener('focusin', remember);
    addEventListener('blur', giveBack);
    return () => {
      document.removeEventListener('focusin', remember);
      removeEventListener('blur', giveBack);
    };
  }, []);

  // Over the page, the page is out of reach until the panel closes. Then the keyboard goes back to where it was.
  useLayoutEffect(() => {
    if (!covers) return;
    const opener = document.activeElement as HTMLElement | null;
    const hidden: Element[] = [];
    for (let at = panel.current!; at.parentElement && !at.classList.contains('shell'); at = at.parentElement) {
      for (const other of at.parentElement.children) if (other !== at && other instanceof HTMLElement && !other.inert) (other.inert = true, hidden.push(other));
    }
    back.current?.focus();
    // Also when the focus is nowhere, for example after a click on a sentence. An open question closes first.
    const onKey = (event: KeyboardEvent) => {
      if (event.key !== 'Escape' || event.defaultPrevented || document.querySelector('dialog[open]')) return;
      event.preventDefault();
      onCloseRef.current();
    };
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('keydown', onKey);
      for (const other of hidden) (other as HTMLElement).inert = false;
      opener?.focus({ preventScroll: true });
    };
  }, [covers]);

  const problem = PROBLEMS[stage];
  const instead = stage === 'ready' ? facts?.instead : null;
  return (
    <aside ref={panel} className="preview" aria-labelledby="preview-title" data-place={isAway ? 'away' : isWide ? 'beside' : isOpen ? 'over' : 'closed'}>
      <div className="preview-head">
        <h2 id="preview-title">Preview</h2>
        {covers && <Button ref={back} kind="tonal" onClick={onClose}>Back to the form</Button>}
      </div>
      <div className="row">
        <Chip aria-pressed={isSmall} onClick={() => setIsSmall(!isSmall)}>Small phone</Chip>
        <Chip aria-pressed={isDark} onClick={() => setIsDark(!isDark)}>Dark mode</Chip>
      </div>
      {problem && <ErrorBox error={new Error(problem)} onRetry={() => setAttempt(attempt + 1)} />}
      {instead && <div className="preview-instead" role="status">{instead.map((line, i) => <p key={i}>{line}</p>)}</div>}
      {(stage === 'waiting' || stage === 'loading') && <p className="loading" role="status"><span className="spin" />Loading the preview…</p>}
      {/* A picture for screen readers, and never a place for the keyboard. */}
      <div className="preview-phone" role="img" aria-label="Picture of the message on a phone" hidden={!!problem && stage !== 'silent' ? true : undefined} data-gone={instead ? true : undefined} aria-hidden={instead ? true : undefined}>
        {stage !== 'waiting' && stage !== 'missing' && <iframe key={attempt} ref={frame} src={PREVIEW} sandbox="allow-scripts" title="Picture of the message on a phone" tabIndex={-1} aria-hidden="true" data-ready={stage === 'ready' || undefined} />}
      </div>
      {stage === 'ready' && facts && !instead && <>
        {facts.isClosed && <div className="row"><p role="status">Closed</p><Button kind="text" onClick={() => (options.current.again++, send())}>Show again</Button></div>}
        {facts.tapped && <p role="status">{facts.tapped}</p>}
        {facts.notes.map((note, i) => <p key={i}>{note}</p>)}
        <p className="quiet">Colors and text styles you leave empty come from your app's own theme, so they can look different on a phone.</p>
      </>}
    </aside>
  );
}
