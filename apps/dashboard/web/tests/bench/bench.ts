// Compares two builds of the page in the same session: typing, page changes and opening.
// Run by hand, not by `npm test`, on a quiet computer:
//   node tests/bench/bench.ts old=<web dir> new=<web dir> [--rounds 5] [--keep-json file] [--force] [--typing-only]
// --typing-only opens the editor by its address and measures only typing, for a build whose other pages are not ready.
// A web dir is what `tool/build.sh web` puts into dist/web, with its compressed copies and preview/.
//
// How it measures, the same way for both builds:
// - Time zero is the `timeStamp` of the real browser event (keydown, pointerup), or the navigation start.
//   It already includes the wait before the page could handle the event.
// - The end is the first screen frame whose pixels show the result. The frames come from a CDP screencast,
//   which sends a frame every time the screen changes, with the time it was taken. The old page paints into
//   a canvas, maybe a frame or more after the event, so neither the DOM nor Event Timing can say when the
//   character is visible; pixels can, and mean the same for both builds. Chrome takes a frame when it has put it
//   together, a little before the display shows it, so these times are a few ms below Event Timing's.
// - Typing: each letter is first typed slowly, and the pixels of the Title box are kept after each one. Then
//   the same letters are typed on a fixed timetable, and a key counts as on screen at the first frame that
//   equals the box after that letter or a later one. So no build profits from frames that come late or
//   show several letters at once. The timetable does not wait for the page, as people do not either.
// - Event Timing (`duration`, rounded to 8 ms, ends at the next paint after the handlers) is printed too.
//   Chrome reports only events of 16 ms or more; a missing one counts as 16, so fast keys are not dropped.
// - Page changes and opening: the end is the first frame in which the heading and the first line of the
//   main content look as they do once the page is quiet.
// - Both builds run with the same data, in turn (old, new, new, old, ...), each in a fresh browser context
//   of one real Chrome, 1400 x 900 at 2x as on a Retina screen. Each runs with the server program built
//   with it (`<web dir>/../bin/iam_dashboard`, else this one), because the page's content policy and
//   caching come from there: the old page does not load under the new, stricter policy.
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, readdirSync, writeFileSync } from 'node:fs';
import { availableParallelism, loadavg } from 'node:os';
import { join, resolve } from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { inflateSync } from 'node:zlib';
import { chromium, type Browser, type CDPSession, type Locator, type Page } from 'playwright-core';
import { sample, startDashboard } from '../harness.ts';

const usage = 'Usage: node tests/bench/bench.ts old=<web dir> new=<web dir> [--rounds 5] [--keep-json file] [--force] [--typing-only]';
const dirs: Record<string, string> = {};
let rounds = 5;
let keepJson: string | undefined;
let force = false;
let typingOnly = false;
for (let i = 2; i < process.argv.length; i++) {
  const arg = process.argv[i]!;
  const [, name, dir] = /^(old|new)=(.+)$/.exec(arg) ?? [];
  if (name) dirs[name] = resolve(dir!);
  else if (arg === '--rounds') rounds = Number(process.argv[++i]);
  else if (arg === '--keep-json') keepJson = process.argv[++i];
  else if (arg === '--force') force = true;
  else if (arg === '--typing-only') typingOnly = true;
  else (console.error(usage), process.exit(2));
}
if (!dirs.old || !dirs.new || !(rounds >= 1)) (console.error(usage), process.exit(2));
const builds = ['old', 'new'] as const;
type Build = (typeof builds)[number];

// ---- A quiet computer -------------------------------------------------

function busy(): string | undefined {
  const cores = availableParallelism();
  const load = loadavg()[0]!;
  if (load > cores / 2) return `the load average of the last minute is ${load.toFixed(1)}, more than half of the ${cores} cores`;
  const building = /flutter_tools\.snapshot|frontend_server|dart2js|dart2wasm|dart compile|gradle|xcodebuild|(^|\/)docker(-buildx|-compose)? .*(\sbuild\b|--build)/;
  for (const line of execFileSync('ps', ['-Ao', 'pid=,%cpu=,command='], { encoding: 'utf8' }).split('\n')) {
    const [, pid, cpu, command = ''] = /^\s*(\d+)\s+([\d.]+)\s+(.*)$/.exec(line) ?? [];
    if (Number(pid) === process.pid || !building.test(command)) continue;
    // IDEs and `flutter run` keep some of these open all day; they matter only while they work.
    if (Number(cpu) < 5) continue;
    return `this is running: ${command.slice(0, 160)}`;
  }
}
const reason = busy();
if (reason) {
  console.error(`The computer is busy: ${reason}.\nMeasurements would not be fair. Wait, or add --force.`);
  if (!force) process.exit(1);
}
// The display may not go to sleep: Chrome would stop drawing frames.
if (process.platform === 'darwin') spawn('caffeinate', ['-d', '-w', String(process.pid)], { stdio: 'ignore' }).unref();

