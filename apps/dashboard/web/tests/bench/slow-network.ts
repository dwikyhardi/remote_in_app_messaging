// What a slow network costs when opening the editor: old build against new, first visit and after a reload.
// Run by hand: node tests/bench/slow-network.ts old=<web dir> new=<web dir> [--mbps 20] [--rtt 40] [--rounds 3]
// Chrome cannot slow down the phone's frame through its own tools (the frame runs in another process), so a small
// proxy between Chrome and the server slows every byte the same way: one shared line of `mbps`, and `rtt` per request.
import { createServer, request as ask } from 'node:http';
import { existsSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { setTimeout as sleep } from 'node:timers/promises';
import { chromium } from 'playwright-core';
import { sample, startDashboard } from '../harness.ts';

const dirs: Record<string, string> = {};
let mbps = 20, rtt = 40, rounds = 3;
for (let i = 2; i < process.argv.length; i++) {
  const arg = process.argv[i]!;
  const [, name, dir] = /^(old|new)=(.+)$/.exec(arg) ?? [];
  if (name) dirs[name] = resolve(dir!);
  else if (arg === '--mbps') mbps = Number(process.argv[++i]);
  else if (arg === '--rtt') rtt = Number(process.argv[++i]);
  else if (arg === '--rounds') rounds = Number(process.argv[++i]);
}
if (!dirs.old || !dirs.new) throw new Error('Usage: node tests/bench/slow-network.ts old=<web dir> new=<web dir> [--mbps 20] [--rtt 40] [--rounds 3]');

/** A proxy to `target` that sends at most `mbps` in all, each answer after `rtt` ms. Counts the bytes it sends. */
async function slowProxy(target: string) {
  const bytesPerMs = (mbps * 1e6) / 8 / 1000;
  let free = 0; // When the line is free again, in ms.
  const counter = { bytes: 0 };
  const server = createServer((incoming, outgoing) => {
    const url = new URL(incoming.url!, target);
    const forward = ask(url, { method: incoming.method, headers: { ...incoming.headers, host: url.host } }, async (answer) => {
      await sleep(rtt);
      outgoing.writeHead(answer.statusCode!, answer.headers);
      for await (const chunk of answer as AsyncIterable<Buffer>) {
        const now = performance.now();
        free = Math.max(free, now) + chunk.length / bytesPerMs;
        counter.bytes += chunk.length;
        await sleep(free - now);
        outgoing.write(chunk);
      }
      outgoing.end();
    });
    incoming.pipe(forward);
  });
  await new Promise<void>((done) => server.listen(0, '127.0.0.1', done));
  const { port } = server.address() as { port: number };
  return { url: `http://127.0.0.1:${port}`, counter, close: () => server.close() };
}

const results: Record<string, Record<string, number[]>> = {};
const add = (build: string, metric: string, value: number) => ((results[metric] ??= {})[build] ??= []).push(value);
const browser = await chromium.launch({ channel: 'chrome' });
try {
  for (let round = 0; round < rounds; round++) {
    for (const build of round % 2 ? ['new', 'old'] : ['old', 'new']) {
      // Each build with the server program built with it, if there is one: the old page does not load under the new policy.
      const own = join(dirs[build]!, '../bin/iam_dashboard');
      const server = await startDashboard({ web: dirs[build]!, ...(existsSync(own) && { server: own }) });
      const proxy = await slowProxy(server.url);
      try {
        const env = await server.shop();
        await server.fill(env, sample('valid/every-field.json'));
        const context = await browser.newContext({ viewport: { width: 1400, height: 900 } });
        await context.addCookies([{ ...server.cookie(), url: proxy.url }]);
        const page = await context.newPage();
        const title = page.getByRole('textbox', { name: /^Title(?! text)/ }).first();
        for (const visit of ['first visit', 'after a reload']) {
          proxy.counter.bytes = 0;
          const start = performance.now();
          await (visit === 'first visit' ? page.goto(`${proxy.url}/#/shop/production/messages/every_field`) : page.reload());
          await title.waitFor({ timeout: 120_000 });
          add(build, `${visit}: form can be used (ms)`, performance.now() - start);
          // The old page draws the phone together with the form; the new one says when its frame is ready.
          if (build === 'new') await page.locator('iframe[data-ready]').waitFor({ timeout: 120_000 });
          add(build, `${visit}: phone shown (ms)`, performance.now() - start);
          await sleep(1500);
          add(build, `${visit}: KB sent`, proxy.counter.bytes / 1000);
        }
        await context.close();
      } finally {
        proxy.close();
        await server.stop();
      }
    }
  }
} finally {
  await browser.close();
}
const median = (values: number[] = []) => [...values].sort((a, b) => a - b)[Math.floor(values.length / 2)] ?? NaN;
console.log(`${mbps} Mbit/s shared, ${rtt} ms per request, ${rounds} rounds, median:`);
console.log(`${''.padEnd(40)}${'old'.padStart(10)}${'new'.padStart(10)}`);
for (const [metric, byBuild] of Object.entries(results)) console.log(`${metric.padEnd(40)}${median(byBuild.old).toFixed(0).padStart(10)}${median(byBuild.new).toFixed(0).padStart(10)}`);
