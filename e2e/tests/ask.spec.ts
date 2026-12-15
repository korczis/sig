import AxeBuilder from '@axe-core/playwright';
import { expect, test, type Page } from '@playwright/test';
import { consoleErrors, coverage } from './coverage';

// Ask SIG (site/src/ask.js over site/src/core.js): the page answers a typed question from
// api/knowledge.json with sig_core.wasm, cites the records, and keeps the question in the address.
// The form is also a declarative WebMCP tool: an agent's submit gets the same answer back.
const QUESTION = 'Who is the receptionist, and what does it answer from?';

/** The records loaded: the first focus of the question asks for them. */
async function ready(page: Page) {
  await page.locator('#ask-q').focus();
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
  // Each card cites its record by path, linked to the file at the commit the page was built from,
  // and its title opens the record's own page of the site.
  const commit = (await (await page.request.get('revision.txt')).text()).trim();
  const list = page.getByRole('list', { name: 'Cited records' });
  const links = list.locator('a.font-mono');
  expect(await links.count()).toBe(await cited.count());
  for (const link of await links.all()) {
    const path = (await link.textContent())!;
    expect(path).toMatch(/^\.ai\/repo\//);
    const href = `https://github.com/korczis/sig/blob/${commit}/${path}`;
    await expect(link).toHaveAttribute('href', href);
  }
  const search = await (await page.request.get('api/search.json')).json();
  const pageOf = new Map(
    search.pages.map((p: { source?: string; path: string }) => [p.source, p.path]),
  );
  for (const title of await list.locator('h3 a').all()) {
    const card = title.locator('xpath=ancestor::article');
    const path = (await card.locator('a.font-mono').textContent())!;
    expect(new URL((await title.getAttribute('href'))!).pathname).toMatch(
      new RegExp(`/${pageOf.get(path)}$`),
    );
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

// What a WebMCP agent gets when it submits the form: the browser dispatches a SubmitEvent with
// agentInvoked set and takes the answer through respondWith() (declarative-api-explainer.md).
async function agentSubmit(page: Page, query: string, respond = true) {
  return page.evaluate(
    ([q, withRespond]) => {
      const form = document.getElementById('ask-form') as HTMLFormElement;
      (document.getElementById('ask-q') as HTMLInputElement).value = q as string;
      const event = new SubmitEvent('submit', { cancelable: true });
      let given: Promise<unknown> | null = null;
      Object.defineProperty(event, 'agentInvoked', { value: true });
      if (withRespond) {
        Object.defineProperty(event, 'respondWith', {
          value: (p: Promise<unknown>) => {
            given = p;
          },
        });
      }
      form.dispatchEvent(event);
      return given ? (given as Promise<unknown>) : null;
    },
    [query, respond] as const,
  );
}

test('an agent that submits the Ask SIG form gets the cited answer', async ({ page }) => {
  const errors = consoleErrors(page);
  await page.goto('./');
  await ready(page);
  const form = page.locator('#ask-form');
  await expect(form).toHaveAttribute('toolname', 'ask_sig');
  await expect(form).toHaveAttribute('tooldescription', /Ask SIG a question/);
  await expect(form).toHaveAttribute('toolautosubmit', '');
  await expect(page.locator('#ask-q')).toHaveAttribute('toolparamdescription', /question/);
  const found = (await agentSubmit(page, 'receptionist')) as {
    question: string;
    commit: string;
    answer: string;
    citations: { path: string; url: string }[];
  };
  const knowledge = await (await page.request.get('api/knowledge.json')).json();
  expect(found.question).toBe('receptionist');
  expect(found.commit).toBe(knowledge.commit);
  expect(found.answer).toMatch(/\[1\]$/);
  expect(found.citations.length).toBeGreaterThan(0);
  for (const c of found.citations) {
    expect(c.url).toBe(`https://github.com/korczis/sig/blob/${knowledge.commit}/${c.path}`);
  }
  // The page shows what the agent got.
  await expect(page.getByRole('article', { name: 'Answer' })).toContainText(found.answer);
  await expect(page).toHaveURL(/\?q=receptionist#ask$/);
  expect(errors).toEqual([]);
});

test('every line of assets/ask.js and assets/core.js runs, failures included', async ({
  page,
}, testInfo) => {
  test.skip(testInfo.project.name !== 'desktop', 'one browser run measures the scripts');
  const { measured, check } = coverage(page, ['ask.js', 'core.js']);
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
    // An agent's submit, with respondWith and from a browser without it.
    expect(await agentSubmit(page, 'receptionist')).toMatchObject({ question: 'receptionist' });
    expect(await agentSubmit(page, 'receptionist', false)).toBeNull();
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
    route.fulfill({ json: { ...real, records: [record] } }),
  );
  await measured(async () => {
    await page.goto('./?q=zebra');
    await expect(page.getByRole('article', { name: 'Answer' })).toContainText('Zebra title [1]');
  });

  // The core refuses records it cannot read; the page says so.
  await page.unroute('**/api/knowledge.json');
  await page.route('**/api/knowledge.json', (route) =>
    route.fulfill({ json: { ...real, records: [{ id: 'x' }] } }),
  );
  await measured(async () => {
    await page.goto('./?q=zebra');
    await expect(status).toHaveText(/^Ask SIG could not rank the records: bad_request/);
  });

  // The records cannot be fetched; the page says so and the button stays disabled.
  await page.unroute('**/api/knowledge.json');
  await page.route('**/api/knowledge.json', (route) =>
    route.fulfill({ status: 404, body: 'gone' }),
  );
  await measured(async () => {
    await page.goto('./');
    await expect(status).toHaveText(/load when you do\./);
    await question.fill('zebra');
    await question.press('Enter');
    await expect(status).toHaveText('Ask SIG could not load: api/knowledge.json answered HTTP 404');
    await expect(page.getByRole('button', { name: 'Ask' })).toBeDisabled();
    expect(await agentSubmit(page, 'zebra')).toEqual({
      question: 'zebra',
      error: 'Ask SIG could not load: api/knowledge.json answered HTTP 404',
    });
  });

  check(4);
});
