import { defineConfig, devices } from '@playwright/test';

// The SIG page in a real browser. It starts no server: it judges the page at BASE_URL, and when
// EXPECTED_SHA is set, it first requires that the page was built from that commit.
//   BASE_URL=https://korczis.github.io/sig/ EXPECTED_SHA=<sha> yarn test
//   BASE_URL=http://127.0.0.1:8099/ yarn test       (a local build: see e2e/README.md)
const ci = !!process.env.CI;
const base = process.env.BASE_URL ?? 'http://127.0.0.1:8099/';

export default defineConfig({
  testDir: 'tests',
  fullyParallel: true,
  forbidOnly: ci,
  // A retry would hide a page that fails once in two for a reader.
  retries: 0,
  timeout: 60_000,
  expect: { timeout: 15_000 },
  reporter: [['list'], ['html', { open: 'never' }]],
  use: {
    baseURL: base.endsWith('/') ? base : `${base}/`,
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure',
  },
  projects: [
    { name: 'desktop', use: { ...devices['Desktop Chrome'], viewport: { width: 1280, height: 800 } } },
    { name: 'mobile', use: { ...devices['Desktop Chrome'], viewport: { width: 390, height: 844 } } },
    {
      name: 'dark',
      use: { ...devices['Desktop Chrome'], viewport: { width: 1280, height: 800 }, colorScheme: 'dark' },
    },
  ],
});
