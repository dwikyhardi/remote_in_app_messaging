// Every published version, and one of them next to the one that is live now.
import { useMemo } from 'react';
import type { Version } from '../api.ts';
import { changeBlocks, mayReplaceDrafts } from '../changes.tsx';
import { prettyText } from '../editor/json.ts';
import { Button, Fold } from '../controls.tsx';
import { go, useLoad, type EnvData } from '../dashboard.ts';
import { attempt, confirm } from '../dialogs.tsx';
import { count, formatTime } from '../format.ts';
import { Blocks, type Block } from '../list.tsx';
import { messagesOf, titleOf } from '../messages.ts';
import { jsonEquals } from '../rules.ts';
import { ButtonLink, ErrorBox, Loading, Notice, Page, Section } from '../ui.tsx';
import { showNowLive } from './publish.tsx';
import './history.css';

const headingOf = (version: Version) => `Version ${version.number}${version.current ? ' (live now)' : ''}`;
const aboutOf = (version: Version) =>
  `${formatTime(version.createdAt)} by ${version.createdBy}, ${count(version.messageCount, 'message')}.${version.kind === 'rollback' ? ` Same content as version ${version.sourceNumber}.` : ''}`;

// A second tap can come before the question or the next page is there.
let busy = false;
async function alone(action: () => Promise<unknown>) {
  if (busy) return;
  busy = true;
  try {
    await action();
  } finally {
    busy = false;
  }
}

const makeLive = (data: EnvData, number: number, onDone: () => Promise<void>) => alone(async () => {
  const live = data.draft.published?.number;
  if (live === undefined) return;
  const agreed = await confirm({
    title: `Make version ${number} live again?`,
    text: `Apps in ${data.env.name} then get the content of version ${number} instead of version ${live}. It is added to the history as a new version. Your drafts do not change.`,
    action: 'Make it live',
  });
  if (!agreed) return;
  const made: Version[] = [];
  await attempt(async () => made.push(await data.api.rollback(number, live)));
  // Opened first, because the button goes away when the page loads again.
  if (made[0]) void showNowLive(data, made[0]);
  await data.refresh();
  await onDone();
});

const copy = (data: EnvData, number: number) => alone(async () => {
  if (!(await mayReplaceDrafts(data.draft, `Copying version ${number}`))) return;
  const worked = await attempt(async () => data.use(await data.api.copyToDraft(number, data.draft.draftRev)), `The drafts now hold version ${number}. Apps do not change yet.`);
  if (worked) return go(data.to('messages'));
  await data.refresh();
});

export function HistoryPage({ data }: { data: EnvData }) {
  const { data: versions, error, reload } = useLoad(`${data.key} versions`, data.api.versions);
  const blocks = useMemo(() => (versions ?? []).map((version): Block => ({
    key: String(version.number),
    node: () => (
      <Section title={headingOf(version)}>
        <p>{aboutOf(version)}</p>
        {version.note && <p>{`Note: ${version.note}`}</p>}
        <div className="row">
          <ButtonLink to={data.to('history', String(version.number))}>{`View version ${version.number}`}</ButtonLink>
          {!version.current && <Button kind="tonal" onClick={() => makeLive(data, version.number, reload)}>Make this version live again</Button>}
        </div>
      </Section>
    ),
  })), [versions, data]);
  return (
    <Page title="History">
      {error && <ErrorBox error={error} onRetry={() => void reload()} />}
      {!versions ? !error && <Loading />
        : !versions.length ? <Notice action={<ButtonLink kind="text" to={data.to('publish')}>Go to publish</ButtonLink>}>Nothing is published yet. Every version you publish is kept here, and you can make an old one live again.</Notice>
        : <Blocks blocks={blocks} />}
    </Page>
  );
}

/** One version, next to the one that is live now. */
export function VersionPage({ data }: { data: EnvData }) {
  const number = Number(data.address.item);
  const { data: version, error, reload } = useLoad(`${data.key} versions ${number}`, () => data.api.version(number));
  const live = data.draft.published;
  const isSame = useMemo(() => !!version && !!live && jsonEquals(live.document, version.document), [version, live]);
  const isCompared = !!version && !version.current && !!live;
  const blocks = useMemo(() => [
    ...(isCompared && !isSame ? changeBlocks(live!.document, version!.document) : []),
    ...messagesOf(version?.document).map((message, i): Block => ({
      key: `message ${i}`,
      node: () => (
        <div className="card history-message">
          <Fold title={String(message.id)} note={titleOf(message) || undefined}><pre>{prettyText(message)}</pre></Fold>
        </div>
      ),
    })),
  ], [version, live, isCompared, isSame]);
  return (
    <Page title={version ? headingOf(version) : `Version ${number}`} actions={<ButtonLink to={data.to('history')}>All versions</ButtonLink>}>
      {error && <ErrorBox error={error} onRetry={() => void reload()} />}
      {!version ? !error && <Loading /> : <>
        <p>{aboutOf(version)}</p>
        {version.note && <p>{`Note: ${version.note}`}</p>}
        <div className="row">
          {!version.current && <Button kind="tonal" onClick={() => makeLive(data, number, reload)}>Make this version live again</Button>}
          <Button onClick={() => copy(data, number)}>Copy into drafts</Button>
        </div>
        {isCompared && <p>{isSame ? `It has the same content as version ${live!.number}, which is live now.` : `Making it live again would change this compared to version ${live!.number}, which is live now:`}</p>}
        <Blocks blocks={blocks} />
      </>}
    </Page>
  );
}
