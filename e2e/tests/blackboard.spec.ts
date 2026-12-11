import { expect, test, type Page } from '@playwright/test';
import { BLACKBOARD as BB, BLACKBOARD_LOG as LOG } from '../lib/contract';
import { site } from '../lib/env';
import { watchErrors } from '../lib/page';

// The live blackboard in sig_core.wasm, driven as a reader drives it: put documents, list them,
// search them, open one, verify the WAL; a reload replays the WAL from the URL hash into the
// same board, a deep link opened fresh does too, and the panel maximizes.

async function open(page: Page, url = site('blackboard/')): Promise<string[]> {
  const errors = watchErrors(page);
  await page.goto(url);
  await expect(page.locator(BB.status)).toHaveText(BB.ready);
  return errors;
}

async function put(page: Page, value: string, id = '') {
  await page.locator(BB.id).fill(id);
  await page.locator(BB.value).fill(value);
  await page.locator(BB.put).click();
  await expect(page.locator(BB.result)).toContainText('Put ');
}

test('put, list and search documents, then a reload restores the board from the hash', async ({
  page,
}) => {
  const errors = await open(page);
  await expect(page.locator(BB.rows)).toHaveCount(0);
  await expect(page.locator(BB.count)).toHaveText('0');

  await put(page, 'Agents agree on the plan', 'plan');
  await put(page, '{"text": "The coordinator fans out", "owner": "ann"}', 'fanout');
  await put(page, 'Unrelated note');
  await expect(page.locator(BB.rows)).toHaveCount(3);
  await expect(page.locator(BB.count)).toHaveText('3');
  await expect(page.locator(BB.walCount)).toHaveText('3');
  await expect(page.locator(BB.head)).toHaveText(/^[0-9a-f]{64}$/);

  await page.locator(BB.search).fill('agents plan');
  await expect(page.locator(BB.rows)).toHaveCount(1);
  await expect(page.locator(BB.rows).first()).toHaveAttribute('data-id', 'plan');

  // a second put of the same id replaces the document
  await page.locator(BB.search).fill('');
  await put(page, 'Agents agree on the revised plan', 'plan');
  await expect(page.locator(BB.rows)).toHaveCount(3);
  await page.locator(`${BB.rows}[data-id="plan"] [data-action="open"]`).click();
  await expect(page.locator(BB.doc)).toContainText('revised plan');
  await expect(page.locator(BB.doc)).toContainText('"id": "plan"');

  await page.locator(BB.verify).click();
  await expect(page.locator(BB.result)).toHaveText(
    'WAL verified: 4 records, the hash chain is intact',
  );

  await page.locator(BB.search).fill('fans');
  const hash = await page.evaluate(() => location.hash);
  expect(hash.length).toBeGreaterThan(1);

  await page.reload();
  await expect(page.locator(BB.status)).toHaveText(BB.ready);
  await expect(page.locator(BB.result)).toHaveText(
    'Replayed 4 WAL records from the link into 3 documents',
  );
  await expect(page.locator(BB.search)).toHaveValue('fans');
  await expect(page.locator(BB.rows)).toHaveCount(1);
  await expect(page.locator(BB.rows).first()).toHaveAttribute('data-id', 'fanout');
  await expect(page.locator(BB.count)).toHaveText('3');
  await expect(page.locator(BB.doc)).toContainText('revised plan');

  // the same link opened fresh gives the same board
  const fresh = await page.context().newPage();
  await open(fresh, page.url());
  await expect(fresh.locator(BB.count)).toHaveText('3');
  await expect(fresh.locator(BB.walCount)).toHaveText('4');
  await fresh.close();
  expect(errors).toEqual([]);
});

test('delete, replay and empty the board', async ({ page }) => {
  await open(page);
  await put(page, 'one', 'a');
  await put(page, 'two', 'b');
  await page.locator(`${BB.rows}[data-id="a"] [data-action="delete"]`).click();
  await expect(page.locator(BB.result)).toContainText('Deleted a (WAL record 3)');
  await expect(page.locator(BB.rows)).toHaveCount(1);
  await page.locator(BB.replay).click();
  await expect(page.locator(BB.result)).toHaveText('Replayed 3 WAL records into 1 documents');
  await expect(page.locator(BB.rows)).toHaveCount(1);
  await page.locator(BB.reset).click();
  await expect(page.locator(BB.rows)).toHaveCount(0);
  await expect(page.locator(BB.walCount)).toHaveText('0');
});

test('a tampered WAL in the link is refused, not replayed', async ({ page }) => {
  await open(page);
  await put(page, 'hello agents', 'm1');
  const state = await page.evaluate(() => location.hash.slice(1));
  const json = JSON.parse(Buffer.from(state, 'base64url').toString('utf8'));
  json.wal = json.wal.map((l: string) => l.replace('hello', 'HELLO'));
  const tampered = Buffer.from(JSON.stringify(json)).toString('base64url');
  await page.goto(`${site('blackboard/')}#${tampered}`);
  await page.reload();
  await expect(page.locator(BB.status)).toHaveText(BB.ready);
  await expect(page.locator(BB.result)).toContainText('does not verify: checksum_mismatch');
  await expect(page.locator(BB.rows)).toHaveCount(0);
});

test('the board maximizes to the viewport and Escape restores it', async ({ page }) => {
  await open(page);
  const panel = page.locator(BB.panel);
  const button = page.locator(BB.maximize);
  const viewport = page.viewportSize()!;
  const fills = async () => {
    const box = (await panel.boundingBox())!;
    return box.x <= 1 && box.y <= 1 && box.width >= viewport.width - 2 &&
      box.height >= viewport.height - 2;
  };
  expect(await fills()).toBe(false);
  await button.click();
  await expect(button).toHaveAttribute('aria-pressed', 'true');
  await expect.poll(fills).toBe(true);
  await page.reload();
  await expect(page.locator(BB.status)).toHaveText(BB.ready);
  await expect(button).toHaveAttribute('aria-pressed', 'true');
  await expect.poll(fills).toBe(true);
  await page.keyboard.press('Escape');
  await expect(button).toHaveAttribute('aria-pressed', 'false');
  await expect.poll(fills).toBe(false);
});

test('emit messages, watch the events and stats, and test persistence', async ({ page }) => {
  const errors = await open(page);
  await page.locator(LOG.emitText).fill('first message');
  await page.locator(LOG.emit).click();
  await expect(page.locator(BB.result)).toHaveText('Emitted message 1 to demo/board');
  await page.locator(LOG.emitTopic).fill('other');
  await page.locator(LOG.emitText).fill('second message');
  await page.locator(LOG.emit).click();
  await expect(page.locator(LOG.messages)).toHaveCount(2);
  await expect(page.locator(LOG.messages).first()).toContainText('second message');
  await expect(page.locator(LOG.stat('messages'))).toHaveText('2');

  await page.locator(LOG.persist).click();
  await expect(page.locator(BB.result)).toHaveText(/^Persistence verified: probe-\S+ is WAL record 1/);
  // the subscription saw the probe's write (WAL op upsert)
  await expect(page.locator(`${LOG.events}[data-event="upsert"]`)).toHaveCount(1);
  await expect(page.locator(BB.count)).toHaveText('1');

  // the messages are in the link: a reload emits them again
  await page.reload();
  await expect(page.locator(BB.status)).toHaveText(BB.ready);
  await expect(page.locator(LOG.messages)).toHaveCount(2);
  await expect(page.locator(BB.count)).toHaveText('1');
  await page.locator(BB.reset).click();
  await expect(page.locator(LOG.messages)).toHaveCount(0);
  expect(errors).toEqual([]);
});
