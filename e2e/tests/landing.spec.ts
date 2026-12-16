import AxeBuilder from '@axe-core/playwright';
import { expect, test, type Page } from '@playwright/test';
import { consoleErrors, coverage } from './coverage';

// The landing (site/src/landing.js over site/src/viz.js, the Alpine filters of site/src/app.js):
// the features grid and the project cards that scripts/page.mjs rendered from api/features.json
// and api/projects.json, the existence heatmap drawn from the same file, the filters and the
// dark-mode toggle, each kept in the address or in localStorage; a heatmap cell and a card's title
// open the feature's own page.

type Cell = {
  state: 'ok' | 'n/a' | 'gap';
  evidence?: string;
  reason?: string;
  issue?: string | null;
};
type Feature = { id: string; short_title: string; path: string; cells: Record<string, Cell> };
type Features = { commit: string; columns: string[]; gaps: number; features: Feature[] };
type Project = {
  name: string;
  url: string;
  pages: string | null;
  supervised: boolean;
  description: string;
  topics: string[];
};

const READY =
  "Each cell opens its feature's page. Hover a cell for its evidence; the cards below say the same.";

const get = async <T>(page: Page, file: string): Promise<T> =>
  (await page.request.get(file)).json() as Promise<T>;

const shownIds = (page: Page, list: string) =>
  page.locator(`#${list} > li:not([hidden])`).evaluateAll((els) => els.map((e) => e.id));

/** The heatmap's rows (feature short titles), as ECharts holds them. */
function heatmapRows(page: Page) {
  return page.evaluate(() => {
    const box = document.getElementById('matrix-chart')!;
    const chart = (window as any).echarts.getInstanceByDom(box);
    return chart.getOption().yAxis[0].data as string[];
  });
}

/** The page coordinates of the heatmap cell of column x and row y, the chart in view. */
async function cellAt(page: Page, x: number, y: number) {
  return page.evaluate(
    ([cx, cy]) => {
      const box = document.getElementById('matrix-chart')!;
      box.scrollIntoView({ block: 'center', behavior: 'instant' });
      const chart = (window as any).echarts.getInstanceByDom(box);
      const [px, py] = chart.convertToPixel({ xAxisIndex: 0, yAxisIndex: 0 }, [cx, cy]);
      const r = box.getBoundingClientRect();
      return { x: r.left + px, y: r.top + py };
    },
    [x, y],
  );
}

/** The matrix in view (ECharts loads only then), drawn. */
async function matrixReady(page: Page) {
  await page.locator('#matrix-frame').scrollIntoViewIfNeeded();
  await expect(page.locator('#matrix-status')).toHaveText(READY);
  await expect(page.locator('#matrix-chart canvas').first()).toBeVisible();
}

test('the features grid and the heatmap are api/features.json', async ({ page }) => {
  const errors = consoleErrors(page);
  const doc = await get<Features>(page, 'api/features.json');
  await page.goto('./#features');
  await matrixReady(page);
  expect(await shownIds(page, 'feature-list')).toEqual(doc.features.map((f) => `feature-${f.id}`));
  for (const f of doc.features) {
    const card = page.locator(`#feature-${f.id}`);
    const title = card.getByRole('heading', { level: 3 });
    await expect(title).toHaveText(f.short_title);
    await expect(title.getByRole('link')).toHaveAttribute('href', `features/${f.id}/`);
    const surfaces = card.getByRole('list', { name: `${f.short_title} on every surface` });
    for (const c of doc.columns) await expect(surfaces).toContainText(`${c}: ${f.cells[c].state}`);
    // The card is light: its record and its evidence are on its page, which says them.
    await expect(card.getByRole('link', { name: f.path })).toHaveCount(0);
  }
  expect(await heatmapRows(page)).toEqual(doc.features.map((f) => f.short_title));
  // A cell opens its feature's own page.
  const last = doc.features.length - 1;
  const at = await cellAt(page, 0, last);
  await page.mouse.click(at.x, at.y);
  await expect(page).toHaveURL(new RegExp(`/features/${doc.features[last].id}/$`));
  await expect(page.getByRole('heading', { level: 1 })).toBeVisible();
  expect(errors).toEqual([]);
});

