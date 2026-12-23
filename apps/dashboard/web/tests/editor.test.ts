// The message editor in real Chrome against the real server. Build first, see harness.ts.
import './rules.ts';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { after, before, test, type TestContext } from 'node:test';
import type { Page } from 'playwright-core';
import { pathText } from '../src/editor/json.ts';
import { exactText, messageFields, type FieldInfo, type Path } from '../src/rules.ts';
import { account, openPage, samples, startDashboard } from './harness.ts';

let dashboard: Awaited<ReturnType<typeof startDashboard>>;
let env: string;
before(async () => {
  dashboard = await startDashboard();
  env = await dashboard.shop();
});
after(() => dashboard.stop());

const LIST = /#\/shop\/production\/messages$/;
const ADVANCED = 'Advanced: the message as JSON';
const PARTS = ['Layout and background', 'Title text', 'Text below the title', 'Image', 'Close button', 'Every button', 'First button', 'Second button', 'First button, when it has no look of its own', 'Second button, when it has no look of its own', ADVANCED];
// The phone asks for pictures of the samples, whose servers do not allow that.
const CORS = /blocked by CORS policy/;
const sampleMessage = (more: Record<string, unknown> = {}) => ({ id: 'a', variants: [{ weight: 50, content: { title: 'Hello', primaryCta: { label: 'OK', action: 'close' } } }], ...more });
const onPaid = (params?: Record<string, unknown>) => sampleMessage({ trigger: { type: 'on_event', eventName: 'paid', delayMs: 100, ...(params && { eventParamsMatch: params }) } });

/** Puts `messages` into the drafts and opens the first one. `writes` collects every request that changes something. */
async function edit(t: TestContext, messages: unknown[], options: Parameters<typeof openPage>[3] = {}) {
  await dashboard.fill(env, messages);
  const page = await openPage(t, dashboard, `#/shop/production/messages/${encodeURIComponent((messages[0] as { id: string }).id)}`, { allow: CORS, ...options });
  const writes: string[] = [];
  page.on('request', (request) => request.url().includes('/api/') && !['GET', 'HEAD'].includes(request.method()) && writes.push(`${request.method()} ${request.url()}`));
  await page.getByRole('button', { name: 'Save draft' }).waitFor();
  return { page, writes };
}
const at = (page: Page, path: string) => page.locator(`[data-path="${path}"]`);
const box = (page: Page, path: string) => at(page, path).locator('input, textarea, select').first();
/** Empties the box with keys, then types `text`. */
async function type(page: Page, path: string, text: string) {
  const field = box(page, path);
  await field.click();
  await field.press('ControlOrMeta+a');
  await field.press('Backspace');
  if (text) await field.pressSequentially(text);
}
const choose = (page: Page, path: string, label: string) => box(page, path).selectOption({ label });
const partButton = (page: Page, name: string) => page.getByRole('button', { name: new RegExp(`^${name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}(\\s|$)`) });
const togglePart = (page: Page, name: string) => partButton(page, name).click();
async function openPart(page: Page, name: string) {
  if ((await partButton(page, name).getAttribute('aria-expanded')) !== 'true') await togglePart(page, name);
}
/** The message as the form has it now, read from the JSON under Advanced once the typing pause is over. */
async function current(page: Page) {
  await openPart(page, ADVANCED);
  await page.waitForTimeout(150);
  return JSON.parse(await page.getByLabel('Message as JSON').inputValue());
}
/** Saves, and gives the saved message as the exact text that was sent. */
async function save(page: Page): Promise<string> {
  const request = page.waitForRequest((r) => r.url().includes('/draft/messages') && (r.method() === 'PUT' || r.method() === 'POST'));
  await page.getByRole('button', { name: 'Save draft' }).click();
  const body = (await request).postData()!;
  await page.waitForURL(LIST);
  return body.slice(body.indexOf('"json":') + 7, -1);
}
async function refused(page: Page, writes: string[], text: string | RegExp) {
  await page.getByRole('button', { name: 'Save draft' }).click();
  await page.locator('.editor-problem').filter({ hasText: text }).waitFor();
  assert.deepEqual(writes, []);
}
/** Whether the focus is inside the field at `path`. */
const isFocusedIn = (page: Page, path: string) => at(page, path).evaluate((place) => place.contains(document.activeElement));

// ---- Keeping the message --------------------------------------------------

test('unknown fields, null and order survive an edit', async (t) => {
  const text = '{"x":1,"id":"a","endAt":null,"trigger":{"y":[1]},"variants":[{"z":{},"content":{"title":"Old","x_sub":"s","style":{"q":1,"titleStyle":{"fontSize":9,"r":2}}}}]}';
  const { page } = await edit(t, [JSON.parse(text)]);
  await togglePart(page, 'Title text');
  await type(page, 'variants[0].content.title', '');
  await type(page, 'variants[0].content.title', 'New');
  await type(page, 'variants[0].content.style.titleStyle.fontSize', '');
  assert.equal(await save(page), text.replace('Old', 'New').replace('"fontSize":9,', ''));
});

test('an emptied style disappears, and a cleared field goes back to its place', async (t) => {
  const { page } = await edit(t, [sampleMessage()]);
  await togglePart(page, 'Title text');
  const size = 'variants[0].content.style.titleStyle.fontSize';
  await type(page, size, '20');
  assert.equal((await current(page)).variants[0].content.style.titleStyle.fontSize, 20);
  await type(page, size, '');
  await type(page, 'variants[0].content.title', '');
  await type(page, 'variants[0].content.title', 'Hello');
  assert.equal(await save(page), exactText(sampleMessage()));
});

