import AxeBuilder from '@axe-core/playwright';
import { expect, test, type Page } from '@playwright/test';

const expected = process.env.EXPECTED_SHA;

// What the page says it was built from; a production check requires the commit it judges.
async function servedCommit(page: Page): Promise<string> {
  const response = await page.request.get('revision.txt', { headers: { 'cache-control': 'no-cache' } });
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
  const errors: string[] = [];
  page.on('console', (message) => {
    if (message.type() === 'error') errors.push(message.text());
  });
  page.on('pageerror', (error) => errors.push(error.message));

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
    'Related projects',
    'API, MCP and WebMCP',
  ]) {
    await expect(page.getByRole('heading', { level: 2, name })).toBeVisible();
  }
  await expect(page.getByRole('heading', { name: 'The receptionist' })).toBeVisible();
  // The hero's figures are the derived ones.
  const features = await (await page.request.get('api/features.json')).json();
  const stats = page.getByRole('definition');
  await expect(stats.filter({ hasText: String(features.features.length) }).first()).toBeVisible();
  // The stylesheet applied: the brand mark is the primary colour, not an unstyled span.
  const mark = page.locator('nav a[href="./"] span').first();
  await expect(mark).not.toHaveCSS('background-color', 'rgba(0, 0, 0, 0)');
  expect(errors).toEqual([]);
});

test('the menu reaches every section, the owner\'s hub and the source', async ({
  page,
}, testInfo) => {
  await page.goto('./');
  const menu = page.locator('#main-menu');
  const toggle = page.getByRole('button', { name: 'Open the menu' });
  const open = async () => {
    if (testInfo.project.name === 'mobile' && !(await menu.isVisible())) await toggle.click();
  };
  if (testInfo.project.name === 'mobile') {
    // Narrow: the menu is collapsed until Flowbite's collapse opens it.
    await expect(menu).toBeHidden();
    await toggle.click();
    await expect(menu).toBeVisible();
    await expect(toggle).toHaveAttribute('aria-expanded', 'true');
  } else {
    await expect(toggle).toBeHidden();
  }
  for (const [name, id] of [
    ['Ask SIG', 'ask'],
    ['What SIG is', 'now'],
    ['Features', 'features'],
    ['Projects', 'projects'],
    ['API and MCP', 'api'],
  ]) {
    await open();
    await menu.getByRole('link', { name, exact: true }).click();
    await expect(page).toHaveURL(new RegExp(`#${id}$`));
    await expect(page.locator(`#${id}`)).toBeInViewport();
  }
  await open();
  const hub = 'https://korczis.github.io/';
  await expect(menu.getByRole('link', { name: "Owner's hub" })).toHaveAttribute('href', hub);
  await expect(page.getByRole('link', { name: 'Source' }).first()).toHaveAttribute(
    'href',
    'https://github.com/korczis/sig',
  );
  // The footer links the hub, the OpenAPI document and llms.txt.
  const footer = page.getByRole('contentinfo');
  await expect(footer.getByRole('link', { name: "The owner's hub" })).toHaveAttribute('href', hub);
  await expect(footer.getByRole('link', { name: 'OpenAPI' })).toHaveAttribute(
    'href',
    'api/openapi.json',
  );
  await expect(footer.getByRole('link', { name: 'llms.txt' })).toHaveAttribute('href', 'llms.txt');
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
  ]) {
    await expect(list.locator('code', { hasText: name }).first()).toBeVisible();
  }
});

test('llms.txt describes the page from the same data', async ({ page }) => {
  const response = await page.request.get('llms.txt');
  expect(response.ok()).toBe(true);
  const text = await response.text();
  const commit = (await (await page.request.get('revision.txt')).text()).trim();
  expect(text).toMatch(/^# SIG\n\n> SIG is the owner's private receptionist/);
  expect(text).toContain(`built from commit ${commit}`);
  const webmcp = await (await page.request.get('api/webmcp.json')).json();
  for (const tool of webmcp.tools) expect(text).toContain(`- ${tool.name}(`);
  const projects = await (await page.request.get('api/projects.json')).json();
  for (const p of projects.projects) expect(text).toContain(`- [${p.name}](`);
});

test('the page meets WCAG 2.2 AA and does not scroll sideways', async ({ page }, testInfo) => {
  await page.goto('./');
  if (testInfo.project.name === 'dark') await expect(page.locator('html')).toHaveClass(/dark/);
  else await expect(page.locator('html')).not.toHaveClass(/dark/);
  const results = await new AxeBuilder({ page })
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'])
    .analyze();
  expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target).join(', ')}`)).toEqual([]);
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
  expect(overflow).toBeLessThanOrEqual(0);
});
