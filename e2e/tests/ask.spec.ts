import AxeBuilder from '@axe-core/playwright';
import { expect, test, type Page } from '@playwright/test';

// Ask SIG (site/src/ask.js): the page answers a typed question from api/knowledge.json with
// sig_core.wasm, cites the records, and keeps the question in the address.
const QUESTION = 'Who is the receptionist, and what does it answer from?';

function consoleErrors(page: Page): string[] {
  const errors: string[] = [];
  page.on('console', (message) => {
    if (message.type() === 'error') errors.push(message.text());
  });
  page.on('pageerror', (error) => errors.push(error.message));
  return errors;
}

async function ready(page: Page) {
  const text = /^Ready: \d+ public records from commit [0-9a-f]{7}\.$/;
  await expect(page.locator('#ask-status')).toHaveText(text);
}

test('Ask SIG answers a typed question with cited records', async ({ page }, testInfo) => {
  const errors = consoleErrors(page);
  await page.goto('./');
  if (testInfo.project.name === 'dark') await expect(page.locator('html')).toHaveClass(/dark/);
  const section = page.locator('#ask');
  await expect(section.getByRole('heading', { level: 2, name: 'Ask SIG' })).toBeVisible();
  // It says what it is and what it reads.
  await expect(section).toContainText('It reads only public records');
  for (const file of ['api/knowledge.json', 'api/openapi.json']) {
    await expect(section.getByRole('link', { name: file })).toHaveAttribute('href', file);
  }
  await ready(page);

  const question = page.getByRole('searchbox', { name: 'Your question' });
  await question.click();
  await question.pressSequentially(QUESTION);
  await page.getByRole('button', { name: 'Ask' }).click();

  await expect.poll(() => new URL(page.url()).searchParams.get('q')).toBe(QUESTION);
  expect(new URL(page.url()).hash).toBe('#ask');
  const cites = /^\d+ records cited for ".+", ranked over \d+\.$/;
  await expect(page.locator('#ask-status')).toHaveText(cites);
  const answer = page.getByRole('article', { name: 'Answer' });
  await expect(answer).toBeVisible();
  await expect(answer).toContainText('[1]');

  const cited = page.getByRole('list', { name: 'Cited records' }).getByRole('listitem');
  expect(await cited.count()).toBeGreaterThan(0);
  const first = cited.first();
  await expect(first).toContainText('[1] score');
  await expect(first).toContainText('Matched: receptionist');
  // Each card cites its record by path, linked to the file at the commit the page was built from.
  const commit = (await (await page.request.get('revision.txt')).text()).trim();
  const links = page.getByRole('list', { name: 'Cited records' }).getByRole('link');
  for (const link of await links.all()) {
    const path = (await link.textContent())!;
    expect(path).toMatch(/^\.ai\/repo\//);
    const href = `https://github.com/korczis/sig/blob/${commit}/${path}`;
    await expect(link).toHaveAttribute('href', href);
  }
  await first.scrollIntoViewIfNeeded();
  await expect(first).toBeInViewport();

  const results = await new AxeBuilder({ page })
    .withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22aa'])
    .analyze();
  const violations = results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target)}`);
  expect(violations).toEqual([]);
  const overflow = await page.evaluate(
    () => document.documentElement.scrollWidth - window.innerWidth,
  );
  expect(overflow).toBeLessThanOrEqual(0);
  await page.screenshot({ path: testInfo.outputPath('ask.png'), fullPage: false });
  expect(errors).toEqual([]);
});

test('the question lives in the address: a link reopens it, Back returns', async ({ page }) => {
  const errors = consoleErrors(page);
  await page.goto('./?q=receptionist#ask');
  const question = page.getByRole('searchbox', { name: 'Your question' });
  await expect(question).toHaveValue('receptionist');
  await expect(page.locator('#ask-status')).toHaveText(/records cited for "receptionist"/);
  const firstTitle = await page.locator('#ask-results h3').first().textContent();

  await question.fill('Flowbite');
  await question.press('Enter');
  await expect(page).toHaveURL(/\?q=Flowbite#ask$/);
  await expect(page.locator('#ask-status')).toHaveText(/records cited for "Flowbite"/);

  await page.goBack();
  await expect(question).toHaveValue('receptionist');
  await expect(page.locator('#ask-results h3').first()).toHaveText(firstTitle!);
  expect(errors).toEqual([]);
});

// V8 block coverage of assets/ask.js, merged over every page load of this test: an offset ran if
// any load ran it. A line is uncovered when a character on it that is not whitespace or closing
// punctuation never ran.
type Range = { startOffset: number; endOffset: number; count: number };
function uncovered(entries: { source?: string; functions: { ranges: Range[] }[] }[]): string[] {
  const source = entries[0].source!;
  const ran = new Uint8Array(source.length);
  for (const entry of entries) {
    const count = new Array<number>(source.length).fill(0);
    const ranges = entry.functions.flatMap((f) => f.ranges);
    ranges.sort((a, b) => b.endOffset - b.startOffset - (a.endOffset - a.startOffset));
    for (const r of ranges) count.fill(r.count, r.startOffset, r.endOffset);
    count.forEach((c, i) => {
      if (c > 0) ran[i] = 1;
    });
  }
  const lines: string[] = [];
  let start = 0;
  source.split('\n').forEach((line, n) => {
    const missed = [...line].some((ch, i) => !ran[start + i] && !/[\s})\];,]/.test(ch));
    if (missed) lines.push(`${n + 1}: ${line}`);
    start += line.length + 1;
  });
  return lines;
}

test('every line of assets/ask.js runs, failures included', async ({ page }, testInfo) => {
  test.skip(testInfo.project.name !== 'desktop', 'one browser run measures the script');
  // A page load's coverage is gone once the page navigates away: measure each load on its own.
  const script: Awaited<ReturnType<typeof page.coverage.stopJSCoverage>> = [];
  async function measured(load: () => Promise<void>) {
    await page.coverage.startJSCoverage();
    await load();
    const coverage = await page.coverage.stopJSCoverage();
    script.push(...coverage.filter((e) => e.url.endsWith('/assets/ask.js')));
  }
  const question = page.getByRole('searchbox', { name: 'Your question' });
  const status = page.locator('#ask-status');

  // Ready, a cited answer, an empty question, no match, and Back.
  await measured(async () => {
    await page.goto('./');
    await ready(page);
    await question.fill('receptionist');
    await question.press('Enter');
    await expect(page.locator('#ask-results li').first()).toBeVisible();
    await question.fill('   ');
    await question.press('Enter');
    await expect(page).not.toHaveURL(/q=/);
    await ready(page);
    await question.fill('zzqxv');
    await question.press('Enter');
    await expect(status).toHaveText('No public record matches "zzqxv". Try other words.');
    await page.goBack();
    await ready(page);
  });

  // A record without a summary is answered by its title.
  const real = await (await page.request.get('api/knowledge.json')).json();
  const record = {
    id: 'x',
    kind: 'note',
    title: 'Zebra title',
    summary: '',
    text: 'zebra',
    path: '.ai/repo/x.md',
  };
  await page.route('**/api/knowledge.json', (route) =>
    route.fulfill({ json: { ...real, records: [record] } }));
  await measured(async () => {
    await page.goto('./?q=zebra');
    await expect(page.getByRole('article', { name: 'Answer' })).toContainText('Zebra title [1]');
  });

  // The core refuses records it cannot read; the page says so.
  await page.unroute('**/api/knowledge.json');
  await page.route('**/api/knowledge.json', (route) =>
    route.fulfill({ json: { ...real, records: [{ id: 'x' }] } }));
  await measured(async () => {
    await page.goto('./?q=zebra');
    await expect(status).toHaveText(/^Ask SIG could not rank the records: bad_request/);
  });

  // The records cannot be fetched; the page says so and the button stays disabled.
  await page.unroute('**/api/knowledge.json');
  await page.route('**/api/knowledge.json', (route) =>
    route.fulfill({ status: 404, body: 'gone' }));
  await measured(async () => {
    await page.goto('./');
    await expect(status).toHaveText('Ask SIG could not load: api/knowledge.json answered HTTP 404');
    await expect(page.getByRole('button', { name: 'Ask' })).toBeDisabled();
  });

  expect(script.length).toBe(4);
  expect(uncovered(script)).toEqual([]);
});