const example = new URL('../../../../packages/remote_in_app_messaging/example/assets/remote_messages.json', import.meta.url).pathname;
for (const [folder, files] of [
  ['valid', readdirSync(`${samples}/valid`).map((file) => `${samples}/valid/${file}`)],
  ['invalid', [...readdirSync(`${samples}/invalid`).map((file) => `${samples}/invalid/${file}`), example]],
] as const) {
  test(`saving the ${folder} samples without a change keeps them`, async (t) => {
    const page = await openPage(t, dashboard, '', { allow: CORS });
    for (const file of files) {
      const text = readFileSync(file, 'utf8');
      const importText = async (body: string) => dashboard.api('POST', `${env}/import?mode=replace&draftRev=${(await dashboard.api('GET', `${env}/draft`)).draftRev}`, body);
      await importText(text).catch(() => {
        // The server takes only messages with an id of their own. Saving without one is tested above.
        const document = JSON.parse(text);
        const ids = new Set<unknown>();
        const usable = (Array.isArray(document) ? document : document.messages).filter((message: any) => message?.constructor === Object && typeof message.id === 'string' && message.id && !ids.has(message.id) && ids.add(message.id));
        return importText(JSON.stringify({ version: 1, messages: usable }));
      });
      const { messages } = await dashboard.api('GET', `${env}/draft`);
      for (const { id, json } of messages) {
        if (id === '.' || id === '..') continue;
        await page.goto(`${dashboard.url}/#/shop/production/messages/${encodeURIComponent(id)}${id === 'new' ? '?id=' : ''}`);
        await page.reload();
        await page.getByRole('button', { name: 'Save draft' }).waitFor();
        // Opening a part changes nothing, whatever the message holds.
        for (const part of Array.isArray(json.variants) && json.variants.length ? PARTS : [ADVANCED]) await togglePart(page, part);
        // The text of the server, read the way this page reads it.
        assert.equal(await save(page), exactText(json), `${file}: ${id}`);
      }
    }
  });
}

// ---- Values of the wrong type and input that cannot be used ---------------

test('a value of the wrong type is shown and can be replaced', async (t) => {
  const { page } = await edit(t, [sampleMessage({
    enabled: 'yes', layout: 7, startAt: 5, trigger: 'soon', targeting: { roles: ['a', 3], envs: 'all' }, frequency: { maxImpressions: 'many' }, variants: [{ content: 4 }, null],
  })]);
  for (const shown of ['"yes"', '7', '5', '"soon"', '"all"', '"many"', '4']) await page.getByText(`The message has ${shown} here`).waitFor();
  await at(page, 'targeting.roles').getByText('3 ⚠').waitFor();
  await at(page, 'enabled').getByRole('button', { name: 'Remove it' }).click();
  await choose(page, 'layout', 'Full screen');
  await type(page, 'frequency.maxImpressions', '2');
  await type(page, 'trigger.delayMs', '10');
  await type(page, 'variants[0].content.title', 'Hi');
  assert.deepEqual(JSON.parse(await save(page)), sampleMessage({
    layout: 'fullscreen', startAt: 5, trigger: { delayMs: 10 }, targeting: { roles: ['a', 3], envs: 'all' }, frequency: { maxImpressions: 2 }, variants: [{ content: { title: 'Hi' } }, null],
  }));
});

test('a half-typed number keeps the last good value', async (t) => {
  const { page } = await edit(t, [sampleMessage()]);
  await type(page, 'trigger.delayMs', '20');
  await type(page, 'trigger.delayMs', '20x');
  await page.getByText('The value stays 20.').waitFor();
  assert.equal((await current(page)).trigger.delayMs, 20);
});

test('does not save while a number cannot be used', async (t) => {
  const { page, writes } = await edit(t, [onPaid()]);
  for (const text of ['5 000', 'soon', '1.5', '9'.repeat(30)]) {
    await type(page, 'trigger.delayMs', text);
    await refused(page, writes, 'Not saved. Correct or empty this field first: "When it shows: wait first (milliseconds)"');
    assert(await isFocusedIn(page, 'trigger.delayMs'), text);
  }
  await type(page, 'trigger.delayMs', '5000');
  assert.equal(JSON.parse(await save(page)).trigger.delayMs, 5000);
});

test('input that cannot be used survives changes elsewhere, and moves with its variant', async (t) => {
  const { page, writes } = await edit(t, [sampleMessage({ variants: [{ content: {} }, { content: {} }, { content: {} }] })]);
  const moved = 'variants[1].content.style.titleStyle.fontSize';
  await type(page, 'trigger.delayMs', '5 000');
  await page.getByRole('button', { name: /^Variant 2 ·/ }).click();
  await togglePart(page, 'Title text');
  await type(page, moved, 'big');
  await togglePart(page, 'Title text');
  await page.getByRole('button', { name: /^Variant 1 ·/ }).click();
  assert.equal(await box(page, 'trigger.delayMs').inputValue(), '5 000');
  await page.getByText('Not a whole number').waitFor();
  await type(page, 'trigger.delayMs', '');
  await refused(page, writes, 'Correct or empty this field first');
  assert(await isFocusedIn(page, moved));
  assert.equal(await box(page, moved).inputValue(), 'big');

  await page.getByRole('button', { name: /^Variant 1 ·/ }).click();
  await page.getByRole('button', { name: 'Delete variant' }).click();
  await page.getByRole('button', { name: 'Delete', exact: true }).click();
  assert.equal(await box(page, 'variants[0].content.style.titleStyle.fontSize').inputValue(), 'big');
  await page.getByRole('button', { name: 'Delete variant' }).click();
  await page.getByRole('button', { name: 'Delete', exact: true }).click();
  assert.equal(JSON.parse(await save(page)).variants.length, 1);
});

test('leaving asks about input that is not in the message', async (t) => {
  const { page } = await edit(t, [onPaid()]);
  await type(page, 'trigger.delayMs', '100x');
  await page.getByRole('button', { name: 'Cancel' }).click();
  await page.getByRole('heading', { name: 'Leave without saving?' }).waitFor();
});

// ---- Event details --------------------------------------------------------

