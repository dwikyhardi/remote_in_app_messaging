// The read address and read tokens. Real Chrome against the real server; build first, see harness.ts.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { openPage, startDashboard } from './harness.ts';

let dashboard: Awaited<ReturnType<typeof startDashboard>>;
before(async () => (dashboard = await startDashboard()));
after(() => dashboard.stop());

const clipboard = { permissions: ['clipboard-read', 'clipboard-write'] };
const envOf = async (slug: string) => (await dashboard.api('GET', '/api/apps')).find((app: { slug: string }) => app.slug === slug).envs[0];

test('read tokens', async (t) => {
  const env = await dashboard.shop('tokens');
  const page = await openPage(t, dashboard, '#/tokens/production/delivery', clipboard);
  await page.getByRole('heading', { name: 'Delivery' }).waitFor();
  await page.getByRole('heading', { name: 'Read address' }).waitFor();
  await page.getByText(/\/v1\/tokens\/production\/messages\.json$/).first().waitFor();
  await page.getByText('There are no tokens yet.').waitFor();
  assert.equal(await page.getByText(/Bearer/).count(), 0);

  await page.getByRole('button', { name: 'Make a token' }).click();
  await page.getByRole('dialog', { name: 'Make a read token' }).getByLabel('Name').pressSequentially('Android app');
  await page.keyboard.press('Enter');
  const shown = page.getByRole('dialog', { name: 'Token Android app' });
  await shown.getByText('Copy it now. It is shown only this once.').waitFor();
  const token = await shown.locator('pre').textContent();
  assert(token && token.length > 20);
  await shown.getByRole('button', { name: 'Copy the token' }).click();
  await page.getByText('Copied the token.').waitFor();
  assert.equal(await page.evaluate(() => navigator.clipboard.readText()), token);
  await shown.getByRole('button', { name: 'Close' }).click();
  assert.equal(await shown.count(), 0);
  assert.equal(await page.getByText(token).count(), 0, 'shown only once');
  await page.getByText('Android app', { exact: true }).waitFor();

  await page.getByRole('switch', { name: /Ask for a read token/ }).click();
  await page.getByRole('dialog', { name: 'Ask for a read token?' }).getByRole('button', { name: 'Ask for a token' }).click();
  await page.getByText(/Bearer YOUR_READ_TOKEN/).waitFor();
  assert(await page.getByRole('switch', { name: /Ask for a read token/ }).isChecked());
  assert.equal((await envOf('tokens')).requireToken, true);

  await page.getByRole('button', { name: 'Delete the token Android app' }).click();
  await page.getByRole('dialog', { name: 'Delete the token Android app?' }).getByText('Apps that use it stop getting messages at once.').waitFor();
  await page.getByRole('button', { name: 'Delete', exact: true }).click();
  await page.getByText('The token Android app is deleted.').waitFor();
  await page.getByText('There are no tokens yet.').waitFor();
  assert.deepEqual(await dashboard.api('GET', `${env}/tokens`), []);
});

test('a token that was not copied is not lost by accident', async (t) => {
  await dashboard.shop('uncopied');
  const page = await openPage(t, dashboard, '#/uncopied/production/messages', clipboard);
  await page.getByRole('link', { name: 'Delivery' }).click();
  await page.getByRole('button', { name: 'Make a token' }).click();
  await page.getByLabel('Name').pressSequentially('Android app');
  await page.keyboard.press('Enter');
  const shown = page.getByRole('dialog', { name: 'Token Android app' });
  const token = (await shown.locator('pre').textContent())!;

  // The browser's back button.
  await page.goBack();
  const leave = page.getByRole('dialog', { name: 'Leave without saving?' });
  await leave.getByText('You did not copy the token. It is shown only this once, so leaving loses it.').waitFor();
  await leave.getByRole('button', { name: 'Stay' }).click();
  await shown.getByText(token).waitFor();
  assert.equal(new URL(page.url()).hash, '#/uncopied/production/delivery');

  const question = page.getByRole('dialog', { name: 'Close without copying?' });
  await shown.getByRole('button', { name: 'Close' }).click();
  await question.getByText('You did not use the copy button. The token is shown only this once, and there is no way to see it again.').waitFor();
  await question.getByRole('button', { name: 'Go back' }).click();
  await shown.getByText(token).waitFor();

  await page.keyboard.press('Escape');
  await question.getByRole('button', { name: 'Close without copying' }).click();
  assert.equal(await shown.count(), 0);
  await page.goBack();
  await page.waitForURL(/#\/uncopied\/production\/messages$/);
  assert.equal(await leave.count(), 0);
});
