import type { Page } from '@playwright/test';

/** Console errors, uncaught exceptions and HTTP >= 400 responses a page produces from now on. */
export function watchErrors(page: Page): string[] {
  const errors: string[] = [];
  page.on('console', (msg) => {
    // A failed load is reported once, by the response handler, with its URL.
    const text = msg.text();
    if (msg.type() === 'error' && !text.startsWith('Failed to load resource')) {
      errors.push(`console error: ${text}`);
    }
  });
  page.on('pageerror', (err) => errors.push(`uncaught exception: ${err.message}`));
  page.on('response', (res) => {
    if (res.status() >= 400) errors.push(`HTTP ${res.status()}: ${res.url()}`);
  });
  page.on('requestfailed', (req) => {
    const text = req.failure()?.errorText ?? 'failed';
    if (!text.includes('ERR_ABORTED')) errors.push(`request failed: ${req.url()} (${text})`);
  });
  return errors;
}