test('event details keep their types', async (t) => {
  const path = 'trigger.eventParamsMatch';
  const { page } = await edit(t, [sampleMessage({ trigger: { type: 'on_event', eventName: 'e', eventParamsMatch: { deep: { a: 1 }, n: 1 } } })]);
  await at(page, path).getByText('"deep" is {"a":1}').waitFor();
  for (const [label, value] of [['Text', '1'], ['True or false', true], ['Empty', null], ['Number', 0]] as const) {
    await page.getByLabel('Type 2').selectOption({ label });
    assert.deepEqual((await current(page)).trigger.eventParamsMatch, { deep: { a: 1 }, n: value }, label);
  }
  await page.getByRole('button', { name: 'Add a detail' }).click();
  await page.keyboard.type('n');
  assert.equal(await page.getByLabel('Name 3').inputValue(), 'n', 'the new name has the keyboard');
  await page.getByText('already used above').waitFor();
  assert.equal((await current(page)).trigger.eventParamsMatch.n, 0);
  await page.getByLabel('Name 3').fill('m');
  assert.deepEqual(Object.keys((await current(page)).trigger.eventParamsMatch), ['deep', 'n', 'm']);
});

test('does not save event details that would be left out', async (t) => {
  const path = 'trigger.eventParamsMatch';
  const { page, writes } = await edit(t, [onPaid()]);
  const expectRefused = async () => {
    await refused(page, writes, 'when the event has these details"');
    assert(await isFocusedIn(page, path));
  };
  await page.getByRole('button', { name: 'Add a detail' }).click();
  await page.getByLabel('Value 1').pressSequentially('gold');
  await expectRefused();
  // Drawing the form again and another trigger keep it too.
  await page.getByRole('button', { name: 'Add variant' }).click();
  await choose(page, 'trigger.type', 'The app starts');
  await expectRefused();
  await choose(page, 'trigger.type', 'The app reports an event');
  await page.getByLabel('Name 1').pressSequentially('plan');
  await page.getByRole('button', { name: 'Add a detail' }).click();
  await page.keyboard.type('plan');
  await expectRefused();
  await page.getByRole('button', { name: 'Remove detail 2' }).click();
  assert.deepEqual(JSON.parse(await save(page)).trigger.eventParamsMatch, { plan: 'gold' });
});

test('does not save a detail whose value or name was cleared', async (t) => {
  const { page, writes } = await edit(t, [onPaid({ items: 3 })]);
  for (const text of ['', '3 or 4']) {
    await page.getByLabel('Value 1').fill(text);
    await refused(page, writes, 'Correct or empty this field first');
    await page.getByText('The value stays 3.').waitFor();
  }
  await page.getByLabel('Value 1').fill('4');
  await page.getByLabel('Name 1').fill('');
  await refused(page, writes, 'Correct or empty this field first');
  await page.getByLabel('Name 1').fill('items');
  assert.deepEqual(JSON.parse(await save(page)).trigger.eventParamsMatch, { items: 4 });
});

// ---- Lists ----------------------------------------------------------------

test('text that is typed but not added still counts', async (t) => {
  const { page } = await edit(t, [sampleMessage()]);
  await type(page, 'targeting.roles', 'admin');
  assert.deepEqual(JSON.parse(await save(page)).targeting, { roles: ['admin'] });
});

test('no key is lost after Enter or + in a list, and leaving the box makes a chip', async (t) => {
  const { page } = await edit(t, [sampleMessage()]);
  const roles = box(page, 'targeting.roles');
  await roles.click();
  // At full speed: a browser that ended the text session on Enter would lose "t".
  await page.keyboard.type('one\ntwo\nthree');
  assert.equal(await roles.inputValue(), 'three');
  await at(page, 'targeting.roles').getByRole('button', { name: 'Remove two' }).waitFor();
  await page.keyboard.type('\nx');
  await page.getByRole('button', { name: 'Add to Roles' }).click();
  await page.keyboard.type('y');
  assert.equal(await roles.inputValue(), 'y', 'the cursor stays in the box after +');
  await type(page, 'id', 'b');
  await at(page, 'targeting.roles').getByRole('button', { name: 'Remove y' }).waitFor();
  assert(await isFocusedIn(page, 'id'));
  await page.getByRole('button', { name: 'Remove two' }).click();
  // A click right after typing works the first time, although the text becomes a chip.
  await roles.pressSequentially('z');
  await page.getByRole('button', { name: 'Add a rule' }).click();
  await box(page, 'targeting.rules[0].attribute').waitFor();
  assert.deepEqual(JSON.parse(await save(page)).targeting.roles, ['one', 'three', 'x', 'y', 'z']);
});

// ---- Rules ----------------------------------------------------------------

test('rules can be added, changed and removed', async (t) => {
  const { page } = await edit(t, [sampleMessage()]);
  await page.getByRole('button', { name: 'Add a rule' }).click();
  await page.keyboard.type('plan');
  await type(page, 'targeting.rules[0].values', 'gold');
  await page.getByRole('button', { name: 'Add a rule' }).click();
  await page.keyboard.type('points');
  await choose(page, 'targeting.rules[1].op', 'Is at least');
  await type(page, 'targeting.rules[1].values', '100');
  await page.getByRole('button', { name: 'Add a rule' }).click();
  await choose(page, 'targeting.rules[2].op', 'Has no value');
  assert.equal(await at(page, 'targeting.rules[2].values').count(), 0);
  await type(page, 'targeting.rules[2].attribute', 'last_order');
  const rules = [{ attribute: 'plan', op: 'any_of', values: ['gold'] }, { attribute: 'points', op: 'at_least', values: ['100'] }, { attribute: 'last_order', op: 'is_not_set' }];
  assert.deepEqual(JSON.parse(await save(page)).targeting, { rules });

  await page.goto(`${dashboard.url}/#/shop/production/messages/a`);
  await page.getByRole('button', { name: 'Remove rule 1' }).click();
  await page.getByRole('button', { name: 'Remove rule 2' }).click();
  assert.deepEqual((await current(page)).targeting, { rules: [rules[1]] });
  await page.getByRole('button', { name: 'Remove rule 1' }).click();
  assert.equal('targeting' in (await current(page)), false);
});

