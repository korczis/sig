import { expect, test } from '@playwright/test';
import { QUALITY } from '../lib/contract';
import { site } from '../lib/env';
import { watchErrors } from '../lib/page';

// The quality page says what api/quality.json holds: the coverage of the commit CI tested
// (or that the build has no report), the tests declared per place, and the port ledger.

test('the quality page shows the numbers of api/quality.json', async ({ page }) => {
  const errors = watchErrors(page);
  const data = await (await page.request.get(site('api/quality.json'))).json();
  expect(data.schema).toBe('sig.quality/v1');
  await page.goto(site('quality/'));
  await expect(page.locator(QUALITY.exunit)).toHaveText(String(data.tests.exunit));
  await expect(page.locator(QUALITY.rust)).toHaveText(String(data.tests.rust));
  await expect(page.locator(QUALITY.tests)).toHaveCount(data.tests.places.length);
  // the page prints one decimal (100.0); the JSON number is the same value
  expect(Number(await page.locator(QUALITY.done).textContent())).toBe(data.port.done_percent);
  if (data.coverage === null) {
    await expect(page.locator(QUALITY.noReport)).toBeVisible();
  } else {
    await expect(page.locator(QUALITY.percent)).toHaveText(`${data.coverage.percent.toFixed(1)}%`);
    await expect(page.locator('tr[data-file]')).toHaveCount(data.coverage.files.length);
    // the file filter, in the link
    await page.locator('#quality-band').selectOption('poor');
    const poor = data.coverage.files.filter((f: { band: string }) => f.band === 'poor').length;
    await expect(page.locator('#quality-shown')).toHaveText(String(poor));
    expect(page.url()).toContain('band=poor');
    await page.locator('#quality-maximize').click();
    await expect(page.locator('#quality-files')).toHaveClass(/fixed/);
    await page.keyboard.press('Escape');
    await expect(page.locator('#quality-files')).not.toHaveClass(/fixed/);
  }
  expect(errors).toEqual([]);
});
