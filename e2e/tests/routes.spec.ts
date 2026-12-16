import AxeBuilder from '@axe-core/playwright';
import { expect, test, type Page } from '@playwright/test';
import { consoleErrors } from './coverage';

// Every route of the site (rule project.every-entity-has-a-page, issue I017): the pages of
// api/search.json, which scripts/routes.mjs derived with sitemap.xml from the same routes. Each one
// loads, has one h1, its canonical address, a breadcrumb below the landing, JSON-LD that parses,
// its components mounted (the facts and sections of an entity, the Alpine filter of a catalogue),
// no console error, no sideways scroll, and WCAG 2.2 AA, at 1280 and 390 px and in the dark. The
// routes are split into shards, so the browsers judge them in parallel.
const SITE = 'https://korczis.github.io/sig/';
const SHARDS = 6;

type Entry = { path: string; kind: string; title: string; description: string };

async function pages(page: Page): Promise<Entry[]> {
  return (await (await page.request.get('api/search.json')).json()).pages;
}

async function judge(page: Page, entry: Entry, axe: boolean) {
  const errors = consoleErrors(page);
  const response = await page.goto(`./${entry.path}`);
  expect(response?.status(), entry.path).toBe(200);
  await expect(page.locator('h1'), entry.path).toHaveCount(1);
  await expect(page.locator('link[rel="canonical"]')).toHaveAttribute(
    'href',
    `${SITE}${entry.path}`,
  );
  await expect(page.locator('meta[name="description"]')).toHaveAttribute(
    'content',
    entry.description,
  );
  for (const prop of ['og:title', 'og:description', 'og:image', 'og:url']) {
    await expect(page.locator(`meta[property="${prop}"]`), prop).toHaveCount(1);
  }
  await expect(page.locator('meta[name="twitter:card"]')).toHaveAttribute(
    'content',
    'summary_large_image',
  );
  const graphs = await page.locator('script[type="application/ld+json"]').allTextContents();
  const types = graphs.flatMap((g) =>
    JSON.parse(g)['@graph'].map((n: { '@type': string }) => n['@type']),
  );
  // Alpine has mounted: the theme toggle says what the page shows.
  await expect(page.locator('#theme-toggle')).toHaveAttribute(
    'aria-pressed',
    String(await page.evaluate(() => document.documentElement.classList.contains('dark'))),
  );
  expect(await page.evaluate(() => typeof (window as any).Alpine?.start)).toBe('function');
  if (entry.path === '') {
    expect(types).toEqual(['WebSite', 'SoftwareSourceCode', 'FAQPage']);
  } else {
    expect(types, entry.path).toContain('BreadcrumbList');
    await expect(page.getByRole('navigation', { name: 'Breadcrumb' })).toBeVisible();
    if (entry.kind === 'Page') {
      // A catalogue: its Alpine filter counts what it lists.
      const items = page.locator('#catalogue-list > li');
      const n = await items.count();
      expect(n).toBeGreaterThan(0);
      await expect(page.getByRole('status').first()).toHaveText(`${n} of ${n} shown`);
      expect(types).toContain('CollectionPage');
    } else {
      // An entity: its facts and the sections its kind is composed of, each linked.
      await expect(page.locator('[data-component="facts"]')).toBeVisible();
      expect(await page.locator('[data-component]').count()).toBeGreaterThan(1);
      await expect(page.getByRole('link', { name: 'Ask SIG about it' })).toBeVisible();
    }
  }
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
  expect(overflow, `${entry.path} scrolls sideways`).toBeLessThanOrEqual(0);
  if (axe) {
    const results = await new AxeBuilder({ page })
      .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'])
      .analyze();
    const violations = results.violations.map((v) => `${v.id}: ${v.nodes.map((x) => x.target)}`);
    expect(violations, entry.path).toEqual([]);
  }
  expect(errors, entry.path).toEqual([]);
}

for (let shard = 0; shard < SHARDS; shard++) {
  test(`every route loads and mounts its components (shard ${shard + 1} of ${SHARDS})`, async ({
    page,
  }) => {
    test.setTimeout(300_000);
    const all = await pages(page);
    for (const entry of all.filter((_, i) => i % SHARDS === shard)) await judge(page, entry, true);
  });
}

