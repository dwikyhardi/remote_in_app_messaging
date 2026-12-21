// The message list in real Chrome against the real server. Build first, see harness.ts.
import './rules.ts';
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import type { Page } from 'playwright-core';
import { layoutNames, nameOf } from '../src/messages.ts';
import { openPage, sample, startDashboard } from './harness.ts';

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
const idsOf = async (env: string) => (await draftOf(env)).messages.map((one: { id: string }) => one.id);
const jsonOf = async (env: string, id: string) => (await draftOf(env)).messages.find((one: { id: string }) => one.id === id)?.json;
const add = (env: string, json: Json) => dashboard.api('POST', `${env}/draft/messages`, { json });
async function save(env: string, json: Json) {
  const { rev } = (await draftOf(env)).messages.find((one: { id: string }) => one.id === json.id);
  await dashboard.api('PUT', `${env}/draft/messages/${json.id}`, { rev, json });
}
async function remove(env: string, id: string) {
  const { rev } = (await draftOf(env)).messages.find((one: { id: string }) => one.id === id);
  await dashboard.api('DELETE', `${env}/draft/messages/${id}?rev=${rev}`);
}
/** Waits until the server has these drafts, in this order. */
async function hasOrder(env: string, ids: string[]) {
  for (let i = 0; i < 40 && JSON.stringify(await idsOf(env)) !== JSON.stringify(ids); i++) await new Promise((done) => setTimeout(done, 100));
  assert.deepEqual(await idsOf(env), ids);
}

const row = (page: Page, id: string) => page.locator('.messages-row').filter({ has: page.getByText(id, { exact: true }) });
/** The marks of a row, without warnings, which the tests here do not care about. */
const marks = async (page: Page, id: string) => (await row(page, id).waitFor(), (await row(page, id).locator('.mark').allInnerTexts()).filter((mark) => !/ warnings?$/.test(mark)));
const moveButton = (page: Page, name: string) => page.getByRole('button', { name, exact: true });
/** Opens the menu of a message and picks `action`. */
async function pick(page: Page, id: string, action: string) {
  await page.getByRole('button', { name: `More for ${id}`, exact: true }).click();
  await page.getByRole('menuitem', { name: action, exact: true }).click();
}
// Playwright's getByLabel would read the hidden words of the label too.
const search = (page: Page, name = 'Search id, title and text') => page.getByRole('searchbox', { name, exact: true });
async function retype(page: Page, text: string) {
  const box = search(page);
  await box.press('ControlOrMeta+a');
  await box.press('Backspace');
  await box.pressSequentially(text);
}

test('status comes from the published copy, changes are marked', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('live'), message('later', { startAt: '2999-01-01T00:00:00Z' }), message('over', { endAt: '2001-01-01T00:00:00Z' }), message('off', { enabled: false }), message('gone')]);
  await dashboard.publish(env);
  await remove(env, 'gone');
  await save(env, message('live', { enabled: false }));
  await add(env, message('fresh'));
  await add(env, message('broken', { layout: 'hologram' }));
  const page = await openPage(t, dashboard, at('messages'));
  assert.deepEqual(await marks(page, 'live'), ['Live', 'Unpublished changes', 'Turned off in the drafts']);
  assert.deepEqual(await marks(page, 'later'), ['Scheduled']);
  assert.deepEqual(await marks(page, 'over'), ['Ended']);
  assert.deepEqual(await marks(page, 'off'), ['Off']);
  assert.deepEqual(await marks(page, 'fresh'), ['Draft']);
  assert((await marks(page, 'broken')).includes('1 problem to fix before publishing'));
  assert.deepEqual(await marks(page, 'gone'), ['Live', 'Deleted, still live until you publish']);
  assert.match(await row(page, 'later').innerText(), /From \d+ \w+ 299\d, /);
  assert.match(await row(page, 'over').innerText(), /Until \d+ \w+ 200\d, /);
  await page.getByText('4 changes in the drafts are not published yet').waitFor();
  assert.equal(await page.locator('.side .badge').innerText(), '4');
  assert.equal(await row(page, 'gone').getByRole('link').count(), 0, 'a deleted message cannot be opened');
});

