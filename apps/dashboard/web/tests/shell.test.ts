import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { account, openPage, sample, startDashboard } from './harness.ts';

let dashboard: Awaited<ReturnType<typeof startDashboard>>;
let env: string;
before(async () => {
  dashboard = await startDashboard();
  env = await dashboard.shop();
  await dashboard.fill(env, sample('valid/layouts.json'));
});
after(() => dashboard.stop());

test('opens a page, moves between pages, and goes back', async (t) => {
  const page = await openPage(t, dashboard, '#/shop/production/messages');
  await page.getByRole('heading', { name: 'Messages' }).waitFor();
  await page.getByRole('link', { name: 'History' }).click();
  await page.getByRole('heading', { name: 'History' }).waitFor();
  assert.equal(new URL(page.url()).hash, '#/shop/production/history');
  await page.goBack();
  await page.getByRole('heading', { name: 'Messages' }).waitFor();
  assert.equal(new URL(page.url()).hash, '#/shop/production/messages');
});

test('login keeps the typed address', async (t) => {
  const page = await openPage(t, dashboard, '#/shop/staging/delivery', { loggedIn: false });
  await page.getByLabel('User name').fill(account.username);
  await page.getByLabel('Password').fill('wrong-password-here');
  await page.keyboard.press('Enter');
  await page.getByRole('alert').filter({ hasText: /wrong/i }).waitFor();
  await page.getByLabel('Password').fill(account.password);
  await page.keyboard.press('Enter');
  await page.getByRole('heading', { name: 'Delivery' }).waitFor();
});

test('setup makes the account and names the server\'s refusals', async (t) => {
  const fresh = await startDashboard({ setup: false });
  t.after(fresh.stop);
  const page = await openPage(t, fresh, '', { loggedIn: false });
  await page.getByRole('heading', { name: 'Welcome' }).waitFor();
  await page.getByRole('button', { name: 'Create account' }).click();
  assert.equal(await page.getByText('Fill this in.').count(), 4);
  await page.getByLabel('Setup code').fill('wrong');
  await page.getByLabel('User name').fill(account.username);
  await page.getByLabel('New password', { exact: true }).fill('short');
  await page.getByLabel('New password again').fill('other');
  await page.keyboard.press('Enter');
  await page.getByText('Use 12 to 256 characters.').waitFor();
  await page.getByText('The two passwords differ.').waitFor();
  await page.getByLabel('New password', { exact: true }).fill(account.password);
  await page.getByLabel('New password again').fill(account.password);
  await page.keyboard.press('Enter');
  await page.getByRole('alert').filter({ hasText: /setup code/i }).waitFor();
  await page.getByLabel('Setup code').fill(fresh.setupCode);
  // Enter in a box that is not the last goes on to the next one, as before.
  await page.keyboard.press('Enter');
  assert.equal(await page.evaluate(() => (document.activeElement as HTMLInputElement).autocomplete), 'username');
  await page.getByRole('button', { name: 'Create account' }).click();
  await page.getByRole('heading', { name: 'Your apps' }).waitFor();
});

test('a login that ends while working keeps the page, and going on loads it again', async (t) => {
  const page = await openPage(t, dashboard, '#/shop/production/history');
  await page.getByRole('heading', { name: 'History' }).waitFor();
  const cookies = await page.context().cookies();
  await page.context().clearCookies();
  await page.getByRole('button', { name: 'Load again' }).click();
  await page.getByText('You were logged out. Log in again to go on where you were.').waitFor();
  assert.equal(await page.getByRole('heading', { name: 'History' }).isVisible(), false);
  assert.equal(await page.getByRole('navigation').isVisible(), false, 'nothing behind the login screen can be reached');
  await page.getByLabel('User name').fill(account.username);
  await page.getByLabel('Password').fill(account.password);
  await page.keyboard.press('Enter');
  await page.getByRole('heading', { name: 'History' }).waitFor();
  assert.equal(await page.getByText('Log in', { exact: true }).count(), 0);
  assert.notEqual((await page.context().cookies())[0]?.value, cookies[0]?.value);
});

