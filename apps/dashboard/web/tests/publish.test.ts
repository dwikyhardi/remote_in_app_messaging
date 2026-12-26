// The Publish page in real Chrome against the real server. Build first, see harness.ts.
import assert from 'node:assert/strict';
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
  return { slug, env, at: (page: string) => `#/${slug}/production/${page}` };
}
/** A message apps accept, with `extra` fields on top. */
const message = (id: string, extra: Json = {}, title = `Title of ${id}`): Json => ({
  id, enabled: true, layout: 'modal', trigger: { type: 'on_launch' },
  variants: [{ weight: 100, content: { title, body: `Text of ${id}`, primaryCta: { label: 'OK', action: 'close' } } }],
  ...extra,
});
const draftOf = (env: string) => dashboard.api('GET', `${env}/draft`);
const idsOf = async (env: string) => (await draftOf(env)).messages.map((one: { id: string }) => one.id);
const add = (env: string, json: Json) => dashboard.api('POST', `${env}/draft/messages`, { json });
async function save(env: string, json: Json) {
  const { rev } = (await draftOf(env)).messages.find((one: { id: string }) => one.id === json.id);
  await dashboard.api('PUT', `${env}/draft/messages/${json.id}`, { rev, json });
}
async function remove(env: string, id: string) {
  const { rev } = (await draftOf(env)).messages.find((one: { id: string }) => one.id === id);
  await dashboard.api('DELETE', `${env}/draft/messages/${id}?rev=${rev}`);
}
const text = (page: Page, words: string) => page.getByText(words, { exact: true });
const button = (page: Page, name: string) => page.getByRole('button', { name, exact: true });
/** Counts the requests whose address ends with `end`. */
function counter(page: Page, end: string) {
  const seen: string[] = [];
  page.on('request', (request) => request.url().endsWith(end) && seen.push(request.method()));
  return seen;
}

test('shows old and new values, then publishes', async (t) => {
  const { slug, env, at } = await app();
  await dashboard.fill(env, [message('promo'), message('old')]);
  await dashboard.publish(env);
  await remove(env, 'old');
  await save(env, message('promo', {}, 'Better title'));
  await add(env, message('fresh'));
  const page = await openPage(t, dashboard, at('publish'));
  await text(page, 'This is what changes for app users compared to version 1.').waitFor();
  await text(page, 'Variant 1: title').waitFor();
  await text(page, 'Before: Title of promo').waitFor();
  await text(page, 'After: Better title').waitFor();
  await text(page, 'fresh ("Title of fresh")').waitFor();
  await text(page, 'old ("Title of old")').waitFor();

  await page.getByLabel('Note (optional)').pressSequentially('Winter sale');
  const remote = page.waitForResponse('**/remote-config');
  await button(page, 'Publish 3 changes to Production').click();
  const dialog = page.getByRole('dialog', { name: 'Version 2 is live' });
  const { readPath } = (await dashboard.api('GET', '/api/apps')).find((one: { slug: string }) => one.slug === slug).envs[0];
  await dialog.getByText(new URL(readPath, dashboard.url).href, { exact: true }).waitFor();
  await remote;
  assert.equal(await page.getByText('Send to Firebase Remote Config').count(), 0);
  assert.equal((await dashboard.api('GET', `${env}/versions`))[0].note, 'Winter sale');
  await dialog.getByRole('button', { name: 'Close' }).click();
  await text(page, 'Everything is published. App users get version 2.').waitFor();
});

test('the first version says so', async (t) => {
  const { env, at } = await app();
  const page = await openPage(t, dashboard, at('publish'));
  await text(page, 'There is nothing to publish yet. Write a message first.').waitFor();
  await add(env, message('promo'));
  await page.getByRole('button', { name: 'Load again' }).click();
  await text(page, 'This is the first version for Production.').waitFor();
  assert.equal(await page.getByText('Drop all unpublished changes').count(), 0, 'nothing to go back to');
});