test('the benchmark finds the heading and the row', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, sample('valid/every-field.json'));
  const page = await openPage(t, dashboard, at('messages'));
  await page.getByRole('heading', { name: 'Messages', exact: true }).waitFor();
  await page.getByRole('link', { name: /^Every field\b/ }).waitFor();
});

const strange = message('promo', {
  team: { owner: 'growth', tags: [1, null, 'x'] },
  futureFlag: null,
  variants: [{ weight: 1.5, experiment: 'b', content: { title: 'Hi', lottie: { file: 'a.json', loop: false }, primaryCta: { label: 'OK', action: 'close', haptic: 'light' } } }],
});

test('duplicate and turn off change nothing else', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [strange]);
  await dashboard.publish(env);
  const before = (await dashboard.api('GET', `${env}/versions/1`)).document;
  const page = await openPage(t, dashboard, at('messages'));
  await pick(page, 'promo', 'Duplicate');
  await page.getByText('Added promo-copy at the end of the list.').waitFor();
  await row(page, 'promo-copy').waitFor();
  assert.deepEqual(await jsonOf(env, 'promo-copy'), { ...strange, id: 'promo-copy' });

  await pick(page, 'promo', 'Turn off');
  await page.getByText('promo is off in the drafts.').waitFor();
  assert.deepEqual(await jsonOf(env, 'promo'), { ...strange, enabled: false });
  await pick(page, 'promo', 'Turn on');
  await page.getByText('promo is on in the drafts.').waitFor();
  assert.deepEqual(await jsonOf(env, 'promo'), strange);
  assert.deepEqual((await dashboard.api('GET', `${env}/versions/1`)).document, before);
});

test('a copy never takes the id of a published message', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('promo'), message('promo-copy')]);
  await dashboard.publish(env);
  await remove(env, 'promo-copy');
  const page = await openPage(t, dashboard, at('messages'));
  await pick(page, 'promo', 'Duplicate');
  await page.getByText('Added promo-copy-2 at the end of the list.').waitFor();
  assert.deepEqual(await idsOf(env), ['promo', 'promo-copy-2']);
});

test('delete asks first and says what app users see', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('promo')]);
  await dashboard.publish(env);
  const page = await openPage(t, dashboard, at('messages'));
  const dialog = page.getByRole('dialog', { name: 'Delete promo?' });
  await pick(page, 'promo', 'Delete');
  await dialog.getByText('App users keep getting it until you publish').waitFor();
  await dialog.getByRole('button', { name: 'Cancel' }).click();
  assert.deepEqual(await idsOf(env), ['promo']);
  await pick(page, 'promo', 'Delete');
  await dialog.getByRole('button', { name: 'Delete', exact: true }).click();
  await page.getByText('Deleted, still live until you publish').waitFor();
  assert.deepEqual(await idsOf(env), []);
});

test('delete of a message that was live once', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('promo')]);
  await dashboard.publish(env);
  await dashboard.fill(env, []);
  await dashboard.publish(env);
  await add(env, message('promo'));
  const page = await openPage(t, dashboard, at('messages'));
  await pick(page, 'promo', 'Delete');
  await page.getByRole('dialog').getByText('It is not published now.').waitFor();
  assert.equal(await page.getByText('never published').count(), 0);
});

