import { expect, test, type APIRequestContext, type Page } from '@playwright/test';
import { LANDING } from '../lib/contract';
import { operations, providers } from '../lib/data';
import { expectedSha, site } from '../lib/env';
import { watchErrors } from '../lib/page';

// The landing page's numbers are derived from the repository at build time: each one is shown,
// and those the site also publishes as data agree with that data. Each capability card leads to
// pages that load.

async function stats(page: Page): Promise<Map<string, { value: number; href: string }>> {
  const found = await page.locator(LANDING.stat).evaluateAll((els) =>
    els.map((el) => ({
      label: el.getAttribute('data-stat') ?? '',
      text: (el.textContent ?? '').trim(),
      href: (el as HTMLAnchorElement).href,
    })),
  );
  for (const s of found) expect(s.text, `the number for "${s.label}"`).toMatch(/^\d+$/);
  return new Map(found.map((s) => [s.label, { value: Number(s.text), href: s.href }]));
}

test('landing shows its derived numbers', async ({ page }) => {
  const errors = watchErrors(page);
  await page.goto(site());
  await expect(page).toHaveTitle(/\S/);
  await expect(page.locator(LANDING.stat).first()).toBeVisible();
  const numbers = await stats(page);
  expect(numbers.size).toBeGreaterThan(0);
  for (const label of numbers.keys()) {
    await expect(page.locator(`${LANDING.stat}[data-stat="${label}"]`)).toBeVisible();
  }
  expect(errors).toEqual([]);
});

test('landing numbers agree with the data the site publishes', async ({ page, request }) => {
  await page.goto(site());
  const numbers = await stats(page);
  const get = (label: string) => {
    const n = numbers.get(label);
    expect(n, `the landing shows "${label}"`).toBeDefined();
    return n!.value;
  };

  const catalogue = await providers(request);
  expect(catalogue.revision, 'providers.json was built from the served commit').toBe(
    expectedSha(),
  );
  const list = catalogue.providers;
  expect(get('OSINT providers')).toBe(list.length);
  expect(get('live providers')).toBe(list.filter((p) => p.live).length);
  expect(get('provider stubs')).toBe(list.filter((p) => !p.live).length);

  const api = await operations(request);
  expect(get('API operations')).toBe(api.operations.length);

  // The decisions number counts the decision pages its own link lists.
  const decisions = numbers.get('architecture decisions');
  expect(decisions, 'the landing shows "architecture decisions"').toBeDefined();
  await page.goto(decisions!.href);
  const adrPages = await page.locator('a[href]').evaluateAll((as) => {
    const index = new URL(location.href);
    const pages = as
      .map((a) => new URL((a as HTMLAnchorElement).href))
      .filter((u) => u.origin === index.origin && u.pathname.startsWith(index.pathname))
      .filter((u) => u.pathname !== index.pathname && u.pathname.endsWith('.html'))
      .map((u) => u.pathname);
    return [...new Set(pages)].length;
  });
  expect(decisions!.value).toBe(adrPages);
});

/**
 * The status of a page on another host (GitHub's source view). GitHub rate-limits anonymous
 * callers with 429, which says nothing about the link: retry after the time it asks for, and
 * return 429 only when it keeps refusing.
 */
async function externalStatus(request: APIRequestContext, href: string): Promise<number> {
  let status = 0;
  for (let attempt = 1; attempt <= 3; attempt++) {
    const res = await request.get(href, { maxRedirects: 5 });
    status = res.status();
    if (status !== 429) return status;
    const after = Number(res.headers()['retry-after']);
    const wait = Math.min(Number.isFinite(after) && after > 0 ? after : 5 * attempt, 20);
    await new Promise((r) => setTimeout(r, wait * 1000));
  }
  return status;
}

test('every capability card links to pages that load', async (
  { page, context, request },
  testInfo,
) => {
  test.setTimeout(3 * 60_000);
  await page.goto(site());
  const section = page.locator('section', {
    has: page.getByRole('heading', { name: LANDING.capabilitiesHeading }),
  });
  const cards = section.locator('h3').locator('xpath=..');
  await expect(cards.first()).toBeVisible();
  const found = await cards.evaluateAll((els) =>
    els.map((el) => ({
      title: el.querySelector('h3')?.textContent?.trim() ?? '',
      links: [...el.querySelectorAll('a[href]')].map((a) => (a as HTMLAnchorElement).href),
    })),
  );
  expect(found.length).toBeGreaterThan(0);
  const failures: string[] = [];
  for (const card of found) {
    if (!card.links.length) failures.push(`card "${card.title}" links nowhere`);
  }

  const origin = new URL(site()).origin;
  const hrefs = [...new Set(found.flatMap((c) => c.links))];
  for (const href of hrefs) {
    if (new URL(href).origin !== origin) {
      // A source link on GitHub: it answers; the browser view of it is GitHub's own.
      const status = await externalStatus(request, href);
      if (status === 429) {
        testInfo.annotations.push({ type: 'not judged', description: `${href}: GitHub 429` });
      } else if (status >= 400) {
        failures.push(`${href}: HTTP ${status}`);
      }
      continue;
    }
    const target = await context.newPage();
    const errors = watchErrors(target);
    const res = await target.goto(href, { waitUntil: 'load' });
    if (res?.status() !== 200) failures.push(`${href}: HTTP ${res?.status()}`);
    await target.waitForLoadState('networkidle', { timeout: 8_000 }).catch(() => {});
    for (const e of errors) failures.push(`${href}: ${e}`);
    await target.close();
  }
  expect(failures).toEqual([]);
});