test('another comparison keeps the values until they change', async (t) => {
  const values = 'targeting.rules[0].values';
  const { page } = await edit(t, [sampleMessage({ targeting: { rules: [{ attribute: 'plan', values: ['gold', 'silver'] }] } })]);
  await choose(page, 'targeting.rules[0].op', 'Is at least');
  assert.deepEqual((await current(page)).targeting.rules[0].values, ['gold', 'silver']);
  assert.equal(await box(page, values).inputValue(), 'gold, silver');
  // Typing goes on in the same box, also once it is a number.
  const field = await box(page, values).elementHandle();
  await type(page, values, '1');
  await box(page, values).pressSequentially('2.5');
  assert(await field!.evaluate((input) => input.isConnected));
  assert.deepEqual((await current(page)).targeting.rules[0].values, ['12.5']);
  await choose(page, 'targeting.rules[0].op', 'Is one of');
  await at(page, values).getByRole('button', { name: 'Remove 12.5' }).waitFor();
});

test('a number that cannot be used stays with its rule', async (t) => {
  const { page, writes } = await edit(t, [sampleMessage({ targeting: { rules: [{ attribute: 'plan', values: ['gold'] }, { attribute: 'points', op: 'at_least' }] } })]);
  await type(page, 'targeting.rules[1].values', 'many');
  await page.getByRole('button', { name: 'Remove rule 1' }).click();
  assert.equal(await box(page, 'targeting.rules[0].values').inputValue(), 'many');
  await refused(page, writes, 'Correct or empty this field first');
  // Nothing is left to correct once the rule asks for something else.
  await choose(page, 'targeting.rules[0].op', 'Has any value');
  assert.deepEqual(JSON.parse(await save(page)).targeting, { rules: [{ attribute: 'points', op: 'is_set' }] });
});

// ---- Colors and dates -----------------------------------------------------

test('the color picker writes hex and keeps #AARRGGBB', async (t) => {
  const path = 'variants[0].content.backgroundColor';
  const { page } = await edit(t, [sampleMessage()]);
  const pick = async (color: string) => {
    await page.getByRole('button', { name: 'Pick Button color' }).click();
    await page.getByRole('button', { name: color }).click();
    await page.getByRole('button', { name: 'Use this color' }).click();
  };
  await pick('#D32F2F');
  assert.equal(await box(page, path).inputValue(), '#D32F2F');
  assert(await isFocusedIn(page, path), 'the focus goes back to the field');
  await type(page, path, '#80D32F2F');
  await pick('#000000');
  assert.equal(await box(page, path).inputValue(), '#80000000');
  await page.getByRole('button', { name: 'Pick Button color' }).click();
  await page.getByRole('slider', { name: 'Opacity' }).fill('255');
  await page.getByRole('button', { name: 'Use this color' }).click();
  assert.equal(JSON.parse(await save(page)).variants[0].content.backgroundColor, '#FF000000');
});

test('dates: a day starts at 00:00, an end at 23:59, written in UTC; stored text stays until changed', async (t) => {
  const stored = '2026-01-31T09:00:00.000Z';
  const { page, writes } = await edit(t, [sampleMessage({ endAt: stored })], { timezoneId: 'Asia/Jakarta', locale: 'en-US' });
  assert.equal(await box(page, 'endAt').inputValue(), '2026-01-31');
  assert.equal(await page.getByLabel('Time of End').inputValue(), '16:00');
  await at(page, 'endAt').getByText('2026-01-31 16:00').waitFor();
  // The order of day and month in the box follows the language of the computer, so the day is filled in.
  await box(page, 'startAt').fill('2026-01-30');
  assert.equal(await page.getByLabel('Time of Start').inputValue(), '00:00');
  assert.equal((await current(page)).startAt, '2026-01-29T17:00:00Z');
  assert.equal((await current(page)).endAt, stored, 'untouched');
  await page.getByRole('button', { name: 'Clear End' }).click();
  await box(page, 'endAt').fill('2026-02-01');
  assert.equal(await page.getByLabel('Time of End').inputValue(), '23:59');
  // Half a date cannot be saved.
  await box(page, 'startAt').focus();
  await page.keyboard.press('Backspace');
  await page.getByText('Not a complete date').waitFor();
  await refused(page, writes, 'Correct or empty this field first: "Start"');
  await page.getByRole('button', { name: 'Clear Start' }).click();
  await box(page, 'startAt').fill('2026-01-30');
  const saved = JSON.parse(await save(page));
  assert.equal(saved.startAt, '2026-01-29T17:00:00Z');
  assert.equal(saved.endAt, '2026-02-01T16:59:00Z');
});

// ---- Problems -------------------------------------------------------------

test('a problem leads to its field', async (t) => {
  const { page } = await edit(t, [sampleMessage({ variants: [{ content: { title: 'One' } }, { content: { title: 'Two', style: { imageHeight: 'tall' } } }] })]);
  await page.getByText(/would skip this message/).waitFor();
  await page.getByRole('button', { name: /^Problem Variant 2, look: image height\./ }).click();
  const field = box(page, 'variants[1].content.style.imageHeight');
  assert(await field.evaluate((input) => input === document.activeElement));
  assert(await field.isVisible());
  const { top, bottom } = await field.evaluate((input) => input.getBoundingClientRect().toJSON());
  assert(top >= 0 && bottom <= 900, `${top} ${bottom}`);
});

test('a link that could run code is an error that says what to do', async (t) => {
  const { page } = await edit(t, [sampleMessage({ variants: [{ content: { title: 'Hello', primaryCta: { label: 'Open', action: 'deep_link', url: '/sale' } } }] })]);
  const url = 'variants[0].content.primaryCta.url';
  await type(page, url, ' JavaScript:alert(1)');
  await at(page, url).getByText('Apps refuse an address that starts with javascript:').waitFor();
  await at(page, url).getByText('such as /sale, or your app\'s own address, such as myapp://sale.').waitFor();
  await page.getByText(/^Apps would skip this message, or refuse what it asks for: 1 problem\./).waitFor();
  assert.equal(await box(page, url).getAttribute('aria-invalid'), 'true');
  await type(page, url, 'myapp://sale');
  await page.getByText(/refuse what it asks for/).waitFor({ state: 'detached' });
  assert.equal(JSON.parse(await save(page)).variants[0].content.primaryCta.url, 'myapp://sale');
});

