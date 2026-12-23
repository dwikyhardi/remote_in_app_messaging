// The list of apps, and adding one. Real Chrome against the real server; build first, see harness.ts.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import type { Locator } from 'playwright-core';
import { account, openPage, startDashboard } from './harness.ts';

let dashboard: Awaited<ReturnType<typeof startDashboard>>;
before(async () => (dashboard = await startDashboard()));
after(() => dashboard.stop());

/** Empties the box with keys, then types `text`. */
async function retype(box: Locator, text: string) {
  await box.press('ControlOrMeta+a');
  await box.press('Backspace');
  await box.pressSequentially(text);
}

test('setup, then the first app', async (t) => {
  const fresh = await startDashboard({ setup: false });
  t.after(fresh.stop);
  const page = await openPage(t, fresh, '', { loggedIn: false });
  await page.getByRole('heading', { name: 'Welcome' }).waitFor();
  await page.getByLabel('Setup code').pressSequentially(fresh.setupCode);
  await page.getByLabel('User name').pressSequentially(account.username);
  await page.getByLabel('New password', { exact: true }).pressSequentially(account.password);
  await page.getByLabel('New password again').pressSequentially(account.password);
  await page.keyboard.press('Enter');
  await page.getByText('Add your first app to start. You can then write messages for it, look at them on a phone, and publish them.').waitFor();

  await page.getByRole('button', { name: 'Add an app' }).click();
  const form = page.getByRole('dialog', { name: 'Add an app' });
  await form.getByLabel('App name').pressSequentially('My Shop');
  assert.equal(await form.getByLabel('Short name').inputValue(), 'my-shop');
  await retype(form.getByLabel('Environments'), 'Staging, Production');
  await page.keyboard.press('Enter');
  await page.getByRole('button', { name: 'My Shop / Staging' }).waitFor();
  assert.equal(new URL(page.url()).hash, '#/my-shop/staging/messages');
  await fresh.api('POST', '/api/login', account);
  const [app] = await fresh.api('GET', '/api/apps');
  assert.equal(app.slug, 'my-shop');
  assert.deepEqual(app.envs.map((env: { slug: string }) => env.slug), ['staging', 'production']);
});

test('two environments cannot get the same short name', async (t) => {
  const page = await openPage(t, dashboard, '#/');
  const sent: string[] = [];
  page.on('request', (request) => request.method() === 'POST' && request.url().endsWith('/api/apps') && sent.push(request.url()));
  await page.getByRole('button', { name: 'Add an app' }).click();
  const form = page.getByRole('dialog', { name: 'Add an app' });
  await form.getByLabel('App name').pressSequentially('My Shop');
  await retype(form.getByLabel('Environments'), 'Staging EU, Staging-EU, Production');
  await page.keyboard.press('Enter');
  await form.getByText('"Staging EU" and "Staging-EU" both get the short name staging-eu. Change one of them.').waitFor();
  await retype(form.getByLabel('Environments'), ', ,');
  await page.keyboard.press('Enter');
  await form.getByText('Every environment needs a letter or a number in its name.').waitFor();
  assert.deepEqual(sent, []);
  assert.deepEqual(await dashboard.api('GET', '/api/apps'), []);
});

test('lists every environment, opens one, and shows names as text', async (t) => {
  const other = await startDashboard();
  t.after(other.stop);
  const env = await other.shop();
  await other.fill(env, [{ id: 'promo', variants: [{ weight: 100, content: { title: 'Hello' } }] }]);
  await other.publish(env);
  const evil = '<img src=x onerror="window.hacked=1">';
  await other.api('POST', '/api/apps', { slug: 'evil', name: evil, envs: [{ slug: 'production', name: 'javascript:window.hacked=2' }] });
  const page = await openPage(t, other, '#/', { viewport: { width: 360, height: 640 } });
  await page.getByRole('heading', { name: evil }).waitFor();
  await page.getByRole('link', { name: 'javascript:window.hacked=2 0 messages in drafts. Nothing is published yet.' }).waitFor();
  assert.equal(await page.locator('img').count(), 0);
  assert.equal(await page.evaluate(() => (window as any).hacked), undefined);
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), 360);
  await page.getByRole('link', { name: 'Production 1 message in drafts. Version 1 is live.' }).waitFor();
  await page.getByRole('link', { name: /^Staging/ }).click();
  await page.getByRole('button', { name: 'Shop / Staging' }).waitFor();
  assert.equal(new URL(page.url()).hash, '#/shop/staging/messages');
});
