// Shows what would change for app users, then publishes exactly that.
import { useMemo, useRef, useState } from 'react';
import { ApiError, type Version } from '../api.ts';
import { changeBlocks } from '../changes.tsx';
import { Button, Icon, TextInput } from '../controls.tsx';
import { useLoad, type EnvData } from '../dashboard.ts';
import { attempt, confirm, Dialog, showDialog } from '../dialogs.tsx';
import { count } from '../format.ts';
import { Blocks, type Block } from '../list.tsx';
import { documentOf, factsOf } from '../messages.ts';
import { ButtonLink, CopyBox, ErrorBox, Link, Notice, Page } from '../ui.tsx';
import { pushToRemoteConfig } from './remote-config.tsx';
import './publish.css';

function problemBlocks(data: EnvData): Block[] {
  const problems = data.draft.messages.flatMap(({ id, issues }) => issues.map((issue) => ({ id, issue })));
  if (!problems.length) return [];
  return [
    { key: 'problems', node: () => <h2 className="publish-heading">Problems</h2> },
    ...problems.map(({ id, issue }, i): Block => ({
      key: `problem ${i}`,
      node: () => (
        <Link className="publish-problem" to={data.to('messages', id)}>
          <Icon name={issue.level} />
          <span>{`${issue.level === 'error' ? 'Must be fixed' : 'Warning'}: ${issue.message}`}<small>{`Open ${id}`}</small></span>
          <Icon name="right" />
        </Link>
      ),
    })),
  ];
}

// A second tap can come before the button is off or the question is open.
let busy = false;

export function PublishPage({ data }: { data: EnvData }) {
  const { draft } = data;
  const [isBusy, setIsBusy] = useState(false);
  const [error, setError] = useState<Error | null>(null);
  // Not drawn again for every key, so that typing a note never draws the changes again.
  const note = useRef<HTMLInputElement>(null);
  const noteCount = useRef<HTMLElement>(null);
  const { changes, diff } = factsOf(draft);
  // The links depend only on the environment, and another one opens a new page.
  const blocks = useMemo(() => [...problemBlocks(data), ...changeBlocks(draft.published?.document, documentOf(draft), diff)], [draft]);
  const blocked = draft.messages.some((message) => message.issues.some((issue) => issue.level === 'error'));

  const publish = async () => {
    if (busy) return;
    busy = true;
    setIsBusy(true);
    setError(null);
    let version: Version | null = null;
    let failure: Error | null = null;
    try {
      version = await data.api.publish({ draftRev: draft.draftRev, publishedNumber: draft.published?.number ?? null, note: note.current!.value.trim() });
      note.current!.value = '';
      noteCount.current!.textContent = '0/500';
    } catch (thrown) {
      failure = thrown as Error;
    }
    // Also after an error: the next try has to show and send the latest state.
    await data.refresh();
    busy = false;
    setIsBusy(false);
    setError(failure);
    if (version) await showNowLive(data, version);
  };

  const discard = async () => {
    if (busy) return;
    busy = true;
    try {
      if (!(await confirm({ title: 'Drop all unpublished changes?', text: `The drafts become equal to version ${draft.published!.number}. There is no way to get the changes back.`, action: 'Drop changes' }))) return;
      if (!(await attempt(async () => data.use(await data.api.discardDraft(draft.draftRev)), 'The unpublished changes are gone.'))) await data.refresh();
    } finally {
      busy = false;
    }
  };

  return (
    <Page title="Publish">
      {error && <Notice isError>{error instanceof ApiError && error.code === 'stale'
        ? `Nothing was published, because somebody changed the drafts or published something while you were looking. ${changes === 0 ? 'There is nothing left to publish now.' : 'This page now shows the latest changes. Check them, then publish again.'}`
        : error.message}</Notice>}
      {changes === 0 ? (
        <Notice action={<ButtonLink kind="text" to={data.to('messages')}>Go to messages</ButtonLink>}>
          {draft.published ? `Everything is published. App users get version ${draft.published.number}.` : 'There is nothing to publish yet. Write a message first.'}
        </Notice>
      ) : <>
        <p>{draft.published ? `This is what changes for app users compared to version ${draft.published.number}.` : `This is the first version for ${data.env.name}.`}</p>
        <TextInput ref={note} label="Note (optional)" help={<>Shown in the history, for you and your team.<small className="publish-count" ref={noteCount} aria-hidden="true">0/500</small></>} maxLength={500}
          onInput={(e) => void (noteCount.current!.textContent = `${e.currentTarget.value.length}/500`)} />
        {blocked && <Notice isError>Fix the problems below before you publish.</Notice>}
        <div className="row">
          <Button kind="primary" icon="publish" disabled={blocked || isBusy} onClick={publish}>{isBusy ? 'Publishing...' : `Publish ${count(changes, 'change')} to ${data.env.name}`}</Button>
          {draft.published && <Button kind="text" disabled={isBusy} onClick={discard}>Drop all unpublished changes</Button>}
        </div>
        <div className="publish-list"><Blocks blocks={blocks} /></div>
      </>}
    </Page>
  );
}

/** Tells that `version` is live, where apps read it, and what is left to do. */
export const showNowLive = (data: EnvData, version: Version) => showDialog((close) => (
  <Dialog title={`Version ${version.number} is live`} onClose={close} actions={<Button kind="text" onClick={() => close()}>Close</Button>}>
    <p>Apps get it here the next time they load messages:</p>
    <CopyBox text={data.readAddress} label="read address" />
    <RemoteConfigOffer data={data} number={version.number} close={close} />
  </Dialog>
));

function RemoteConfigOffer({ data, number, close }: { data: EnvData; number: number; close: () => void }) {
  const { data: remote, error, reload } = useLoad(`${data.key} remote-config`, data.api.remoteConfig);
  if (error && !remote) return <ErrorBox error={error} onRetry={() => void reload()} />;
  if (!remote?.settings) return null;
  return <>
    <p>Apps that read Firebase Remote Config still get the version you sent there last.</p>
    <div className="row"><Button kind="primary" onClick={() => (close(), void pushToRemoteConfig(data, number))}>Send to Firebase Remote Config</Button></div>
  </>;
}
