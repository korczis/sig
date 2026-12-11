import { expect, test, type Page } from '@playwright/test';
import { WASM } from '../lib/contract';
import { site } from '../lib/env';
import { watchErrors } from '../lib/page';

// The sig-core wasm32 demo, driven as a reader drives it: the module loads, an .envrc pasted in
// is read as data (names, kinds, flags; never values), plan.verify refuses a backward edge, the
// state survives a reload through the URL hash, and the panel maximizes and closes on Escape.

const SECRET_AND_EVAL = [
  'export API_TOKEN=s3cr3t-value-never-shown',
  'eval "$(curl -fsSL https://example.invalid/env.sh)"',
  'use asdf',
].join('\n');
const PLAIN = 'use asdf\nPATH_add bin\n';
const EVAL_ONLY = 'use asdf\neval "$(curl -fsSL https://example.invalid/env.sh)"\n';
const STEPS = 'fetch:\nbuild: fetch\ndeploy: build';

async function open(page: Page): Promise<string[]> {
  const errors = watchErrors(page);
  await page.goto(site('wasm/'));
  await expect(page.locator(WASM.status)).toHaveText(WASM.ready);
  return errors;
}

const rows = (page: Page) => page.locator(WASM.rows);
/** The statement row for a 1-based .envrc line. */
const row = (page: Page, line: number) =>
  rows(page).filter({
    has: page.locator('td:first-child', { hasText: new RegExp(`^${line}$`) }),
  });

test('the wasm module loads and reports ready', async ({ page }) => {
  const errors = await open(page);
  // The page's sample is analysed as soon as the module runs.
  await expect(rows(page).first()).toBeVisible();
  expect(errors).toEqual([]);
});

test('a pasted .envrc becomes a statement table with secret_like and review_required', async ({
  page,
}) => {
  const errors = await open(page);
  await page.locator(WASM.envrc).fill(SECRET_AND_EVAL);

  await expect(rows(page)).toHaveCount(3);
  await expect(page.locator(WASM.statStatements)).toHaveText('3');
  const token = row(page, 1);
  await expect(token).toContainText('API_TOKEN');
  await expect(token.locator('td').nth(1)).toHaveText('export');
  await expect(token.locator('td').nth(3)).toHaveText(/secret[-_]like/);
  await expect(page.locator(WASM.statSecret)).toHaveText('1');

  await expect(row(page, 2).locator('td').nth(1)).toHaveText('opaque');
  await expect(page.locator(WASM.statOpaque)).toHaveText('1');
  await expect(page.locator(WASM.statReview)).toHaveText('yes');
  // Values are classified and dropped: the analysis never repeats them.
  await expect(page.locator(WASM.panel).locator('table')).not.toContainText('s3cr3t');
  expect(errors).toEqual([]);
});

test('review_required follows the eval line alone', async ({ page }) => {
  await open(page);
  await page.locator(WASM.envrc).fill(PLAIN);
  await expect(rows(page)).toHaveCount(2);
  await expect(page.locator(WASM.statReview)).toHaveText('no');

  await page.locator(WASM.envrc).fill(EVAL_ONLY);
  await expect(row(page, 2).locator('td').nth(1)).toHaveText('opaque');
  await expect(page.locator(WASM.statReview)).toHaveText('yes');
});

test('plan.verify accepts a forward order and reports an error for a backward edge', async ({
  page,
}) => {
  const errors = await open(page);
  const result = page.locator(WASM.planResult);
  await page.locator(WASM.steps).fill(STEPS);

  await page.locator(WASM.order).fill('fetch, build, deploy');
  await expect(result).toHaveText('order verified');

  await page.locator(WASM.order).fill('build, fetch, deploy');
  await expect(result).toContainText('edge_points_backward');
  expect(errors).toEqual([]);
});

test('the URL hash restores the demo state after a reload', async ({ page }) => {
  await open(page);
  await page.locator(WASM.envrc).fill(SECRET_AND_EVAL);
  await page.locator(WASM.steps).fill(STEPS);
  await page.locator(WASM.order).fill('build, fetch, deploy');
  await expect(rows(page)).toHaveCount(3);
  await expect(page.locator(WASM.planResult)).toContainText('edge_points_backward');
  const hash = await page.evaluate(() => location.hash);
  expect(hash.length).toBeGreaterThan(1);

  await page.reload();
  await expect(page.locator(WASM.status)).toHaveText(WASM.ready);
  expect(await page.evaluate(() => location.hash)).toBe(hash);
  await expect(page.locator(WASM.envrc)).toHaveValue(SECRET_AND_EVAL);
  await expect(rows(page)).toHaveCount(3);
  await expect(row(page, 1).locator('td').nth(3)).toHaveText(/secret[-_]like/);
  await expect(page.locator(WASM.planResult)).toContainText('edge_points_backward');

  // The same link opened fresh (a deep link someone sent) gives the same state.
  const fresh = await page.context().newPage();
  await fresh.goto(page.url());
  await expect(fresh.locator(WASM.status)).toHaveText(WASM.ready);
  await expect(fresh.locator(WASM.envrc)).toHaveValue(SECRET_AND_EVAL);
  await expect(fresh.locator(WASM.rows)).toHaveCount(3);
  await fresh.close();
});

test('the demo maximizes to the viewport and Escape restores it', async ({ page }) => {
  await open(page);
  const panel = page.locator(WASM.panel);
  const button = page.locator(WASM.maximize);
  const viewport = page.viewportSize()!;
  const fills = async () => {
    const box = (await panel.boundingBox())!;
    return box.x <= 1 && box.y <= 1 && box.width >= viewport.width - 2 &&
      box.height >= viewport.height - 2;
  };
  expect(await fills()).toBe(false);
  await expect(button).toHaveAttribute('aria-pressed', 'false');

  await button.click();
  await expect(button).toHaveAttribute('aria-pressed', 'true');
  await expect.poll(fills).toBe(true);

  // The maximized view is part of the state a link carries.
  await page.reload();
  await expect(page.locator(WASM.status)).toHaveText(WASM.ready);
  await expect(button).toHaveAttribute('aria-pressed', 'true');
  await expect.poll(fills).toBe(true);

  await page.keyboard.press('Escape');
  await expect(button).toHaveAttribute('aria-pressed', 'false');
  await expect.poll(fills).toBe(false);
});
