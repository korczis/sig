import { expect, test } from '@playwright/test';
import { NOT_FOUND } from '../lib/contract';
import { site } from '../lib/env';

// The Phoenix app's former URLs: a page that moved here redirects to its new place, and the
// 404 page says where any other former route went (a page, a `sig` command, or a drop with
// its reason). The rules are the 404 page's own data, derived from the router and the ledger.

interface Rule {
  path: string;
  page: string | null;
  kind: string;
  area: string;
}

async function rules(request: import('@playwright/test').APIRequestContext): Promise<Rule[]> {
  const html = await (await request.get(site('404.html'))).text();
  const json = html.match(/<script type="application\/json" id="redirect-rules"[^>]*>([\s\S]*?)<\/script>/);
  expect(json, '404.html carries its rules').not.toBeNull();
  return JSON.parse(json![1]);
}

test('a moved page without parameters redirects to its new place', async ({ page, request }) => {
  const moved = (await rules(request)).filter((r) => r.page !== null && !r.path.includes(':')
    && r.path !== '/' && `${r.path.slice(1)}/` !== r.page);
  expect(moved.length).toBeGreaterThan(5);
  for (const r of moved.filter((m) => ['/coverage', '/traits', '/demo', '/license'].includes(m.path))) {
    await page.goto(site(`${r.path.slice(1)}/`));
    await expect(page, r.path).toHaveURL(site(r.page!));
  }
});

test('the 404 page says where a former route went', async ({ page, request }) => {
  const html = await (await request.get(site('404.html'))).text();
  const all = await rules(request);
  const serve = async (path: string) => {
    // GitHub Pages answers a missing path with 404.html; a local server may not, so the test
    // serves it for the paths it opens
    await page.route(site(path), (route) => route.fulfill({ status: 404, contentType: 'text/html', body: html }));
    await page.goto(site(path));
  };
  const withParam = all.find((r) => r.page !== null && r.path.includes(':'))!;
  await serve(withParam.path.slice(1).replace(/:[a-z_]+/g, 'x'));
  await expect(page.locator(NOT_FOUND.moved)).toBeVisible();
  await expect(page.locator(`${NOT_FOUND.moved} a`)).toHaveAttribute('href', site(withParam.page!).replace(/^https?:\/\/[^/]+/, ''));

  const elsewhere = all.find((r) => r.page === null && r.kind !== '' && r.path.includes(':'))!;
  await serve(elsewhere.path.slice(1).replace(/:[a-z_]+/g, 'y'));
  await expect(page.locator(NOT_FOUND.moved)).toHaveAttribute('data-area', elsewhere.area);
  await expect(page.locator(`${NOT_FOUND.moved} a`)).toHaveAttribute('href', new RegExp(`port/#area=${elsewhere.area}$`));

  await serve('no-such-page-ever');
  await expect(page.locator(NOT_FOUND.moved)).toBeHidden();
});
