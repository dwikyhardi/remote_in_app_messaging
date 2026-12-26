// The phone preview in real Chrome with the real server. A small page of its own holds the panel next to a form, so
// these tests do not depend on the editor. Needs the phone in public/preview: `tool/build.sh web`.
import react from '@vitejs/plugin-react';
import assert from 'node:assert/strict';
import { cpSync, existsSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, test, type TestContext } from 'node:test';
import type { Page } from 'playwright-core';
import { build } from 'vite';
import { openPage, startDashboard } from './harness.ts';

const web = new URL('..', import.meta.url).pathname;
const phone = join(web, 'public/preview');
const shots = process.env.IAM_SHOTS;

const PAGE = `
import { useState } from 'react';
import { createRoot } from 'react-dom/client';
import { Button, TextInput } from '${web}src/controls.tsx';
import { PreviewPanel, type PreviewSource } from '${web}src/preview/panel.tsx';
import '${web}src/styles.css';

let shown = { message: JSON.parse(document.body.dataset.message!), variant: 0 };
const listeners = new Set<() => void>();
const source: PreviewSource = { get: () => shown, subscribe: (listener) => (listeners.add(listener), () => void listeners.delete(listener)) };
const show = (message: Record<string, any>, variant = 0) => ((shown = { message, variant }), listeners.forEach((listener) => listener()));
Object.assign(window, { show });

function Form() {
  const [isOpen, setIsOpen] = useState(false);
  return (
    <div className="shell">
      <main className="page">
        <TextInput label="Title" defaultValue="Hello" onChange={(e) => show({ ...shown.message, variants: [{ content: { ...shown.message.variants[0].content, title: e.target.value } }] })} />
        <Button onClick={() => setIsOpen(true)}>Show preview</Button>
        <Button>Last</Button>
      </main>
      <PreviewPanel source={source} isOpen={isOpen} onClose={() => setIsOpen(false)} />
    </div>
  );
}
createRoot(document.getElementById('root')!).render(<Form />);
`;

const message = (layout = 'modal', content: Record<string, unknown> = {}) => ({
  id: 'm',
  layout,
  variants: [{ content: { title: 'Hello', body: 'World', primaryCta: { label: 'Open', action: 'deep_link', url: '/card' }, secondaryCta: { label: 'Later', action: 'close' }, ...content } }],
});

let folder: string;
let dashboard: Awaited<ReturnType<typeof startDashboard>>;
before(async () => {
  assert(existsSync(join(phone, 'index.html')), `${phone} is missing. Run tool/build.sh web first.`);
  folder = mkdtempSync(join(tmpdir(), 'iam-preview-'));
  writeFileSync(join(folder, 'index.html'), `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="color-scheme" content="light dark"><title>Form</title></head><body data-message='${JSON.stringify(message())}'><div id="root"></div><script type="module" src="./page.tsx"></script></body></html>`);
  writeFileSync(join(folder, 'page.tsx'), PAGE);
  const modules = join(web, 'node_modules');
  await build({ root: folder, configFile: false, logLevel: 'error', plugins: [react()], resolve: { alias: { react: join(modules, 'react'), 'react-dom': join(modules, 'react-dom') } }, build: { outDir: join(folder, 'web'), assetsInlineLimit: 0, modulePreload: { polyfill: false } } });
  cpSync(phone, join(folder, 'web/preview'), { recursive: true });
  dashboard = await startDashboard({ setup: false, web: join(folder, 'web') });
});
after(async () => {
  await dashboard?.stop();
  rmSync(folder, { recursive: true, force: true });
});

const start = async (t: TestContext, options: Parameters<typeof openPage>[3] = {}) => {
  const page = await openPage(t, dashboard, '', { loggedIn: false, ...options });
  await page.locator('iframe[data-ready]').waitFor();
  return page;
};
/** The phone as a picture, once it stopped changing. */
async function picture(page: Page) {
  const frame = page.locator('iframe');
  let last: Buffer = Buffer.alloc(0);
  for (let i = 0; i < 40; i++) {
    const now = await frame.screenshot();
    if (now.equals(last)) return now;
    last = now;
    await page.waitForTimeout(100);
  }
  throw new Error('The phone does not stop changing.');
}
/** Clicks a place of the phone, in parts of its width and height. */
async function tap(page: Page, x: number, y: number) {
  const box = (await page.locator('iframe').boundingBox())!;
  // The phone with its frame is 406 by 860 and stands in the middle.
  const scale = Math.min(box.width / 406, box.height / 860);
  const left = box.x + (box.width - 406 * scale) / 2 + 8 * scale;
  const top = box.y + (box.height - 860 * scale) / 2 + 8 * scale;
  await page.mouse.click(left + x * 390 * scale, top + y * 844 * scale);
}
const shoot = async (page: Page, name: string) => void (shots && (await page.screenshot({ path: join(shots, `${name}.png`) })));
const show = (page: Page, raw: unknown, variant = 0) => page.evaluate(([raw, variant]) => (window as any).show(raw, variant), [raw, variant] as const);