test('errors block publishing and link to the message', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('promo', { layout: 'hologram' })]);
  const page = await openPage(t, dashboard, at('publish'));
  assert(await button(page, 'Publish 1 change to Production').isDisabled());
  await text(page, 'Fix the problems below before you publish.').waitFor();
  await page.getByRole('link', { name: /^Must be fixed: .*Open promo$/ }).waitFor();
  await page.getByText('Open promo').click();
  await page.getByRole('button', { name: 'Save draft' }).waitFor();
  assert.match(page.url(), /messages\/promo$/);
});

test('stale shows the new comparison and publishes nothing', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('mine')]);
  const page = await openPage(t, dashboard, at('publish'));
  await page.getByLabel('Note (optional)').pressSequentially('Mine');
  await add(env, message('theirs'));
  await button(page, 'Publish 1 change to Production').click();
  await page.getByText('Nothing was published').waitFor();
  await page.getByText('This page now shows the latest changes. Check them, then publish again.').waitFor();
  await text(page, 'theirs ("Title of theirs")').waitFor();
  assert.deepEqual(await dashboard.api('GET', `${env}/versions`), []);
  assert.equal(await page.getByLabel('Note (optional)').inputValue(), 'Mine', 'the note stays');

  await button(page, 'Publish 2 changes to Production').click();
  await page.getByRole('dialog', { name: 'Version 1 is live' }).waitFor();
  const [version] = await dashboard.api('GET', `${env}/versions`);
  assert.equal(version.messageCount, 2);
  assert.equal(version.note, 'Mine');
});

test('stale, and nothing is left to publish', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('mine')]);
  const page = await openPage(t, dashboard, at('publish'));
  await button(page, 'Publish 1 change to Production').waitFor();
  await dashboard.publish(env);
  await button(page, 'Publish 1 change to Production').click();
  await page.getByText('There is nothing left to publish now.').waitFor();
  await page.getByText('Everything is published').waitFor();
  assert.equal(await page.getByText('publish again').count(), 0);
  assert.equal((await dashboard.api('GET', `${env}/versions`)).length, 1);
});

test('the order is shown when an added message goes first', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('a'), message('b')]);
  await dashboard.publish(env);
  await add(env, message('fresh'));
  const page = await openPage(t, dashboard, at('publish'));
  await text(page, 'fresh ("Title of fresh")').waitFor();
  assert.equal(await text(page, 'New order').count(), 0, 'added at the end');

  await dashboard.api('PUT', `${env}/draft/order`, { draftRev: (await draftOf(env)).draftRev, ids: ['fresh', 'a', 'b'] });
  await page.getByRole('button', { name: 'Load again' }).click();
  await text(page, 'New order').waitFor();
  await text(page, '1. fresh').waitFor();
  await text(page, '3. b').waitFor();
  await button(page, 'Publish 1 change to Production').waitFor();
});

test('long lists of ids come in parts, numbered on', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('first')]);
  await dashboard.publish(env);
  const many = Array.from({ length: 120 }, (_, i) => message(`m${i + 1}`));
  await dashboard.fill(env, [...many, message('first')]);
  const page = await openPage(t, dashboard, at('publish'));
  await text(page, 'Publish 120 changes to Production').waitFor();
  // The list grows on the way down, past a warning for every new message.
  for (let i = 0; i < 40 && !(await text(page, '121. first').count()); i++) await page.evaluate(() => scrollTo(0, document.body.scrollHeight)), await page.waitForTimeout(100);
  await text(page, 'm120 ("Title of m120")').waitFor();
  assert.equal(await text(page, 'Added messages').count(), 1);
  assert.equal(await page.locator('.publish-list .block').filter({ hasText: '("Title of m' }).count(), 3, '120 ids in parts of 50');
  await text(page, '121. first').waitFor();
});

