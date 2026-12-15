import { expect, test, type Page } from '@playwright/test';
import { consoleErrors, coverage } from './coverage';

// The Alpine components every page shares (site/src/app.js) and the search ranking (search.js):
// the theme store, the filters with their order kept in the address, the navbar's search over
// api/search.json, and the tabs with the arrow keys. Alpine is self-hosted (assets/alpine.esm.js).

const search = (page: Page) => page.getByRole('searchbox', { name: 'Search SIG' });

async function openMenu(page: Page) {
  const toggle = page.getByRole('button', { name: 'Open the menu' });
  if (await toggle.isVisible()) await toggle.click();
  await expect(search(page)).toBeVisible();
}

test('Alpine is self-hosted and every page mounts it', async ({ page }) => {
  const errors = consoleErrors(page);
  const scripts: string[] = [];
  page.on('request', (r) => scripts.push(r.url()));
  await page.goto('./decisions/');
  await expect(page.getByRole('status').first()).toHaveText(/^\d+ of \d+ shown$/);
  expect(await page.evaluate(() => typeof (window as any).Alpine.store('theme').toggle)).toBe(
    'function',
  );
  expect(scripts.some((u) => u.endsWith('/assets/alpine.esm.js'))).toBe(true);
  expect(scripts.filter((u) => !u.startsWith(new URL(page.url()).origin))).toEqual([]);
  expect(errors).toEqual([]);
});

test('the search finds every kind of page and opens the best match', async ({ page }) => {
  const errors = consoleErrors(page);
  await page.goto('./');
  await openMenu(page);
  const box = search(page);
  await box.fill('I017');
  const results = page.getByRole('list', { name: 'Search results' });
  await expect(results.getByRole('link').first()).toContainText('Every public entity of SIG');
  await expect(page.locator('#site-search-results [role="status"]')).toHaveText(
    /pages? match "I017"/,
  );
  await box.fill('zzqxv');
  await expect(page.locator('#site-search-results [role="status"]')).toHaveText(
    'No page matches "zzqxv"',
  );
  await box.fill('I017');
  await box.press('Enter');
  await expect(page).toHaveURL(/\/issues\/i017\/$/);
  expect(errors).toEqual([]);
});

test('a catalogue filters and sorts, and keeps both in the address', async ({ page }) => {
  await page.goto('./issues/?sort=title&filter=wasm');
  const status = page.getByRole('status').first();
  const words = page.getByRole('searchbox', { name: 'Words in issues' });
  const sort = page.getByRole('combobox', { name: 'Sort' });
  await expect(words).toHaveValue('wasm');
  await expect(sort).toHaveValue('title');
  await words.fill('');
  const titles = () => page.locator('#catalogue-list > li:not([hidden]) h2').allTextContents();
  const sorted = [...(await titles())].sort((a, b) =>
    a.toLowerCase().localeCompare(b.toLowerCase()),
  );
  expect(await titles()).toEqual(sorted);
  await sort.selectOption('date');
  await expect(page).toHaveURL(/sort=date/);
  await sort.selectOption('order');
  await expect(page).not.toHaveURL(/sort=/);
  await expect(page.locator('#catalogue-list > li h2').first()).toContainText('Land ADR 0006');
  const n = await page.locator('#catalogue-list > li').count();
  await expect(status).toHaveText(`${n} of ${n} shown`);
});

test('the tabs follow the arrow keys and live in the address', async ({ page }) => {
  await page.goto('./?tab=webmcp#api');
  const tab = (name: string) => page.getByRole('tab', { name });
  await expect(tab('WebMCP in your browser')).toHaveAttribute('aria-selected', 'true');
  await expect(page.locator('#panel-webmcp')).toBeVisible();
  await expect(page.locator('#panel-static')).toBeHidden();
  await tab('WebMCP in your browser').press('ArrowRight');
  await expect(tab("MCP on the owner's machine")).toBeFocused();
  await expect(page).toHaveURL(/tab=mcp/);
  await page.keyboard.press('Home');
  await expect(tab('Static API')).toHaveAttribute('aria-selected', 'true');
  await expect(page).not.toHaveURL(/tab=/);
});

