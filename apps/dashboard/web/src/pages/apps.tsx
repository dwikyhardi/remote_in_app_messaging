// The apps and environments to choose from.
import { api, type AppInfo } from '../api.ts';
import { Button, Icon } from '../controls.tsx';
import { go, open, useApps } from '../dashboard.ts';
import { showForm } from '../dialogs.tsx';
import { count, slugOf } from '../format.ts';
import { Blocks } from '../list.tsx';
import { BarActions } from '../shell.tsx';
import { ErrorBox, Link, Loading, Notice, Page, Section } from '../ui.tsx';
import './apps.css';

const SLUG_HELP = 'Part of the address your app reads. It cannot be changed later.';

const envNames = (text: string) => text.split(',').map((name) => name.trim()).filter(Boolean);

/** What is wrong with the environments typed for a new app, or nothing. */
function checkEnvs(text: string) {
  const names = new Map<string, string>();
  for (const name of envNames(text)) {
    const slug = slugOf(name);
    const other = names.get(slug);
    if (other !== undefined && slug) return `"${other}" and "${name}" both get the short name ${slug}. Change one of them.`;
    names.set(slug, name);
  }
  return !names.size || names.has('') ? 'Every environment needs a letter or a number in its name.' : undefined;
}

async function addApp() {
  let first = { app: '', env: '' };
  const done = await showForm({
    title: 'Add an app',
    fields: [
      { label: 'App name' },
      { label: 'Short name', help: SLUG_HELP, isSlug: true },
      { label: 'Environments', initial: 'Production', help: 'One or more, with commas between them, such as Staging, Production. You can add more later.', check: checkEnvs },
    ],
    action: 'Add',
    onSubmit: async ([name, slug, envs]) => {
      const list = envNames(envs!).map((env) => ({ slug: slugOf(env), name: env }));
      await api.createApp(slug!, name!, list);
      first = { app: slug!, env: list[0]!.slug };
    },
  });
  // Only after the form closed, so that the new page gets the focus.
  if (done) open({ ...first, page: 'messages' });
}

/** Asks for a new environment of `app`, then opens it. */
export async function addEnvironment(app: AppInfo) {
  let slug = '';
  const done = await showForm({
    title: `Add an environment to ${app.name}`,
    fields: [{ label: 'Environment name', help: 'Such as Staging.' }, { label: 'Short name', help: SLUG_HELP, isSlug: true }],
    action: 'Add',
    onSubmit: async ([name, typed]) => {
      await api.createEnv(app.slug, typed!, name!);
      slug = typed!;
    },
  });
  // Only now, so that a question about unsaved text is not below the form.
  if (done) await go({ app: app.slug, env: slug, page: 'messages' });
}

const AppBlock = ({ app }: { app: AppInfo }) => (
  <Section title={app.name}>
    <div className="apps-envs">
      {app.envs.map((env) => (
        <Link key={env.slug} to={{ app: app.slug, env: env.slug, page: 'messages' }} className="apps-env">
          <Icon name="phone" />
          <span>
            <b>{env.name}</b>
            <small>{count(env.messageCount, 'message')} in drafts. {env.publishedNumber === null ? 'Nothing is published yet.' : `Version ${env.publishedNumber} is live.`}</small>
          </span>
          <Icon name="right" />
        </Link>
      ))}
    </div>
  </Section>
);

export function AppsPage() {
  const { apps, error, reload } = useApps();
  return (
    <div className="apps">
      <header className="bar">
        <span className="apps-name ellipsis">In-app messages</span>
        <span className="grow" />
        <BarActions />
      </header>
      <main id="main" tabIndex={-1}>
        {apps ? (
          <Page title="Your apps" actions={<Button kind="primary" icon="add" onClick={addApp}>Add an app</Button>}>
            {error && <Notice isError>{error.message}</Notice>}
            {!apps.length && <Notice>Add your first app to start. You can then write messages for it, look at them on a phone, and publish them.</Notice>}
            <Blocks blocks={apps.map((app) => ({ key: app.slug, node: () => <AppBlock app={app} /> }))} />
          </Page>
        ) : error ? <ErrorBox error={error} onRetry={reload} /> : <Loading />}
      </main>
    </div>
  );
}