test('draws the message after typing stops, and the keyboard stays in the form', async (t) => {
  const page = await start(t);
  await page.getByRole('img', { name: 'Picture of the message on a phone' }).waitFor();
  const frame = page.frames().find((frame) => frame.url().endsWith('/preview/index.html'))!;
  await frame.evaluate(() => addEventListener('message', () => ((window as any).heard = ((window as any).heard ?? 0) + 1)));
  const before = await picture(page);
  const title = page.getByLabel('Title');
  await title.click();
  await title.pressSequentially(' there, how are you', { delay: 30 });
  const after = await picture(page);
  assert(!after.equals(before), 'the phone shows the new title');
  assert.equal(await frame.evaluate(() => (window as any).heard), 1, 'one message after the last key, not one for each');
  assert.equal(await title.inputValue(), 'Hello there, how are you');
  assert(await title.evaluate((box) => box === document.activeElement));
  await shoot(page, 'wide-light');
});

test('a tapped button opens nothing, closing offers to show it again, and the form keeps the keyboard', async (t) => {
  const page = await start(t);
  await show(page, message('fullscreen'));
  await picture(page);
  const title = page.getByLabel('Title');
  await title.click();
  // Full screen: the buttons below the text in the middle, the close button at the top right. No screenshots between
  // taps: Playwright's screenshot of a frame makes Chrome drop the next click into it.
  await tap(page, 0.5, 0.51);
  await page.getByText('Would open: /card').waitFor();
  await page.keyboard.type('!');
  assert.equal(await title.inputValue(), 'Hello!', 'typing goes on in the form');
  // The new title is drawn, which forgets the tap.
  await page.getByText('Would open: /card').waitFor({ state: 'detached' });
  await tap(page, 0.5, 0.573);
  await page.getByText('Would close the message.').waitFor();
  await tap(page, 0.93, 0.035);
  await page.getByText('Closed', { exact: true }).waitFor();
  assert.equal(await page.getByText('Would close the message.').count(), 0);
  await page.getByRole('button', { name: 'Show again' }).click();
  await page.getByText('Closed', { exact: true }).waitFor({ state: 'detached' });
  assert.equal(await page.getByRole('button', { name: 'Show again' }).count(), 0);
});

test('says why instead of a phone, and comes back', async (t) => {
  const page = await start(t);
  const content = (more: Record<string, unknown>) => ({ ...message(), variants: [{ content: { title: 'Hello', ...more } }] });
  for (const [raw, words] of [
    [{ ...message(), layout: 'popup' }, 'The app would skip this message.'],
    [{ ...message(), variants: [] }, 'This message has no content yet, so nothing shows.'],
    [message('image_only_modal'), 'This layout shows only an image, and no image is set. Nothing shows.'],
    [content({ style: { padding: { all: -4 } } }), 'below 0'],
    [content({ style: { titleStyle: { fontSize: 1e9 } } }), 'A size above 10000 is too large to draw.'],
  ] as const) {
    await show(page, raw);
    await page.getByRole('status').filter({ hasText: words }).waitFor();
    assert(await page.getByRole('img', { name: 'Picture of the message on a phone' }).isHidden(), words);
    await show(page, message());
    await page.getByRole('img', { name: 'Picture of the message on a phone' }).waitFor();
  }
  await show(page, message(), 3);
  await page.getByText('This message has no content yet, so nothing shows.').waitFor();
});

test('names what the phone cannot show as the app would', async (t) => {
  const page = await start(t);
  await show(page, message('modal', { imageUrl: 'assets/a.png', style: { titleStyle: { fontFamily: 'Fancy' } } }));
  await page.getByText('This picture is a file inside your app, so the preview shows a grey box. Its real size can differ.').waitFor();
  await page.getByText('The font "Fancy" is part of your app. The preview uses the default font instead.').waitFor();
  await page.getByText("Colors and text styles you leave empty come from your app's own theme, so they can look different on a phone.").waitFor();
  await show(page, message());
  await page.getByText('The font "Fancy"').waitFor({ state: 'detached' });
});

test('switches to a small and a dark phone', async (t) => {
  const page = await start(t, { colorScheme: 'dark' });
  const before = await picture(page);
  for (const name of ['Small phone', 'Dark mode']) {
    const chip = page.getByRole('button', { name });
    await chip.click();
    assert.equal(await chip.getAttribute('aria-pressed'), 'true');
  }
  assert(!(await picture(page)).equals(before));
  await shoot(page, 'wide-dark');
});

