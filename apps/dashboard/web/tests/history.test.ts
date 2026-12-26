// The History page and one version, in real Chrome against the real server. Build first, see harness.ts.
import assert from 'node:assert/strict';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';
import { after, before, test } from 'node:test';
import type { Page } from 'playwright-core';
import { openPage, startDashboard } from './harness.ts';

type Json = Record<string, unknown>;
let dashboard: Awaited<ReturnType<typeof startDashboard>>;
before(async () => void (dashboard = await startDashboard()));
after(() => dashboard.stop());

let apps = 0;
/** An app for one test, so that versions start at 1. Gives the path of its API and the address of a page. */
async function app() {
  const slug = `shop${++apps}`;
  const env = await dashboard.shop(slug);
  return { env, at: (page: string) => `#/${slug}/production/${page}` };
}
/** A message apps accept, with `extra` fields on top. */
const message = (id: string, extra: Json = {}, title = `Title of ${id}`): Json => ({
  id, enabled: true, layout: 'modal', trigger: { type: 'on_launch' },
  variants: [{ weight: 100, content: { title, body: `Text of ${id}`, primaryCta: { label: 'OK', action: 'close' } } }],
  ...extra,
});
const draftOf = (env: string) => dashboard.api('GET', `${env}/draft`);
const add = (env: string, json: Json) => dashboard.api('POST', `${env}/draft/messages`, { json });
/** Version 1 with the note "First", and version 2 with another title, which is live. */
async function twoVersions() {
  const made = await app();
  await dashboard.fill(made.env, [message('promo')]);
  await dashboard.publish(made.env, 'First');
  await dashboard.fill(made.env, [message('promo', {}, 'Second title')]);
  await dashboard.publish(made.env);
  return made;
}
const text = (page: Page, words: string) => page.getByText(words, { exact: true });
const heading = (page: Page, name: string) => page.getByRole('heading', { name, exact: true });

test('makes an old version live after one yes', async (t) => {
  const { env, at } = await twoVersions();
  await add(env, message('draft'));
  const page = await openPage(t, dashboard, at('history'));
  await heading(page, 'Version 2 (live now)').waitFor();
  await heading(page, 'Version 1').waitFor();
  await text(page, 'Note: First').waitFor();
  await page.getByRole('button', { name: 'Make this version live again' }).click();
  const question = page.getByRole('dialog', { name: 'Make version 1 live again?' });
  await question.getByText('Apps in Production then get the content of version 1 instead of version 2. It is added to the history as a new version. Your drafts do not change.').waitFor();
  await question.getByRole('button', { name: 'Make it live' }).click();
  const live = page.getByRole('dialog', { name: 'Version 3 is live' });
  await live.getByRole('button', { name: 'Close' }).click();
  await heading(page, 'Version 3 (live now)').waitFor();
  await page.getByText('Same content as version 1.').waitFor();
  assert.equal((await draftOf(env)).messages.length, 2, 'the drafts stay');

  await page.getByRole('link', { name: 'View version 1' }).click();
  await text(page, 'It has the same content as version 3, which is live now.').waitFor();
});