test('log out leaves nothing of the last person on screen', async (t) => {
  const other = await startDashboard();
  t.after(other.stop);
  await other.shop();
  const page = await openPage(t, other, '#/shop/production/history');
  await page.getByRole('button', { name: 'Account' }).click();
  await page.getByText(`Logged in as ${account.username}`).waitFor();
  await page.getByRole('menuitem', { name: 'Log out' }).or(page.getByRole('button', { name: 'Log out' })).click();
  await page.getByRole('heading', { name: 'Log in' }).waitFor();
  assert.equal(await page.getByText('Log in again').count(), 0);
  assert.equal(await page.getByRole('heading', { name: 'History' }).count(), 0);
});

test('changes the password', async (t) => {
  const other = await startDashboard();
  t.after(other.stop);
  await other.shop();
  const page = await openPage(t, other, '#/shop/production/history');
  await page.getByRole('button', { name: 'Account' }).click();
  await page.getByText('Change password').click();
  const dialog = page.getByRole('dialog', { name: 'Change password' });
  await dialog.getByLabel('Current password').fill('not-my-password');
  await dialog.getByLabel('New password', { exact: true }).fill('another-password');
  await dialog.getByLabel('New password again').fill('another-password');
  await page.keyboard.press('Enter');
  await dialog.getByRole('alert').waitFor();
  await dialog.getByLabel('Current password').fill(account.password);
  await dialog.getByRole('button', { name: 'Change password' }).click();
  await page.getByText('Your password is changed.').waitFor();
  assert.equal(await dialog.count(), 0);
});

test('an environment that does not exist leads to the list of apps', async (t) => {
  const page = await openPage(t, dashboard, '#/shop/nowhere/messages');
  await page.getByText('There is no environment at this address. It may have been deleted.').waitFor();
  await page.getByRole('link', { name: 'Show all apps' }).click();
  assert.equal(new URL(page.url()).hash, '#/');
});

test('says that the server does not answer, and tries again', async (t) => {
  const page = await openPage(t, dashboard, '#/shop/production/history', { loggedIn: true });
  await page.getByRole('heading', { name: 'History' }).waitFor();
  await page.route('**/api/session', (route) => route.abort());
  await page.reload();
  await page.getByRole('button', { name: 'Try again' }).waitFor();
  await page.unroute('**/api/session');
  await page.route('**/draft', (route) => route.fulfill({ status: 500, body: 'no' }));
  await page.getByRole('button', { name: 'Try again' }).click();
  await page.getByRole('alert').waitFor();
  await page.getByRole('link', { name: 'History' }).waitFor();
  await page.unroute('**/draft');
  await page.getByRole('button', { name: 'Try again' }).click();
  await page.getByRole('heading', { name: 'History' }).waitFor();
});

test('switching the environment keeps the kind of page', async (t) => {
  const page = await openPage(t, dashboard, '#/shop/production/history');
  await page.getByRole('button', { name: 'Shop / Production' }).click();
  await page.getByRole('menuitem', { name: 'Shop / Staging' }).click();
  await page.getByRole('button', { name: 'Shop / Staging' }).waitFor();
  await page.getByRole('heading', { name: 'History' }).waitFor();
  assert.equal(new URL(page.url()).hash, '#/shop/staging/history');
});

test('a narrow window has the pages behind a button, without sideways scrolling', async (t) => {
  const page = await openPage(t, dashboard, '#/shop/production/messages', { viewport: { width: 360, height: 640 } });
  await page.getByRole('button', { name: 'Open the menu' }).click();
  const drawer = page.getByRole('dialog', { name: 'In-app messages' });
  await drawer.getByRole('link', { name: 'Delivery' }).click();
  await page.getByRole('heading', { name: 'Delivery' }).waitFor();
  assert.equal(await drawer.count(), 0);
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), 360);
});

