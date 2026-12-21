// "Who sees it" in real Chrome against the real server. Build first, see harness.ts.
import assert from 'node:assert/strict';
import { after, before, test, type TestContext } from 'node:test';
import type { Page } from 'playwright-core';
import { openPage, startDashboard } from './harness.ts';

let dashboard: Awaited<ReturnType<typeof startDashboard>>;
let env: string;
before(async () => {
  dashboard = await startDashboard();
  env = await dashboard.shop();
});
after(() => dashboard.stop());

const MESSAGES = [
  { id: 'ios_only', targeting: { platforms: ['ios'], roles: ['admin', 'editor'] }, variants: [{ content: { title: 'For iPhones' } }] },
  { id: 'welcome', frequency: { maxImpressions: 2 }, variants: [{ content: { title: 'Hello A' } }, { content: { title: 'Hello B' } }] },
  { id: 'welcome_again', variants: [{ content: { title: 'Hello again' } }] },
  { id: 'sale_screen', trigger: { type: 'on_route', routePath: '/sale' }, startAt: '2026-05-01T00:00:00Z', variants: [{ content: { title: 'Sale' } }] },
  { id: 'gold_order', trigger: { type: 'on_event', eventName: 'order_done', eventParamsMatch: { items: 3 } }, variants: [{ content: { title: 'Thank you' } }] },
  { id: 'broken', layout: 'popup' },
];

async function open(t: TestContext, list: unknown[] = MESSAGES, options: Parameters<typeof openPage>[3] = {}) {
  await dashboard.fill(env, list);
  const page = await openPage(t, dashboard, '#/shop/production/check', options);
  await page.locator('.check-headline').waitFor();
  return page;
}
const sees = (page: Page, id: string) => page.getByRole('heading', { name: `This person sees "${id}".` }).waitFor();
const seesNothing = (page: Page) => page.getByRole('heading', { name: 'This person sees no message.' }).waitFor();
const mustCorrect = (page: Page) => page.getByRole('heading', { name: 'Correct the marked field first.' }).waitFor();
const box = (page: Page, label: string) => page.getByLabel(label, { exact: true });
/** Empties the box with keys, types `text` and presses Enter. */
async function type(page: Page, label: string, text: string) {
  const field = box(page, label);
  await field.click();
  await field.press('ControlOrMeta+a');
  await field.press('Backspace');
  await field.pressSequentially(text);
  await field.press('Enter');
}
const onEvent = (page: Page) => page.getByLabel('The app reports an event').check();

