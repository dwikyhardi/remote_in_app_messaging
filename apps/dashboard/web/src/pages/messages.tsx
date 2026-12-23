// The drafts in the order apps try them, with what is live right now.
import { memo, useCallback, useDeferredValue, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import type { Draft, DraftMessage } from '../api.ts';
import { Button, IconButton, Menu, Select, TextInput, type IconName } from '../controls.tsx';
import { filters, go, type EnvData } from '../dashboard.ts';
import { attempt, confirm } from '../dialogs.tsx';
import { count, formatTime } from '../format.ts';
import { useShown } from '../list.tsx';
import { factsOf, fitsFilter, freeId, isEmptyFilter, isOn, layoutNames, layoutOf, nameOf, noFilter, statusNames, takenIds, titleOf, triggerNames, triggerOf, type MessageFilter } from '../messages.ts';
import { exactText, readDate, type Json, type MessageStatus } from '../rules.ts';
import { ButtonLink, Link, Mark, Notice, Page } from '../ui.tsx';
import './messages.css';

/** One row: a draft, or a published message that is gone from the drafts and has no `draft`. */
interface Item { id: string; message: Json; status: MessageStatus; published: Json | undefined; changed: boolean; draft?: DraftMessage; index: number }
type Action = 'up' | 'down' | 'edit' | 'duplicate' | 'turn' | 'delete';

function itemsOf(draft: Draft): Item[] {
  const { published, statuses, changed } = factsOf(draft);
  const ids = new Set(draft.messages.map((message) => message.id));
  return [
    ...draft.messages.map((message, index): Item => ({ id: message.id, message: message.json, status: statuses.get(message.id) ?? 'draft', published: published.get(message.id), changed: changed.has(message.id), draft: message, index })),
    ...[...published].filter(([id]) => !ids.has(id)).map(([id, message]): Item => ({ id, message, status: statuses.get(id)!, published: message, changed: false, index: -1 })),
  ];
}

let busy = false;
/** Runs one change at a time, its question included. Buttons stay enabled, so that the keyboard focus does not get lost. */
async function change(data: EnvData, action: () => Promise<unknown>, done?: string, question?: Parameters<typeof confirm>[0]) {
  if (busy) return;
  busy = true;
  try {
    if (question && !(await confirm(question))) return;
    // After a failure the list may be out of date, for example when somebody else changed it.
    if (!(await attempt(action, done))) await data.refresh();
  } finally {
    busy = false;
  }
}

function act(data: EnvData, what: Action, { id, draft, index, published }: Item) {
  const { json, rev } = draft!;
  if (what === 'edit') return void go(data.to('messages', id));
  if (what === 'up' || what === 'down') {
    return change(data, async () => {
      const ids = data.draft.messages.map((message) => message.id);
      ids.splice(what === 'up' ? index - 1 : index + 1, 0, ...ids.splice(index, 1));
      data.use(await data.api.reorder(data.draft.draftRev, ids));
    });
  }
  if (what === 'turn') {
    const on = !isOn(json);
    return change(data, async () => (await data.api.saveMessage(id, rev, { ...json, enabled: on }), await data.refresh()), `${id} is ${on ? 'on' : 'off'} in the drafts.`);
  }
  if (what === 'duplicate') {
    const copy = freeId(`${id}-copy`, takenIds(data.draft));
    return change(data, async () => (await data.api.addMessage({ ...json, id: copy }), await data.refresh()), `Added ${copy} at the end of the list.`);
  }
  return change(data, async () => (await data.api.deleteMessage(id, rev), await data.refresh()), `${id} is deleted from the drafts.`, {
    title: `Delete ${id}?`,
    text: published ? 'This removes it from the drafts. App users keep getting it until you publish.' : 'It is not published now. You can get it back only if an older version in the history has it.',
    action: 'Delete',
  });
}

export function MessagesPage({ data }: { data: EnvData }) {
  const [filter, setFilter] = useState(() => filters.get(data.key) ?? noFilter);
  // Typing stays quick; the list follows when the browser has time.
  const shownFilter = useDeferredValue(filter);
  const refine = (change: Partial<MessageFilter>) => {
    const next = { ...filter, ...change };
    filters.set(data.key, next);
    setFilter(next);
  };
  const items = useMemo(() => itemsOf(data.draft), [data.draft]);
  const rows = useMemo(() => items.filter((item) => fitsFilter(shownFilter, item.message, item.status)), [items, shownFilter]);
  const { rows: shown, end } = useShown(rows);
  const isFiltered = !isEmptyFilter(shownFilter);

  // Rows get one callback that never changes, so that they draw again only when their message does.
  const latest = useRef(data);
  useEffect(() => void (latest.current = data));
  const moved = useRef<{ id: string; way: Action } | null>(null);
  const onAct = useCallback((what: Action, item: Item) => {
    if (what === 'up' || what === 'down') moved.current = { id: item.id, way: what };
    void act(latest.current, what, item);
  }, []);
  const list = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    const target = moved.current;
    if (!target) return;
    moved.current = null;
    // The browser drops the focus of a row that moved, or of a button that went off at the end of the list.
    const buttons = [...list.current!.querySelectorAll('button')].filter((button) => !button.disabled);
    const named = (way: string) => buttons.find((button) => button.getAttribute('aria-label') === `Move ${target.id} ${way}`);
    (named(target.way) ?? named(target.way === 'up' ? 'down' : 'up'))?.focus();
  }, [data.draft]);

  return (
    <Page title="Messages" actions={<ButtonLink kind="primary" icon="add" to={data.to('new')}>New message</ButtonLink>}>
      <PublishNotice data={data} />
      {items.length > 0 && <>
        <Filters filter={filter} onChange={refine} />
        <p>{isFiltered ? `Showing ${rows.length} of ${items.length}. Clear the search and filters to change the order.` : 'Order matters: when more than one message fits, the app shows the first one in this list.'}</p>
      </>}
      {isFiltered && !rows.length && <Notice action={<Button kind="text" onClick={() => refine(noFilter)}>Show all messages</Button>}>No message fits this search.</Notice>}
      <div ref={list} className="messages-list">
        {shown.map((item) => <Row key={`${item.draft ? '+' : '-'}${item.id}`} item={item} app={data.app.slug} env={data.env.slug} last={data.draft.messages.length - 1} movable={!isFiltered} onAct={onAct} />)}
        {end}
      </div>
    </Page>
  );
}