for (const build of builds) {
  const files = readdirSync(dirs[build]!, { recursive: true }).map(String);
  console.log(`${build}: ${dirs[build]} (${files.some((file) => file.endsWith('.br')) ? 'compressed' : 'NOT compressed'}${files.some((file) => file.startsWith('preview/')) ? ', with preview/' : ''})`);
}

// ---- Screen frames --------------------------------------------------

interface Frame { t: number; arrived: number; data: string; deviceWidth: number }
interface Rect { x: number; y: number; width: number; height: number }

/** Records every frame Chrome draws, with the time it was taken. */
async function record(page: Page, cdp: CDPSession): Promise<Frame[]> {
  const frames: Frame[] = [];
  cdp.on('Page.screencastFrame', ({ data, metadata, sessionId }) => {
    // At once: Chrome drops frames while two are not acknowledged.
    cdp.send('Page.screencastFrameAck', { sessionId }).catch(() => {});
    frames.push({ t: metadata.timestamp! * 1000, arrived: Date.now(), data, deviceWidth: metadata.deviceWidth });
  });
  const { width, height } = page.viewportSize()!;
  await cdp.send('Page.startScreencast', { format: 'png', maxWidth: width, maxHeight: height });
  return frames;
}

/** Decodes a PNG frame (8 bits, RGB or RGBA, as Chrome writes them) down to `bottom` CSS pixels. */
function decode(frame: Frame, bottom: number) {
  const png = Buffer.from(frame.data, 'base64');
  let width = 0, height = 0, channels = 0;
  const parts: Buffer[] = [];
  for (let at = 8; at < png.length;) {
    const length = png.readUInt32BE(at);
    const type = png.toString('latin1', at + 4, at + 8);
    const body = png.subarray(at + 8, at + 8 + length);
    if (type === 'IHDR') {
      [width, height, channels] = [body.readUInt32BE(0), body.readUInt32BE(4), body[9] === 6 ? 4 : 3];
      assert(body[8] === 8 && (body[9] === 2 || body[9] === 6) && body[12] === 0, 'Chrome sent a PNG of an unknown kind.');
    } else if (type === 'IDAT') parts.push(body);
    at += 12 + length;
  }
  const raw = inflateSync(Buffer.concat(parts));
  // Frames are as wide as the window in CSS pixels or less, never cropped.
  const scale = width / frame.deviceWidth;
  const stride = width * channels;
  const rows = Math.min(height, Math.ceil(bottom * scale));
  const out = new Uint8Array(stride * rows);
  for (let y = 0; y < rows; y++) {
    const filter = raw[y * (stride + 1)]!;
    const from = y * (stride + 1) + 1;
    for (let x = 0; x < stride; x++) {
      const left = x >= channels ? out[y * stride + x - channels]! : 0;
      const up = y ? out[(y - 1) * stride + x]! : 0;
      const upLeft = x >= channels && y ? out[(y - 1) * stride + x - channels]! : 0;
      const guess = filter === 1 ? left : filter === 2 ? up : filter === 3 ? (left + up) >> 1
        : filter === 4 ? paeth(left, up, upLeft) : 0;
      out[y * stride + x] = raw[from + x]! + guess;
    }
  }
  return { width, rows, channels, stride, scale, out };
}
function paeth(a: number, b: number, c: number) {
  const p = a + b - c, pa = Math.abs(p - a), pb = Math.abs(p - b), pc = Math.abs(p - c);
  return pa <= pb && pa <= pc ? a : pb <= pc ? b : c;
}

