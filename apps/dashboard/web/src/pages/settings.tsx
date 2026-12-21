// Downloads, names, deleting, and importing a messages file.
import { memo, useEffect, useMemo, useRef, useState } from 'react';
import { home } from '../address.ts';
import { api, ApiError, type Draft } from '../api.ts';
import { changeBlocks, mayReplaceDrafts } from '../changes.tsx';
import { Button, Choice, TextArea } from '../controls.tsx';
import { open, useUnsaved, type EnvData } from '../dashboard.ts';
import { attempt, notify, showForm, typeToConfirm } from '../dialogs.tsx';
import { isObject, syntaxProblem } from '../editor/json.ts';
import { count } from '../format.ts';
import { Blocks, type Block } from '../list.tsx';
import { documentOf } from '../messages.ts';
import { checkAll, diff } from '../rules.ts';
import { download, Notice, Page, Section } from '../ui.tsx';
import { addEnvironment } from './apps.tsx';
import './settings.css';

export function SettingsPage({ data }: { data: EnvData }) {
  const { app, env } = data;
  const save = (source: 'draft' | 'published') => attempt(async () => download(`${app.slug}-${env.slug}-${source === 'draft' ? 'drafts' : 'published'}.json`, await data.api.export(source)));
  const rename = async (what: string, name: string, change: (name: string) => Promise<void>) => {
    const done = await showForm({ title: `Rename ${what}`, intro: 'The read address stays the same.', fields: [{ label: 'Name', initial: name }], action: 'Rename', onSubmit: ([typed]) => change(typed!) });
    if (done) await data.refresh();
  };
  const remove = async (name: string, slug: string, intro: string, erase: (typed: string) => Promise<void>) => {
    // Only after the form closed, so that the page that opens gets the focus.
    if (await showForm({ title: `Delete ${name}?`, intro, fields: [typeToConfirm(slug)], action: 'Delete for good', onSubmit: ([typed]) => erase(typed!) })) open(home);
  };
  return (
    <Page title="Settings">
      <Section title="Download">
        <p>A JSON file you can keep or import somewhere else.</p>
        <div className="row">
          <Button onClick={() => save('draft')}>Download the drafts</Button>
          <Button disabled={!data.draft.published} onClick={() => save('published')}>Download what is published</Button>
        </div>
      </Section>
      <Section title={`Environment ${env.name}`}>
        <div className="row">
          <Button onClick={() => rename('environment', env.name, (name) => data.api.update({ name }))}>Rename environment</Button>
          <Button onClick={() => addEnvironment(app)}>Add an environment</Button>
          <Button onClick={() => remove(env.name, env.slug, `Apps that read ${data.readAddress} get an error at once. The drafts, the history and the tokens are deleted too. There is no way to get them back.`, data.api.delete)}>Delete environment</Button>
        </div>
      </Section>
      <Section title={`App ${app.name}`}>
        <div className="row">
          <Button onClick={() => rename('app', app.name, (name) => api.renameApp(app.slug, name))}>Rename app</Button>
          <Button onClick={() => remove(app.name, app.slug, `This deletes ${count(app.envs.length, 'environment')} with all drafts, history and tokens. Apps that read from here get an error at once. There is no way to get anything back.`, (typed) => api.deleteApp(app.slug, typed))}>Delete app</Button>
        </div>
      </Section>
      <Import data={data} />
    </Page>
  );
}

/** What a messages file would do to the drafts. Null when there is no text. */
function outcomeOf(text: string, replace: boolean, draft: Draft): { valid: boolean; problem?: string; headline?: string; blocks: Block[] } | null {
  if (!text.trim()) return null;
  let parsed: unknown;
  try {
    parsed = JSON.parse(text);
  } catch {
    const problem = syntaxProblem(text);
    return { valid: false, problem: problem ? `This is not valid JSON (line ${problem.line}, column ${problem.column}): ${problem.reason}` : 'This is not valid JSON.', blocks: [] };
  }
  const list = isObject(parsed) ? parsed.messages : parsed;
  if (!Array.isArray(list)) return { valid: true, problem: 'This JSON has no list of messages, so it is probably another kind of file.', blocks: [] };
  const errors = checkAll(list).filter((issue) => issue.level === 'error');
  const before = documentOf(draft);
  const after = replace ? parsed : documentOf(draft, list);
  const changes = diff(before, after);
  const same = !changes.added.length && !changes.removed.length && !changes.changed.length && !changes.reordered && !changes.settings.length;
  return {
    valid: true,
    headline: same ? 'The drafts already hold exactly this.' : 'This is what changes in the drafts:',
    blocks: [
      ...(errors.length ? [{ key: 'problems', node: () => <Section><p>{count(errors.length, 'problem')} to fix before you can publish:</p>{errors.map((issue, i) => <p key={i}>{issue.path}: {issue.message}</p>)}</Section> }] : []),
      ...changeBlocks(before, after, changes),
    ],
  };
}

