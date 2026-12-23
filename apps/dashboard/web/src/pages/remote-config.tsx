// Sends published messages to Firebase Remote Config as well. The server talks to Google; the page only sees key names.
import { useEffect, useMemo, useRef, useState } from 'react';
import { ApiError, type RemoteConfig, type RemotePreview } from '../api.ts';
import { changeBlocks } from '../changes.tsx';
import { Button, Fold, Select, TextInput } from '../controls.tsx';
import { useLoad, type EnvData } from '../dashboard.ts';
import { attempt, confirm, Dialog, showDialog } from '../dialogs.tsx';
import { formatNumber, formatTime } from '../format.ts';
import { Blocks } from '../list.tsx';
import { ErrorBox, Loading, Notice, Section } from '../ui.tsx';
import './remote-config.css';

/** The Remote Config part of the Delivery page. */
export function RemoteConfigSection({ data }: { data: EnvData }) {
  const { data: remote, error, reload } = useLoad(`${data.key} remote-config`, data.api.remoteConfig);
  const published = data.env.publishedNumber;
  const lastPush = (remote: RemoteConfig) => {
    if (published === null) return 'Publish a version first, then send it.';
    const last = remote.lastPush;
    if (!last) return 'Nothing was sent yet.';
    return `Version ${last.number} was sent ${formatTime(last.pushedAt)} by ${last.pushedBy}.${last.number === published ? '' : ` Version ${published} is live here but not sent yet.`}`;
  };
  const send = async () => {
    await pushToRemoteConfig(data, published!);
    await data.refresh();
    await reload();
  };
  const stop = async () => {
    if (!(await confirm({ title: 'Stop using Remote Config?', text: 'The dashboard forgets the key and the parameter name. What is in Firebase stays there, and apps keep reading it.', action: 'Stop using it' }))) return;
    await attempt(data.api.deleteRemoteConfig);
    await reload();
  };
  const settings = remote?.settings;
  return (
    <Section title="Firebase Remote Config">
      {error ? <ErrorBox error={error} onRetry={reload} /> : !remote ? <Loading />
        : !remote.keys.length ? <p>To send messages through Firebase Remote Config, put a service account key file (.json) in the "firebase-keys" folder inside the server's data folder, then load this page again.</p>
        : !settings ? <>
          <p>If your app already reads Remote Config, the dashboard can put the published messages there.</p>
          <Place data={data} remote={remote} onSaved={reload} />
        </> : <>
          <p>Messages go to the parameter {settings.parameter} in the project {remote.keys.find((key) => key.name === settings.key)?.projectId ?? `(key file ${settings.key} is missing)`}.</p>
          <p>{lastPush(remote)}</p>
          <div className="row">
            <Button kind="primary" disabled={published === null} onClick={send}>Send to Firebase Remote Config</Button>
            <Button kind="text" onClick={stop}>Stop using Remote Config</Button>
          </div>
          <Place data={data} remote={remote} onSaved={reload} />
        </>}
    </Section>
  );
}

/** Which key file and which parameter to use. */
function Place({ data, remote, onSaved }: { data: EnvData; remote: RemoteConfig; onSaved: () => Promise<void> }) {
  const [key, setKey] = useState(remote.settings?.key ?? '');
  const [parameter, setParameter] = useState(remote.settings?.parameter ?? 'in_app_messages');
  // A key file that is gone falls back to the first one.
  const shown = remote.keys.some((one) => one.name === key) ? key : remote.keys[0]!.name;
  const save = async () => {
    await attempt(() => data.api.saveRemoteConfig(shown, parameter.trim()), 'Saved. Nothing is sent to Firebase yet.');
    await onSaved();
  };
  return (
    <div className="remote-place">
      <Select label="Key file" value={shown} options={remote.keys.map(({ name, projectId }) => [name, `${name} (project ${projectId})`] as const)} onChange={setKey} />
      <TextInput label="Parameter name" autoCapitalize="none" autoCorrect="off" spellCheck={false} value={parameter} onChange={(e) => setParameter(e.target.value)} />
      <Button onClick={save}>Save</Button>
    </div>
  );
}

/** Asks, then sends published version `number` to Firebase Remote Config. Resolves when the dialog closes. */
export const pushToRemoteConfig = async (data: EnvData, number: number): Promise<void> => void (await showDialog((close) => <PushDialog data={data} number={number} onClose={close} />));

