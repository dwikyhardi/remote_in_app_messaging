// Downloads, renaming, deleting and importing. Real Chrome against the real server; build first, see harness.ts.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { after, before, test, type TestContext } from 'node:test';
import type { Locator, Page } from 'playwright-core';
import { openPage, startDashboard } from './harness.ts';

let dashboard: Awaited<ReturnType<typeof startDashboard>>;
before(async () => (dashboard = await startDashboard()));
after(() => dashboard.stop());

const message = (id: string) => ({ id, enabled: true, layout: 'modal', trigger: { type: 'on_launch' }, variants: [{ weight: 100, content: { title: `Title of ${id}`, body: `Text of ${id}`, primaryCta: { label: 'OK', action: 'close' } } }] });
const ids = async (env: string) => (await dashboard.api('GET', `${env}/draft`)).messages.map((one: { id: string }) => one.id);

/** A new app `slug` with its settings page open. */
async function settings(t: TestContext, slug: string, messages: unknown[] = []) {
  const env = await dashboard.shop(slug);
  if (messages.length) await dashboard.fill(env, messages);
  const page = await openPage(t, dashboard, `#/${slug}/production/settings`, { permissions: ['clipboard-read', 'clipboard-write'] });
  await page.getByRole('heading', { name: 'Import' }).waitFor();
  return { env, page, box: page.getByLabel('Or paste the JSON') };
}
/** Puts `text` into the box the way people do: select all, then paste. */
async function paste(page: Page, box: Locator, text: string) {
  await page.evaluate((text) => navigator.clipboard.writeText(text), text);
  await box.press('ControlOrMeta+a');
  await box.press('ControlOrMeta+v');
}
const importButton = (page: Page) => page.getByRole('button', { name: 'Import into the drafts' });

test('import shows the outcome first', async (t) => {
  const { env, page, box } = await settings(t, 'outcome', [message('promo')]);
  await box.pressSequentially('{"messages": [\n  oops]}');
  await page.getByText('This is not valid JSON (line 2, column 3): Unexpected character').waitFor();
  assert(await importButton(page).isDisabled());

  await paste(page, box, JSON.stringify([message('promo'), message('extra')]));
  await page.getByText('extra ("Title of extra")').waitFor();
  await page.getByText('This is what changes in the drafts:').waitFor();

  await page.getByText('Add to the drafts', { exact: true }).click();
  await importButton(page).click();
  await page.getByText('messages[0].id: The id "promo" is already used.').waitFor();
  assert.deepEqual(await ids(env), ['promo']);

  await page.getByText('Replace the drafts', { exact: true }).click();
  await importButton(page).click();
  const question = page.getByRole('dialog', { name: 'Replace the drafts?' });
  await question.getByText(/^1 change in the drafts is not published\./).waitFor();
  await question.getByRole('button', { name: 'Cancel' }).click();
  assert.deepEqual(await ids(env), ['promo']);
  await importButton(page).click();
  await question.getByRole('button', { name: 'Replace the drafts' }).click();
  await page.getByText('Imported. The drafts now hold 2 messages. Apps do not change until you publish.').waitFor();
  assert.deepEqual(await ids(env), ['promo', 'extra']);
  assert.equal((await dashboard.api('GET', `${env}/draft`)).settings, null, 'a bare list stays a bare list');
  assert.equal(await box.inputValue(), '');
});

test('import asks nothing when all drafts are published', async (t) => {
  const env = await dashboard.shop('published');
  await dashboard.fill(env, [message('promo')]);
  await dashboard.publish(env);
  const page = await openPage(t, dashboard, '#/published/production/settings', { permissions: ['clipboard-read', 'clipboard-write'] });
  await paste(page, page.getByLabel('Or paste the JSON'), JSON.stringify([message('new')]));
  await page.getByText('new ("Title of new")').waitFor();
  await importButton(page).click();
  await page.getByText(/^Imported\./).waitFor();
  assert.equal(await page.getByRole('dialog').count(), 0);
  assert.deepEqual(await ids(env), ['new']);
});