test('fields left out read as their default', async (t) => {
  const { env, at } = await app();
  const { layout: _layout, trigger: _trigger, enabled: _enabled, ...plain } = message('plain');
  await dashboard.fill(env, [plain, message('odd', { layout: 3, trigger: 'x' })]);
  const page = await openPage(t, dashboard, at('messages'));
  await row(page, 'plain').getByText('Box in the middle (modal) · The app starts', { exact: true }).waitFor();
  await row(page, 'odd').getByText('3 · No trigger', { exact: true }).waitFor();
  await page.getByLabel('Layout').selectOption({ label: 'Box in the middle (modal)' });
  await page.getByLabel('Shows when').selectOption({ label: 'The app starts' });
  await page.getByText('Showing 1 of 2. Clear the search and filters to change the order.').waitFor();
  assert.equal(await row(page, 'plain').count(), 1);
  assert.equal(await row(page, 'odd').count(), 0);
});

test('a stored id no address can hold says what to do', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('promo')]);
  const page = await openPage(t, dashboard, at('messages'));
  await row(page, 'promo').waitFor();
  // The server takes no such id, but older data may have one.
  await page.route('**/draft', async (route) => {
    const real = await (await route.fetch()).json();
    await route.fulfill({ json: { ...real, draftRev: real.draftRev + 1, messages: [{ ...real.messages[0], id: '..', json: message('..') }] } });
  });
  const writes: string[] = [];
  page.on('request', (request) => request.url().includes('/api/') && request.method() !== 'GET' && writes.push(request.url()));
  await page.getByRole('button', { name: 'Load again' }).click();
  await row(page, '..').waitFor();
  await pick(page, '..', 'Turn off');
  await page.getByRole('alert').filter({ hasText: 'import the file' }).waitFor();
  await page.getByRole('button', { name: 'Close this notice' }).click();
  await pick(page, '..', 'Delete');
  await page.getByRole('dialog').getByRole('button', { name: 'Delete', exact: true }).click();
  await page.getByRole('alert').filter({ hasText: 'import the file' }).waitFor();
  assert.deepEqual(writes, []);
  assert.deepEqual(await jsonOf(env, 'promo'), message('promo'));
});

test('filters on a phone are an even grid', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('promo')]);
  const page = await openPage(t, dashboard, at('messages'), { viewport: { width: 360, height: 800 } });
  await search(page, 'Search').waitFor();
  const boxes = await page.locator('.messages-filters .field').evaluateAll((fields) => fields.map((field) => field.getBoundingClientRect()));
  assert.equal(boxes.length, 4);
  assert.deepEqual(new Set(boxes.map((box) => box.width)), new Set([(360 - 2 * 16 - 12) / 2]));
  assert.equal(new Set(boxes.map((box) => box.top)).size, 2);
  assert.deepEqual(new Set(boxes.map((box) => box.left)), new Set([16, 186]));
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), 360);

  await page.getByLabel('Layout').selectOption({ label: 'Image only' });
  await page.getByText('No message fits this search.').waitFor();
});

test('order can change, but not while rows are hidden', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('a'), message('b', {}, 'Summer'), message('c', { layout: 'fullscreen' })]);
  const page = await openPage(t, dashboard, at('messages'));
  await row(page, 'c').waitFor();
  assert(await moveButton(page, 'Move a up').isDisabled());
  assert(await moveButton(page, 'Move c down').isDisabled());
  await moveButton(page, 'Move c up').click();
  await hasOrder(env, ['a', 'c', 'b']);
  await moveButton(page, 'Move a down').click();
  await hasOrder(env, ['c', 'a', 'b']);

  await search(page).pressSequentially('SUMMER');
  await row(page, 'a').waitFor({ state: 'detached' });
  assert.equal(await row(page, 'b').count(), 1);
  assert(await moveButton(page, 'Move b up').isDisabled());

  await retype(page, 'nothing like this');
  await page.getByRole('button', { name: 'Show all messages' }).click();
  await row(page, 'a').waitFor();
  assert.equal(await search(page).inputValue(), '');
  await page.getByLabel('Layout').selectOption({ label: 'Full screen' });
  await row(page, 'a').waitFor({ state: 'detached' });
  assert.equal(await row(page, 'c').count(), 1);
  await page.getByRole('button', { name: 'Clear search and filters' }).click();
  await row(page, 'a').waitFor();
});