/** A fingerprint of the pixels inside `rects` (CSS pixels). */
function look(frame: Frame, rects: Rect[]): string {
  const { width, rows, channels, stride, scale, out } = decode(frame, Math.max(...rects.map((rect) => rect.y + rect.height)));
  const hash = createHash('sha1');
  for (const rect of rects) {
    const x0 = Math.max(0, Math.floor(rect.x * scale)), x1 = Math.min(width, Math.ceil((rect.x + rect.width) * scale));
    const y0 = Math.max(0, Math.floor(rect.y * scale)), y1 = Math.min(rows, Math.ceil((rect.y + rect.height) * scale));
    for (let y = y0; y < y1; y++) hash.update(out.subarray(y * stride + x0 * channels, y * stride + x1 * channels));
    hash.update('|');
  }
  return hash.digest('hex');
}

/** The time of the first frame after `after`, and not after `until`, that looks like one of `targets`. */
function firstSeen(frames: Frame[], rects: Rect[], after: number, targets: Set<string>, until = Infinity): number | undefined {
  return frames.find((frame) => frame.t > after && frame.t <= until && targets.has(look(frame, rects)))?.t;
}

/** Waits until Chrome drew nothing new for a while. A blinking text cursor draws every 500 ms. */
async function quiet(frames: Frame[], ms = 450, max = 10_000) {
  const start = Date.now();
  while (Date.now() - Math.max(start, frames.at(-1)?.arrived ?? 0) < ms && Date.now() - start < max) await sleep(25);
}

// ---- What the page reports -----------------------------------------

// Times are milliseconds since 1970, like the frames. Date.now() - performance.now() follows the
// computer's clock, as Chrome's frame times do.
interface Bench { keys: [string, number, number][]; ups: number[]; events: [string, number, number][]; long: [number, number][] }
function listen() {
  if (window.top !== window) return;
  const epoch = (timeStamp: number) => Date.now() - performance.now() + timeStamp;
  const bench: Bench = { keys: [], ups: [], events: [], long: [] };
  Object.assign(window, { bench });
  addEventListener('keydown', (event) => void bench.keys.push([event.key, event.timeStamp, epoch(event.timeStamp)]), true);
  addEventListener('pointerup', (event) => void bench.ups.push(epoch(event.timeStamp)), true);
  new PerformanceObserver((list) => {
    for (const entry of list.getEntries()) bench.events.push([entry.name, entry.startTime, entry.duration]);
  }).observe({ type: 'event', durationThreshold: 16, buffered: true } as PerformanceObserverInit);
  new PerformanceObserver((list) => {
    for (const entry of list.getEntries()) bench.long.push([epoch(entry.startTime), entry.duration]);
  }).observe({ type: 'longtask', buffered: true });
}
const reported = (page: Page) => page.evaluate(() => (window as unknown as { bench: Bench }).bench);

// ---- The pages ------------------------------------------------------

// The old page names things through Flutter's semantics tree, the new one through HTML; both are asked
// for the same visible thing. Only the first line of a probe counts: the rest may fill in later.
const heading = (page: Page, name: string) => page.getByRole('heading', { name, exact: true }).or(page.getByRole('banner', { name, exact: true })).first();
const named = (page: Page, name: RegExp) => page.getByRole('heading', { name }).or(page.getByRole('banner', { name })).or(page.getByRole('button', { name })).or(page.getByRole('link', { name })).or(page.getByRole('group', { name })).or(page.getByText(name)).first();
const pages = {
  messages: (page: Page) => [heading(page, 'Messages'), named(page, /^Every field\b/)],
  history: (page: Page) => [heading(page, 'History'), named(page, /^Version 1 \(live now\)/)],
  delivery: (page: Page) => [heading(page, 'Delivery'), heading(page, 'Read address')],
  editor: (page: Page) => [named(page, /^13 warnings\./), page.getByRole('button', { name: /^Warning When it shows: screen path\./ }).or(page.getByRole('link', { name: /^Warning When it shows: screen path\./ })).first()],
};
const navigation = (page: Page, name: string) => page.getByRole('tab', { name, exact: true }).or(page.getByRole('navigation', { name: 'Pages' }).getByRole('link', { name, exact: true })).first();
const titleBox = (page: Page) => page.getByRole('textbox', { name: /^Title(?! text)/ }).first();

