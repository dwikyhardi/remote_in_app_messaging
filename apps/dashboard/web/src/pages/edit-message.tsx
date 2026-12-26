// Edits one message of the drafts, or a new one after its layout was chosen.
import { useEffect, useState } from 'react';
import { ApiError } from '../api.ts';
import { Icon, type IconName } from '../controls.tsx';
import { open, type EnvData } from '../dashboard.ts';
import { Editor } from '../editor/editor.tsx';
import { EditorStore } from '../editor/store.ts';
import { freeId, layoutNames, nameOf, newMessage, publishedOnlyIds, takenIds } from '../messages.ts';
import type { Json } from '../rules.ts';
import { EmptyPage, Link, Page } from '../ui.tsx';

/** What the editor opened with. `rev` is null for a message that is not saved yet; the save changes it. */
interface Opened { store: EditorStore; version: string; rev: number | null }

/** The editor, started again when `version` changes while nothing was changed in it. */
function useOpened(data: EnvData, version: string | null, initial: () => Json, rev: number | null, ownId: string | null) {
  const taken = () => new Set(data.draft.messages.map((message) => message.id).filter((id) => id !== ownId));
  const start = (): Opened | null => (version === null ? null : { store: new EditorStore(initial(), taken(), publishedOnlyIds(data.draft)), version, rev });
  const [opened, setOpened] = useState(start);
  // A newer copy from the server replaces the open one only when that loses nothing.
  if (version !== null && opened && version !== opened.version && !opened.store.isDirty()) setOpened(start());
  const store = opened?.store;
  useEffect(() => store?.setIds(taken(), publishedOnlyIds(data.draft)));
  return opened;
}

/** Saves as the old page did: a message somebody else changed or deleted meanwhile needs a second save. */
function useSave(data: EnvData, opened: Opened, id: string | null) {
  return async (message: Json) => {
    const { rev } = opened;
    try {
      if (rev === null) await data.api.addMessage(message);
      else await data.api.saveMessage(id!, rev, message);
    } catch (error) {
      if (!(error instanceof ApiError)) throw error;
      // People read this after they logged in again.
      if (error.code === 'login_required') throw new ApiError(error.code, 'Your login had ended. Save again.');
      if (rev === null || (error.code !== 'stale' && error.code !== 'not_found')) throw error;
      const now = (await data.api.draft()).messages.find((one) => one.id === id);
      opened.rev = now?.rev ?? null;
      throw new ApiError(error.code, now
        ? 'Somebody else saved this message while you were editing. Your changes are still here. Save again to replace theirs, or cancel to keep theirs.'
        : 'Somebody deleted or renamed this message while you were editing. Your changes are still here. Save again to add it as a new message.');
    }
    // The list shows the saved message at once; it loads the drafts again anyway.
    const { draft } = data;
    const saved = { id: message.id as string, rev: rev ?? 0, json: message, issues: [...opened.store.issues] };
    data.use({ ...draft, messages: id !== null && draft.messages.some((one) => one.id === id) ? draft.messages.map((one) => (one.id === id ? saved : one)) : [...draft.messages, saved] });
  };
}

export function EditMessagePage({ data }: { data: EnvData }) {
  const id = data.address.item!;
  const found = data.draft.messages.find((message) => message.id === id);
  const opened = useOpened(data, found ? String(found.rev) : null, () => found!.json, found?.rev ?? null, id);
  if (!opened) return <EmptyPage action="Show all messages" to={data.to('messages')}>There is no message with the id {id} in the drafts. It may have been deleted or renamed.</EmptyPage>;
  return <EditorPage data={data} opened={opened} id={id} title={`Edit message ${id}`} />;
}

function EditorPage({ data, opened, id, title }: { data: EnvData; opened: Opened; id: string | null; title: string }) {
  const save = useSave(data, opened, id);
  return <Editor key={opened.version} store={opened.store} title={title} onSave={save} onClose={() => open(data.to('messages'))} />;
}

const LAYOUTS: Record<string, [IconName, string]> = {
  modal: ['modal', 'A box in the middle of the screen with a title, text and buttons.'],
  bottom_sheet: ['sheet', 'A panel that slides up from the bottom and can be swiped away.'],
  fullscreen: ['full', 'Covers the whole screen. Give it a button, so that people can leave.'],
  image_only_modal: ['image', 'One picture in the middle of the screen. You need the address of one.'],
};

/** Picks a layout first, then edits a small message that already works. */
export function NewMessagePage({ data }: { data: EnvData }) {
  const layout = data.address.item;
  if (layout !== undefined && nameOf(layoutNames(), layout)) return <NewEditor key={layout} data={data} layout={layout} />;
  return (
    <Page title="New message">
      <p>How should it look? You can change this later.</p>
      {layoutNames().map(([key, name]) => (
        <Link key={key} to={data.to('new', key)} className="card editor-layout">
          <Icon name={LAYOUTS[key]?.[0] ?? 'modal'} size={24} />
          <span><b>{name}</b><small>{LAYOUTS[key]?.[1]}</small></span>
        </Link>
      ))}
    </Page>
  );
}

function NewEditor({ data, layout }: { data: EnvData; layout: string }) {
  // Another id when the drafts that loaded meanwhile took this one.
  const id = freeId('new-message', takenIds(data.draft));
  const opened = useOpened(data, id, () => newMessage(layout, id), null, null)!;
  return <EditorPage data={data} opened={opened} id={null} title="New message" />;
}
