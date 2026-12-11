import AxeBuilder from '@axe-core/playwright';
import { expect, test, type Page } from '@playwright/test';
import {
  API, BLACKBOARD, BOARD, LABS, LANDING, OSINT, PORT, SEARCH, TRAITS, WASM,
} from '../lib/contract';
import { site } from '../lib/env';

// axe on the pages a reader starts from, after their script finished: zero serious or critical
// violations. Each violation is listed with its rule, impact and the elements it names.
interface Checked {
  name: string;
  path: string;
  ready: (page: Page) => Promise<void>;
  /** Selectors axe skips, each with the reason in a comment where it is listed. */
  exclude?: string[];
}

const PAGES: Checked[] = [
  {
    name: 'landing',
    path: '',
    ready: (page) => expect(page.locator(LANDING.stat).first()).toBeVisible(),
  },
  {
    name: 'wasm demo',
    path: 'wasm/',
    ready: async (page) => {
      await expect(page.locator(WASM.status)).toHaveText(WASM.ready);
      await expect(page.locator(WASM.rows).first()).toBeVisible();
    },
  },
  {
    name: 'blackboard',
    path: 'blackboard/',
    ready: (page) => expect(page.locator(BLACKBOARD.status)).toHaveText(BLACKBOARD.ready),
  },
  {
    name: 'port ledger',
    path: 'port/',
    ready: (page) => expect(page.locator(PORT.shown)).toHaveText(/^\d+$/),
  },
  {
    name: 'OSINT search',
    path: 'osint/',
    ready: (page) => expect(page.locator(OSINT.status)).toHaveText(OSINT.ready),
  },
  {
    name: 'labs',
    path: 'labs/#category=crisis_negotiation&scenario=hostage_negotiation',
    ready: (page) => expect(page.locator(LABS.status)).toHaveText(LABS.ready),
  },
  {
    name: 'agent traits',
    path: 'labs/traits/',
    ready: (page) => expect(page.locator(TRAITS.status)).toHaveText(TRAITS.ready),
  },
  {
    name: 'search',
    path: 'search/?q=blackboard',
    ready: (page) => expect(page.locator(SEARCH.hits).first()).toBeVisible(),
  },
  {
    name: 'quality',
    path: 'quality/',
    ready: (page) => expect(page.locator('[data-quality="rust"]')).toBeVisible(),
  },
  {
    name: 'documentation hub',
    path: 'docs/',
    ready: (page) => expect(page.locator('a[data-collection]').first()).toBeVisible(),
  },
  {
    name: 'ideas with their board',
    path: 'docs/ideas/',
    ready: (page) => expect(page.locator(BOARD.status)).toHaveText(BOARD.ready),
  },
  {
    name: 'licence reader',
    path: 'docs/licence/',
    ready: (page) => expect(page.locator('article[data-section]').first()).toBeVisible(),
  },
  {
    name: 'ADR index',
    path: 'adrs/',
    ready: (page) => expect(page.locator('tr[data-adr]').first()).toBeVisible(),
  },
  {
    name: 'API reference (Swagger UI)',
    path: 'api/',
    ready: (page) => expect(page.locator(API.operation).first()).toBeVisible(),
    // Swagger UI's own markup nests the tag's expand button inside its clickable tag heading
    // (axe nested-interactive). It is the vendored library's DOM, not the site's. axe excludes a
    // subtree, so the operation blocks inside these sections go unchecked as well; the site's
    // layout, the page's own text and links, and Swagger UI's info header are still checked.
    // Its "Schemas" section of an OpenAPI 3.1 document (json-schema-2020-12 components) draws
    // the "Expand all" buttons in a grey below the contrast ratio (axe color-contrast): also the
    // library's own stylesheet. Each operation's response still shows its schema.
    exclude: ['#swagger-ui .opblock-tag-section', '#swagger-ui section.models'],
  },
];

for (const { name, path, ready, exclude = [] } of PAGES) {
  test(`${name} has no serious or critical axe violations`, async ({ page }) => {
    await page.goto(site(path));
    await ready(page);
    const axe = new AxeBuilder({ page });
    for (const selector of exclude) axe.exclude(selector);
    const results = await axe.analyze();
    const severe = results.violations
      .filter((v) => v.impact === 'serious' || v.impact === 'critical')
      .map((v) => ({
        rule: v.id,
        impact: v.impact,
        help: v.help,
        targets: v.nodes.map((n) => n.target.join(' ')),
      }));
    expect(severe, JSON.stringify(severe, null, 2)).toEqual([]);
  });
}