test('names that look like code show as text', async (t) => {
  const other = await startDashboard();
  t.after(other.stop);
  const evil = '<img src=x onerror="window.hacked=1">';
  await other.api('POST', '/api/apps', { slug: 'evil', name: evil, envs: [{ slug: 'production', name: 'javascript:window.hacked=2' }] });
  const page = await openPage(t, other, '#/evil/production/history');
  await page.getByRole('button', { name: `${evil} / javascript:window.hacked=2` }).click();
  await page.getByRole('menuitem', { name: `${evil} / javascript:window.hacked=2` }).waitFor();
  assert.equal(await page.locator('img').count(), 0);
  assert.equal(await page.evaluate(() => (window as any).hacked), undefined);
});

test('the phone loads once, and follows the editor that is open', async (t) => {
  const page = await openPage(t, dashboard, '#/shop/production/messages/layout_modal', { allow: /CORS|Access-Control|net::ERR_FAILED/ });
  let loads = 0;
  page.on('request', (request) => void (request.url().endsWith('/preview/main.dart.wasm') && loads++));
  await page.reload();
  const phone = page.locator('iframe[data-ready]');
  await phone.waitFor();
  const first = await phone.screenshot();
  const go = (hash: string) => page.evaluate((hash) => void (location.hash = hash), hash);
  await go('#/shop/production/history');
  await page.getByRole('heading', { name: 'History' }).waitFor();
  assert.equal(await page.getByRole('complementary', { name: 'Preview' }).isVisible(), false);
  assert.equal(await page.evaluate(() => getComputedStyle(document.querySelector('.shell')!).paddingRight), '0px');
  await go('#/shop/production/messages/layout_fullscreen');
  await page.getByRole('complementary', { name: 'Preview' }).waitFor();
  for (let i = 0; i < 40 && (await phone.screenshot()).equals(first); i++) await page.waitForTimeout(100);
  assert(!(await phone.screenshot()).equals(first), 'the phone shows the other message');
  assert.equal(loads, 1);
});

test('unsaved changes: the address stays while asking, and every way out asks', async (t) => {
  const editor = '#/shop/production/messages/layout_modal';
  const page = await openPage(t, dashboard, '#/shop/production/history', { allow: /CORS|Access-Control|net::ERR_FAILED/ });
  await page.getByRole('heading', { name: 'History' }).waitFor();
  await page.evaluate((hash) => void (location.hash = hash), editor);
  const title = page.locator('[data-path="variants[0].content.title"]').locator('input, textarea').first();
  await title.click();
  await page.keyboard.press('End');
  await page.keyboard.type(' now');
  const ask = page.getByRole('dialog', { name: 'Leave without saving?' });
  const stay = async () => {
    await ask.waitFor();
    assert.equal(new URL(page.url()).hash, editor, 'the address names the open page while asking');
    await ask.getByRole('button', { name: 'Stay' }).click();
    await ask.waitFor({ state: 'detached' });
    assert.equal(await title.inputValue(), 'Summer sale now');
    assert.equal(new URL(page.url()).hash, editor);
  };
  await page.goBack();
  await stay();
  await page.getByRole('button', { name: 'Shop / Production' }).click();
  await page.getByRole('menuitem', { name: 'Shop / Staging' }).click();
  await stay();
  await page.getByRole('button', { name: 'Account' }).click();
  await page.getByRole('menuitem', { name: 'Log out' }).click();
  await stay();
  await page.getByRole('button', { name: 'Load again' }).click();
  await stay();
  let asked = '';
  page.once('dialog', (dialog) => ((asked = dialog.type()), void dialog.dismiss()));
  await page.reload({ timeout: 1000 }).catch(() => {});
  assert.equal(asked, 'beforeunload', 'closing or reloading the tab asks the browser first');
  assert.equal(await title.inputValue(), 'Summer sale now');
  await page.goBack();
  await ask.getByRole('button', { name: 'Leave without saving' }).click();
  await page.getByRole('heading', { name: 'History' }).waitFor();
  assert.equal(new URL(page.url()).hash, '#/shop/production/history');
  await page.goForward();
  await title.waitFor();
  assert.equal(await title.inputValue(), 'Summer sale', 'nothing was saved');
});
