import { expect, test, type Page } from '@playwright/test';
import { consoleErrors } from './coverage';

// The CI model on the site (issues I032-I035): every gate, project rule, workflow and job of
// api/ci.json has its page, reached from the landing and linked from where it is named; a job
// says where runs-on routes it (the self-hosted runner, ADR 0007), and the landing's feature list
// shows the self-hosted runner with its decisions. Each page also runs the whole of
// routes.spec.ts (WCAG, canonical, JSON-LD) and tap.spec.ts, as every route does.
const SITE = 'https://korczis.github.io/sig/';

type Entry = { id: string; page: string };
type Ci = {
  gates: (Entry & { job: string | null; rules: string[]; at_finish: boolean })[];
  rules: (Entry & { gates: string[] })[];
  workflows: (Entry & { name: string; jobs: (Entry & { name: string; runner: any })[] })[];
};

async function model(page: Page): Promise<Ci> {
  return (await page.request.get('api/ci.json')).json();
}
const route = (e: Entry) => `./${e.page.slice(SITE.length)}`;
// A section of an entity page, by its heading.
const section = (page: Page, title: string) =>
  page.locator('section').filter({ has: page.getByRole('heading', { name: title, exact: true }) });

test('every gate, rule, workflow and job of api/ci.json has its page', async ({ page }, info) => {
  test.skip(info.project.name !== 'desktop', 'routes.spec.ts judges every width');
  test.setTimeout(300_000);
  const errors = consoleErrors(page);
  const ci = await model(page);
  expect(ci.gates.length).toBeGreaterThan(10);
  expect(ci.rules.length).toBeGreaterThan(0);
  expect(ci.workflows.map((w) => w.page)).toEqual(
    ['ci', 'pages', 'verify'].map((w) => `${SITE}workflows/${w}/`),
  );
  for (const g of ci.gates) {
    await page.goto(route(g));
    await expect(page.getByRole('heading', { level: 1 })).toHaveText(`The ${g.id} gate`);
    const facts = page.locator('[data-component="facts"]');
    await expect(facts).toContainText(g.at_finish ? 'majordomus finish' : 'Command');
    for (const r of g.rules) {
      const rule = ci.rules.find((x) => x.id === r)!;
      const link = page.locator(`a[href$="${rule.page.slice(SITE.length)}"]`);
      await expect(link.first()).toBeVisible();
    }
  }
  for (const r of ci.rules) {
    await page.goto(route(r));
    await expect(page.locator('[data-component="facts"]')).toContainText(r.id);
    const enforcing = section(page, 'Gates that enforce it').getByRole('article');
    await expect(enforcing).toHaveCount(r.gates.length);
  }
  for (const w of ci.workflows) {
    await page.goto(route(w));
    await expect(page.getByRole('heading', { level: 1 })).toHaveText(`The ${w.name} workflow`);
    await expect(page.getByRole('list', { name: 'Its jobs', exact: true }).getByRole('listitem'))
      .toHaveCount(w.jobs.length);
    for (const j of w.jobs) {
      await page.goto(route(j));
      await expect(page.getByRole('heading', { level: 1 })).toContainText(j.name);
      if (j.runner?.kind === 'self-hosted') {
        await expect(page.getByRole('heading', { name: 'Where it runs' })).toBeVisible();
        await expect(page.locator('main')).toContainText('The self-hosted runner');
      }
    }
  }
  expect(errors).toEqual([]);
});

test('the landing leads to a gate page, and a gate links its job, its rule and back', async ({
  page,
}) => {
  const errors = consoleErrors(page);
  await page.goto('./');
  const kinds = page.getByRole('list', { name: 'Every kind of page' });
  await expect(page.locator('#explore')).toContainText('the self-hosted runner each job runs on');
  await kinds.getByRole('link', { name: /CI gates/ }).click();
  await expect(page).toHaveURL(/\/gates\/$/);
  // The lead keeps the acronym of its kind (issue I038): "22 CI gates", never "22 ci gates".
  await expect(page.locator('meta[name="description"]')).toHaveAttribute(
    'content',
    /^\d+ CI gates of SIG\. /,
  );
  await page.getByRole('link', { name: 'The delivery gate', exact: true }).click();
  await expect(page).toHaveURL(/\/gates\/delivery\/$/);
  await expect(page.getByRole('heading', { level: 1 })).toHaveText('The delivery gate');
  // The comment above it names its rule, linked; its facts name its job and its self-test.
  const rule = section(page, 'Rules it enforces');
  await expect(rule.getByRole('link', { name: /Landed work names the plan issue/ })).toBeVisible();
  const facts = page.locator('[data-component="facts"]');
  const job = facts.getByRole('link', { name: 'gates', exact: true });
  await expect(job).toHaveAttribute('href', '../../jobs/ci-gates/');
  await facts.getByRole('link', { name: 'delivery-self-test' }).click();
  await expect(page).toHaveURL(/\/gates\/delivery-self-test\/$/);
  // A job on the self-hosted runner says why it runs there, and links the decision that says so.
  await page.goto('./jobs/ci-privacy/');
  // Privacy asks for the gitleaks capability, not an architecture (I036).
  await expect(page.locator('[data-component="facts"]')).toContainText('gitleaks');
  const why = section(page, 'Why it runs there');
  await why.getByRole('link', { name: 'ADR 0008' }).click();
  await expect(page).toHaveURL(/\/decisions\/adr-0008\/$/);
  // A workflow lists its jobs in the order their needs give, each linked.
  await page.goto('./workflows/pages/');
  const order = section(page, 'Its jobs, in the order their needs give');
  await expect(order).toContainText('Deploy runs after Build the site');
  await order.getByRole('link', { name: 'Verify production' }).click();
  await expect(page).toHaveURL(/\/jobs\/pages-verify\/$/);
  expect(errors).toEqual([]);
});

test('a rule id in a record links to its rule, and the landing shows the runner', async ({
  page,
}) => {
  const errors = consoleErrors(page);
  // ADR 0006 names the rule project.sig-private-by-default in its text: the id links its page,
  // and that page links back to no page of its own through its record.
  await page.goto('./decisions/adr-0006/');
  const prose = page.locator('[data-component="prose"]');
  await prose.getByRole('link', { name: 'project.sig-private-by-default' }).first().click();
  await expect(page).toHaveURL(/\/rules\/project-sig-private-by-default\/$/);
  await expect(prose.locator('a[href="../../rules/project-sig-private-by-default/"]')).toHaveCount(
    0,
  );
  // The landing's feature list: the self-hosted runner, with the decisions it rests on.
  await page.goto('./#features');
  const card = page.locator('#feature-self-hosted-runner');
  await expect(card.getByRole('link', { name: 'Self-hosted runner' })).toBeVisible();
  await card.getByRole('link', { name: 'ADR 0007' }).click();
  await expect(page).toHaveURL(/\/decisions\/adr-0007\/$/);
  expect(errors).toEqual([]);
});
