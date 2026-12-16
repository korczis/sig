import { expect, test, type Page } from '@playwright/test';
import { tapOffenders } from './tap';

// Every page of the sitemap at 390 px: each visible link, button and input is a 44x44 CSS px tap
// target, but a link inside running prose (issue I028; the site-audit of production failed
// responsive.tap-targets on the ADR numbers of /records/adrs-readme/, 17 px tall table links).
// The pages are split into shards, so the browsers judge them in parallel.
const SHARDS = 4;

test.use({ viewport: { width: 390, height: 844 } });

async function routes(page: Page): Promise<string[]> {
  const sitemap = await (await page.request.get('sitemap.xml')).text();
  return [...sitemap.matchAll(/<loc>https:\/\/korczis\.github\.io\/sig\/([^<]*)<\/loc>/g)].map(
    (m) => m[1],
  );
}

test('the check refuses a 17 px table link and spares a link inside prose', async ({ page }) => {
  await page.setContent(
    '<p style="font-size:14px">See <a href="#a">the decision</a> for the reasons why.</p>' +
      '<table><tr><td style="font-size:14px;line-height:17px">' +
      '<a href="#b">0001</a></td></tr></table>' +
      '<button style="width:48px;height:48px">x</button>',
  );
  const offenders = await tapOffenders(page);
  expect(offenders).toHaveLength(1);
  // The link's box is the font's content area, not the cell's line height: 17 px on macOS, 15 px
  // in the Linux runner's fonts (run 49801989754). The check judges the box under 44 px either way.
  const [, height] = offenders[0].match(/^a\. "0001" \d+x(\d+)$/) ?? [];
  expect(Number(height)).toBeLessThan(44);
});

for (let shard = 0; shard < SHARDS; shard++) {
  test(`every page's tap targets are 44 px at 390 px (shard ${shard + 1} of ${SHARDS})`, async ({
    page,
  }, info) => {
    test.skip(info.project.name !== 'mobile', 'measured once, at 390 px');
    test.setTimeout(300_000);
    const all = await routes(page);
    expect(all.length).toBeGreaterThan(100);
    const found: string[] = [];
    for (const route of all.filter((_, i) => i % SHARDS === shard)) {
      await page.goto(`./${route}`);
      for (const o of await tapOffenders(page)) found.push(`/${route}: ${o}`);
    }
    expect(found).toEqual([]);
  });
}
