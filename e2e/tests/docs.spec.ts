import { expect, test, type Page } from '@playwright/test';
import { BOARD, DOCS, LICENCE } from '../lib/contract';
import { site } from '../lib/env';
import { watchErrors } from '../lib/page';

// The documentation: the hub's counts are its collections' rows, a collection filters by
// text and status with the filter in the link, a record page leads on, the ADR index filters,
// the licence reader searches, bookmarks and marks read, and the boards of the ideas and the
// garden act on the blackboard in sig_core.wasm with their actions in the link.

test('the hub counts every collection and each collection filters its records', async ({ page }) => {
  const errors = watchErrors(page);
  await page.goto(site('docs/'));
  const ids = await page.locator('a[data-collection]').evaluateAll((els) =>
    els.map((e) => [e.getAttribute('data-collection'),
      Number(e.querySelector('[data-collection-records]')?.textContent)] as [string, number]));
  expect(ids.length).toBeGreaterThanOrEqual(4);
  const records = ids.reduce((n, [, c]) => n + c, 0);
  await expect(page.locator(DOCS.stat('records'))).toHaveText(String(records));
  for (const [id, count] of ids.filter(([id]) => id !== 'licence')) {
    await page.goto(site(`docs/${id}/`));
    await expect(page.locator(DOCS.rows), id).toHaveCount(count);
    await expect(page.locator(DOCS.shown)).toHaveText(String(count));
  }

  await page.goto(site('docs/requirements/'));
  const first = page.locator(DOCS.rows).first();
  const word = (await first.locator('th a').textContent())!.trim().split(/\s+/)
    .find((w) => w.length > 4)!.toLowerCase();
  await page.locator(DOCS.query).fill(word);
  const shown = Number(await page.locator(DOCS.shown).textContent());
  expect(shown).toBeGreaterThan(0);
  await expect(page.locator(`${DOCS.rows}:visible`)).toHaveCount(shown);
  expect(page.url()).toContain(`q=${encodeURIComponent(word)}`);
  await page.reload();
  await expect(page.locator(DOCS.query)).toHaveValue(word);
  await expect(page.locator(DOCS.shown)).toHaveText(String(shown));

  // a record: its metadata and the way on to its neighbours in the collection
  await page.goto(site('docs/ideas/'));
  await page.locator(`${DOCS.rows} th a`).nth(1).click();
  await expect(page.locator(DOCS.meta)).toBeVisible();
  const title = await page.locator('h1').first().textContent();
  await page.locator('a[rel="next"]').click();
  await page.locator('a[rel="prev"]').click();
  await expect(page.locator('h1').first()).toHaveText(title!);
  expect(errors).toEqual([]);
});

test('the ADR index filters by text and status, in the link', async ({ page }) => {
  const errors = watchErrors(page);
  await page.goto(site('adrs/'));
  const all = await page.locator(DOCS.adrRows).count();
  await expect(page.locator(DOCS.adrShown)).toHaveText(String(all));
  await page.locator('#adr-filters [name="status"]').selectOption('accepted');
  const accepted = Number(await page.locator(DOCS.adrShown).textContent());
  expect(accepted).toBeGreaterThan(0);
  expect(accepted).toBeLessThan(all);
  for (const s of await page.locator(`${DOCS.adrRows}:visible`).evaluateAll((els) =>
    els.map((e) => e.getAttribute('data-status')))) expect(s).toBe('accepted');
  await page.locator(DOCS.adrQuery).fill('blackboard');
  expect(page.url()).toContain('status=accepted');
  expect(page.url()).toContain('q=blackboard');
  await page.reload();
  await expect(page.locator(DOCS.adrQuery)).toHaveValue('blackboard');
  expect(errors).toEqual([]);
});