test('the related projects are api/projects.json, each with its page', async ({ page }) => {
  const doc = await get<{ hub: string; projects: Project[] }>(page, 'api/projects.json');
  await page.goto('./#projects');
  const list = page.getByRole('list', { name: 'Related projects', exact: true });
  await expect(list.locator(':scope > li')).toHaveCount(doc.projects.length);
  await expect(page.locator('#project-count')).toHaveText(
    `${doc.projects.length} of ${doc.projects.length} shown`,
  );
  for (const p of doc.projects) {
    const heading = list.getByRole('heading', { level: 3, name: p.name, exact: true });
    await expect(heading).toBeVisible();
    await expect(heading.getByRole('link')).toHaveAttribute('href', /^projects\/[a-z0-9-]+\/$/);
    const repo = list.getByRole('link', { name: `${p.name} repository`, exact: true });
    await expect(repo).toHaveAttribute('href', p.url);
    const site = list.getByRole('link', { name: `${p.name} site`, exact: true });
    if (p.pages) await expect(site).toHaveAttribute('href', p.pages);
    else await expect(site).toHaveCount(0);
  }
  const section = page.locator('#projects');
  await expect(section.getByRole('link', { name: "the owner's hub" })).toHaveAttribute(
    'href',
    doc.hub,
  );
  await expect(section.getByRole('link', { name: 'api/projects.json' })).toHaveAttribute(
    'href',
    'api/projects.json',
  );
});

test('the filters narrow the grid and the heatmap, and live in the address', async ({ page }) => {
  const errors = consoleErrors(page);
  const doc = await get<Features>(page, 'api/features.json');
  const projects = await get<{ projects: Project[] }>(page, 'api/projects.json');
  await page.goto('./#features');
  await matrixReady(page);
  const text = page.getByRole('searchbox', { name: 'Words in a feature' });
  const surface = page.getByRole('combobox', { name: 'Surface' });

  // One surface's gaps: the grid and the heatmap show exactly those features. With no gap left
  // anywhere (the baseline may only shrink, to zero) the first surface's filter shows none.
  const column =
    doc.columns.find((c) => doc.features.some((f) => f.cells[c].state === 'gap')) ??
    doc.columns[0];
  const withGap = doc.features.filter((f) => f.cells[column].state === 'gap');
  const pick = withGap[0] ?? doc.features[0];
  await surface.selectOption(`gap-${column}`);
  await expect(page).toHaveURL(new RegExp(`[?&]surface=gap-${column}`));
  expect(await shownIds(page, 'feature-list')).toEqual(withGap.map((f) => `feature-${f.id}`));
  await expect.poll(() => heatmapRows(page)).toEqual(withGap.map((f) => f.short_title));
  await expect(page.locator('#feature-count')).toHaveText(
    `${withGap.length} of ${doc.features.length} shown`,
  );

  // Words: every word must be in the feature's text.
  await surface.selectOption({ index: 0 });
  await text.fill(doc.features[0].id);
  await expect(page).toHaveURL(new RegExp(`[?&]feature=${doc.features[0].id}`));
  await expect(page.locator(`#feature-${doc.features[0].id}`)).toBeVisible();
  await text.fill('zzqxv-nothing');
  await expect(page.locator('#feature-count')).toHaveText(`0 of ${doc.features.length} shown`);

  // A filtered view is a link; an unknown surface is ignored.
  await page.goto(`./?surface=gap-${column}&feature=${pick.id}#features`);
  await expect(text).toHaveValue(pick.id);
  await expect(surface).toHaveValue(`gap-${column}`);
  const shown = await shownIds(page, 'feature-list');
  if (withGap.length) expect(shown).toContain(`feature-${pick.id}`);
  else expect(shown).toEqual([]);
  await page.goto('./?surface=bogus#features');
  await expect(surface).toHaveValue('');
  await expect(page.locator('#feature-count')).toHaveText(
    `${doc.features.length} of ${doc.features.length} shown`,
  );

  // The projects: supervised only, then the name of one.
  const kind = page.getByRole('combobox', { name: 'Kind' });
  await kind.selectOption('supervised');
  const supervised = projects.projects.filter((p) => p.supervised).length;
  await expect(page.locator('#project-count')).toHaveText(
    `${supervised} of ${projects.projects.length} shown`,
  );
  await expect(page).toHaveURL(/[?&]kind=supervised/);
  await kind.selectOption({ index: 0 });
  await page.getByRole('searchbox', { name: 'Words in a project' }).fill(projects.projects[0].name);
  await expect(
    page.getByRole('heading', { level: 3, name: projects.projects[0].name, exact: true }),
  ).toBeVisible();
  expect(errors).toEqual([]);
});

