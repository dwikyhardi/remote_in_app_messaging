// Long lists come on screen while people scroll. Nothing may be placed below such a list, because nobody would reach it.
import { useEffect, useRef, useState, type ReactNode } from 'react';

/** The first rows of a list, and more of them on the way down. `end` goes right after the rows. */
export function useShown<T>(items: readonly T[], size = 40) {
  const [shown, setShown] = useState(size);
  const end = shown < items.length && <ListEnd key={shown} onReach={() => setShown(shown + size)} />;
  return { rows: items.slice(0, shown), end };
}
function ListEnd({ onReach }: { onReach: () => void }) {
  const ref = useRef<HTMLDivElement>(null);
  const latest = useRef(onReach);
  useEffect(() => void (latest.current = onReach));
  useEffect(() => {
    // Starts loading well before the reader gets here.
    const seen = new IntersectionObserver((entries) => entries.some((entry) => entry.isIntersecting) && latest.current(), { root: ref.current!.closest('dialog'), rootMargin: '900px 0px' });
    seen.observe(ref.current!);
    return () => seen.disconnect();
  }, []);
  return <div ref={ref} className="list-end" />;
}

/** One block of a page that is a list of blocks. */
export interface Block { key: string; node: () => ReactNode }
/** Blocks below each other, as many as are needed to fill the screen. */
export function Blocks({ blocks }: { blocks: readonly Block[] }) {
  const { rows, end } = useShown(blocks, 25);
  return <>{rows.map(({ key, node }) => <div key={key} className="block">{node()}</div>)}{end}</>;
}
