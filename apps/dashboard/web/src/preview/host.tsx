// Keeps the phone loaded from the first editor on. Its frame has no cache of its own (see panel.tsx), so a new frame for
// every message would download the whole phone again. The shell holds the one panel; the open editor lends it its message.
import { lazy, Suspense, useEffect, useRef, useSyncExternalStore } from 'react';
import type { PreviewSource } from './panel.tsx';

// The phone loads after the form, so that the form can be used first.
const PreviewPanel = lazy(() => import('./panel.tsx').then((module) => ({ default: module.PreviewPanel })));

interface Lent { source: PreviewSource; isOpen: boolean; onClose: () => void }
let lent: Lent | null = null;
const listeners = new Set<() => void>();
const lend = (next: Lent | null) => {
  lent = next;
  for (const listener of listeners) listener();
};
const subscribe = (listener: () => void) => (listeners.add(listener), () => void listeners.delete(listener));

/** Shows the phone for `source` while the calling editor is open; null while the editor is not ready for it. */
export function usePreview(source: PreviewSource | null, isOpen: boolean, onClose: () => void) {
  const close = useRef(onClose);
  useEffect(() => void (close.current = onClose));
  useEffect(() => {
    if (!source) return;
    lend({ source, isOpen, onClose: () => close.current() });
    return () => lend(null);
  }, [source, isOpen]);
}

// One source for the panel's whole life. It follows the editor that is open, and keeps the last message while none is.
let shown: ReturnType<PreviewSource['get']> = { message: {}, variant: 0 };
const source: PreviewSource = {
  get: () => (shown = lent?.source.get() ?? shown),
  subscribe: (listener) => {
    let from = lent?.source;
    let stop = from?.subscribe(listener);
    const follow = () => {
      if (!lent || lent.source === from) return;
      stop?.();
      from = lent.source;
      stop = from.subscribe(listener);
      listener();
    };
    listeners.add(follow);
    return () => {
      listeners.delete(follow);
      stop?.();
    };
  },
};

/** The panel, from the first editor on, hidden on the other pages. */
export function PreviewHost() {
  const now = useSyncExternalStore(subscribe, () => lent);
  const isUsed = useRef(false);
  isUsed.current ||= now !== null;
  if (!isUsed.current) return null;
  return <Suspense><PreviewPanel source={source} isOpen={!!now?.isOpen} isAway={!now} onClose={() => lent?.onClose()} /></Suspense>;
}