test('the licence reader searches, bookmarks and marks sections read', async ({ page }) => {
  const errors = watchErrors(page);
  await page.goto(site('docs/licence/'));
  const sections = await page.locator(LICENCE.sections).count();
  expect(sections).toBeGreaterThan(5);
  const id = (await page.locator(LICENCE.toc).nth(1).getAttribute('data-toc'))!;
  const title = (await page.locator(LICENCE.toc).nth(1).textContent())!.trim();
  await page.locator(LICENCE.query).fill('li');
  await expect(page.locator(LICENCE.found)).toHaveText('Type at least 3 letters to search');
  const word = title.split(/\s+/).find((w) => w.length > 3)!;
  await page.locator(LICENCE.query).fill(word);
  await expect(page.locator(LICENCE.found)).toHaveText(new RegExp(`^\\d+ of ${sections} sections match`));
  await expect(page.locator(LICENCE.section(id))).toBeVisible();
  await page.locator(LICENCE.query).fill('');

  const section = page.locator(LICENCE.section(id));
  await section.locator('[data-bookmark]').click();
  await expect(section.locator('[data-bookmark]')).toHaveAttribute('aria-pressed', 'true');
  await section.locator('[data-read]').click();
  await expect(page.locator(LICENCE.read)).toHaveText('1');
  await page.locator(`${LICENCE.toc}[data-toc="${id}"] a`).click();
  await expect(section).toHaveClass(/ring-2/);
  expect(page.url()).toContain(`s=${id}`);
  await page.reload();
  await expect(page.locator(LICENCE.read)).toHaveText('1');
  await expect(section.locator('[data-bookmark]')).toHaveAttribute('aria-pressed', 'true');
  await expect(section).toHaveClass(/ring-2/);
  expect(errors).toEqual([]);
});

async function openBoard(page: Page, path: string): Promise<string[]> {
  const errors = watchErrors(page);
  await page.goto(site(path));
  await expect(page.locator(BOARD.status)).toHaveText(BOARD.ready);
  return errors;
}

test('the ideas board adds and votes, and the link replays it', async ({ page }) => {
  const errors = await openBoard(page, 'docs/ideas/');
  const seeded = Number(await page.locator(BOARD.shown).textContent());
  expect(seeded).toBeGreaterThan(0);
  await page.locator(BOARD.title).fill('A board for the end-to-end suite');
  await page.locator(BOARD.add).click();
  await expect(page.locator(BOARD.result)).toHaveText('added A board for the end-to-end suite');
  await expect(page.locator(BOARD.shown)).toHaveText(String(seeded + 1));
  await page.locator(BOARD.query).fill('end-to-end suite');
  const item = page.locator(BOARD.items).first();
  await item.locator('[data-act]').click();
  await item.locator('[data-act]').click();
  await expect(page.locator(BOARD.items).first().locator('[data-badge]')).toHaveText('2 votes');
  expect(page.url()).toContain('board=');
  await page.reload();
  await expect(page.locator(BOARD.status)).toContainText('3 actions replayed');
  await expect(page.locator(BOARD.query)).toHaveValue('end-to-end suite');
  await expect(page.locator(BOARD.items).first().locator('[data-badge]')).toHaveText('2 votes');
  await page.locator(BOARD.reset).click();
  await page.locator(BOARD.query).fill('');
  await expect(page.locator(BOARD.shown)).toHaveText(String(seeded));
  await page.locator(BOARD.maximize).click();
  await expect(page.locator(BOARD.panel)).toHaveClass(/fixed/);
  await page.keyboard.press('Escape');
  await expect(page.locator(BOARD.panel)).not.toHaveClass(/fixed/);
  expect(errors).toEqual([]);
});

test('the garden board plants a seed and waters it to the next stage', async ({ page }) => {
  const errors = await openBoard(page, 'docs/garden/');
  await page.locator(BOARD.title).fill('An end-to-end seedling');
  await page.locator(BOARD.add).click();
  await page.locator(BOARD.query).fill('seedling');
  const item = page.locator(BOARD.items).first();
  await expect(item.locator('[data-badge]')).toHaveText('seed');
  await item.locator('[data-act]').click();
  await expect(page.locator(BOARD.items).first().locator('[data-badge]')).toHaveText('sprout');
  expect(errors).toEqual([]);
});
