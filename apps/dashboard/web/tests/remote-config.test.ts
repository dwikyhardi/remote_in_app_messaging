// Firebase Remote Config on the Delivery page. Real Chrome against the real server; build first, see harness.ts.
// The server lists, saves and forgets the settings itself. Preview and push would make it ask Google, so the page gets
// faked answers for those two, in the form of docs/api.md.
import assert from 'node:assert/strict';
import { generateKeyPairSync } from 'node:crypto';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, test } from 'node:test';
import type { Page } from 'playwright-core';
import { openPage, startDashboard } from './harness.ts';

let dashboard: Awaited<ReturnType<typeof startDashboard>>;
let keys: string;
before(async () => {
  // Made fresh for each run, so no key is ever stored in the repository. It works nowhere.
  keys = mkdtempSync(join(tmpdir(), 'iam-keys-'));
  const { privateKey } = generateKeyPairSync('rsa', { modulusLength: 2048, privateKeyEncoding: { type: 'pkcs8', format: 'pem' }, publicKeyEncoding: { type: 'spki', format: 'pem' } });
  writeFileSync(join(keys, 'main.json'), JSON.stringify({ type: 'service_account', project_id: 'demo-project', client_email: 'dashboard@demo-project.iam.example.com', private_key: privateKey }), { mode: 0o600 });
  dashboard = await startDashboard({ env: { IAM_FIREBASE_KEYS_DIR: keys } });
});
after(async () => {
  await dashboard.stop();
  rmSync(keys, { recursive: true, force: true });
});

const message = (id: string) => ({ id, enabled: true, layout: 'modal', trigger: { type: 'on_launch' }, variants: [{ weight: 100, content: { title: `Title of ${id}`, body: `Text of ${id}`, primaryCta: { label: 'OK', action: 'close' } } }] });

/** App `slug` with version 1 published, and optionally Remote Config set up. */
async function published(slug: string, parameter?: string) {
  const env = await dashboard.shop(slug);
  await dashboard.fill(env, [message('promo')]);
  await dashboard.publish(env);
  if (parameter) await dashboard.api('PUT', `${env}/remote-config`, { key: 'main', parameter });
  const text = await (await fetch(`${dashboard.url}/v1/${slug}/production/messages.json`)).text();
  return { env, text };
}

/** Answers preview and push the way the server would after asking Google, which holds `google`. */
async function fakeGoogle(page: Page, google: { etag: string; value: string | null; parameter: string; after: string }) {
  const pushes: Record<string, unknown>[] = [];
  await page.route('**/remote-config/preview', (route) => route.fulfill({ json: {
    key: 'main', parameter: google.parameter, etag: google.etag, parameterExists: google.value !== null, group: null, before: google.value, after: google.after,
    conditions: ['beta testers'], totalChars: google.after.length, limitChars: 1000000,
  } }));
  await page.route('**/remote-config/push', (route) => {
    const body = route.request().postDataJSON();
    pushes.push(body);
    if (body.parameter !== google.parameter) return route.fulfill({ status: 409, json: { error: { code: 'stale', message: 'The settings changed.' } } });
    if (body.etag !== google.etag) return route.fulfill({ status: 409, json: { error: { code: 'remote_changed', message: 'Remote Config changed.' } } });
    google.value = google.after;
    return route.fulfill({ json: { pushedAt: '2026-12-01T08:00:00.000Z', templateVersion: '7' } });
  });
  // The server records a push only when it made one itself.
  await page.route('**/remote-config', async (route) => {
    if (route.request().method() !== 'GET' || google.value !== google.after) return route.fallback();
    const answer = await route.fetch();
    return route.fulfill({ response: answer, json: { ...(await answer.json()), lastPush: { number: 1, pushedAt: '2026-12-01T08:00:00.000Z', pushedBy: 'tester' } } });
  });
  return pushes;
}

test('Remote Config stays hidden without a key', async (t) => {
  const other = await startDashboard();
  t.after(other.stop);
  await other.shop();
  const page = await openPage(t, other, '#/shop/production/delivery');
  await page.getByText(`To send messages through Firebase Remote Config, put a service account key file (.json) in the "firebase-keys" folder inside the server's data folder, then load this page again.`).waitFor();
  assert.equal(await page.getByLabel('Parameter name').count(), 0);
});