async function rectsOf(probes: Locator[]): Promise<Rect[]> {
  return Promise.all(probes.map(async (probe) => {
    const box = await probe.boundingBox();
    assert(box, `${probe} has no place on the screen.`);
    return { ...box, height: Math.min(box.height, 40) };
  }));
}

/**
 * Waits for the probes and for the screen to stop changing, then finds the first frame after `after` that looks
 * like now. A reload shows the same page as before, so there only frames of the new document count: Chrome
 * keeps showing the old one until the new one paints, and none can come before its HTML arrives.
 */
async function painted(frames: Frame[], probes: Locator[], after: number, what: string, reloaded?: number) {
  for (const probe of probes) await probe.waitFor({ state: 'visible', timeout: 30_000 });
  await quiet(frames);
  const rects = await rectsOf(probes);
  const settled = look(frames.at(-1)!, rects);
  const before = frames.findLast((frame) => frame.t <= after);
  assert(reloaded || !before || look(before, rects) !== settled, `${what}: the probes looked the same before.`);
  const seen = firstSeen(frames, rects, reloaded ?? after, new Set([settled]));
  assert(seen !== undefined, `${what}: no frame showed the page.`);
  return seen - after;
}

// ---- One visit ------------------------------------------------------

const letters = 'abcdefghijklmnopqrstuvwxyzabcdefghijklmn'; // 40
const human = [...letters].map((_, i) => i * 120);
const bursts = [...letters].map((_, i) => Math.floor(i / 10) * 800 + (i % 10) * 30);
const samples: Record<string, Record<Build, number[]>> = {};
const add = (metric: string, build: Build, ...values: number[]) => (samples[metric] ??= { old: [], new: [] })[build].push(...values);

async function visit(browser: Browser, build: Build, server: Awaited<ReturnType<typeof startDashboard>>) {
  const context = await browser.newContext({ viewport: { width: 1400, height: 900 }, deviceScaleFactor: 2 });
  try {
    context.setDefaultTimeout(30_000);
    await context.addCookies([{ ...server.cookie(), url: server.url }]);
    await context.addInitScript(listen);
    const page = await context.newPage();
    const cdp = await context.newCDPSession(page);
    const frames = await record(page, cdp);
    const traffic: { at: number; bytes: number }[] = [];
    context.on('requestfinished', async (request) => {
      const at = Date.now();
      const sizes = await request.sizes().catch(() => null);
      if (sizes) traffic.push({ at, bytes: sizes.responseHeadersSize + sizes.responseBodySize });
    });
    const bytes = (from: number, to = Infinity) => traffic.filter(({ at }) => at >= from && at <= to).reduce((sum, { bytes }) => sum + bytes, 0) / 1000;

    if (typingOnly) {
      await page.goto(`${server.url}/#/shop/production/messages/every_field`);
      return await type(page, cdp, frames, build);
    }
    // Opening, with an empty cache, then again.
    for (const kind of ['cold', 'warm']) {
      const from = Date.now();
      await (kind === 'cold' ? page.goto(`${server.url}/#/shop/production/messages`) : page.reload());
      const [start, response] = await page.evaluate(() => [performance.timeOrigin, performance.timeOrigin + performance.getEntriesByType('navigation')[0]!.toJSON().responseStart]);
      const ms = await painted(frames, pages.messages(page), start!, `open ${kind}`, kind === 'warm' ? response : undefined);
      await sleep(500);
      add(`open ${kind}: heading and first row (ms)`, build, ms);
      if (kind === 'cold') add('open cold: KB until painted', build, bytes(from, start! + ms));
      add(`open ${kind}: KB in all`, build, bytes(from));
    }

    // Page changes, by mouse, as people do.
    for (const [from, to] of [['messages', 'history'], ['history', 'delivery'], ['delivery', 'messages'], ['messages', 'editor']] as const) {
      const target = to === 'editor' ? pages.messages(page)[1]! : navigation(page, to[0]!.toUpperCase() + to.slice(1));
      const box = await target.boundingBox();
      assert(box, `No ${to} to click.`);
      await page.mouse.move(box.x + Math.min(box.width / 2, 120), box.y + box.height / 2);
      await sleep(300);
      await page.mouse.down();
      await page.mouse.up();
      await sleep(50);
      const clicked = (await reported(page)).ups.at(-1)!;
      const ms = await painted(frames, pages[to](page), clicked, `${from} to ${to}`);
      add(`change: ${from} to ${to} (ms)`, build, ms);
      add('change: all (ms)', build, ms);
    }

    await type(page, cdp, frames, build);
  } finally {
    await context.close();
  }
}