/** Shows what would change in Firebase and sends it after a yes. */
function PushDialog({ data, number, onClose }: { data: EnvData; number: number; onClose: () => void }) {
  // Each round loads a new preview.
  const [round, setRound] = useState(0);
  const [preview, setPreview] = useState<RemotePreview | null>(null);
  const [loadError, setLoadError] = useState<Error | null>(null);
  const [busy, setBusy] = useState(false);
  const [done, setDone] = useState(false);
  const [error, setError] = useState<string | null>(null);
  // A second click can come before the button is off.
  const sending = useRef(false);
  useEffect(() => {
    let isLive = true;
    setLoadError(null);
    data.api.previewPush(number).then((answer) => isLive && setPreview(answer), (failure: Error) => isLive && setLoadError(failure));
    return () => void (isLive = false);
  }, [data.api, number, round]);

  const push = async () => {
    if (sending.current || !preview) return;
    sending.current = true;
    setBusy(true);
    setError(null);
    let failure: string | null = null;
    try {
      await data.api.push(number, preview);
    } catch (problem) {
      failure = (problem as Error).message;
      if (problem instanceof ApiError && (problem.code === 'remote_changed' || problem.code === 'stale')) {
        failure = `Nothing was sent, because ${problem.code === 'stale' ? 'the settings here or the published version' : 'Remote Config'} changed in the meantime. Check the new preview, then send again.`;
        setPreview(null);
        setRound((n) => n + 1);
      }
    }
    // Once sent, it stays sent.
    sending.current = failure === null;
    setBusy(false);
    setError(failure);
    setDone(failure === null);
  };

  return (
    // Sticky: the second click of a double click on the button that opened it must not close it.
    <Dialog wide sticky title={`Send version ${number} to Firebase`} onClose={onClose} actions={<>
      <Button kind="text" onClick={onClose}>{done ? 'Close' : 'Cancel'}</Button>
      {!done && <Button kind="primary" disabled={!preview || busy} onClick={push}>{busy ? 'Sending...' : 'Send to Firebase'}</Button>}
    </>}>
      {done ? <Notice>Sent. Apps get it the next time they fetch Remote Config.</Notice> : <>
        {error && <Notice isError>{error}</Notice>}
        {loadError ? <ErrorBox error={loadError} onRetry={() => setRound((n) => n + 1)} /> : preview ? <PreviewText preview={preview} /> : <Loading />}
      </>}
    </Dialog>
  );
}

/** Null when the text is not a messages file. */
function parsedOf(text: string | null): unknown {
  try {
    const value: unknown = JSON.parse(text ?? '');
    return typeof value === 'object' && value !== null ? value : null;
  } catch {
    return null;
  }
}

function PreviewText({ preview }: { preview: RemotePreview }) {
  const blocks = useMemo(() => {
    const before = parsedOf(preview.before);
    return before === null ? [] : changeBlocks(before, parsedOf(preview.after));
  }, [preview]);
  return (
    <>
      <p>This goes to the parameter {preview.parameter} with the key file {preview.key}.</p>
      <p>{!preview.parameterExists ? 'The parameter does not exist yet and will be created.'
        : preview.before === preview.after ? 'Firebase already has this version. Sending it changes nothing.'
        : `This replaces the value of the parameter${preview.group === null ? '' : ` in the group ${preview.group}`}.`}</p>
      {preview.conditions.length > 0 && <Notice>These conditions have a value of their own for this parameter. Apps they fit keep getting that value: {preview.conditions.join(', ')}.</Notice>}
      <p>Size of the whole Remote Config template afterwards: {formatNumber(preview.totalChars)} of {formatNumber(preview.limitChars)} characters.</p>
      <Raw title="Before" text={preview.before ?? 'No value'} />
      <Raw title="After" text={preview.after} />
      <Blocks blocks={blocks} />
    </>
  );
}

// Laying out a very long text would freeze the page.
const LIMIT = 5000;
const Raw = ({ title, text }: { title: string; text: string }) => (
  <Fold title={title}>
    <pre className="remote-raw">{text.slice(0, LIMIT)}</pre>
    {text.length > LIMIT && <p>{formatNumber(text.length - LIMIT)} more characters.</p>}
  </Fold>
);