test('an old version that today\'s checks refuse does not go live, and says what to do', async (t) => {
  const { env, at } = await twoVersions();
  // As if version 1 was published before the checks became stricter.
  const db = new DatabaseSync(join(dashboard.dataDir, 'dashboard.db'));
  const where = `number = 1 AND env_id = (SELECT envs.id FROM envs JOIN apps ON apps.id = envs.app_id WHERE apps.slug = ? AND envs.slug = 'production')`;
  const slug = env.split('/')[3]!;
  const old = JSON.parse((db.prepare(`SELECT document FROM versions WHERE ${where}`).get(slug) as { document: string }).document);
  old.messages[0].variants[0].content.primaryCta = { label: 'Open', action: 'deep_link', url: 'javascript:alert(1)' };
  db.prepare(`UPDATE versions SET document = ? WHERE ${where}`).run(JSON.stringify(old), slug);
  db.close();

  const page = await openPage(t, dashboard, at('history'));
  await page.getByRole('button', { name: 'Make this version live again' }).click();
  await page.getByRole('dialog', { name: 'Make version 1 live again?' }).getByRole('button', { name: 'Make it live' }).click();
  const notice = page.getByRole('alert').filter({ hasText: 'Version 1 cannot be made live again. Message "promo", link "javascript:alert(1)": Apps refuse an address' });
  await notice.getByText(/Open version 1, choose Copy into drafts, fix it in the editor, and publish\.$/).waitFor();
  await heading(page, 'Version 2 (live now)').waitFor();
  assert.equal(await heading(page, 'Version 3 (live now)').count(), 0);
  assert.equal((await draftOf(env)).published.number, 2, 'apps still get version 2');
});

test('compares with the live version and shows the raw messages', async (t) => {
  const { at } = await twoVersions();
  const page = await openPage(t, dashboard, at('history/1'));
  await heading(page, 'Version 1').waitFor();
  await text(page, 'Making it live again would change this compared to version 2, which is live now:').waitFor();
  await text(page, 'Before: Second title').waitFor();
  await text(page, 'After: Title of promo').waitFor();
  const fold = page.getByRole('button', { name: /^promo/ });
  assert.equal(await fold.getAttribute('aria-expanded'), 'false');
  await fold.click();
  assert.match(await page.locator('.history-message pre').innerText(), /"title": "Title of promo"/);
  await page.getByRole('link', { name: 'All versions' }).click();
  await heading(page, 'History').waitFor();
});

test('copying into drafts warns when drafts get lost', async (t) => {
  const { env, at } = await twoVersions();
  await add(env, message('draft'));
  const page = await openPage(t, dashboard, at('history/1'));
  await page.getByRole('button', { name: 'Copy into drafts' }).click();
  const question = page.getByRole('dialog', { name: 'Replace the drafts?' });
  await question.getByText('1 change in the drafts is not published. Copying version 1 replaces the drafts, and there is no way to get the changes back.').waitFor();
  await question.getByRole('button', { name: 'Cancel' }).click();
  assert.equal((await draftOf(env)).messages.length, 2);
  await page.getByRole('button', { name: 'Copy into drafts' }).click();
  await question.getByRole('button', { name: 'Replace the drafts' }).click();
  await page.waitForURL(/messages$/);
  await page.getByText('Unpublished changes', { exact: true }).waitFor();
  assert.deepEqual((await draftOf(env)).messages.map((one: { json: Json }) => one.json), [message('promo')]);
});

test('a double click copies into the drafts once', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('promo')]);
  await dashboard.publish(env);
  const page = await openPage(t, dashboard, at('history/1'));
  await heading(page, 'Version 1 (live now)').waitFor();
  const sent: string[] = [];
  page.on('request', (request) => request.url().endsWith('/to-draft') && sent.push(request.method()));
  await page.getByRole('button', { name: 'Copy into drafts' }).dblclick();
  await page.getByText('The drafts now hold version 1. Apps do not change yet.').waitFor();
  assert.deepEqual(sent, ['POST']);
});

test('the benchmark finds the heading and the live version', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('promo')]);
  await dashboard.publish(env);
  const page = await openPage(t, dashboard, at('history'));
  await heading(page, 'History').waitFor();
  await heading(page, 'Version 1 (live now)').waitFor();
  assert.equal(await page.getByRole('button', { name: 'Make this version live again' }).count(), 0, 'it is live already');
});

test('nothing published yet leads to Publish', async (t) => {
  const { at } = await app();
  const page = await openPage(t, dashboard, at('history'));
  await page.getByText('Nothing is published yet. Every version you publish is kept here, and you can make an old one live again.').waitFor();
  await page.getByRole('link', { name: 'Go to publish' }).click();
  await heading(page, 'Publish').waitFor();
});