test('a value of another type never looks the same', async (t) => {
  const { env, at } = await app();
  const event = (details: Json) => message('promo', { trigger: { type: 'on_event', eventName: 'paid', eventParamsMatch: details } });
  await dashboard.fill(env, [event({ a: 1, b: true, c: null, d: 'x', e: null, f: 1 })]);
  await dashboard.publish(env);
  await save(env, event({ a: '1', b: 'yes', c: 'empty', d: 'y', e: 'z', f: 'one', g: '2' }));
  const page = await openPage(t, dashboard, at('publish'));
  for (const words of ['Before: 1', 'After: "1"', 'Before: true', 'After: "yes"', 'Before: null', 'After: "empty"', 'Before: x', 'After: y', 'Before: empty', 'After: z', 'After: "one"', 'Added: "2"']) {
    await text(page, words).first().waitFor();
  }
});

test('a double click publishes once', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('promo')]);
  const page = await openPage(t, dashboard, at('publish'));
  const sent = counter(page, '/publish');
  await button(page, 'Publish 1 change to Production').dblclick();
  await page.getByRole('dialog', { name: 'Version 1 is live' }).waitFor();
  assert.equal(await page.getByText('Nothing was published').count(), 0);
  assert.deepEqual(sent, ['POST']);
});

test('a double click drops the changes through one question', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('promo')]);
  await dashboard.publish(env);
  await add(env, message('mistake'));
  const page = await openPage(t, dashboard, at('publish'));
  const sent = counter(page, '/discard');
  // The second press lands on the question's backdrop, which must not count as a click beside it.
  const twice = (name: string) => page.getByRole('button', { name, exact: true }).dblclick();
  await twice('Drop all unpublished changes');
  await page.getByRole('dialog', { name: 'Drop all unpublished changes?' }).waitFor();
  assert.equal(await page.getByRole('dialog').count(), 1);
  await twice('Drop changes');
  await page.getByText('Everything is published').waitFor();
  assert.equal(await page.getByRole('dialog').count(), 0);
  assert.deepEqual(sent, ['POST']);
  assert.match(page.url(), /publish$/, 'the second click opened nothing below the question');
});

test('unpublished changes can be dropped', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('promo')]);
  await dashboard.publish(env);
  await add(env, message('mistake'));
  const page = await openPage(t, dashboard, at('publish'));
  await button(page, 'Drop all unpublished changes').click();
  const question = page.getByRole('dialog', { name: 'Drop all unpublished changes?' });
  await question.getByText('The drafts become equal to version 1. There is no way to get the changes back.').waitFor();
  await question.getByRole('button', { name: 'Drop changes' }).click();
  await page.getByText('The unpublished changes are gone.').waitFor();
  await page.getByText('Everything is published').waitFor();
  assert.deepEqual(await idsOf(env), ['promo']);
});

test('the live dialog offers Remote Config once it is set up', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('promo')]);
  const page = await openPage(t, dashboard, at('publish'), { allow: /502/ });
  // The test server has no Firebase key, so the answers are made up here.
  await page.route('**/remote-config', (route) => route.fulfill({ json: { keys: [{ name: 'main', projectId: 'demo-project' }], settings: { key: 'main', parameter: 'in_app_messages' }, lastPush: null } }));
  await page.route('**/remote-config/preview', (route) => route.fulfill({ status: 502, json: { error: { code: 'remote_config', message: 'Firebase cannot be reached from this test.' } } }));
  await button(page, 'Publish 1 change to Production').click();
  const live = page.getByRole('dialog', { name: 'Version 1 is live' });
  await live.getByText('Apps that read Firebase Remote Config still get the version you sent there last.').waitFor();
  await live.getByRole('button', { name: 'Send to Firebase Remote Config' }).click();
  await page.getByRole('dialog', { name: 'Send version 1 to Firebase' }).getByText('Firebase cannot be reached from this test.').waitFor();
  assert.equal(await live.count(), 0);
});