function Filters({ filter, onChange }: { filter: MessageFilter; onChange: (change: Partial<MessageFilter>) => void }) {
  return (
    <div className="messages-filters">
      <div>
        <TextInput type="search" label={<>Search<span className="messages-wide"> id, title and text</span></>} value={filter.text} onChange={(e) => onChange({ text: e.target.value })} />
        <Select label="Status" value={filter.status} options={[['', 'All'] as const, ...statusNames]} onChange={(status) => onChange({ status })} />
        <Select label="Layout" value={filter.layout} options={[['', 'All'], ...layoutNames()]} onChange={(layout) => onChange({ layout })} />
        <Select label="Shows when" value={filter.trigger} options={[['', 'All'], ...triggerNames()]} onChange={(trigger) => onChange({ trigger })} />
        {!isEmptyFilter(filter) && <Button kind="text" onClick={() => onChange(noFilter)}>Clear search and filters</Button>}
      </div>
    </div>
  );
}

/** Says what app users get now and what is still waiting to be published. */
const PublishNotice = memo(function PublishNotice({ data }: { data: EnvData }) {
  const { changes } = factsOf(data.draft);
  const { published } = data.draft;
  if (!published && !changes) return <Notice>There are no messages yet. Add one; app users see it only after you publish.</Notice>;
  const now = published ? `App users get version ${published.number}, published ${formatTime(published.publishedAt)}.` : 'Nothing is published yet, so app users see no messages.';
  if (!changes) return <Notice>{`Everything here is published. ${now}`}</Notice>;
  return <Notice action={<ButtonLink kind="primary" to={data.to('publish')}>Review and publish</ButtonLink>}>{`${count(changes, 'change')} in the drafts ${changes === 1 ? 'is' : 'are'} not published yet. ${now}`}</Notice>;
});

const STATUS_ICONS: Record<MessageStatus, IconName> = { draft: 'draft', scheduled: 'clock', live: 'live', ended: 'ended', off: 'off' };
const said = (value: unknown) => (typeof value === 'string' ? value : exactText(value));

function summaryOf(message: Json): string {
  const [start, end] = [message.startAt, message.endAt].map((value) => (typeof value === 'string' ? readDate(value)?.sentence : undefined));
  const [layout, trigger] = [layoutOf(message), triggerOf(message)];
  return [
    nameOf(layoutNames(), layout) ?? said(layout),
    nameOf(triggerNames(), trigger) ?? (trigger === null ? 'No trigger' : said(trigger)),
    start && `From ${start}`,
    end && `Until ${end}`,
  ].filter(Boolean).join(' · ');
}

function Marks({ item: { message, status, published, changed, draft } }: { item: Item }) {
  const errors = draft?.issues.filter((issue) => issue.level === 'error').length ?? 0;
  const warnings = (draft?.issues.length ?? 0) - errors;
  const wasOn = status !== 'draft' && isOn(published!);
  return (
    <span className="messages-marks">
      <Mark icon={STATUS_ICONS[status]} tone="strong">{nameOf(statusNames, status)}</Mark>
      {!draft && <Mark icon="trash">{status === 'live' ? 'Deleted, still live until you publish' : 'Deleted, still published until you publish'}</Mark>}
      {changed && <Mark icon="edit">Unpublished changes</Mark>}
      {draft && !isOn(message) && (!published || wasOn) && <Mark icon="toggle">Turned off in the drafts</Mark>}
      {changed && isOn(message) && !wasOn && <Mark icon="toggle">Turned on in the drafts</Mark>}
      {errors > 0 && <Mark icon="error" tone="error">{`${count(errors, 'problem')} to fix before publishing`}</Mark>}
      {warnings > 0 && <Mark icon="warning">{count(warnings, 'warning')}</Mark>}
    </span>
  );
}

const Row = memo(function Row({ item, app, env, last, movable, onAct }: { item: Item; app: string; env: string; last: number; movable: boolean; onAct: (what: Action, item: Item) => void }) {
  const { id, message, draft, index } = item;
  const title = titleOf(message);
  const details = <>
    <span className="messages-title">{title || id}</span>
    {title && <small>{id}</small>}
    <small>{summaryOf(message)}</small>
    <Marks item={item} />
  </>;
  if (!draft) return <div className="messages-row"><div className="messages-open">{details}</div></div>;
  return (
    <div className="messages-row">
      <Link className="messages-open" to={{ app, env, page: 'messages', item: id }}>{details}</Link>
      <IconButton icon="up" label={`Move ${id} up`} disabled={!movable || index === 0} onClick={() => onAct('up', item)} />
      <IconButton icon="down" label={`Move ${id} down`} disabled={!movable || index === last} onClick={() => onAct('down', item)} />
      <Menu label={`More for ${id}`} items={[
        { label: 'Edit', onChoose: () => onAct('edit', item) },
        { label: 'Duplicate', onChoose: () => onAct('duplicate', item) },
        { label: isOn(message) ? 'Turn off' : 'Turn on', onChoose: () => onAct('turn', item) },
        { label: 'Delete', onChoose: () => onAct('delete', item) },
      ]} />
    </div>
  );
});
