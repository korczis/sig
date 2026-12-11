import { expect, test, type Page } from '@playwright/test';
import { PORT } from '../lib/contract';
import { ledger } from '../lib/data';
import { site } from '../lib/env';
import { watchErrors } from '../lib/page';

// The port ledger, as a reader sees it: the landing's "Port to Rust" numbers and the port page's
// totals, waves and areas equal api/port.json (the ledger `sig port status` derived at build
// time); an area opens to its modules; the filters and the open area live in the URL hash.

const num = async (page: Page, selector: string) =>
  Number(((await page.locator(selector).first().textContent()) ?? '').trim());

test('the landing shows the ledger headline and per-wave progress of api/port.json', async ({
  page,
  request,
}) => {
  const errors = watchErrors(page);
  const l = await ledger(request);
  await page.goto(site());
  for (const key of ['done_percent', 'ported_percent', 'dropped_percent', 'lines', 'modules']) {
    expect(await num(page, `${PORT.landingStat}[data-port-stat="${key}"]`), key).toBe(
      (l.totals as unknown as Record<string, number>)[key],
    );
  }
  for (const w of l.waves) {
    expect(await num(page, `${PORT.waveDone}[data-wave-done="${w.wave}"]`), `wave ${w.wave}`)
      .toBe(w.counts.done_percent);
  }
  await page.getByRole('link', { name: 'Open the port ledger' }).click();
  await expect(page).toHaveURL(/\/port\/$/);
  expect(errors).toEqual([]);
});

test('the port page equals api/port.json: totals, waves and every area', async ({
  page,
  request,
}) => {
  const errors = watchErrors(page);
  const l = await ledger(request);
  await page.goto(site('port/'));
  expect(await num(page, PORT.done)).toBe(l.totals.done_percent);
  for (const key of ['ported_percent', 'dropped_percent', 'lines', 'modules']) {
    expect(await num(page, `${PORT.total}[data-port-total="${key}"]`), key).toBe(
      (l.totals as unknown as Record<string, number>)[key],
    );
  }
  for (const w of l.waves) {
    expect(await num(page, `${PORT.waveDone}[data-wave-done="${w.wave}"]`)).toBe(
      w.counts.done_percent,
    );
  }
  await expect(page.locator(PORT.rows)).toHaveCount(l.areas.length);
  await expect(page.locator(PORT.shown)).toHaveText(String(l.areas.length));
  for (const a of l.areas) {
    const row = page.locator(`${PORT.rows}[data-area="${a.id}"]`);
    await expect(row).toHaveAttribute('data-status', a.status);
    await expect(row).toHaveAttribute('data-wave', String(a.wave));
    expect(Number(await row.locator(PORT.modules).textContent()), `${a.id} modules`).toBe(
      a.counts.modules,
    );
    expect(Number(await row.locator(PORT.lines).textContent()), `${a.id} lines`).toBe(
      a.counts.lines,
    );
    expect(Number(await row.locator(PORT.areaDone).textContent()), `${a.id} done`).toBe(
      a.counts.done_percent,
    );
  }
  expect(errors).toEqual([]);
});

test('an area opens to its modules and the filters survive a reload', async ({
  page,
  request,
}) => {
  const l = await ledger(request);
  // the area with the most modules, so the drill-down has something to show
  const area = [...l.areas].sort((a, b) => b.counts.modules - a.counts.modules)[0];
  const modules = l.modules.filter((m) => m.area === area.id);
  await page.goto(site('port/'));
  await page.locator(PORT.drill(area.id)).click();
  await expect(page.locator(PORT.moduleRows(area.id))).toHaveCount(modules.length);
  await expect(page.locator(PORT.moduleRows(area.id)).first()).toBeVisible();

  await page.locator(PORT.status).selectOption(area.status);
  await page.locator(PORT.wave).selectOption(String(area.wave));
  const expected = l.areas.filter((a) => a.status === area.status && a.wave === area.wave);
  await expect(page.locator(`${PORT.rows}:visible`)).toHaveCount(expected.length);
  await expect(page.locator(PORT.shown)).toHaveText(String(expected.length));

  // a module name finds its area
  await page.locator(PORT.query).fill(modules[0].module.toLowerCase());
  await expect(page.locator(`${PORT.rows}[data-area="${area.id}"]`)).toBeVisible();

  const hash = await page.evaluate(() => location.hash);
  expect(hash).toContain(`area=${area.id}`);
  await page.reload();
  await expect(page.locator(PORT.query)).toHaveValue(modules[0].module.toLowerCase());
  await expect(page.locator(PORT.status)).toHaveValue(area.status);
  await expect(page.locator(PORT.moduleRows(area.id)).first()).toBeVisible();
});

test('the ledger table maximizes and Escape restores it', async ({ page }) => {
  await page.goto(site('port/'));
  const button = page.locator(PORT.maximize);
  await button.click();
  await expect(button).toHaveAttribute('aria-pressed', 'true');
  const viewport = page.viewportSize()!;
  const fills = async () => {
    const box = (await page.locator(PORT.panel).boundingBox())!;
    return box.x <= 1 && box.y <= 1 && box.width >= viewport.width - 2 &&
      box.height >= viewport.height - 2;
  };
  await expect.poll(fills).toBe(true);
  await page.reload();
  await expect(button).toHaveAttribute('aria-pressed', 'true');
  await expect.poll(fills).toBe(true);
  await page.keyboard.press('Escape');
  await expect(button).toHaveAttribute('aria-pressed', 'false');
  await expect.poll(fills).toBe(false);
});