test('says what shows, what comes later, and why not', async (t) => {
  const page = await open(t);
  await sees(page, 'welcome');
  await page.getByText(/of 2: "Hello /).waitFor();
  await page.getByRole('heading', { name: 'Would fit too, but come later in the list' }).waitFor();
  await page.getByText('Only the first message that fits gets its turn.').waitFor();
  await page.getByText('Hello again', { exact: true }).waitFor();
  await page.getByRole('heading', { name: 'Do not show, and why' }).waitFor();
  await page.getByText('Only for ios; this person uses android.').waitFor();
  await page.getByText(/^Apps skip it because of "Layout"/).waitFor();
});

test('asks for what your own rules compare', async (t) => {
  const page = await open(t, [{
    id: 'regulars',
    targeting: { rules: [{ attribute: 'plan', values: ['gold', 'silver'] }, { attribute: 'points', op: 'at_least', values: ['100'] }] },
    variants: [{ content: { title: 'Hello' } }],
  }]);
  await seesNothing(page);
  await page.getByText('What your own rules ask for:').waitFor();
  await page.getByRole('button', { name: 'silver', exact: true }).click();
  await page.getByText('Only when "points" is at least 100; this person has none.').waitFor();
  await type(page, 'points', '120');
  await sees(page, 'regulars');
  await page.getByRole('button', { name: 'Remove silver' }).click();
  await seesNothing(page);
});

test('follows every change of the person', async (t) => {
  const page = await open(t);
  await type(page, 'Phone system', 'ios');
  await page.getByText('Only for the role admin or editor; this person has no role.').waitFor();
  await sees(page, 'welcome');
  await page.getByRole('button', { name: 'editor', exact: true }).click();
  await sees(page, 'ios_only');
  await page.getByRole('button', { name: 'Remove editor' }).click();
  await sees(page, 'welcome');
  await type(page, 'Roles', 'admin');
  await sees(page, 'ios_only');
});

test('a role may hold a comma', async (t) => {
  const page = await open(t, [{ ...MESSAGES[2], targeting: { roles: ['Sales, EU'] } }]);
  await seesNothing(page);
  await page.getByRole('button', { name: 'Sales, EU', exact: true }).click();
  await sees(page, 'welcome_again');
});

test('the boxes offer the values the messages use', async (t) => {
  const page = await open(t);
  const offered = (label: string) => box(page, label).evaluate((input: HTMLInputElement) => [...(input.list?.options ?? [])].map((option) => option.value));
  assert.deepEqual(await offered('Phone system'), ['android', 'ios']);
  assert.deepEqual(await offered('User id'), []);
  await page.getByLabel('A screen opens').check();
  assert.deepEqual(await offered('Screen path'), ['/sale']);
  await onEvent(page);
  assert.deepEqual(await offered('Event name'), ['order_done']);
  await page.getByRole('button', { name: 'Add event detail' }).click();
  assert.deepEqual(await offered('Detail name'), ['items']);
});

test('a detail of an event matters only for an event', async (t) => {
  const page = await open(t);
  await onEvent(page);
  await page.getByRole('button', { name: 'Add event detail' }).click();
  await box(page, 'Kind of value').selectOption('Number');
  await mustCorrect(page);
  await page.getByLabel('The app starts').check();
  await sees(page, 'welcome');
  await onEvent(page);
  await mustCorrect(page);
});

test('says that an image without an address shows nothing', async (t) => {
  const page = await open(t, [{ id: 'pic', layout: 'image_only_modal', variants: [{ content: {} }] }, MESSAGES[2]]);
  await sees(page, 'welcome_again');
  await page.getByText(/^It only shows an image, and it has none\./).waitFor();
});

test('Enter keeps what was typed', async (t) => {
  const page = await open(t);
  for (const platform of ['ios', 'io', 'web']) {
    await type(page, 'Phone system', platform);
    assert.equal(await box(page, 'Phone system').inputValue(), platform);
  }
});

test('a screen at a date and time of its own', async (t) => {
  const page = await open(t, MESSAGES, { timezoneId: 'Asia/Jakarta', locale: 'en-US' });
  await page.getByLabel('A screen opens').check();
  await seesNothing(page);
  await type(page, 'Screen path', '/sale');
  await page.getByText('Empty means now. Uses the time zone of this browser (UTC+7).').waitFor();
  // The order of day and month in the box follows the language of the computer, so the day is filled in.
  await box(page, 'Date and time').fill('2026-06-01');
  assert.equal(await box(page, 'Time').inputValue(), '00:00', 'a day alone starts at its beginning');
  await box(page, 'Time').focus();
  await page.keyboard.type('1000A');
  assert.equal(await box(page, 'Time').inputValue(), '10:00');
  await sees(page, 'sale_screen');
  await page.getByText('It has one variant: "Sale".').waitFor();

  await box(page, 'Date and time').fill('2026-04-01');
  await page.getByText(/^It has not started yet\. It starts on 1 May 2026, 07:00/).waitFor();

  // Half a date.
  await box(page, 'Date and time').focus();
  await page.keyboard.press('Backspace');
  await page.getByText('Fill in the whole date, or clear it.').waitFor();
  await mustCorrect(page);
  await page.getByRole('button', { name: 'Clear Date and time' }).click();
  assert.deepEqual([await box(page, 'Date and time').inputValue(), await box(page, 'Time').inputValue()], ['', '']);
  assert.equal(await box(page, 'Date and time').evaluate((input) => input === document.activeElement), true);
  // Now, which is after the start of the sale.
  await sees(page, 'sale_screen');
});

test('an event with details', async (t) => {
  const page = await open(t);
  await onEvent(page);
  await type(page, 'Event name', 'order_done');
  await page.getByText('Only shows when "items" is the number 3; this event has no "items".').waitFor();

  await page.getByRole('button', { name: 'Add event detail' }).click();
  await type(page, 'Detail name', 'items');
  await type(page, 'Value', '3');
  await page.getByText('Only shows when "items" is the number 3; this event has "3".').waitFor();

  await box(page, 'Kind of value').selectOption('Number');
  await sees(page, 'gold_order');

  await type(page, 'Value', 'three');
  await page.getByText('Write a number, such as 5 or 2.5.').waitFor();
  await mustCorrect(page);

  await box(page, 'Kind of value').selectOption('True or false');
  await page.getByText('Value: true').click();
  await page.getByText(/this event has false\.$/).waitFor();

  await page.getByRole('button', { name: 'Remove this event detail' }).click();
  assert.equal(await box(page, 'Detail name').count(), 0);
  await page.getByText(/this event has no "items"/).waitFor();
});

test('what this person saw before', async (t) => {
  const page = await open(t);
  await page.getByRole('button', { name: /^This person's history/ }).click();
  await type(page, 'Times welcome was shown', '1');
  await sees(page, 'welcome');
  await page.getByText('It has 2 variants. The phone keeps the variant this person saw first.').waitFor();
  await type(page, 'Times welcome was shown', '2');
  await sees(page, 'welcome_again');
  await page.getByText('It may show 2 times; this person has seen it 2 times.').waitFor();
  await type(page, 'Times welcome_again was shown', '-1');
  await page.getByText('Write 0 or a whole number.').waitFor();
  await page.getByRole('checkbox', { name: 'welcome_again was closed without tapping a button' }).check();
  await seesNothing(page);
});

test('works with the keyboard alone', async (t) => {
  const page = await open(t);
  await page.getByLabel('The app starts').focus();
  await page.keyboard.press('ArrowDown');
  assert.equal(await page.getByLabel('A screen opens').isChecked(), true);
  await page.keyboard.press('Tab');
  assert.equal(await box(page, 'Screen path').evaluate((input) => input === document.activeElement), true);
  await page.keyboard.type('/sale');
  await page.keyboard.press('Enter');
  assert.equal(await box(page, 'Screen path').inputValue(), '/sale');
  await sees(page, 'sale_screen');
  const history = page.getByRole('button', { name: /^This person's history/ });
  await history.focus();
  await page.keyboard.press('Enter');
  assert.equal(await history.getAttribute('aria-expanded'), 'true');
});

test('asks once typing pauses, and drops an answer that comes after a newer question', async (t) => {
  const page = await open(t);
  await sees(page, 'welcome');
  await page.evaluate(() => {
    const rules = globalThis.iamRules!;
    const real = rules.audience;
    Object.assign(globalThis, { asked: 0 });
    rules.audience = (question) => (((globalThis as unknown as { asked: number }).asked += 1), real(question));
  });
  const asked = () => page.evaluate(() => (globalThis as unknown as { asked: number }).asked);
  const platform = box(page, 'Phone system');
  await platform.click();
  await platform.press('ControlOrMeta+a');
  await platform.pressSequentially('ios', { delay: 40 });
  await page.waitForTimeout(400);
  assert.equal(await asked(), 1);
  await page.getByRole('button', { name: 'admin', exact: true }).click();
  await sees(page, 'ios_only');

  // The first answer comes late; by then a newer question has been answered.
  await page.evaluate(() => {
    const rules = globalThis.iamRules!;
    const real = rules.audience;
    let isFirst = true;
    rules.audience = async (question) => {
      const answer = await real(question);
      if (isFirst) await new Promise((resolve) => setTimeout(resolve, 700));
      isFirst = false;
      return answer;
    };
  });
  await type(page, 'Phone system', 'web');
  await page.waitForTimeout(300);
  await type(page, 'Phone system', 'ios');
  await page.waitForTimeout(1000);
  await sees(page, 'ios_only');
});

test('texts of messages stay text', async (t) => {
  const html = '<img src=x onerror=alert(1)>';
  const page = await open(t, [{ id: 'html', trigger: { type: 'on_route', routePath: html }, targeting: { rules: [{ attribute: '<b>plan</b>', values: ['<i>gold</i>'] }] }, variants: [{ content: { title: html } }] }]);
  await page.getByText(html, { exact: true }).waitFor();
  await box(page, '<b>plan</b>').waitFor();
  await page.getByRole('button', { name: '<i>gold</i>', exact: true }).waitFor();
  assert.equal(await page.locator('main img, main b, main i').count(), 0);
});

for (const [name, width, height, text] of [['360 px phone', 360, 740, 1], ['360 px phone with large text', 360, 740, 2], ['tablet', 800, 1000, 1], ['desktop', 1440, 900, 1]] as const) {
  test(`fits on a ${name}`, async (t) => {
    const page = await open(t, MESSAGES, { viewport: { width, height } });
    // As if the text size of the browser were set larger.
    await page.evaluate((scale) => void (document.documentElement.style.fontSize = `${16 * scale}px`), text);
    await onEvent(page);
    await page.getByRole('button', { name: 'Add event detail' }).click();
    await page.getByRole('button', { name: /^This person's history/ }).click();
    await box(page, 'Times welcome was shown').waitFor();
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), width, 'nothing sticks out at the side');
    const unnamed = await page.locator('main').evaluate((main) => [...main.querySelectorAll('input, select, button')].filter((control) => !(control as HTMLInputElement).labels?.length && !control.getAttribute('aria-label') && !control.textContent?.trim()).map((control) => control.outerHTML));
    assert.deepEqual(unnamed, []);
  });
}

// Load again shows the known messages first, and then the new ones on the same form.
test('follows new messages', async (t) => {
  const page = await open(t);
  await sees(page, 'welcome');
  await dashboard.fill(env, [MESSAGES[2]]);
  await page.getByRole('button', { name: 'Load again' }).click();
  await sees(page, 'welcome_again');
  await dashboard.fill(env, [MESSAGES[0]]);
  await page.getByRole('button', { name: 'Load again' }).click();
  await seesNothing(page);
});

test('drafts or what apps read now; nothing to check yet', async (t) => {
  const empty = await openPage(t, dashboard, '#/shop/staging/check');
  await empty.getByText('There are no messages to check yet.').waitFor();
  assert.equal(await empty.getByRole('radio', { name: 'Published' }).isDisabled(), true);
  await empty.getByRole('link', { name: 'Go to messages' }).click();
  assert.equal(new URL(empty.url()).hash, '#/shop/staging/messages');

  await dashboard.fill(env, [MESSAGES[2]]);
  await dashboard.publish(env);
  const page = await open(t);
  await sees(page, 'welcome');
  await type(page, 'Phone system', 'web');
  await page.getByText('Published', { exact: true }).click();
  await sees(page, 'welcome_again');
  assert.equal(await box(page, 'Phone system').inputValue(), 'web', 'the person stays');
  await page.getByText('Drafts', { exact: true }).click();
  await sees(page, 'welcome');
});
