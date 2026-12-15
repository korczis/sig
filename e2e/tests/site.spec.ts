import AxeBuilder from '@axe-core/playwright';
import { expect, test, type Page } from '@playwright/test';
import { consoleErrors } from './coverage';

const expected = process.env.EXPECTED_SHA;

// The shell of every page (site/layout.html): the commit it was built from, the Flowbite Pro
// marketing navbar that collapses under lg into Flowbite's collapse, the Explore dropdown, the
// sitemap footer, the landing's sections, llms.txt, WCAG 2.2 AA and no sideways scroll.

// What the page says it was built from; a production check requires the commit it judges.
async function servedCommit(page: Page): Promise<string> {
  const response = await page.request.get('revision.txt', {
    headers: { 'cache-control': 'no-cache' },
  });
  expect(response.ok(), 'revision.txt answers').toBe(true);
  const commit = (await response.text()).trim();
  expect(commit).toMatch(/^[0-9a-f]{40}$/);
  if (expected) expect(commit, 'the page is built from the commit under test').toBe(expected);
  return commit;
}

test('the page is built from one commit, and says which', async ({ page }) => {
  const commit = await servedCommit(page);
  const health = await page.request.get('api/health.json');
  expect(health.ok()).toBe(true);
  expect(await health.json()).toEqual({ status: 'ok', commit });

  await page.goto('./');
  await expect(page.locator('meta[name="sig-commit"]')).toHaveAttribute('content', commit);
  const link = page.locator('#commit');
  await expect(link).toHaveText(commit.slice(0, 7));
  await expect(link).toHaveAttribute('href', `https://github.com/korczis/sig/commit/${commit}`);
});

test('the page explains SIG, with no console error', async ({ page }) => {
  const errors = consoleErrors(page);
  await page.goto('./');
  await expect(page).toHaveTitle(/SIG/);
  await expect(page.getByRole('heading', { level: 1 })).toHaveText(
    'A private receptionist that answers from documented knowledge',
  );
  for (const name of [
    'Ask SIG',
    'What SIG is now',
    'How a run works',
    'Every feature, on every surface',
    'Every entity has its own page',
    'Related projects',
    'API, MCP and WebMCP',
    'Questions, answered',
  ]) {
    await expect(page.getByRole('heading', { level: 2, name, exact: true })).toBeVisible();
  }
  await expect(page.getByRole('heading', { name: 'The receptionist' })).toBeVisible();
  // The hero's figures are the derived ones.
  const features = await (await page.request.get('api/features.json')).json();
  const search = await (await page.request.get('api/search.json')).json();
  const stats = page.getByRole('definition');
  await expect(stats.filter({ hasText: String(features.features.length) }).first()).toBeVisible();
  await expect(stats.filter({ hasText: String(search.pages.length) }).first()).toBeVisible();
  // The stylesheet applied: the brand mark is the brand colour, not an unstyled span.
  const mark = page.locator('nav a').first().locator('span').first();
  await expect(mark).not.toHaveCSS('background-color', 'rgba(0, 0, 0, 0)');
  expect(errors).toEqual([]);
});

test('the menu reaches every section, the catalogues and the source', async ({
  page,
}, testInfo) => {
  await page.goto('./');
  const menu = page.locator('#navbar-menu');
  const toggle = page.getByRole('button', { name: 'Open the menu' });
  const narrow = testInfo.project.name === 'mobile';
  const open = async () => {
    if (narrow && !(await menu.isVisible())) await toggle.click();
  };
  if (narrow) {
    // Narrow: the menu is collapsed until Flowbite's collapse opens it, and closes again.
    await expect(menu).toBeHidden();
    await toggle.click();
    await expect(menu).toBeVisible();
    await expect(toggle).toHaveAttribute('aria-expanded', 'true');
    await toggle.click();
    await expect(menu).toBeHidden();
  } else {
    await expect(toggle).toBeHidden();
    await expect(menu).toBeVisible();
  }
  for (const [name, id] of [
    ['Ask SIG', 'ask'],
    ['API', 'api'],
    ['FAQ', 'faq'],
  ]) {
    await open();
    await menu.getByRole('link', { name, exact: true }).click();
    await expect(page).toHaveURL(new RegExp(`#${id}$`));
    await expect(page.locator(`#${id}`)).toBeInViewport();
  }
  // Explore: wide, Flowbite's dropdown lists every catalogue with its count; narrow, the menu
  // lists them in its own flow.
  const search = await (await page.request.get('api/search.json')).json();
  const issues = search.pages.filter((p: { kind: string }) => p.kind === 'Issue').length;
  await open();
  let catalogues = menu.getByRole('list', { name: 'Explore' });
  if (!narrow) {
    await expect(catalogues).toBeHidden();
    await menu.getByRole('button', { name: 'Explore' }).click();
    catalogues = page.locator('#explore-menu');
  } else {
    await expect(menu.getByRole('button', { name: 'Explore' })).toBeHidden();
  }
  await expect(catalogues.getByRole('link', { name: `Issues ${issues}` })).toBeVisible();
  await catalogues.getByRole('link', { name: /^Issues/ }).click();
  await expect(page).toHaveURL(/\/issues\/$/);
  await expect(page.getByRole('heading', { level: 1 })).toHaveText('Issues');
  await expect(page.locator('#explore-menu a[aria-current="page"]')).toHaveText(/^Issues/);
  await page.goto('./');
  await open();
  await menu.getByRole('link', { name: 'Features', exact: true }).click();
  await expect(page).toHaveURL(/\/features\/$/);
  await expect(page.locator('nav [aria-current="page"]').first()).toHaveText('Features');
  // The footer: the catalogues, the hub, the source, the OpenAPI document, llms.txt, the sitemap.
  await page.goto('./');
  const footer = page.getByRole('contentinfo');
  const hub = 'https://korczis.github.io/';
  await expect(footer.getByRole('link', { name: "The owner's hub" })).toHaveAttribute('href', hub);
  await expect(footer.getByRole('link', { name: 'Source' })).toHaveAttribute(
    'href',
    'https://github.com/korczis/sig',
  );
  for (const [name, href] of [
    ['OpenAPI', 'api/openapi.json'],
    ['llms.txt', 'llms.txt'],
    ['Sitemap', 'sitemap.xml'],
    ['Decisions', 'decisions/'],
  ]) {
    await expect(footer.getByRole('link', { name, exact: true })).toHaveAttribute('href', href);
  }
});