test('needs an id of its own to save', async (t) => {
  const { page, writes } = await edit(t, [sampleMessage(), sampleMessage({ id: 'b' })]);
  for (const id of ['', 'b']) {
    await type(page, 'id', id);
    await refused(page, writes, 'Not saved. The message needs an id of its own.');
  }
  await type(page, 'id', 'c');
  assert.equal(JSON.parse(await save(page)).id, 'c');
});

test('an id of dots cannot be opened on the web', async (t) => {
  const { page, writes } = await edit(t, [sampleMessage()]);
  for (const id of ['.', '..']) {
    await type(page, 'id', id);
    await at(page, 'id').getByText('web addresses leave').waitFor();
    await refused(page, writes, 'Not saved. An id cannot be');
  }
  await type(page, 'id', '...');
  assert.equal(JSON.parse(await save(page)).id, '...');
});

test('warns about an id that phones may remember', async (t) => {
  const staging = '/api/apps/shop/envs/staging';
  await dashboard.fill(staging, [sampleMessage(), sampleMessage({ id: 'old_sale' })]);
  await dashboard.publish(staging);
  await dashboard.fill(staging, [sampleMessage()]);
  const page = await openPage(t, dashboard, '#/shop/staging/messages/a');
  await type(page, 'id', 'old_sale');
  await at(page, 'id').getByText('used before').waitFor();
  assert.equal(await page.getByText(/would skip this message/).count(), 0);
  await page.getByRole('button', { name: 'Save draft' }).click();
  await page.waitForURL(/staging\/messages$/);
});

test('the summary of problems never moves the field people type in', async (t) => {
  const { page } = await edit(t, [sampleMessage({ id: 'a' }), sampleMessage({ id: 'b' })]);
  const topOf = (path: string) => box(page, path).evaluate((input) => input.getBoundingClientRect().top);
  // At the top of the page, where scrolling cannot make up for it.
  await type(page, 'id', 'b');
  let before = await topOf('id');
  await page.waitForTimeout(250);
  await page.getByText('Another message already has this id').first().waitFor();
  assert(Math.abs(await topOf('id') - before) < 1, 'a problem appeared');
  // Going away at the very top, where the page cannot scroll back.
  await page.evaluate(() => scrollTo(0, 0));
  before = await topOf('id');
  await page.keyboard.type('c');
  await page.waitForTimeout(250);
  assert.equal(await page.getByText('Another message already has this id').count(), 0);
  assert(Math.abs(await topOf('id') - before) < 1, 'the problem went away');
  // Leaving the form gives the room back.
  const kept = await page.locator('.editor-summary').evaluate((summary) => summary.getBoundingClientRect().height);
  await page.getByRole('button', { name: 'Save draft' }).focus();
  await page.waitForFunction((kept) => document.querySelector('.editor-summary')!.getBoundingClientRect().height < kept, kept);
  // Further down.
  await box(page, 'trigger.delayMs').scrollIntoViewIfNeeded();
  await page.mouse.wheel(0, 200);
  await type(page, 'trigger.delayMs', '-5');
  before = await topOf('trigger.delayMs');
  await page.waitForTimeout(250);
  await page.locator('.editor-summary').getByText(/wait first/).waitFor();
  assert(Math.abs(await topOf('trigger.delayMs') - before) < 1, 'a problem appeared');
  await type(page, 'trigger.delayMs', '5');
  await page.waitForTimeout(250);
  assert.equal(await page.locator('.editor-summary').getByText(/wait first/).count(), 0);
  assert(Math.abs(await topOf('trigger.delayMs') - before) < 1, 'the problem went away');
});

test('a key press draws only its own field again', async (t) => {
  // React tells developer tools about every commit; this stands in for them and notes what was drawn.
  const { page } = await edit(t, [JSON.parse(readFileSync(`${samples}/valid/every-field.json`, 'utf8')).messages[0]], {});
  await page.addInitScript(() => {
    let seen = new WeakSet<object>();
    const drawn: string[] = [];
    Object.assign(window, { drawn });
    (window as any).__REACT_DEVTOOLS_GLOBAL_HOOK__ = {
      isDisabled: false, supportsFiber: true, renderers: new Map(), inject: () => 1, onCommitFiberUnmount() {}, onPostCommitFiberRoot() {}, checkDCE() {},
      onCommitFiberRoot(_: number, root: any) {
        const now = new WeakSet<object>();
        const walk = (fiber: any) => {
          for (; fiber; fiber = fiber.sibling) {
            now.add(fiber);
            // A component that ran in this commit: a new fiber with the flag for work done.
            if ([0, 1, 11, 14, 15].includes(fiber.tag) && !seen.has(fiber) && fiber.flags & 1) {
              let host = fiber.child;
              while (host && host.tag !== 5) host = host.child;
              // A part that draws nothing of its own is placed by what is around it.
              for (host ??= fiber.return; host && host.tag !== 5; ) host = host.return;
              const element: Element | undefined = host?.stateNode;
              if (!element?.closest('.preview')) drawn.push(element?.closest('[data-path]')?.getAttribute('data-path') ?? element?.className ?? 'nothing');
            }
            walk(fiber.child);
          }
        };
        walk(root.current);
        seen = now;
      },
    };
  });
  await page.reload();
  const title = box(page, 'variants[0].content.title');
  await title.click();
  await page.waitForTimeout(300);
  await page.evaluate(() => ((window as any).drawn.length = 0));
  await title.pressSequentially('abc', { delay: 20 });
  const drawn = () => page.evaluate((): string[] => [...new Set((window as any).drawn as string[])]);
  assert.deepEqual(await drawn(), ['variants[0].content.title']);
  // The checks after the pause draw nothing whose problems stay the same.
  await page.waitForTimeout(250);
  assert.deepEqual(await drawn(), ['variants[0].content.title']);
});

