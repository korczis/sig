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
  for (const name of ['Ask SIG', 'What it does', 'How it works', 'Status']) {
    await expect(page.getByRole('heading', { level: 2, name })).toBeVisible();
  }
  await expect(page.getByRole('heading', { name: 'Drafts, never sends' })).toBeVisible();
  // The stylesheet applied: the brand mark is the primary colour, not an unstyled span.
  const mark = page.locator('nav a[href="./"] span').first();
  await expect(mark).not.toHaveCSS('background-color', 'rgba(0, 0, 0, 0)');
  expect(errors).toEqual([]);
});

test('the menu reaches every section', async ({ page }, testInfo) => {
  await page.goto('./');
  const toggle = page.getByRole('button', { name: 'Open the menu' });
  if (testInfo.project.name === 'mobile') {
    // Narrow: the menu is collapsed until Flowbite's collapse opens it.
    await expect(page.locator('#main-menu')).toBeHidden();
    await toggle.click();
    await expect(page.locator('#main-menu')).toBeVisible();
    await expect(toggle).toHaveAttribute('aria-expanded', 'true');
  } else {
    await expect(toggle).toBeHidden();
  }
  for (const [name, id] of [
    ['Ask SIG', 'ask'],
    ['What it does', 'what'],
    ['How it works', 'how'],
    ['Status', 'status'],
  ]) {
    if (testInfo.project.name === 'mobile' && !(await page.locator('#main-menu').isVisible())) {
      await toggle.click();
    }
    await page.locator('#main-menu').getByRole('link', { name }).click();
    await expect(page).toHaveURL(new RegExp(`#${id}$`));
    await expect(page.locator(`#${id}`)).toBeInViewport();
  }
  // The static API is one menu item away: its OpenAPI document.
  if (testInfo.project.name === 'mobile' && !(await page.locator('#main-menu').isVisible())) {
    await toggle.click();
  }
  const api = page.locator('#main-menu').getByRole('link', { name: 'API' });
  await expect(api).toHaveAttribute('href', 'api/openapi.json');
  await api.click();
  await expect(page).toHaveURL(/api\/openapi\.json$/);
  await page.goBack();
  await expect(page.getByRole('link', { name: 'Source' })).toHaveAttribute(
    'href',
    'https://github.com/korczis/sig',
  );
});

test('the status names every capability SIG has', async ({ page }) => {
  await page.goto('./#status');
  const list = page.getByRole('list', { name: 'What SIG does' });
  await expect(list).toBeVisible();
  for (const name of [
    'sig know',
    'know.search',
    'sig ask',
    'receptionist.answer',
    'sig dev',
    'sig mcp',
  ]) {
    await expect(list.locator('code', { hasText: name }).first()).toBeVisible();
  }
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