const NONE: never[] = [];
// A key press in the box must not draw the comparison again.
const Outcome = memo(Blocks);

/** Reads a messages file, shows what it would change, then stores it. */
function Import({ data }: { data: EnvData }) {
  const [pasted, setPasted] = useState('');
  const [file, setFile] = useState<{ name: string; text: string } | null>(null);
  const [replace, setReplace] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<Error | null>(null);
  const text = file?.text ?? pasted;
  // Reading and comparing a large file waits until typing pauses.
  const [checked, setChecked] = useState(text);
  useEffect(() => {
    const timer = setTimeout(() => setChecked(text), 150);
    return () => clearTimeout(timer);
  }, [text]);
  const outcome = useMemo(() => outcomeOf(checked, replace, data.draft), [checked, replace, data.draft]);
  const isValid = checked === text && !!outcome?.valid;
  useUnsaved(() => pasted.trim() !== '', 'The text you pasted is not imported yet. Leaving drops it.');
  // A second click can come before the button is off.
  const sending = useRef(false);

  const choose = () => {
    const input = document.createElement('input');
    input.type = 'file';
    input.accept = '.json,application/json';
    input.onchange = () => {
      const picked = input.files?.[0];
      // The server takes 5 MB at most; a bigger file would only be read, checked and drawn for nothing.
      if (picked && picked.size > 5 * 1024 * 1024) return notify('This is larger than the 5 MB limit.', true);
      if (picked) void attempt(async () => (setFile({ name: picked.name, text: await picked.text() }), setError(null)));
    };
    input.click();
  };

  const importNow = async () => {
    if (sending.current || !isValid) return;
    sending.current = true;
    const { draft } = data;
    if (replace && !(await mayReplaceDrafts(draft, 'Importing this'))) return void (sending.current = false);
    setBusy(true);
    setError(null);
    let made: Draft | null = null;
    let failure: Error | null = null;
    try {
      made = await data.api.import(text, { replace, draftRev: draft.draftRev });
    } catch (problem) {
      failure = problem as Error;
      if (problem instanceof ApiError && problem.code === 'stale') {
        failure = new ApiError('stale', 'Nothing was imported, because somebody changed the drafts in the meantime. This page now shows the latest drafts. Check the changes, then import again.');
        await data.refresh();
      }
    }
    sending.current = false;
    setBusy(false);
    setError(failure);
    if (!made) return;
    setFile(null);
    setPasted('');
    data.use(made);
    notify(`Imported. The drafts now hold ${count(made.messages.length, 'message')}. Apps do not change until you publish.`);
  };

  const issues = error instanceof ApiError ? error.issues : NONE;
  // The server's list of problems replaces the comparison. After any other error, such as stale, the comparison stays.
  const blocks = useMemo((): readonly Block[] => (issues.length ? [{ key: 'issues', node: () => <Section>{issues.map((issue, i) => <p key={i}>{issue.path ? `${issue.path}: ${issue.message}` : issue.message}</p>)}</Section> }] : (outcome?.blocks ?? NONE)), [issues, outcome]);
  return (
    <>
      <Section title="Import">
        <p>Takes a messages file, for example one from Remote Config or from your app. It goes into the drafts; apps do not change until you publish.</p>
        <div className="row">
          <Button icon="upload" onClick={choose}>Choose a file</Button>
          {file && <><span className="settings-file">{file.name}</span><Button kind="text" onClick={() => (setFile(null), setError(null))}>Use another text instead</Button></>}
        </div>
        {!file && <TextArea label="Or paste the JSON" className="settings-paste" spellCheck={false} autoCorrect="off" autoCapitalize="none" value={pasted} onChange={(e) => (setPasted(e.target.value), setError(null))} />}
        <div className="settings-mode"><Choice legend="Replace or add" quiet buttons value={replace ? 'replace' : 'add'} options={[['replace', 'Replace the drafts'], ['add', 'Add to the drafts']]} onChange={(choice) => (setReplace(choice === 'replace'), setError(null))} /></div>
        {outcome?.problem && <Notice isError>{outcome.problem}</Notice>}
        {error && <Notice isError>{error.message}</Notice>}
        <div className="row">
          <Button kind="primary" disabled={!isValid || busy} onClick={importNow}>{busy ? 'Importing...' : 'Import into the drafts'}</Button>
        </div>
        {!issues.length && outcome?.headline && <p>{outcome.headline}</p>}
      </Section>
      <Outcome blocks={blocks} />
    </>
  );
}
