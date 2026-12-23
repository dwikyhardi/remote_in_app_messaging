// Runs the real server with an empty data folder, and real Chrome with an empty profile.
// Build first: `tool/build.sh`, or only `npm run build` here after a change to the page.
import assert from 'node:assert/strict';
import { spawn, type ChildProcess } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, type TestContext } from 'node:test';
import { chromium, type Browser, type BrowserContextOptions, type Page } from 'playwright-core';

const here = (path: string) => new URL(path, import.meta.url).pathname;
export const program = process.env.IAM_PROGRAM ?? here('../../dist/bin/iam_dashboard');
export const webDir = process.env.IAM_WEB_DIR ?? here('../dist');
export const samples = here('../../samples');
/** The messages of a file in `samples/`, such as `valid/every-field.json`. */
export function sample(name: string): Record<string, any>[] {
  const document = JSON.parse(readFileSync(join(samples, name), 'utf8'));
  return Array.isArray(document) ? document : document.messages;
}

export const account = { username: 'tester', password: 'only-for-testing' };

export interface Dashboard {
  url: string;
  /** Asks the server as the logged-in account. Throws unless it works. */
  api: (method: string, path: string, body?: unknown) => Promise<any>;
  /** Adds an app with the environments Production and Staging and returns the path of its API, such as `/api/apps/shop/envs/production`. */
  shop: (slug?: string) => Promise<string>;
  /** Puts messages into the drafts of an environment. */
  fill: (env: string, messages: unknown[]) => Promise<any>;
  publish: (env: string, note?: string) => Promise<any>;
  cookie: () => { name: string; value: string };
  stop: () => Promise<void>;
}

/** Starts a server. `setup: false` leaves it without an account and gives the setup code. `server` is another server program. */
export async function startDashboard({ setup = true, web = webDir, env = {}, server = program }: { setup?: boolean; web?: string; env?: Record<string, string>; server?: string } = {}): Promise<Dashboard & { setupCode: string; dataDir: string }> {
  assert(existsSync(server), `${server} is missing. Run tool/build.sh first.`);
  assert(existsSync(join(web, 'index.html')), `${web} has no page. Run npm run build first.`);
  const dataDir = mkdtempSync(join(tmpdir(), 'iam-test-'));
  const child: ChildProcess = spawn(server, ['serve'], { env: { IAM_HOST: '127.0.0.1', IAM_PORT: '0', IAM_DATA_DIR: dataDir, IAM_WEB_DIR: web, IAM_CONFIG_FILE: '', IAM_PUBLIC_URL: '', ...env }, stdio: ['ignore', 'pipe', 'pipe'] });
  let said = '';
  const [url, setupCode] = await new Promise<[string, string]>((resolve, reject) => {
    const hear = (chunk: Buffer) => {
      said += chunk;
      const [, address] = /^Listening on (\S+?)\/?$/m.exec(said) ?? [];
      const [, code] = /^Setup code: (\S+)$/m.exec(said) ?? [];
      if (address && code) resolve([address, code]);
    };
    child.stdout!.on('data', hear);
    child.stderr!.on('data', hear);
    child.on('exit', () => reject(new Error(`The server stopped: ${said}`)));
  });
  let cookie = '';
  const api = async (method: string, path: string, body?: unknown) => {
    const response = await fetch(url + path, { method, headers: { 'X-Requested-With': 'iam-dashboard', 'Content-Type': 'application/json', ...(cookie && { Cookie: cookie }) }, ...(body !== undefined && { body: typeof body === 'string' ? body : JSON.stringify(body) }) });
    const text = await response.text();
    if (!response.ok) throw new Error(`${method} ${path}: ${response.status} ${text}`);
    cookie = response.headers.get('set-cookie')?.split(';')[0] || cookie;
    return text ? JSON.parse(text) : null;
  };
  if (setup) await api('POST', '/api/setup', { token: setupCode, ...account });
  const draft = (env: string) => api('GET', `${env}/draft`);
  const dashboard = {
    url, api, setupCode, dataDir,
    shop: async (slug = 'shop') => {
      await api('POST', '/api/apps', { slug, name: slug[0]!.toUpperCase() + slug.slice(1), envs: [{ slug: 'production', name: 'Production' }, { slug: 'staging', name: 'Staging' }] });
      return `/api/apps/${slug}/envs/production`;
    },
    fill: async (env: string, messages: unknown[]) => api('POST', `${env}/import?mode=replace&draftRev=${(await draft(env)).draftRev}`, { version: 1, messages }),
    publish: async (env: string, note = '') => {
      const { draftRev, published } = await draft(env);
      return api('POST', `${env}/publish`, { draftRev, publishedNumber: published?.number ?? null, note });
    },
    cookie: () => {
      const [name, value] = cookie.split(/=(.*)/s);
      return { name: name!, value: value! };
    },
    stop: async () => {
      child.removeAllListeners('exit');
      const gone = new Promise((resolve) => child.once('exit', resolve));
      child.kill();
      await gone;
      rmSync(dataDir, { recursive: true, force: true });
    },
  };
  return dashboard;
}

let browser: Promise<Browser> | undefined;
/** One Chrome for a whole test file. */
export const chrome = () => (browser ??= chromium.launch({ channel: 'chrome', headless: !process.env.HEADED }));
after(async () => (await browser)?.close());

/** Opens `address`, such as `#/shop/production/messages`, as the logged-in account. The test fails when the page logs an error or breaks the content policy. */
export async function openPage(t: TestContext, dashboard: Dashboard, address = '', { loggedIn = true, allow, ...options }: BrowserContextOptions & { loggedIn?: boolean; /** Errors this test expects. */ allow?: RegExp } = {}): Promise<Page> {
  const context = await (await chrome()).newContext({ viewport: { width: 1280, height: 900 }, ...options });
  context.setDefaultTimeout(8000);
  if (loggedIn && dashboard.cookie().value) await context.addCookies([{ ...dashboard.cookie(), url: dashboard.url }]);
  const page = await context.newPage();
  const faults: string[] = [];
  const add = (text: string) => void (allow?.test(text) || faults.push(text));
  page.on('pageerror', (error) => add(String(error)));
  // Chrome logs every answer above 399, which many tests want.
  page.on('console', (message) => message.type() === 'error' && !message.text().startsWith('Failed to load resource') && add(message.text()));
  t.after(async () => {
    // A route of the test may still be reading an answer; closing first would break it after the test ended.
    if (!page.isClosed()) await page.unrouteAll({ behavior: 'wait' });
    await context.close();
    assert.deepEqual(faults, [], 'the page logged errors');
  });
  await page.goto(`${dashboard.url}/${address}`);
  return page;
}
