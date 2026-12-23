// Every control has a name, and all text has enough contrast, in light and in dark.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { openPage, sample, startDashboard } from './harness.ts';

let dashboard: Awaited<ReturnType<typeof startDashboard>>;
before(async () => {
  dashboard = await startDashboard();
  const env = await dashboard.shop();
  await dashboard.fill(env, sample('valid/layouts.json'));
  await dashboard.publish(env);
  await dashboard.fill(env, [...sample('valid/layouts.json'), { id: 'broken', layout: 'hologram', variants: [{ content: { title: 'Broken' } }] }]);
  await dashboard.api('POST', `${env}/tokens`, { name: 'Android' });
});
after(() => dashboard.stop());

const shop = '#/shop/production';
const pages = ['#/', `${shop}/messages`, `${shop}/new`, `${shop}/messages/layout_modal`, `${shop}/check`, `${shop}/publish`, `${shop}/history`, `${shop}/history/1`, `${shop}/delivery`, `${shop}/settings`];
const CONTROLS = new Set(['button', 'link', 'textbox', 'searchbox', 'combobox', 'listbox', 'checkbox', 'radio', 'switch', 'slider', 'spinbutton', 'menuitem', 'tab']);

for (const colorScheme of ['light', 'dark'] as const) {
  test(`controls have names and text has contrast, ${colorScheme}`, async (t) => {
    const page = await openPage(t, dashboard, '', { colorScheme, allow: /CORS|Access-Control|net::ERR_FAILED/ });
    const cdp = await page.context().newCDPSession(page);
    for (const address of pages) {
      await page.goto(`${dashboard.url}/${address}`);
      await page.locator('h1').first().waitFor();
      await page.waitForTimeout(400);
      const { nodes } = (await cdp.send('Accessibility.getFullAXTree')) as { nodes: { ignored: boolean; role?: { value: string }; name?: { value: string } }[] };
      const nameless = nodes.filter((node) => !node.ignored && CONTROLS.has(node.role?.value ?? '') && !node.name?.value.trim()).map((node) => node.role!.value);
      assert.deepEqual(nameless, [], `${address}: controls without a name`);
      const poor = await page.evaluate(() => {
        const rgb = (text: string) => (text.match(/[\d.]+/g) ?? []).map(Number);
        const light = ([r, g, b]: number[]) => {
          const [R, G, B] = [r!, g!, b!].map((c) => ((c /= 255) <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
          return 0.2126 * R! + 0.7152 * G! + 0.0722 * B!;
        };
        const background = (element: Element | null): number[] => {
          for (; element; element = element.parentElement) {
            const color = rgb(getComputedStyle(element).backgroundColor);
            if ((color[3] ?? 1) > 0.5) return color.slice(0, 3);
          }
          return rgb(getComputedStyle(document.body).backgroundColor).slice(0, 3);
        };
        const found: string[] = [];
        const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
        const seen = new Set<Element>();
        for (let node = walker.nextNode(); node; node = walker.nextNode()) {
          const element = node.parentElement!;
          if (!node.textContent!.trim() || seen.has(element) || !element.checkVisibility({ opacityProperty: true, visibilityProperty: true }) || element.closest('[disabled], [inert], .sr')) continue;
          seen.add(element);
          const style = getComputedStyle(element);
          const [r, g, b, a = 1] = rgb(style.color);
          const back = background(element);
          const fore = [r!, g!, b!].map((c, i) => c * a + back[i]! * (1 - a));
          const [hi, lo] = [light(fore), light(back)].sort((x, y) => y - x) as [number, number];
          const ratio = (hi + 0.05) / (lo + 0.05);
          const size = parseFloat(style.fontSize);
          const isLarge = size >= 24 || (size >= 18.66 && Number(style.fontWeight) >= 700);
          if (ratio < (isLarge ? 3 : 4.5)) found.push(`${ratio.toFixed(2)} "${node.textContent!.trim().slice(0, 30)}" (${element.className || element.tagName})`);
        }
        return { found, checked: seen.size };
      });
      assert(poor.checked > 3, `${address}: no text found`);
      assert.deepEqual(poor.found, [], `${address}: text with too little contrast`);
    }
  });
}