test('the routes are the sitemap, and robots.txt names it', async ({ page }) => {
  const all = await pages(page);
  const sitemap = await (await page.request.get('sitemap.xml')).text();
  const locs = [...sitemap.matchAll(/<loc>([^<]+)<\/loc>/g)].map((m) => m[1]);
  expect(locs).toEqual(all.map((p) => `${SITE}${p.path}`));
  const robots = await page.request.get('robots.txt');
  expect(robots.ok()).toBe(true);
  expect(await robots.text()).toContain(`Sitemap: ${SITE}sitemap.xml`);
  // One title and one description per page, each its own.
  expect(new Set(all.map((p) => p.title)).size).toBe(all.length);
  expect(new Set(all.map((p) => p.description)).size).toBe(all.length);
  // Every kind of entity has pages, and each entity page has its own card.
  const kinds = new Set(all.map((p) => p.kind));
  const every = ['Feature', 'Intent', 'Decision', 'Milestone', 'Issue', 'Rule', 'Gate', 'Workflow'];
  for (const kind of [...every, 'Job', 'Record', 'Project']) {
    expect(kinds.has(kind), kind).toBe(true);
  }
  const card = await page.request.get('og/features.png');
  expect(card.headers()['content-type']).toContain('image/png');
});

test('an entity page links its mentions, its breadcrumb and its neighbours', async ({ page }) => {
  const errors = consoleErrors(page);
  await page.goto('./issues/i017/');
  await expect(page.getByRole('heading', { level: 1 })).toContainText('I017');
  const crumbs = page.getByRole('navigation', { name: 'Breadcrumb' });
  await expect(crumbs.getByRole('link', { name: 'Issues' })).toHaveAttribute(
    'href',
    '../../issues/',
  );
  await expect(crumbs.getByRole('link', { name: 'Home' })).toHaveAttribute('href', '../../');
  // The facts link the milestone and the issues it depends on, through the one link function.
  const facts = page.locator('[data-component="facts"]');
  await expect(facts.getByRole('link', { name: 'M004' })).toHaveAttribute(
    'href',
    '../../milestones/m004/',
  );
  await expect(facts.getByRole('link', { name: 'I011' })).toHaveAttribute(
    'href',
    '../../issues/i011/',
  );
  const more = page.getByRole('navigation', { name: 'More issues' });
  await more.getByRole('link', { name: /Next/ }).click();
  await expect(page).toHaveURL(/\/issues\/i018\/$/);
  await page.getByRole('link', { name: 'Ask SIG about it' }).click();
  await expect(page).toHaveURL(/\?q=I018/);
  await expect(page.locator('#ask-q')).toHaveValue(/^I018 /);
  // A feature names its surfaces, and its record's Markdown is rendered with its links resolved.
  await page.goto('./features/entity-pages/');
  await expect(
    page.getByRole('list', { name: 'On every surface' }).getByRole('listitem'),
  ).toHaveCount(7);
  await page.goto('./records/workflows-readme/');
  const prose = page.locator('[data-component="prose"]');
  await expect(prose.getByRole('link', { name: 'plan.md' })).toHaveAttribute(
    'href',
    '../../records/workflows-plan/',
  );
  // An intent is its steps, in order.
  await page.goto('./intents/receptionist-answer/');
  await expect(page.locator('[data-component="steps"] li').first()).toContainText(
    'majordomus.start',
  );
  expect(errors).toEqual([]);
});

test('the 404 page links home and is not indexed', async ({ page }) => {
  const errors = consoleErrors(page);
  await page.goto('./404.html');
  await expect(page.getByRole('heading', { level: 1 })).toHaveText('This page does not exist');
  await expect(page.locator('meta[name="robots"]')).toHaveAttribute('content', 'noindex, follow');
  await page.getByRole('link', { name: 'Every feature' }).click();
  await expect(page).toHaveURL(/\/features\/$/);
  expect(errors).toEqual([]);
});
