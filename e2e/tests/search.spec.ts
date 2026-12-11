import { expect, test } from '@playwright/test';
import { SEARCH } from '../lib/contract';
import { site } from '../lib/env';
import { watchErrors } from '../lib/page';

// The site search: api/search.json in a blackboard of sig_core.wasm, searched with bb.search.
// The navbar's form leads to it, every hit leads to its page, the index chips narrow the hits,
// and the query is the link.

test('the navbar searches the site; hits narrow by index and lead to their page', async ({ page }) => {
  const errors = watchErrors(page);
  const index = await (await page.request.get(site('api/search.json'))).json();
  expect(index.schema).toBe('sig.search.index/v1');
  const providers = index.documents.filter((d: { id: string }) => d.id.startsWith('provider:'));
  expect(providers.length).toBeGreaterThan(400);

  await page.goto(site('port/'));
  await page.locator(SEARCH.nav).fill('ares');
  await page.locator(SEARCH.nav).press('Enter');
  await expect(page).toHaveURL(/search\/\?q=ares/);
  await expect(page.locator(SEARCH.status)).toHaveText(/sig_core\.wasm loaded in this tab .*: \d+ documents in \d+ indexes/);
  const all = Number(await page.locator(SEARCH.shown).textContent());
  expect(all).toBeGreaterThan(1);
  await expect(page.locator(SEARCH.hits).first()).toBeVisible();

  await page.locator(SEARCH.query).fill('ares provider');
  await page.locator(SEARCH.index('providers')).click();
  const shown = Number(await page.locator(SEARCH.shown).textContent());
  expect(shown).toBeGreaterThan(0);
  for (const i of await page.locator(SEARCH.hits).evaluateAll((els) =>
    els.map((e) => e.getAttribute('data-index')))) expect(i).toBe('providers');
  expect(page.url()).toContain('index=providers');
  await page.reload();
  await expect(page.locator(SEARCH.query)).toHaveValue('ares provider');
  await expect(page.locator(SEARCH.shown)).toHaveText(String(shown));
  await expect(page.locator(`${SEARCH.hits} mark`).first()).toBeVisible();

  await page.locator(SEARCH.maximize).click();
  await expect(page.locator(SEARCH.panel)).toHaveClass(/fixed/);
  await page.keyboard.press('Escape');
  await expect(page.locator(SEARCH.panel)).not.toHaveClass(/fixed/);

  await page.locator(`${SEARCH.hits} a`).first().click();
  await expect(page).toHaveURL(/providers\/#q=/);
  expect(errors).toEqual([]);
});