test('the search stays for each environment', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('promo'), message('other')]);
  const page = await openPage(t, dashboard, at('messages'));
  await search(page).pressSequentially('promo');
  await row(page, 'other').waitFor({ state: 'detached' });
  await page.getByRole('link', { name: 'History' }).click();
  await page.getByRole('heading', { name: 'History' }).waitFor();
  await page.getByRole('link', { name: 'Messages' }).click();
  assert.equal(await search(page).inputValue(), 'promo');
  assert.equal(await row(page, 'other').count(), 0);
});

test('a change by someone else is shown, not overwritten', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('a'), message('b')]);
  const page = await openPage(t, dashboard, at('messages'));
  await row(page, 'b').waitFor();
  await add(env, message('theirs'));
  await moveButton(page, 'Move b up').click();
  await page.getByRole('alert').filter({ hasText: 'Someone changed this in the meantime.' }).waitFor();
  await row(page, 'theirs').waitFor();
  assert.deepEqual(await idsOf(env), ['a', 'b', 'theirs']);
});

test('a new message starts from a layout', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('promo')]);
  const page = await openPage(t, dashboard, at('messages'));
  await page.getByRole('link', { name: 'New message' }).click();
  await page.getByRole('link', { name: nameOf(layoutNames(), 'bottom_sheet')! }).click();
  await page.getByRole('button', { name: 'Save draft' }).click();
  await page.waitForURL(/messages$/);
  await row(page, 'new-message').waitFor();
  const saved = await jsonOf(env, 'new-message');
  assert.equal(saved.layout, 'bottom_sheet');
  assert.deepEqual(await idsOf(env), ['promo', 'new-message']);
});

test('a message called "new" can be opened', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('new')]);
  const page = await openPage(t, dashboard, at('messages'));
  await page.getByText('Title of new', { exact: true }).click();
  await page.getByRole('button', { name: 'Save draft' }).waitFor();
  assert.match(page.url(), /messages\/new\?id=$/);
  assert.equal(await page.getByLabel('Id', { exact: true }).inputValue(), 'new');
});

test('the keyboard alone can open and move a message', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, [message('promo')]);
  await dashboard.publish(env);
  await add(env, message('broken', { layout: 'hologram' }));
  const page = await openPage(t, dashboard, at('messages'));
  await row(page, 'broken').waitFor();
  const focused = () => page.evaluate(() => document.activeElement?.getAttribute('aria-label') ?? document.activeElement?.textContent);
  for (let steps = 0; (await focused()) !== 'Move broken up'; steps++) {
    assert(steps < 60, 'Tab never reached the button');
    await page.keyboard.press('Tab');
  }
  await page.keyboard.press('Enter');
  await hasOrder(env, ['broken', 'promo']);
  // The row moved, and its up button went off; the focus stays with the row.
  await page.waitForFunction(() => document.activeElement?.getAttribute('aria-label') === 'Move broken down');
  await page.keyboard.press('Shift+Tab');
  await page.keyboard.press('Enter');
  await page.waitForURL(/messages\/broken$/);
});

test('500 messages come on screen as people scroll, and filter at once', async (t) => {
  const { env, at } = await app();
  await dashboard.fill(env, Array.from({ length: 500 }, (_, i) => message(`m${i}`)));
  const page = await openPage(t, dashboard, at('messages'));
  await row(page, 'm0').waitFor();
  const first = await page.locator('.messages-row').count();
  assert(first < 100, `${first} rows at first`);
  await page.locator('.messages-row').last().scrollIntoViewIfNeeded();
  await page.waitForFunction((count) => document.querySelectorAll('.messages-row').length > count, first);
  await search(page).pressSequentially('m499');
  await page.getByText('Showing 1 of 500.', { exact: false }).waitFor();
  assert.equal(await page.locator('.messages-row').count(), 1);
});