test('dark mode toggles, is remembered, and redraws the heatmap', async ({ page }, testInfo) => {
  const errors = consoleErrors(page);
  await page.goto('./');
  await matrixReady(page);
  const html = page.locator('html');
  const toggle = page.getByRole('button', { name: 'Dark mode' });
  const startsDark = testInfo.project.name === 'dark';
  const ink = () =>
    page.evaluate(() => {
      const box = document.getElementById('matrix-chart');
      const chart = (window as any).echarts.getInstanceByDom(box);
      return chart.getOption().yAxis[0].axisLabel.color as string;
    });
  await expect(toggle).toHaveAttribute('aria-pressed', String(startsDark));
  await expect.poll(ink).toBe(startsDark ? '#f9fafb' : '#111827');
  await toggle.click();
  await expect(html).toHaveClass(startsDark ? /^(?!.*\bdark\b)/ : /\bdark\b/);
  await expect(toggle).toHaveAttribute('aria-pressed', String(!startsDark));
  await expect.poll(ink).toBe(startsDark ? '#111827' : '#f9fafb');
  expect(await page.evaluate(() => localStorage.getItem('color-theme'))).toBe(
    startsDark ? 'light' : 'dark',
  );
  await page.reload();
  await expect(toggle).toHaveAttribute('aria-pressed', String(!startsDark));
  await expect(html).toHaveClass(startsDark ? /^(?!.*\bdark\b)/ : /\bdark\b/);
  // Both themes meet WCAG 2.2 AA, at this width, without a sideways scroll.
  const results = await new AxeBuilder({ page })
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'])
    .analyze();
  expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target)}`)).toEqual([]);
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
  expect(overflow).toBeLessThanOrEqual(0);
  expect(errors).toEqual([]);
});

// What a reader's first visit downloads before any interaction: the page, its stylesheet, font
// and scripts; never ECharts (1 MB), sig_core.wasm (850 kB) or the records, which load on use.
// The bound is measured: about 520 kB uncompressed for the fixture's projects, about 560 kB with
// the owner's live ones (GitHub Pages then compresses it further). New content pays for itself:
// the CI catalogues and a 16th feature card took it to 608 kB, so a feature card carries no
// evidence tooltips and no record link (its page has both), and a card's filter text holds only
// what the card does not show, which brought it to 581 kB (2026-12-16).
const FIRST_LOAD_BYTES = 600_000;

test('the first load stays light; the heavy parts load when they are used', async ({ page }) => {
  const errors = consoleErrors(page);
  const sizes = new Map<string, number>();
  page.on('response', async (r) => {
    const body = await r.body().catch(() => Buffer.alloc(0));
    sizes.set(new URL(r.url()).pathname, body.length);
  });
  await page.goto('./');
  await page.waitForLoadState('networkidle');
  const paths = [...sizes.keys()];
  for (const heavy of ['echarts.min.js', 'sig_core.wasm', 'knowledge.json', 'features.json']) {
    expect(paths.some((p) => p.endsWith(heavy)), heavy).toBe(false);
  }
  const total = [...sizes.values()].reduce((a, b) => a + b, 0);
  expect(total, `${total} bytes: ${paths.join(', ')}`).toBeLessThan(FIRST_LOAD_BYTES);
  // Scrolled to, the heatmap mounts.
  await matrixReady(page);
  expect([...sizes.keys()].some((p) => p.endsWith('echarts.min.js'))).toBe(true);
  // From a cold page, the first call of a tool and the first question answer with hits.
  await page.goto('./?cold');
  const found = await page.evaluate(() =>
    (window as any).sigTools.call('know_search', { query: 'receptionist', limit: 3 }),
  );
  expect(found.structuredContent.hits.length).toBeGreaterThan(0);
  await page.goto('./?colder');
  await page.getByRole('searchbox', { name: 'Your question' }).fill('receptionist');
  await page.getByRole('button', { name: 'Ask', exact: true }).click();
  await expect(page.getByRole('article', { name: 'Answer' })).toContainText('[1]');
  expect(errors).toEqual([]);
});

test('the heatmap maximizes, Escape restores it, and the state is a link', async ({ page }) => {
  await page.goto('./#features');
  await matrixReady(page);
  const figure = page.locator('#matrix-frame');
  const button = page.locator('#matrix-maximize');
  await expect(button).toHaveText('Maximize');
  await button.click();
  await expect(figure).toHaveClass(/\bis-max\b/);
  await expect(button).toHaveAttribute('aria-pressed', 'true');
  await expect(button).toHaveText('Restore');
  await expect(page).toHaveURL(/[?&]matrix=max/);
  const viewport = page.viewportSize()!;
  const box = (await page.locator('#matrix-chart').boundingBox())!;
  expect(box.height).toBeGreaterThan(viewport.height / 2);
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
  expect(overflow).toBeLessThanOrEqual(0);
  await page.keyboard.press('Escape');
  await expect(figure).not.toHaveClass(/\bis-max\b/);
  await expect(button).toBeFocused();
  await expect(page).not.toHaveURL(/matrix=max/);
  await page.goto('./?matrix=max#features');
  await expect(figure).toHaveClass(/\bis-max\b/);
  await expect(button).toHaveText('Restore');
});

test('every line of assets/landing.js and assets/viz.js runs', async ({ page }, testInfo) => {
  test.skip(testInfo.project.name !== 'desktop', 'one browser run measures the scripts');
  const { measured, check } = coverage(page, ['landing.js', 'viz.js']);
  const doc = await get<Features>(page, 'api/features.json');
  const toggle = page.getByRole('button', { name: 'Dark mode' });
  const text = page.getByRole('searchbox', { name: 'Words in a feature' });
  const surface = page.getByRole('combobox', { name: 'Surface' });

  // Every cell state in the first row, so the tooltip says each kind of note.
  const [first] = doc.features;
  const planted: Features = JSON.parse(JSON.stringify(doc));
  const cells: Cell[] = [
    { state: 'ok', evidence: 'planted <b>evidence</b>' },
    { state: 'n/a', reason: 'planted reason' },
    { state: 'gap', issue: 'I999' },
    { state: 'gap', issue: null },
  ];
  cells.forEach((cell, x) => {
    planted.features[0].cells[doc.columns[x]] = cell;
  });
  await page.route('**/api/features.json', (route) => route.fulfill({ json: planted }));
  await measured(async () => {
    await page.goto('./?feature=&surface=bogus#features');
    await matrixReady(page);
    for (const [x, words] of [
      // Text, not markup: the tooltip shows the tags as typed.
      [0, 'planted <b>evidence</b>'],
      [1, 'planted reason'],
      [2, 'I999'],
      [3, 'no issue yet'],
    ] as const) {
      const at = await cellAt(page, x, 0);
      await page.mouse.move(at.x, at.y);
      await expect(page.locator('#matrix-chart')).toContainText(words);
    }
    // Filters redraw it; the theme redraws it.
    await text.fill(first.id);
    await expect.poll(() => heatmapRows(page)).toEqual([first.short_title]);
    await text.fill('');
    await surface.selectOption('gap');
    await surface.selectOption({ index: 0 });
    await toggle.click();
    await toggle.click();
    // The maximize toggle, Escape when it is and is not maximized.
    await page.keyboard.press('Escape');
    await page.locator('#matrix-maximize').click();
    await page.keyboard.press('Escape');
    // Narrow, the surface names turn.
    await page.setViewportSize({ width: 390, height: 844 });
    await toggle.click();
    await expect
      .poll(() =>
        page.evaluate(() => {
          const box = document.getElementById('matrix-chart');
          const chart = (window as any).echarts.getInstanceByDom(box);
          return chart.getOption().xAxis[0].axisLabel.rotate;
        }),
      )
      .toBe(45);
    await page.setViewportSize({ width: 1280, height: 800 });
    // The one door to ECharts refuses a box without a size.
    const refused = await page.evaluate(async () => {
      const { ecInit } = await import(new URL('assets/viz.js', document.baseURI).href);
      const box = document.createElement('div');
      box.id = 'nowhere';
      try {
        ecInit(box);
        return 'drawn';
      } catch (e) {
        return (e as Error).message;
      }
    });
    expect(refused).toBe('viz: #nowhere has no size');
    // ECharts is loaded once, however often a chart asks for it.
    const again = await page.evaluate(async () => {
      const { library } = await import(new URL('assets/viz.js', document.baseURI).href);
      const src = new URL('assets/echarts.min.js', document.baseURI).href;
      return library(src) === library(src);
    });
    expect(again).toBe(true);
    // A cell follows its card's link; the test keeps the click, so this document stays.
    await page.evaluate(() =>
      document.addEventListener(
        'click',
        (event) => {
          const a = (event.target as Element).closest('#feature-list h3 a') as HTMLAnchorElement;
          if (!a) return;
          event.preventDefault();
          (window as any).__followed = a.href;
        },
        true,
      ),
    );
    const at = await cellAt(page, 0, 0);
    await page.mouse.click(at.x, at.y);
    await expect
      .poll(() => page.evaluate(() => (window as any).__followed))
      .toMatch(new RegExp(`/features/${first.id}/$`));
  });

  // Without api/features.json the page says so once the matrix is seen, and the filters work.
  await page.unroute('**/api/features.json');
  await page.route('**/api/features.json', (route) => route.fulfill({ status: 404, body: 'gone' }));
  await measured(async () => {
    await page.goto('./?missing');
    await expect(page.locator('#matrix-status')).toHaveText('Loading the matrix…');
    await page.locator('#matrix-frame').scrollIntoViewIfNeeded();
    await expect(page.locator('#matrix-status')).toHaveText(
      'The heatmap could not load: api/features.json answered HTTP 404.',
    );
    await text.fill(first.id);
    await expect(page.locator(`#feature-${first.id}`)).toBeVisible();
  });
  // Without ECharts the page says so too.
  await page.unroute('**/api/features.json');
  await page.route('**/assets/echarts.min.js', (route) => route.fulfill({ status: 404, body: 'x' }));
  await measured(async () => {
    await page.goto('./?noecharts#features');
    await expect(page.locator('#matrix-status')).toHaveText(
      'The heatmap could not load: assets/echarts.min.js did not load.',
    );
  });
  check(3);
});