test('a narrow window covers the form while open, and the keyboard comes back', async (t) => {
  const page = await openPage(t, dashboard, '', { loggedIn: false, viewport: { width: 400, height: 760 } });
  const panel = page.getByRole('complementary', { name: 'Preview' });
  assert(await panel.isHidden());
  const opener = page.getByRole('button', { name: 'Show preview' });
  const afterClick = async () => {
    // A click on a sentence leaves the focus nowhere, and Escape still closes.
    await page.getByText('Colors and text styles you leave empty').click();
    assert(await page.evaluate(() => document.activeElement === document.body));
    await page.keyboard.press('Escape');
  };
  for (const close of [() => page.keyboard.press('Escape'), () => page.getByRole('button', { name: 'Back to the form' }).click(), afterClick]) {
    await opener.click();
    await panel.waitFor();
    await page.locator('iframe[data-ready]').waitFor();
    assert(await page.getByRole('button', { name: 'Back to the form' }).evaluate((button) => button === document.activeElement));
    assert(await page.getByLabel('Title').evaluate((box) => !!box.closest('[inert]')), 'the form is out of reach');
    await close();
    await panel.waitFor({ state: 'hidden' });
    assert(await opener.evaluate((button) => button === document.activeElement), 'the keyboard is back on the button');
  }
  await shoot(page, 'narrow-closed');
  await opener.click();
  await picture(page);
  await shoot(page, 'narrow');
});

test('Tab never ends in the phone, and a closed panel is not loaded twice', async (t) => {
  let loads = 0;
  const page = await openPage(t, dashboard, '', { loggedIn: false, viewport: { width: 400, height: 760 } });
  page.on('request', (request) => void (request.url().endsWith('/preview/main.dart.mjs') && loads++));
  await page.getByRole('button', { name: 'Show preview' }).click();
  await page.locator('iframe[data-ready]').waitFor();
  await page.keyboard.press('Escape');
  await page.setViewportSize({ width: 1200, height: 800 });
  await page.getByRole('complementary', { name: 'Preview' }).waitFor();
  await page.getByLabel('Title').focus();
  const seen = new Set<string>();
  for (let i = 0; i < 12; i++) {
    await page.keyboard.press('Tab');
    seen.add(await page.evaluate(() => (document.activeElement?.tagName === 'IFRAME' ? 'IFRAME' : document.activeElement?.textContent || document.activeElement?.tagName || '')));
  }
  assert(!seen.has('IFRAME'), [...seen].join(', '));
  assert(seen.has('Small phone') && seen.has('Dark mode'), [...seen].join(', '));
  assert.equal(loads, 1);
});

test('leaves the address, the history and the title of the page alone', async (t) => {
  const page = await start(t);
  const before = await page.evaluate(() => [location.href, history.length, document.title]);
  for (const layout of ['bottom_sheet', 'fullscreen', 'modal']) {
    await show(page, message(layout));
    await picture(page);
  }
  assert.deepEqual(await page.evaluate(() => [location.href, history.length, document.title]), before);
  assert.equal(await page.locator('iframe').getAttribute('aria-hidden'), 'true');
});

test('says so when the phone cannot load, and loads on Try again', async (t) => {
  const page = await openPage(t, dashboard, '', { loggedIn: false, allow: /404|Flutter|failed|WebAssembly/i });
  const context = page.context();
  await context.route('**/preview/main.dart.wasm', async (route) => (await new Promise((done) => setTimeout(done, 1000)), route.continue()));
  await page.reload();
  await page.getByRole('status').filter({ hasText: 'Loading the preview…' }).waitFor();
  await page.locator('iframe[data-ready]').waitFor();
  await context.unrouteAll();
  for (const [file, words] of [
    ['**/preview/index.html', 'The preview is not part of the files of this server'],
    ['**/preview/main.dart.wasm', 'The preview cannot start in this browser.'],
  ] as const) {
    await context.route(file, (route) => route.fulfill({ status: 404 }));
    await page.reload();
    await page.getByRole('alert').filter({ hasText: words }).waitFor();
    await page.getByLabel('Title').fill('Still works');
    await context.unrouteAll();
    await page.getByRole('button', { name: 'Try again' }).click();
    await page.locator('iframe[data-ready]').waitFor();
    assert.equal(await page.getByLabel('Title').inputValue(), 'Still works');
  }
});

test('hears only its own frame, and the frame only this page', async (t) => {
  const page = await start(t);
  const before = await picture(page);
  const other = 'Sent by another window';
  const toPage = JSON.stringify({ instead: [other], isClosed: true, tapped: other, notes: [other] });
  const toFrame = JSON.stringify({ message: message('fullscreen', { title: other }), variant: 0, isSmall: true, isDark: true, again: 1 });
  // A window of the same site that holds a handle on both, as an opened tab or another frame would.
  const [tab] = await Promise.all([page.waitForEvent('popup'), page.evaluate(() => void open(location.href, '_blank'))]);
  await tab.waitForLoadState();
  await tab.evaluate(([toPage, toFrame]) => {
    opener.postMessage(toPage, '*');
    opener.postMessage(JSON.stringify({ ready: true }), '*');
    opener.frames[0].postMessage(toFrame, '*');
  }, [toPage, toFrame]);
  await page.evaluate((toPage) => postMessage(toPage, '*'), toPage);
  await page.waitForTimeout(500);
  assert.equal(await page.getByText(other).count(), 0);
  assert((await picture(page)).equals(before), 'the phone changed');
  await show(page, message('modal', { title: 'From the page' }));
  assert(!(await picture(page)).equals(before), 'the phone still listens to the page');
});