test('every field of the package has its box', async (t) => {
  const every = JSON.parse(readFileSync(`${samples}/valid/every-field.json`, 'utf8')).messages[0];
  const { page } = await edit(t, [every]);
  for (const part of PARTS) await togglePart(page, part);
  const shown = new Set(await page.locator('.editor-form [data-path]').evaluateAll((places) => places.map((place) => place.getAttribute('data-path'))));
  const leaves = (info: FieldInfo, path: Path): string[] => info.type === 'object' || info.type === 'objects'
    ? Object.entries(info.fields!).flatMap(([name, field]) => leaves(field, [...path, ...(info.type === 'objects' ? [0] : []), name]))
    : [pathText(path)];
  assert.deepEqual(leaves(messageFields(), []).filter((path) => !shown.has(path)), []);
});

// ---- Variants -------------------------------------------------------------

test('adds, duplicates and deletes variants', async (t) => {
  const { page } = await edit(t, [sampleMessage()]);
  await page.getByRole('button', { name: 'Variant 1 · 100%' }).waitFor();
  await page.getByRole('button', { name: 'Duplicate' }).click();
  await type(page, 'variants[1].content.title', 'Second');
  await page.getByRole('button', { name: 'Variant 2 · 50%' }).waitFor();
  await type(page, 'variants[1].weight', '150');
  await page.getByRole('button', { name: 'Variant 1 · 25%' }).click();
  assert.equal(await box(page, 'variants[0].content.title').inputValue(), 'Hello');
  await page.getByRole('button', { name: 'Add variant' }).click();
  await box(page, 'variants[2].content.title').waitFor();
  await page.getByRole('button', { name: 'Variant 1 · 20%' }).click();
  await page.getByRole('button', { name: 'Delete variant' }).click();
  await page.getByRole('button', { name: 'Keep it' }).click();
  await page.getByRole('button', { name: 'Delete variant' }).click();
  await page.getByRole('button', { name: 'Delete', exact: true }).click();
  assert.equal(await box(page, 'variants[0].content.title').inputValue(), 'Second');
  const { variants } = JSON.parse(await save(page));
  assert.equal(variants.length, 2);
  assert.equal(variants[0].content.title, 'Second');
});

test('a message without variants gets its first one', async (t) => {
  for (const variants of [[], 'none', null]) {
    const { page } = await edit(t, [{ id: 'a', variants }]);
    await page.getByRole('button', { name: 'Add variant' }).click();
    await type(page, 'variants[0].content.title', 'Hi');
    assert.deepEqual(JSON.parse(await save(page)).variants, [{ content: { title: 'Hi' } }]);
  }
});

test('buttons are added, and the look of a missing one says so', async (t) => {
  const { page } = await edit(t, [sampleMessage()]);
  await togglePart(page, 'Second button');
  await page.getByText('Add this button first, see above.').waitFor();
  await page.getByRole('button', { name: 'Add the second button' }).click();
  // The keyboard goes on in the new button.
  await page.keyboard.type('Later');
  await choose(page, 'variants[0].content.secondaryCta.action', 'Opens a web page');
  await type(page, 'variants[0].content.secondaryCta.url', 'https://example.com');
  await choose(page, 'variants[0].content.secondaryCta.action', 'Closes the message');
  await at(page, 'variants[0].content.secondaryCta.url').getByText('Not used: this button only closes the message.').waitFor();
  await page.getByRole('button', { name: 'Remove the first button' }).click();
  const { content } = JSON.parse(await save(page)).variants[0];
  assert.deepEqual(content, { title: 'Hello', secondaryCta: { label: 'Later', action: 'close', url: 'https://example.com' } });
});

// ---- JSON -----------------------------------------------------------------

test('JSON is applied only when it is valid', async (t) => {
  const { page, writes } = await edit(t, [sampleMessage()]);
  await togglePart(page, ADVANCED);
  const raw = page.getByLabel('Message as JSON');
  await raw.fill('{"id": "a",\n oops}');
  await page.getByRole('button', { name: 'Apply JSON' }).click();
  await page.getByText('This is not valid JSON near line 2: Unexpected character. Nothing was changed.').waitFor();
  await refused(page, writes, 'apply or undo');
  await raw.fill('{"id": "a",\n\n "b": "c');
  await page.getByRole('button', { name: 'Apply JSON' }).click();
  await page.getByText('near line 3: Unterminated string').waitFor();
  await raw.fill('[1]');
  await page.getByRole('button', { name: 'Apply JSON' }).click();
  await page.getByText('A message starts with { and ends with }.').waitFor();
  await raw.fill('{"x":1,"id":"a","variants":[{"content":{"title":"Raw"}}]}');
  await page.getByRole('button', { name: 'Apply JSON' }).click();
  assert.equal(await box(page, 'variants[0].content.title').inputValue(), 'Raw');
  assert.equal(await page.getByRole('button', { name: 'Apply JSON' }).isDisabled(), true);
  await type(page, 'variants[0].content.title', 'Form');
  assert.equal(await save(page), '{"x":1,"id":"a","variants":[{"content":{"title":"Form"}}]}');
});