test("the server's words about an unusable id are shown", async (t) => {
  const { env, page, box } = await settings(t, 'dots');
  await paste(page, box, JSON.stringify([message('..')]));
  await importButton(page).click();
  await page.getByText(/The id "\.\." cannot be used, because/).first().waitFor();
  assert.deepEqual(await ids(env), []);
});

test('import after a change by someone else', async (t) => {
  const { env, page, box } = await settings(t, 'stale');
  await paste(page, box, JSON.stringify([message('mine')]));
  await page.getByText('mine ("Title of mine")').waitFor();
  await dashboard.fill(env, [message('theirs')]);
  await importButton(page).click();
  await page.getByText('Nothing was imported, because somebody changed the drafts in the meantime. This page now shows the latest drafts. Check the changes, then import again.').waitFor();
  assert.deepEqual(await ids(env), ['theirs']);
  // The comparison is now with their drafts.
  await page.getByText('theirs ("Title of theirs")').waitFor();
});

test('a double click imports once', async (t) => {
  const { page, box } = await settings(t, 'twice');
  const sent: string[] = [];
  page.on('request', (request) => request.url().includes('/import') && sent.push(request.url()));
  await paste(page, box, JSON.stringify([message('a')]));
  await page.getByText('a ("Title of a")').waitFor();
  await importButton(page).dblclick();
  await page.getByText(/^Imported\./).waitFor();
  assert.equal(await page.getByText(/Nothing was imported/).count(), 0);
  assert.equal(sent.length, 1);
});

