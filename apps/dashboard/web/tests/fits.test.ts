// Every page at a phone's width and with the browser's text twice as large: nothing may stick out sideways.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { openPage, sample, startDashboard } from './harness.ts';

let dashboard: Awaited<ReturnType<typeof startDashboard>>;
before(async () => {
  dashboard = await startDashboard();
  const env = await dashboard.shop();
  const long = { id: 'a-message-with-quite-a-long-id-and-a-long-title', layout: 'modal', variants: [{ content: { title: 'A title that goes on for longer than one line of a phone', body: 'Body' } }] };
  await dashboard.fill(env, [...sample('valid/layouts.json'), long]);
  await dashboard.publish(env, 'First version');
  // A draft with a broken message, which cannot be published.
  await dashboard.fill(env, [...sample('valid/every-field.json'), long, { id: 'off', enabled: 'yes', variants: [{ content: { title: 'Off' } }] }]);
  await dashboard.api('POST', `${env}/tokens`, { name: 'Android' }).catch(() => {});
});
after(() => dashboard.stop());

const shop = '#/shop/production';
const pages = ['#/', `${shop}/messages`, `${shop}/new`, `${shop}/messages/nothing`, `${shop}/messages/every_field`, `${shop}/check`, `${shop}/publish`, `${shop}/history`, `${shop}/history/1`, `${shop}/delivery`, `${shop}/settings`];

for (const [name, width, text] of [['a 360 px phone', 360, 16], ['a 360 px phone with double text size', 360, 32], ['a desktop with double text size', 1280, 32]] as const) {
  test(`every page fits ${name}`, async (t) => {
    const page = await openPage(t, dashboard, '', { viewport: { width, height: 800 }, allow: /CORS|Access-Control|net::ERR_FAILED/ });
    const cdp = await page.context().newCDPSession(page);
    await cdp.send('Page.setFontSizes', { fontSizes: { standard: text, fixed: Math.round(text * 0.8125) } });
    for (const address of pages) {
      await page.goto(`${dashboard.url}/${address}`);
      await page.waitForLoadState('networkidle');
      await page.locator('#main > *').first().waitFor();
      assert.equal(await page.evaluate(() => getComputedStyle(document.body).fontSize), `${(15 * text) / 16}px`, 'the text size of the browser reaches the page');
      const wide = await page.evaluate(() => {
        const out = [...document.querySelectorAll('body *')].filter((element) => {
          const box = element.getBoundingClientRect();
          return box.width > 0 && box.right > innerWidth + 1 && getComputedStyle(element).position !== 'fixed' && !element.closest('[popover], dialog, .preview');
        });
        return { scroll: document.documentElement.scrollWidth, out: out.slice(0, 3).map((element) => `${element.tagName}.${element.className}: ${element.textContent?.slice(0, 40)}`) };
      });
      assert(wide.scroll <= width, `${address} scrolls sideways: ${wide.scroll} px, ${wide.out.join(' | ')}`);
    }
    await page.context().clearCookies();
    await page.goto(`${dashboard.url}/#/`);
    await page.getByRole('heading', { name: 'Log in' }).waitFor();
    assert(await page.evaluate(() => document.documentElement.scrollWidth) <= width, 'login');
  });
}