test('applying JSON asks before it drops changes in the form, and Undo goes back', async (t) => {
  const { page } = await edit(t, [sampleMessage()]);
  const title = 'variants[0].content.title';
  await togglePart(page, ADVANCED);
  const raw = page.getByLabel('Message as JSON');
  const editBoth = async (inForm: () => Promise<void>) => {
    await raw.fill('{"id":"a","variants":[{"content":{"title":"Raw"}}]}');
    await inForm();
    await page.getByRole('button', { name: 'Apply JSON' }).click();
    await page.getByRole('heading', { name: 'Replace your changes in the form?' }).waitFor();
  };
  await editBoth(() => type(page, title, 'Form'));
  await page.getByRole('button', { name: 'Keep my changes' }).click();
  assert.match(await raw.inputValue(), /Raw/);
  await page.getByRole('button', { name: 'Undo JSON changes' }).click();
  assert.match(await raw.inputValue(), /"title": "Form"/);
  await editBoth(async () => {
    await type(page, title, 'Form 2');
    await type(page, 'trigger.delayMs', '5 000');
  });
  await page.getByRole('button', { name: 'Replace them' }).click();
  assert.equal(await box(page, title).inputValue(), 'Raw');
  assert.equal(await box(page, 'trigger.delayMs').inputValue(), '');
  assert.equal(JSON.parse(await save(page)).variants[0].content.title, 'Raw');
});

test('JSON that would change by reading it is refused', async (t) => {
  const { page, writes } = await edit(t, [sampleMessage()]);
  await togglePart(page, ADVANCED);
  for (const [text, problem] of [['{"id": "a",\n "id": "b"}', 'The key "id" on line 2 is used twice'], [`{"id": "a",\n\n "n": ${'1'.repeat(30)}}`, 'on line 3 has more digits']] as const) {
    await page.getByLabel('Message as JSON').fill(text);
    await page.getByRole('button', { name: 'Apply JSON' }).click();
    await page.getByText(problem).waitFor();
  }
  await refused(page, writes, 'apply or undo');
});

// ---- Saving and leaving ---------------------------------------------------

for (const key of ['Control', 'Meta']) {
  test(`${key}+S saves once, blocks input while saving, and never opens the browser's own save`, async (t) => {
    const { page } = await edit(t, [sampleMessage()]);
    await page.evaluate(() => addEventListener('keydown', (event) => event.key === 's' && ((window as any).prevented ??= []).push(event.defaultPrevented)));
    let release!: () => void;
    const held = new Promise<void>((resolve) => (release = resolve));
    let puts = 0;
    await page.route('**/draft/messages/**', async (route) => {
      if (route.request().method() === 'PUT') (puts++, await held);
      await route.fallback();
    });
    const title = box(page, 'variants[0].content.title');
    await title.click();
    await page.keyboard.down(key);
    await page.keyboard.press('s');
    await page.keyboard.press('s');
    await page.keyboard.up(key);
    await page.getByRole('button', { name: 'Saving…' }).waitFor();
    assert(await page.getByRole('button', { name: 'Saving…' }).isDisabled());
    await page.keyboard.type('zz');
    assert.equal(await title.inputValue(), 'Hello', 'the form takes no input while saving');
    release();
    await page.waitForURL(LIST);
    assert.equal(puts, 1);
    assert.deepEqual(await page.evaluate(() => (window as any).prevented), [true, true]);
  });
}

test('a failed save keeps the changes and says why', async (t) => {
  const { page } = await edit(t, [sampleMessage()]);
  await type(page, 'variants[0].content.title', 'Changed');
  await page.route('**/draft/messages/**', (route) => route.fulfill({ status: 500, contentType: 'application/json', body: '{"error":{"code":"internal","message":"The server is away."}}' }));
  await page.keyboard.press('ControlOrMeta+s');
  await page.getByText('Not saved. The server is away.').waitFor();
  assert(await isFocusedIn(page, 'variants[0].content.title'), 'the focus came back');
  await page.unrouteAll();
  assert.equal(JSON.parse(await save(page)).variants[0].content.title, 'Changed');
});

test('saving over a newer version, or a deleted one, needs a second save', async (t) => {
  const { page } = await edit(t, [sampleMessage()]);
  await type(page, 'variants[0].content.title', 'Mine');
  const theirs = await dashboard.api('GET', `${env}/draft`);
  await dashboard.api('PUT', `${env}/draft/messages/a`, { rev: theirs.messages[0].rev, json: sampleMessage({ variants: [{ content: { title: 'Theirs' } }] }) });
  await page.getByRole('button', { name: 'Save draft' }).click();
  await page.getByText('Somebody else saved this message while you were editing. Your changes are still here. Save again to replace theirs, or cancel to keep theirs.').waitFor();
  const now = await dashboard.api('GET', `${env}/draft`);
  await dashboard.api('DELETE', `${env}/draft/messages/a?rev=${now.messages[0].rev}`);
  await page.getByRole('button', { name: 'Save draft' }).click();
  await page.getByText('Somebody deleted or renamed this message while you were editing. Your changes are still here. Save again to add it as a new message.').waitFor();
  await save(page);
  const { messages } = await dashboard.api('GET', `${env}/draft`);
  assert.equal(messages[0].json.variants[0].content.title, 'Mine');
});

test('a login that ends keeps unsaved edits', async (t) => {
  const { page } = await edit(t, [sampleMessage()]);
  await type(page, 'variants[0].content.title', 'New');
  await page.route('**/draft/messages/**', (route) => route.fulfill({ status: 401, contentType: 'application/json', body: '{"error":{"code":"login_required","message":"Log in first."}}' }));
  await page.getByRole('button', { name: 'Save draft' }).click();
  await page.getByText('You were logged out').waitFor();
  // Below the login screen, Ctrl+S saves nothing.
  await page.keyboard.press('ControlOrMeta+s');
  await page.unrouteAll();
  await page.getByLabel('User name').fill(account.username);
  await page.getByLabel('Password').fill(account.password);
  await page.keyboard.press('Enter');
  await page.getByText('Not saved. Your login had ended. Save again.').waitFor();
  assert.equal(await box(page, 'variants[0].content.title').inputValue(), 'New');
  assert.equal(JSON.parse(await save(page)).variants[0].content.title, 'New');
});

