import { expect, test, type Page } from '@playwright/test';
import { API, PROVIDERS } from '../lib/contract';
import { operations, providers } from '../lib/data';
import { site } from '../lib/env';
import { watchErrors } from '../lib/page';

// Swagger UI renders one operation block per operation openapi.json declares: the count comes
// from the published spec, not from this file.
test('Swagger UI renders every operation of api/openapi.json', async ({ page, request }) => {
  const { spec, operations: ops } = await operations(request);
  expect(ops.length, 'openapi.json declares operations').toBeGreaterThan(0);

  const errors = watchErrors(page);
  await page.goto(site('api/'));
  await expect(page.locator(API.operation).first()).toBeVisible();
  await expect(page.locator(API.operation)).toHaveCount(ops.length);
  if (spec.info?.title) await expect(page.locator(API.title)).toContainText(spec.info.title);
  expect(errors).toEqual([]);
});

/** The providers page, found the way a reader finds it: through the landing page's link. */
async function providersPage(page: Page): Promise<string> {
  await page.goto(site());
  const hrefs = await page.locator('a[href]').evaluateAll((as) =>
    as.map((a) => (a as HTMLAnchorElement).href),
  );
  const target = hrefs.find((h) => /\/providers\/(?:index\.html)?$/.test(new URL(h).pathname));
  expect(target, 'the landing page links to the providers page').toBeTruthy();
  return target!;
}

test('the providers page lists api/providers.json and its filter narrows the table', async ({
  page,
  request,
}) => {
  const list = (await providers(request)).providers;
  expect(list.length).toBeGreaterThan(1);
  const url = await providersPage(page);
  const errors = watchErrors(page);
  await page.goto(url);
  const visible = page.locator(PROVIDERS.rows).filter({ visible: true });
  await expect(page.locator(PROVIDERS.rows)).toHaveCount(list.length);
  await expect(visible).toHaveCount(list.length);
  await expect(page.locator(PROVIDERS.shown)).toHaveText(String(list.length));

  // A term that names one provider and not all of them: the first provider's id.
  const id = list[0].id;
  await page.locator(PROVIDERS.query).fill(id);
  await expect.poll(() => visible.count()).toBeLessThan(list.length);
  const shown = await visible.count();
  expect(shown).toBeGreaterThan(0);
  await expect(page.locator(PROVIDERS.shown)).toHaveText(String(shown));
  for (let i = 0; i < shown; i++) {
    await expect(visible.nth(i)).toContainText(id, { ignoreCase: true });
  }

  // The filter is a link: it lives in the URL hash and survives a reload.
  await page.reload();
  await expect(page.locator(PROVIDERS.query)).toHaveValue(id);
  await expect(visible).toHaveCount(shown);

  // The status filter shows exactly the live providers the data names.
  await page.locator(PROVIDERS.query).fill('');
  await page.locator(PROVIDERS.status).selectOption('live');
  await expect(visible).toHaveCount(list.filter((p) => p.live).length);

  // Clearing every filter brings every row back.
  await page.locator(PROVIDERS.status).selectOption('');
  await expect(visible).toHaveCount(list.length);
  expect(errors).toEqual([]);
});
