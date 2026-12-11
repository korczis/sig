import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { expect, test, type Page, type Route } from '@playwright/test';
import { OSINT } from '../lib/contract';
import { site } from '../lib/env';
import { watchErrors } from '../lib/page';

// The OSINT page searches the registries from the browser, sig-osint in sig_core.wasm deciding
// every request and parsing every answer. The registries are stubbed (page.route) with the
// answers ARES gives, so the suite asks no real registry: one ARES subject (the fixture of the
// Rust parity tests) answers the name search and the IČO lookup, every other registry host
// fails as a registry that refuses a browser does.

const SUBJECT = JSON.parse(
  readFileSync(join(__dirname, '../../crates/sig-osint/tests/fixtures/ares_subject.json'), 'utf8'),
);
const ICO = SUBJECT.ico as string;

async function stubRegistries(page: Page): Promise<string[]> {
  const asked: string[] = [];
  await page.route(/^https:\/\/(?!127\.0\.0\.1|localhost)[^/]+\//, (route: Route) => {
    const url = new URL(route.request().url());
    if (url.origin === new URL(site()).origin) return route.continue();
    asked.push(`${route.request().method()} ${url.host}${url.pathname}`);
    const cors = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*' };
    if (url.host !== 'ares.gov.cz') return route.abort('failed');
    if (route.request().method() === 'OPTIONS') return route.fulfill({ status: 204, headers: cors });
    const body = route.request().method() === 'POST'
      ? { pocetCelkem: 1, ekonomickeSubjekty: [SUBJECT] }
      : SUBJECT;
    return route.fulfill({ status: 200, headers: cors, contentType: 'application/json',
      body: JSON.stringify(body) });
  });
  return asked;
}