test('leaving asks only when something changed', async (t) => {
  const { page, writes } = await edit(t, [sampleMessage()]);
  await page.getByRole('button', { name: 'Cancel' }).click();
  await page.waitForURL(LIST);
  await page.goto(`${dashboard.url}/#/shop/production/messages/a`);
  await page.goBack();
  await page.waitForURL(LIST);

  await page.goto(`${dashboard.url}/#/shop/production/messages/a`);
  await type(page, 'variants[0].content.title', 'Changed');
  await page.getByRole('button', { name: 'Cancel' }).click();
  await page.getByText('Your changes to this message will be lost.').waitFor();
  await page.getByRole('button', { name: 'Stay' }).click();
  await page.goBack();
  await page.getByText('You changed this message and did not save it. Leaving drops those changes.').waitFor();
  await page.getByRole('button', { name: 'Stay' }).click();
  assert.equal(await box(page, 'variants[0].content.title').inputValue(), 'Changed');
  await page.getByRole('link', { name: 'History' }).click();
  await page.getByRole('button', { name: 'Leave without saving' }).click();
  await page.waitForURL(/history$/);
  assert.deepEqual(writes, []);
});

test('a newer copy from the server replaces an unchanged one', async (t) => {
  const { page } = await edit(t, [sampleMessage()]);
  await page.getByRole('link', { name: 'History' }).click();
  await page.waitForURL(/history$/);
  const { messages } = await dashboard.api('GET', `${env}/draft`);
  await dashboard.api('PUT', `${env}/draft/messages/a`, { rev: messages[0].rev, json: sampleMessage({ variants: [{ content: { title: 'Theirs' } }] }) });
  await page.goBack();
  await page.waitForFunction(() => document.querySelector<HTMLTextAreaElement>('[data-path="variants[0].content.title"] textarea')?.value === 'Theirs');
  assert.equal(await page.getByText('Not saved').count(), 0);
});

test('a newer copy from the server never replaces changes here', async (t) => {
  const { page } = await edit(t, [sampleMessage()]);
  await page.getByRole('link', { name: 'History' }).click();
  await page.waitForURL(/history$/);
  const { messages } = await dashboard.api('GET', `${env}/draft`);
  await dashboard.api('PUT', `${env}/draft/messages/a`, { rev: messages[0].rev, json: sampleMessage({ variants: [{ content: { title: 'Theirs' } }] }) });
  // The drafts load again in the background while people already type.
  let release!: () => void;
  const held = new Promise<void>((resolve) => (release = resolve));
  await page.route('**/envs/production/draft', async (route) => (await held, route.fallback()));
  await page.goBack();
  await type(page, 'variants[0].content.title', 'Mine');
  const loaded = page.waitForResponse((response) => response.url().endsWith('/draft'));
  release();
  await loaded;
  await page.waitForTimeout(100);
  assert.equal(await box(page, 'variants[0].content.title').inputValue(), 'Mine');
  await page.getByRole('button', { name: 'Save draft' }).click();
  await page.getByText('Somebody else saved this message while you were editing.').waitFor();
});

test('a new message starts from a layout', async (t) => {
  await dashboard.fill(env, [sampleMessage({ id: 'new-message' })]);
  const page = await openPage(t, dashboard, '#/shop/production/messages/new');
  await page.getByText('How should it look? You can change this later.').waitFor();
  await page.getByRole('link', { name: /Sheet at the bottom/ }).click();
  assert.equal(await box(page, 'id').inputValue(), 'new-message-2');
  assert.equal(await box(page, 'layout').locator('option:checked').textContent(), 'Sheet at the bottom');
  const saved = JSON.parse(await save(page));
  assert.equal(saved.layout, 'bottom_sheet');
  const { messages } = await dashboard.api('GET', `${env}/draft`);
  assert.deepEqual(messages.map((message: { id: string }) => message.id), ['new-message', 'new-message-2']);
});

test('a message called "new" can be opened', async (t) => {
  await dashboard.fill(env, [sampleMessage({ id: 'new' })]);
  const page = await openPage(t, dashboard, '#/shop/production/messages/new?id=');
  assert.equal(await box(page, 'id').inputValue(), 'new');
});

// ---- Layout, keyboard and names -------------------------------------------

test('the phone and the pages at the left share the room', async (t) => {
  const { page } = await edit(t, [sampleMessage()], { viewport: { width: 1100, height: 800 } });
  await page.getByRole('button', { name: 'Open the menu' }).waitFor();
  assert.equal(await page.locator('.side').isVisible(), false);
  assert.equal(await page.getByRole('button', { name: 'Show preview' }).isVisible(), false);
  await page.setViewportSize({ width: 1400, height: 800 });
  assert(await page.locator('.side').isVisible());
  await page.setViewportSize({ width: 900, height: 800 });
  await page.getByRole('button', { name: 'Show preview' }).click();
  await page.locator('.preview[data-place="over"]').waitFor();
});

for (const width of [360, 1280]) {
  test(`fits ${width} px with every part open`, async (t) => {
    const every = JSON.parse(readFileSync(`${samples}/valid/every-field.json`, 'utf8')).messages[0];
    for (const message of [every, sampleMessage({ layout: 'image_only_modal', enabled: 3, id: 'x' })]) {
      const { page } = await edit(t, [message], { viewport: { width, height: 740 } });
      for (const part of PARTS) await togglePart(page, part);
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), width, message.id);
      assert(await page.getByRole('button', { name: 'Save draft' }).isVisible());
      assert(await page.getByRole('button', { name: 'Cancel' }).isVisible());
      // Every box and button has a name.
      const nameless = await page.locator('.editor-main').evaluate((editor) => [...editor.querySelectorAll('input, select, textarea, button')]
        .filter((element) => !((element as HTMLInputElement).labels?.length || element.getAttribute('aria-label') || element.textContent!.trim()))
        .map((element) => element.outerHTML));
      assert.deepEqual(nameless, []);
      await page.context().close();
    }
  });
}

test('Tab goes from the form to its own buttons', async (t) => {
  const { page } = await edit(t, [sampleMessage()]);
  await box(page, 'id').click();
  for (let i = 0; i < 200; i++) {
    await page.keyboard.press('Tab');
    const focused = await page.evaluate(() => document.activeElement?.textContent);
    if (focused === 'Save draft') return;
  }
  assert.fail('Save was never reached.');
});