/** The value of the text box that has the focus, also inside shadow roots. */
const focusedText = (page: Page) => page.evaluate(() => {
  let element = document.activeElement;
  while (element?.shadowRoot?.activeElement) element = element.shadowRoot.activeElement;
  return (element as HTMLTextAreaElement | null)?.value ?? null;
});

async function type(page: Page, cdp: CDPSession, frames: Frame[], build: Build) {
  // Scrolls with the wheel until the Title box is in the upper half.
  const box = titleBox(page);
  await box.waitFor({ state: 'attached' });
  for (let i = 0; i < 30; i++) {
    const { x, y, width } = (await box.boundingBox())!;
    if (y > 120 && y < 450) break;
    await page.mouse.move(x + width / 2, 450);
    await page.mouse.wheel(0, y - 250);
    await sleep(400);
  }
  const place = (await box.boundingBox())!;
  // Right of the text: the cursor goes to the end, in both builds.
  await page.mouse.click(place.x + place.width - 24, place.y + place.height / 2);
  await sleep(600);
  const start = await focusedText(page);
  assert(start === 'Every field', `The Title box has the focus but holds ${JSON.stringify(start)}.`);
  const rects = await rectsOf([box]);
  rects[0]!.height = place.height; // All of the box.

  const press = (key: string) => {
    const code = key === 'Backspace' ? { code: key, windowsVirtualKeyCode: 8 } : { code: `Key${key.toUpperCase()}`, windowsVirtualKeyCode: key.toUpperCase().charCodeAt(0), text: key, unmodifiedText: key };
    return Promise.all([cdp.send('Input.dispatchKeyEvent', { type: 'keyDown', key, ...code }), cdp.send('Input.dispatchKeyEvent', { type: 'keyUp', key, ...code })]);
  };
  const erase = async () => {
    for (let i = 0; i < letters.length; i++) void press('Backspace'), await sleep(40);
    await sleep(800);
    assert.equal(await focusedText(page), start, 'Backspace did not bring the text back.');
  };

  // What the box looks like after each letter, typed slowly.
  const empty = look(frames.at(-1)!, rects);
  const looks: string[] = [];
  for (const letter of letters) {
    await press(letter);
    await sleep(300);
    looks.push(look(frames.at(-1)!, rects));
  }
  assert.equal(new Set([empty, ...looks]).size, letters.length + 1, 'Some letters did not change the box within 300 ms.');
  await erase();

  for (const [name, timetable] of [['120 ms apart', human], ['bursts, 30 ms apart', bursts]] as const) {
    const before = (await reported(page)).keys.length;
    const begin = performance.now() + 100;
    const sent: Promise<unknown>[] = [];
    for (const [i, letter] of [...letters].entries()) {
      await sleep(begin + timetable[i]! - performance.now());
      sent.push(press(letter));
    }
    await Promise.all(sent);
    await sleep(1000);
    const end = Date.now(); // Erasing comes next; its frames do not count.
    assert.equal(await focusedText(page), start + letters, `The box does not hold what was typed ${name}.`);
    const { keys, events, long } = await reported(page);
    const typed = keys.slice(before).filter(([key]) => key.length === 1);
    assert.equal(typed.length, letters.length, 'Not every key press reached the page.');
    let unseen = 0;
    for (const [i, [, timeStamp, at]] of typed.entries()) {
      const seen = firstSeen(frames, rects, at, new Set(looks.slice(i)), end);
      if (seen === undefined) unseen++;
      else add(`typing ${name}: key to screen (ms)`, build, seen - at);
      const entry = events.find(([event, startTime]) => event === 'keydown' && Math.abs(startTime - timeStamp) < 0.01);
      add(`typing ${name}: Event Timing keydown (ms)`, build, entry?.[2] ?? 16);
    }
    add(`typing ${name}: keys never seen on screen`, build, unseen);
    const from = typed[0]![2], to = typed.at(-1)![2] + 500;
    const tasks = long.filter(([startTime, duration]) => startTime + duration > from && startTime < to);
    add(`typing ${name}: long tasks per series`, build, tasks.length);
    add(`typing ${name}: long task time per series (ms)`, build, tasks.reduce((sum, [, duration]) => sum + duration, 0));
    if (name === '120 ms apart') await erase();
  }
}

