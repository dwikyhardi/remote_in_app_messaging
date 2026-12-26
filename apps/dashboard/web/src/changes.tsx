// Says in words what would change between two files.
import type { Draft } from './api.ts';
import { confirm } from './dialogs.tsx';
import { count } from './format.ts';
import type { Block } from './list.tsx';
import { factsOf, messagesById, titleOf } from './messages.ts';
import { diff as compare, type Change, type Diff, type Json } from './rules.ts';
import { Section } from './ui.tsx';

/** The same texts as the form, or `1` and `"1"` when both could be taken for the other. */
function valuesOf({ before, after }: Change): [string, string] {
  const isUnclear = looksLikeOther(before) || looksLikeOther(after) || (before !== null && after !== null && (typeof before === 'string') !== (typeof after === 'string'));
  const text = (value: unknown) => (isUnclear ? JSON.stringify(value) : value === null ? 'empty' : value === '' ? 'empty text' : value === true ? 'yes' : value === false ? 'no' : typeof value === 'string' ? value : JSON.stringify(value));
  return [text(before), text(after)];
}
function looksLikeOther(value: unknown): boolean {
  if (typeof value !== 'string' || !value) return false;
  if (value !== value.trim() || ['yes', 'no', 'empty', 'empty text'].includes(value)) return true;
  try {
    JSON.parse(value);
    return true;
  } catch {
    return false;
  }
}
function ChangeText({ change }: { change: Change }) {
  const [before, after] = valuesOf(change);
  return (
    <div className="change">
      <b>{change.label || 'Everything'}</b>
      {!change.added && <p>Before: {before}</p>}
      <p>{change.added ? `Added: ${after}` : change.removed ? 'Removed' : `After: ${after}`}</p>
    </div>
  );
}

/** Long lists of ids come in parts of this size, so that only those near the screen are drawn. */
const PART = 50;
const partsOf = <T,>(items: readonly T[]) => Array.from({ length: Math.ceil(items.length / PART) }, (_, i) => items.slice(i * PART, (i + 1) * PART));

/** One block for every kind of change and every changed message, for <Blocks>. Null means that nothing is published yet. */
export function changeBlocks(before: unknown, after: unknown, diff: Diff = compare(before, after)): Block[] {
  const [old, now] = [messagesById(before), messagesById(after)];
  const name = (id: string, message: Json | undefined) => {
    const title = message ? titleOf(message) : '';
    return title ? `${id} ("${title}")` : id;
  };
  const names = (title: string, ids: string[], messages: Map<string, Json>): Block[] => partsOf(ids).map((part, i) => ({ key: `${title} ${i}`, node: () => <Section title={i ? undefined : title}>{part.map((id) => <p key={id}>{name(id, messages.get(id))}</p>)}</Section> }));
  // The old messages followed by the added ones would be no news.
  const expected = [...[...old.keys()].filter((id) => now.has(id)), ...[...now.keys()].filter((id) => !old.has(id))];
  const hasNewOrder = [...now.keys()].some((id, i) => id !== expected[i]);
  return [
    ...names('Added messages', diff.added, now),
    ...names('Removed messages', diff.removed, old),
    ...diff.changed.map(({ id, changes }): Block => ({ key: `changed ${id}`, node: () => <Section title={`Changed: ${name(id, now.get(id))}`}>{changes.map((change, i) => <ChangeText key={i} change={change} />)}</Section> })),
    ...(hasNewOrder ? partsOf([...now.keys()]).map((part, i): Block => ({ key: `order ${i}`, node: () => (
      <Section title={i ? undefined : 'New order'}>{!i && <p>When more than one message fits, the app shows the first one.</p>}{part.map((id, j) => <p key={id}>{i * PART + j + 1}. {id}</p>)}</Section>
    ) })) : []),
    ...(diff.settings.length ? [{ key: 'settings', node: () => <Section title="Other settings in the file">{diff.settings.map((change, i) => <ChangeText key={i} change={change} />)}</Section> }] : []),
  ];
}

/** Asks before the drafts are replaced, when that loses changes that are not published. `what` replaces them, such as `Copying version 2`. */
export async function mayReplaceDrafts(draft: Draft, what: string): Promise<boolean> {
  const { changes } = factsOf(draft);
  return changes === 0 || confirm({
    title: 'Replace the drafts?',
    text: `${count(changes, 'change')} in the drafts ${changes === 1 ? 'is' : 'are'} not published. ${what} replaces the drafts, and there is no way to get the changes back.`,
    action: 'Replace the drafts',
  });
}
