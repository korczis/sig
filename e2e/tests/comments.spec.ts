import { expect, test, type Page } from '@playwright/test';
import { sitemapRoutes } from './sitemap';

// No page shows an HTML comment as text (issue I038; production at d77813d showed the markers of
// the derived regions of .ai/repo/adrs/README.md and .ai/repo/features/README.md, `<!--
// derived:begin adrs -->`, on /records/adrs-readme/ and /records/features-readme/). The check
// reads each page's visible text, the way a reader meets it; the pages are split into shards, so
// the browsers judge them in parallel.
const SHARDS = 4;
const SHOWN = ['derived:begin', 'derived:end', '<!--', '&lt;!--'];

/** The comment markers the page shows as text now; empty when it shows none. */
async function shownComments(page: Page): Promise<string[]> {
  const text = await page.evaluate(() => document.body.innerText);
  return SHOWN.filter((marker) => text.includes(marker));
}

test('the check refuses a comment shown as text and spares one in the markup', async ({ page }) => {
  await page.setContent(
    '<p>&lt;!-- derived:begin adrs --&gt;</p><p>&amp;lt;!-- twice escaped</p>' +
      '<!-- derived:end adrs --><p>The decisions.</p>',
  );
  expect(await shownComments(page)).toEqual(['derived:begin', '<!--', '&lt;!--']);
  await page.setContent('<!-- derived:begin adrs --><p>The decisions.</p>');
  expect(await shownComments(page)).toEqual([]);
});

for (let shard = 0; shard < SHARDS; shard++) {
  test(`no page shows an HTML comment (shard ${shard + 1} of ${SHARDS})`, async ({
    page,
  }, info) => {
    test.skip(info.project.name !== 'desktop', 'the text is the same at every width');
    test.setTimeout(300_000);
    const all = await sitemapRoutes(page);
    expect(all.length).toBeGreaterThan(100);
    const found: string[] = [];
    for (const route of all.filter((_, i) => i % SHARDS === shard)) {
      await page.goto(`./${route}`);
      for (const marker of await shownComments(page)) found.push(`/${route}: ${marker}`);
    }
    expect(found).toEqual([]);
  });
}