test('what SIG is now names every capability SIG has', async ({ page }) => {
  await page.goto('./#now');
  const list = page.getByRole('list', { name: 'What SIG does' });
  await expect(list).toBeVisible();
  for (const name of [
    'sig know',
    'know.search',
    'sig ask',
    'receptionist.answer',
    'sig dev',
    'sig mcp',
    'sig_core.wasm',
    'webmcp.js',
    'scripts/routes.mjs',
  ]) {
    await expect(list.locator('code', { hasText: name }).first()).toBeVisible();
  }
});

test('the MCP view names every tool sig mcp serves, as api/mcp.json lists them', async ({
  page,
}) => {
  const errors = consoleErrors(page);
  const mcp = await (await page.request.get('api/mcp.json')).json();
  expect(mcp.tools.length).toBeGreaterThan(0);
  await page.goto('./#api');
  const tab = page.getByRole('tab', { name: "MCP on the owner's machine" });
  await tab.click();
  await expect(tab).toHaveAttribute('aria-selected', 'true');
  await expect(page).toHaveURL(/tab=mcp/);
  const panel = page.getByRole('tabpanel', { name: "MCP on the owner's machine" });
  await expect(panel).toBeVisible();
  await expect(panel).toContainText(`with ${mcp.tools.length} read-only tools`);
  await expect(panel.getByRole('link', { name: 'api/mcp.json' })).toHaveAttribute(
    'href',
    'api/mcp.json',
  );
  await expect(panel.getByRole('link', { name: "the server's source" })).toHaveAttribute(
    'href',
    mcp.source,
  );
  const table = panel.getByRole('table', { name: 'The MCP tools of sig mcp' });
  const rows = table.locator('tbody tr');
  await expect(rows).toHaveCount(mcp.tools.length);
  for (const tool of mcp.tools) {
    const row = table.getByRole('row', { name: new RegExp(`^${tool.name} `) });
    await expect(row.getByRole('rowheader', { name: tool.name, exact: true })).toBeVisible();
    await expect(row).toContainText(tool.title);
    for (const arg of tool.arguments) await expect(row.getByRole('cell').last()).toContainText(arg);
  }
  // Every tool is named in what SIG does, too.
  const now = page.getByRole('list', { name: 'What SIG does' });
  for (const tool of mcp.tools) {
    await expect(now.locator('code', { hasText: tool.name }).first()).toBeAttached();
  }
  // The open view meets WCAG 2.2 AA and fits a 390 px screen.
  const results = await new AxeBuilder({ page })
    .include('#panel-mcp')
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'])
    .analyze();
  expect(results.violations.map((v) => v.id)).toEqual([]);
  const overflow = await page.evaluate(
    () => document.documentElement.scrollWidth - window.innerWidth,
  );
  expect(overflow).toBeLessThanOrEqual(0);
  expect(errors).toEqual([]);
});

test('llms.txt describes the site from the same data', async ({ page }) => {
  const response = await page.request.get('llms.txt');
  expect(response.ok()).toBe(true);
  const text = await response.text();
  const commit = (await (await page.request.get('revision.txt')).text()).trim();
  expect(text).toMatch(/^# SIG\n\n> SIG is the owner's private receptionist/);
  expect(text).toContain(`built from commit ${commit}`);
  const webmcp = await (await page.request.get('api/webmcp.json')).json();
  for (const tool of webmcp.tools) expect(text).toContain(`- ${tool.name}(`);
  const mcp = await (await page.request.get('api/mcp.json')).json();
  const served = text.split('\n## MCP tools of sig mcp\n')[1].split('\n## ')[0];
  for (const tool of mcp.tools) {
    expect(served).toContain(`- ${tool.name}(${tool.arguments.join(', ')}): ${tool.title}. `);
  }
  // Every entity page is listed, at its canonical address.
  const search = await (await page.request.get('api/search.json')).json();
  for (const p of search.pages.filter((x: { kind: string }) => x.kind !== 'Page')) {
    expect(text).toContain(`](https://korczis.github.io/sig/${p.path}): `);
  }
});

test('the landing meets WCAG 2.2 AA and does not scroll sideways', async ({ page }, testInfo) => {
  await page.goto('./');
  if (testInfo.project.name === 'dark') await expect(page.locator('html')).toHaveClass(/dark/);
  else await expect(page.locator('html')).not.toHaveClass(/dark/);
  const results = await new AxeBuilder({ page })
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'])
    .analyze();
  expect(
    results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target).join(', ')}`),
  ).toEqual([]);
  const overflow = await page.evaluate(
    () => document.documentElement.scrollWidth - window.innerWidth,
  );
  expect(overflow).toBeLessThanOrEqual(0);
});