test('Remote Config: set up, preview, changed meanwhile, send, stop', async (t) => {
  const { env, text } = await published('setup');
  const page = await openPage(t, dashboard, '#/setup/production/delivery');
  const google = { etag: 'etag-1', value: 'not json' as string | null, parameter: 'in_app_messages', after: text };
  const pushes = await fakeGoogle(page, google);
  await page.getByText('If your app already reads Remote Config, the dashboard can put the published messages there.').waitFor();
  assert.equal(await page.getByLabel('Key file').locator('option:checked').textContent(), 'main (project demo-project)');
  assert.equal(await page.getByLabel('Parameter name').inputValue(), 'in_app_messages');
  await page.getByRole('button', { name: 'Save', exact: true }).click();
  await page.getByText('Saved. Nothing is sent to Firebase yet.').waitFor();
  await page.getByText('Messages go to the parameter in_app_messages in the project demo-project.').waitFor();
  await page.getByText('Nothing was sent yet.').waitFor();
  assert.deepEqual((await dashboard.api('GET', `${env}/remote-config`)).settings, { key: 'main', parameter: 'in_app_messages' });

  await page.getByRole('button', { name: 'Send to Firebase Remote Config' }).click();
  const dialog = page.getByRole('dialog', { name: 'Send version 1 to Firebase' });
  await dialog.getByText('This goes to the parameter in_app_messages with the key file main.').waitFor();
  await dialog.getByText('This replaces the value of the parameter.').waitFor();
  await dialog.getByText(/Apps they fit keep getting that value: beta testers\./).waitFor();
  await dialog.getByText(/of 1,000,000 characters\./).waitFor();
  await dialog.getByRole('button', { name: 'Before' }).click();
  await dialog.getByText('not json', { exact: true }).waitFor();

  // Somebody else changes Remote Config while the preview is open.
  Object.assign(google, { etag: 'etag-9', value: JSON.stringify({ messages: [message('theirs')] }) });
  await dialog.getByRole('button', { name: 'Send to Firebase', exact: true }).click();
  await dialog.getByText('Nothing was sent, because Remote Config changed in the meantime. Check the new preview, then send again.').waitFor();
  await dialog.getByText('theirs ("Title of theirs")').waitFor();
  assert.equal(google.value === text, false);

  await dialog.getByRole('button', { name: 'Send to Firebase', exact: true }).click();
  await dialog.getByText('Sent. Apps get it the next time they fetch Remote Config.').waitFor();
  assert.deepEqual(pushes.at(-1), { number: 1, etag: 'etag-9', key: 'main', parameter: 'in_app_messages' });
  await dialog.getByRole('button', { name: 'Close' }).click();
  await page.getByText(/^Version 1 was sent .+ by tester\.$/).waitFor();

  await page.getByRole('button', { name: 'Stop using Remote Config' }).click();
  await page.getByRole('dialog', { name: 'Stop using Remote Config?' }).getByRole('button', { name: 'Stop using it' }).click();
  await page.getByText('If your app already reads Remote Config, the dashboard can put the published messages there.').waitFor();
  assert.equal((await dashboard.api('GET', `${env}/remote-config`)).settings, null);
});

test('Remote Config settings that changed need a new yes', async (t) => {
  const { env, text } = await published('changed', 'in_app_messages');
  const page = await openPage(t, dashboard, '#/changed/production/delivery');
  const google = { etag: 'etag-1', value: null as string | null, parameter: 'in_app_messages', after: text };
  const pushes = await fakeGoogle(page, google);
  await page.getByRole('button', { name: 'Send to Firebase Remote Config' }).click();
  const dialog = page.getByRole('dialog', { name: 'Send version 1 to Firebase' });
  await dialog.getByText('This goes to the parameter in_app_messages with the key file main.').waitFor();
  await dialog.getByText('The parameter does not exist yet and will be created.').waitFor();

  await dashboard.api('PUT', `${env}/remote-config`, { key: 'main', parameter: 'theirs' });
  google.parameter = 'theirs';
  await dialog.getByRole('button', { name: 'Send to Firebase', exact: true }).click();
  await dialog.getByText('Nothing was sent, because the settings here or the published version changed in the meantime. Check the new preview, then send again.').waitFor();
  await dialog.getByText('This goes to the parameter theirs with the key file main.').waitFor();
  assert.equal(google.value, null);

  await dialog.getByRole('button', { name: 'Send to Firebase', exact: true }).click();
  await dialog.getByText(/^Sent\./).waitFor();
  assert.equal(pushes.length, 2);
  await dialog.getByRole('button', { name: 'Close' }).click();
  await page.getByText('Messages go to the parameter theirs in the project demo-project.').waitFor();
});

test('a double click sends to Firebase once', async (t) => {
  const { text } = await published('twice', 'in_app_messages');
  const page = await openPage(t, dashboard, '#/twice/production/delivery');
  const pushes = await fakeGoogle(page, { etag: 'etag-1', value: null, parameter: 'in_app_messages', after: text });
  await page.getByRole('button', { name: 'Send to Firebase Remote Config' }).dblclick();
  const dialog = page.getByRole('dialog', { name: 'Send version 1 to Firebase' });
  await dialog.getByRole('button', { name: 'Send to Firebase', exact: true }).and(page.locator(':enabled')).waitFor();
  assert.equal(await dialog.count(), 1);
  await dialog.getByRole('button', { name: 'Send to Firebase', exact: true }).dblclick();
  await dialog.getByText(/^Sent\./).waitFor();
  assert.equal(pushes.length, 1);
  await dialog.getByRole('button', { name: 'Close' }).click();
  assert.equal(await page.getByRole('dialog').count(), 0);
});