test('every line of assets/app.js and assets/search.js runs', async ({ page }, testInfo) => {
  test.skip(testInfo.project.name !== 'desktop', 'one browser run measures the scripts');
  const { measured, check } = coverage(page, ['app.js', 'search.js']);

  // The landing: the theme both ways, the filters, the search, the tabs.
  await measured(async () => {
    await page.goto('./?surface=bogus&tab=webmcp');
    const toggle = page.getByRole('button', { name: 'Dark mode' });
    await toggle.click();
    await toggle.click();
    const words = page.getByRole('searchbox', { name: 'Words in a feature' });
    await words.fill('wasm');
    await page.getByRole('combobox', { name: 'Surface' }).selectOption('gap');
    // Back to a state the address held: the filter reads it again.
    await page.evaluate(() => {
      history.pushState(null, '', '?feature=core');
      history.pushState(null, '', '?feature=page');
      history.back();
    });
    await expect(words).toHaveValue('core');
    // The search: loaded on focus, every match, none, cleared, Enter with and without a match.
    const box = search(page);
    await box.focus();
    await box.fill('zzqxv');
    await expect(page.locator('#site-search-results [role="status"]')).toHaveText(
      'No page matches "zzqxv"',
    );
    await box.press('Enter');
    await box.fill('');
    await expect(page.locator('#site-search-results')).toBeHidden();
    await box.fill('issues');
    await expect(
      page.getByRole('list', { name: 'Search results' }).getByRole('link').first(),
    ).toBeVisible();
    await box.press('Escape');
    await expect(page.locator('#site-search-results')).toBeHidden();
    // Enter follows the best match; the test keeps the click, so this document stays.
    await page.evaluate(() =>
      document.addEventListener(
        'click',
        (event) => {
          const a = (event.target as Element).closest(
            '#site-search-results a',
          ) as HTMLAnchorElement;
          if (!a) return;
          event.preventDefault();
          (window as any).__followed = a.href;
        },
        true,
      ),
    );
    await box.fill('decisions');
    await box.press('Enter');
    await expect
      .poll(() => page.evaluate(() => (window as any).__followed))
      .toMatch(/\/decisions\/$/);
    // The tabs: a click, every key, and one that is not theirs.
    const tablist = page.getByRole('tablist', { name: 'Ways in' });
    await page.getByRole('tab', { name: 'Static API' }).click();
    for (const key of ['ArrowLeft', 'ArrowRight', 'End', 'Home', 'a']) await tablist.press(key);
    // The ranking itself, with what the site's own pages never give it.
    const ranked = await page.evaluate(async () => {
      const { rank } = await import(new URL('assets/search.js', document.baseURI).href);
      const pages = [
        { title: 'Beta alpha', kind: 'K', description: '', text: '' },
        { title: 'Alpha', kind: 'K', description: '', text: '' },
        { title: 'Gamma', kind: 'K', description: 'alpha', text: '' },
        { title: 'Alpha beta', kind: 'K', description: '', text: '' },
      ];
      return {
        all: rank(pages, 'alpha').map((p: { title: string }) => p.title),
        none: rank(pages, '  '),
      };
    });
    expect(ranked).toEqual({ all: ['Alpha', 'Alpha beta', 'Beta alpha', 'Gamma'], none: [] });
  });

  // A catalogue: the order, by title, by date and back, and an order it does not offer.
  await measured(async () => {
    await page.goto('./issues/?sort=bogus');
    const sort = page.getByRole('combobox', { name: 'Sort' });
    await expect(sort).toHaveValue('order');
    for (const value of ['title', 'date', 'order']) await sort.selectOption(value);
  });

  // The search without its index says so.
  await page.route('**/api/search.json', (route) => route.fulfill({ status: 404, body: 'gone' }));
  await measured(async () => {
    await page.goto('./decisions/');
    await search(page).fill('decision');
    await expect(page.locator('#site-search-results [role="status"]')).toHaveText(
      'The search could not load: api/search.json answered HTTP 404',
    );
  });
  await page.unroute('**/api/search.json');
  check(3);
});