test('leaving pasted text asks first', async (t) => {
  const { page, box } = await settings(t, 'leave');
  await box.pressSequentially('[]');
  await page.getByRole('link', { name: 'Messages' }).click();
  const question = page.getByRole('dialog', { name: 'Leave without saving?' });
  await question.getByText('The text you pasted is not imported yet. Leaving drops it.').waitFor();
  await question.getByRole('button', { name: 'Stay' }).click();
  assert.equal(await box.inputValue(), '[]');

  await page.getByRole('button', { name: 'Add an environment' }).click();
  await page.getByLabel('Environment name').pressSequentially('Testing');
  await page.keyboard.press('Enter');
  await page.keyboard.press('Enter');
  await question.waitFor();
  assert.equal((await dashboard.api('GET', '/api/apps')).find((app: { slug: string }) => app.slug === 'leave').envs.length, 3);
  await question.getByRole('button', { name: 'Stay' }).click();
  assert.equal(await box.inputValue(), '[]');
  assert.equal(new URL(page.url()).hash, '#/leave/production/settings');

  await box.press('ControlOrMeta+a');
  await box.press('Backspace');
  await page.getByRole('link', { name: 'Messages' }).click();
  await page.waitForURL(/#\/leave\/production\/messages$/);
  assert.equal(await question.count(), 0);
});

test('rename, add and delete', async (t) => {
  const { page } = await settings(t, 'corner');
  const retype = async (box: Locator, text: string) => (await box.press('ControlOrMeta+a'), await box.press('Backspace'), await box.pressSequentially(text));
  await page.getByRole('button', { name: 'Rename app' }).click();
  await page.getByRole('dialog', { name: 'Rename app' }).getByText('The read address stays the same.').waitFor();
  await retype(page.getByLabel('Name', { exact: true }), 'Corner shop');
  await page.keyboard.press('Enter');
  await page.getByRole('button', { name: 'Corner shop / Production' }).waitFor();

  await page.getByRole('button', { name: 'Rename environment' }).click();
  await retype(page.getByLabel('Name', { exact: true }), 'Live');
  await page.keyboard.press('Enter');
  await page.getByRole('button', { name: 'Corner shop / Live' }).waitFor();
  await page.getByRole('heading', { name: 'Environment Live' }).waitFor();

  await page.getByRole('button', { name: 'Add an environment' }).click();
  await page.getByRole('dialog', { name: 'Add an environment to Corner shop' }).waitFor();
  await page.getByLabel('Environment name').pressSequentially('Testing');
  assert.equal(await page.getByLabel('Short name').inputValue(), 'testing');
  await page.keyboard.press('Enter');
  assert.equal(await page.getByLabel('Short name').evaluate((box) => box === document.activeElement), true, 'Enter goes on to the next box');
  await page.keyboard.press('Enter');
  await page.getByRole('button', { name: 'Corner shop / Testing' }).waitFor();
  assert.equal(new URL(page.url()).hash, '#/corner/testing/messages');

  const envs = async () => (await dashboard.api('GET', '/api/apps')).find((app: { slug: string }) => app.slug === 'corner')?.envs.map((env: { slug: string }) => env.slug);
  await page.getByRole('link', { name: 'Settings' }).click();
  await page.getByRole('button', { name: 'Delete environment' }).click();
  const form = page.getByRole('dialog', { name: 'Delete Testing?' });
  await form.getByText(/^Apps that read http:\/\/.+\/v1\/corner\/testing\/messages\.json get an error at once\./).waitFor();
  await form.getByLabel('Type testing to confirm').pressSequentially('production');
  await page.keyboard.press('Enter');
  await form.getByText('Type exactly: testing').waitFor();
  assert.deepEqual(await envs(), ['production', 'staging', 'testing']);
  await retype(form.getByLabel('Type testing to confirm'), 'testing');
  await page.keyboard.press('Enter');
  await page.getByRole('heading', { name: 'Your apps' }).waitFor();
  assert.deepEqual(await envs(), ['production', 'staging']);

  await page.getByRole('link', { name: /^Live/ }).click();
  await page.getByRole('link', { name: 'Settings' }).click();
  await page.getByRole('button', { name: 'Delete app' }).click();
  const app = page.getByRole('dialog', { name: 'Delete Corner shop?' });
  await app.getByText(/^This deletes 2 environments with all drafts, history and tokens\./).waitFor();
  await app.getByLabel('Type corner to confirm').pressSequentially('corner');
  await page.keyboard.press('Enter');
  await page.getByRole('heading', { name: 'Your apps' }).waitFor();
  assert.equal(await envs(), undefined);
});

test('downloads the drafts and what is published', async (t) => {
  const { env, page } = await settings(t, 'files', [message('promo')]);
  const published = page.getByRole('button', { name: 'Download what is published' });
  assert(await published.isDisabled());
  const save = async (name: string) => {
    const file = page.waitForEvent('download');
    await page.getByRole('button', { name }).click();
    const done = await file;
    return [done.suggestedFilename(), JSON.parse(readFileSync((await done.path())!, 'utf8'))];
  };
  const [name, drafts] = await save('Download the drafts');
  assert.equal(name, 'files-production-drafts.json');
  assert.deepEqual(drafts.messages.map((one: { id: string }) => one.id), ['promo']);

  await dashboard.publish(env);
  await page.getByRole('button', { name: 'Load again' }).click();
  await published.and(page.locator(':enabled')).waitFor();
  const [other, live] = await save('Download what is published');
  assert.equal(other, 'files-production-published.json');
  assert.deepEqual(live, drafts);
});

test('a chosen file is used, and one over the limit is refused before it is read', async (t) => {
  const { page, box } = await settings(t, 'big');
  const pick = async (name: string, text: string) => {
    const [chooser] = await Promise.all([page.waitForEvent('filechooser'), page.getByRole('button', { name: 'Choose a file' }).click()]);
    await chooser.setFiles({ name, mimeType: 'application/json', buffer: Buffer.from(text) });
  };
  await pick('big.json', `{"messages": [], "pad": "${'x'.repeat(5 * 1024 * 1024)}"}`);
  await page.getByText('This is larger than the 5 MB limit.').waitFor();
  assert.equal(await box.inputValue(), '');
  await pick('small.json', '{"version": 1, "messages": [{"id": "from-file"}]}');
  await page.getByText(/small\.json/).first().waitFor();
  await page.getByText(/from-file/).first().waitFor();
});