// ---- The session ----------------------------------------------------

function percentile(values: number[], share: number) {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.max(0, Math.ceil(share * sorted.length) - 1)] ?? NaN;
}

const message = (n: number) => ({
  id: `message-${n}`, enabled: true, layout: 'modal', trigger: { type: 'on_route', routePath: `/page-${n}` },
  variants: [{ weight: 1, content: { title: `Message ${n}`, body: 'A made-up message, long enough to look like one.', primaryCta: { label: 'OK', action: 'close' } } }],
});
const servers = {} as Record<Build, Awaited<ReturnType<typeof startDashboard>>>;
let browser: Browser | undefined;
try {
  for (const build of builds) {
    const own = join(dirs[build]!, '../bin/iam_dashboard');
    const server = (servers[build] = await startDashboard({ web: dirs[build]!, ...(existsSync(own) && { server: own }) }));
    console.log(`${build}: server ${existsSync(own) ? own : 'of this folder'}`);
    const env = await server.shop();
    await server.fill(env, sample('valid/every-field.json'));
    await server.publish(env, 'First');
    await server.fill(env, [...sample('valid/every-field.json'), ...Array.from({ length: 30 }, (_, i) => message(i + 1))]);
    // An older server program blocks the preview frame, and an editor without its preview is too light.
    const policy = (await fetch(`${server.url}/preview/index.html`, { method: 'HEAD' })).headers.get('content-security-policy') ?? '';
    if (existsSync(join(dirs[build]!, 'preview')) && !policy.includes("frame-ancestors 'self'")) {
      console.error(`The server program does not allow the preview frame. Run tool/build.sh server first, or add --force.`);
      if (!force) process.exit(1);
    }
  }
  browser = await chromium.launch({ channel: 'chrome', headless: false });
  console.log(`Chrome ${browser.version()}, ${rounds} rounds. Keep this window alone until it ends.`);
  // Once each without measuring, so that the first build does not pay for starting Chrome's parts.
  for (const build of builds) {
    const context = await browser.newContext();
    await context.addCookies([{ ...servers[build].cookie(), url: servers[build].url }]);
    const page = await context.newPage();
    await page.goto(`${servers[build].url}/#/shop/production/messages${typingOnly ? '/every_field' : ''}`);
    await (typingOnly ? titleBox(page) : pages.messages(page)[1]!).waitFor({ timeout: 30_000 });
    await context.close();
  }
  for (let round = 0; round < rounds; round++) {
    for (const build of round % 2 ? [...builds].reverse() : builds) {
      process.stdout.write(`round ${round + 1}: ${build}... `);
      await visit(browser, build, servers[build]);
      console.log('done');
    }
  }
} finally {
  await browser?.close();
  for (const server of Object.values(servers)) await server.stop();
}

const column = (text: string | number, width: number) => String(text).padStart(width);
const number = (value: number) => (Number.isNaN(value) ? '-' : value >= 100 ? value.toFixed(0) : value.toFixed(1));
console.log(`\n${'median and 95th percentile'.padEnd(56)}${column('old', 9)}${column('p95', 8)}${column('new', 9)}${column('p95', 8)}${column('new/old', 9)}`);
for (const [metric, { old, new: now }] of Object.entries(samples)) {
  const ratio = percentile(now, 0.5) / percentile(old, 0.5);
  console.log(`${metric.padEnd(56)}${column(number(percentile(old, 0.5)), 9)}${column(number(percentile(old, 0.95)), 8)}${column(number(percentile(now, 0.5)), 9)}${column(number(percentile(now, 0.95)), 8)}${column(Number.isFinite(ratio) ? ratio.toFixed(2) : '-', 9)}`);
}
console.log('Event Timing: Chrome reports only events of 16 ms or more; the others count as 16.');
const after = busy();
if (after) console.log(`Warning: at the end, ${after}.`);
if (keepJson) writeFileSync(keepJson, JSON.stringify({ dirs, rounds, chrome: browser?.version(), samples }, null, 2));
