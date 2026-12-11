import { defineConfig, devices } from '@playwright/test';
import { baseUrl } from './lib/env';

// Production verification of the static site (GitHub Pages). It starts no server: it judges the
// site at BASE_URL, pinned to EXPECTED_SHA by global-setup.ts and global-teardown.ts.
//   BASE_URL=https://korczis.github.io/sig/ EXPECTED_SHA=<sha> yarn test
// A local build: see e2e/README.md.
const ci = !!process.env.CI;

export default defineConfig({
  testDir: 'tests',
  fullyParallel: true,
  forbidOnly: ci,
  // A retry would hide a page that fails once in two for a reader.
  retries: 0,
  timeout: 60_000,
  expect: { timeout: 15_000 },
  reporter: [['list'], ['html', { open: 'never' }]],
  globalSetup: './global-setup.ts',
  globalTeardown: './global-teardown.ts',
  use: {
    baseURL: baseUrl(),
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure',
    // A reader's cache never answers for the server.
    serviceWorkers: 'block',
  },
  projects: [
    {
      name: 'chromium',
      use: { ...devices['Desktop Chrome'], viewport: { width: 1280, height: 800 } },
    },
  ],
});