/** The errors of the site itself (a stubbed registry's failure is the page's subject). */
function siteErrors(errors: string[]): string[] {
  const origin = new URL(site()).origin;
  return errors.filter((e) => !/https?:\/\//.test(e) || e.includes(origin));
}

async function open(page: Page, hash = '', ready: RegExp = OSINT.ready): Promise<string[]> {
  const errors = watchErrors(page);
  await page.goto(site(`osint/${hash}`));
  await expect(page.locator(OSINT.status)).toHaveText(ready);
  return errors;
}

test('a name search over the chosen providers merges their answers', async ({ page }) => {
  const asked = await stubRegistries(page);
  const errors = await open(page);
  // choose ARES, RES and DPH from the catalogue filter
  await page.locator(OSINT.live).selectOption('live');
  await expect(page.locator(OSINT.providers)).toHaveCount(9);
  for (const id of ['ares', 'res', 'dph']) {
    await page.locator(`${OSINT.providers}[data-provider="${id}"] input[type="checkbox"]`).check();
  }
  await expect(page.locator(OSINT.chosen)).toHaveText('3');
  await page.locator(OSINT.name).fill('Skoda');
  await page.locator(OSINT.run).click();
  await expect(page.locator(OSINT.status)).toHaveText(
    'Done: 3 of 3 providers answered, 2 results');
  await expect(page.locator(OSINT.answers)).toHaveCount(3);
  for (const id of ['ares', 'res', 'dph']) {
    await expect(page.locator(`${OSINT.answers}[data-answer="${id}"]`))
      .toHaveAttribute('data-status', 'ok');
  }
  // ARES and RES name the same subject: one row; DPH's id is the DIČ: a second row
  await expect(page.locator(OSINT.results)).toHaveCount(2);
  await expect(page.locator(`${OSINT.results}[data-result="${ICO}"]`).first())
    .toContainText(SUBJECT.obchodniJmeno);
  await expect(page.locator(OSINT.plan)).toContainText('the chosen providers');
  expect(asked.filter((a) => a.startsWith('POST ares.gov.cz'))).toHaveLength(3);

  // the query and the selection are the link: a reload searches again
  expect(page.url()).toContain('name=Skoda');
  expect(page.url()).toContain('providers=ares%2Cdph%2Cres');
  await page.reload();
  await expect(page.locator(OSINT.status)).toHaveText(
    'Done: 3 of 3 providers answered, 2 results');
  await expect(page.locator(OSINT.name)).toHaveValue('Skoda');

  // exports
  const json = page.waitForEvent('download');
  await page.locator(OSINT.exportJson).click();
  const file = await (await json).path();
  const data = JSON.parse(readFileSync(file!, 'utf8'));
  expect(data.results).toHaveLength(2);
  expect(data.metadata.providers_successful).toBe(3);
  const csv = page.waitForEvent('download');
  await page.locator(OSINT.exportCsv).click();
  const rows = readFileSync((await (await csv).path())!, 'utf8').trim().split('\n');
  expect(rows[0]).toBe('"name","ico","dic","address","legal_form","established","__provider__","source_url"');
  expect(rows).toHaveLength(3);
  expect(rows[1]).toContain(SUBJECT.sidlo.textovaAdresa);
  await expect(page.locator(OSINT.activity).first()).toContainText('exported csv');

  await page.locator(OSINT.clear).click();
  await expect(page.locator(OSINT.results)).toHaveCount(0);
  await expect(page.locator(OSINT.name)).toHaveValue('');
  expect(siteErrors(errors)).toEqual([]);
});

test('without a choice the query selects the providers, and a refusing registry is an error row', async ({ page }) => {
  await stubRegistries(page);
  // a link with a query searches on load
  const errors = await open(page, '#name=Skoda', /^Done: 5 of 9 providers answered, 2 results$/);
  await expect(page.locator(OSINT.plan)).toContainText('the providers the query selects');
  await expect(page.locator(`${OSINT.answers}[data-answer="ares"]`))
    .toHaveAttribute('data-status', 'ok');
  // a registry the browser cannot ask, and a provider that needs a key no public page holds
  await expect(page.locator(`${OSINT.answers}[data-answer="justice_cz"]`))
    .toContainText('the browser could not ask it');
  await expect(page.locator(`${OSINT.answers}[data-answer="uk_companies_house"]`))
    .toContainText('api_key_missing');
  expect(siteErrors(errors)).toEqual([]);
});

test('an entity lookup, the catalogue filters and the full view', async ({ page }) => {
  await stubRegistries(page);
  const errors = await open(page);
  await page.locator(OSINT.entityProvider).selectOption('ares');
  await page.locator(OSINT.entityId).fill(ICO);
  await page.locator(OSINT.entityRun).click();
  await expect(page.locator(OSINT.entity)).toHaveAttribute('data-status', 'ok');
  await expect(page.locator(OSINT.entity)).toContainText(`"ico": "${ICO}"`);

  const all = Number(await page.locator(OSINT.shown).textContent());
  expect(all).toBeGreaterThan(400);
  await page.locator(OSINT.region).selectOption('united kingdom');
  await expect(page.locator(OSINT.providers)).toHaveCount(
    Number(await page.locator(OSINT.shown).textContent()));
  await page.locator(OSINT.region).selectOption('');
  await page.locator(OSINT.providerQuery).fill('ares');
  await expect(page.locator(`${OSINT.providers}[data-provider="ares"]`)).toBeVisible();
  await page.locator(OSINT.choosePrimary).click();
  expect(Number(await page.locator(OSINT.chosen).textContent())).toBeGreaterThan(0);
  await page.locator(OSINT.chooseNone).click();
  await expect(page.locator(OSINT.chosen)).toHaveText('0');
  expect(page.url()).toContain('pq=ares');

  await page.locator(OSINT.maximize).click();
  await expect(page.locator(OSINT.panel)).toHaveClass(/fixed/);
  expect(page.url()).toContain('max=1');
  await page.keyboard.press('Escape');
  await expect(page.locator(OSINT.panel)).not.toHaveClass(/fixed/);
  expect(siteErrors(errors)).toEqual([]);
});
