import { expect, test, type Page } from '@playwright/test';
import { LABS, TRAITS } from '../lib/contract';
import { site } from '../lib/env';
import { watchErrors } from '../lib/page';

// The labs: a category and a scenario chosen by link, a lab started with edited parameters
// puts its context and an agent per role on the blackboard in sig_core.wasm, a reload replays
// the board from the URL hash, and a stop deletes the lab. The traits page computes an agent's
// profile with sig-agents in wasm32: values set, experiences, a blank slate, predictions.

async function openLabs(page: Page, url = site('labs/')): Promise<string[]> {
  const errors = watchErrors(page);
  await page.goto(url);
  await expect(page.locator(LABS.status)).toHaveText(LABS.ready);
  return errors;
}

test('choose a scenario, start it with parameters, reload, stop it', async ({ page }) => {
  const errors = await openLabs(page);
  const total = await page.locator(LABS.scenarios).count();
  expect(total).toBe(30);
  await page.locator(LABS.category('crisis_negotiation')).click();
  await expect(page.locator(LABS.category('crisis_negotiation'))).toHaveAttribute('aria-current', 'true');
  await expect(page.locator(`${LABS.scenarios}:visible`)).toHaveCount(5);
  await page.locator(`${LABS.scenario('hostage_negotiation')} a`).click();
  const detail = page.locator(LABS.detail('crisis_negotiation/hostage_negotiation'));
  await expect(detail).toBeVisible();
  await expect(detail.locator('[data-agent]')).toHaveCount(4);
  await detail.getByLabel('Hostage Count').fill('5');
  await detail.locator(LABS.start).click();
  await expect(page.locator(LABS.result)).toContainText('the context and 4 agents are on the board');
  await expect(page.locator(LABS.running)).toHaveCount(1);
  await expect(page.locator(LABS.runningCount)).toHaveText('1');
  await expect(page.locator(LABS.docs)).toHaveText('5');
  await expect(page.locator(`${LABS.scenario('hostage_negotiation')} [data-running-badge]`)).toBeVisible();

  // a scenario the catalogue knows only by name starts with no agents
  await page.locator(LABS.category('social_dynamics')).click();
  await page.locator(`${LABS.scenario('misinformation_detection')} a`).click();
  await page.locator(LABS.detail('social_dynamics/misinformation_detection')).locator(LABS.start).click();
  await expect(page.locator(LABS.running)).toHaveCount(2);

  // the board and the view are the link
  expect(page.url()).toContain('scenario=misinformation_detection');
  expect(page.url()).toContain('board=');
  await page.reload();
  await expect(page.locator(LABS.status)).toHaveText(LABS.ready);
  await expect(page.locator(LABS.result)).toHaveText(/Replayed \d+ WAL records from the link/);
  await expect(page.locator(LABS.running)).toHaveCount(2);
  await expect(page.locator(LABS.detail('social_dynamics/misinformation_detection'))).toBeVisible();
  const lab = page.locator(LABS.running).first();
  await lab.locator('[data-action="stop"]').click();
  await expect(page.locator(LABS.result)).toContainText('documents deleted from the board');
  await expect(page.locator(LABS.running)).toHaveCount(1);
  await page.locator(LABS.stopAll).click();
  await expect(page.locator(LABS.running)).toHaveCount(0);
  await expect(page.locator(LABS.runningCount)).toHaveText('0');

  await page.locator(LABS.maximize).click();
  await expect(page.locator(LABS.panel)).toHaveClass(/fixed/);
  await page.keyboard.press('Escape');
  await expect(page.locator(LABS.panel)).not.toHaveClass(/fixed/);
  expect(errors).toEqual([]);
});

test('an agent profile: set, evolve, predict, reset, and the link keeps it', async ({ page }) => {
  const errors = watchErrors(page);
  await page.goto(site('labs/'));
  await page.locator(LABS.traitsLink).click();
  await expect(page.locator(TRAITS.status)).toHaveText(TRAITS.ready);
  await expect(page.locator(TRAITS.tab('cognitive'))).toHaveAttribute('aria-selected', 'true');
  const cognitive = await page.locator(TRAITS.traits).count();
  expect(cognitive).toBeGreaterThan(0);
  await page.locator(TRAITS.tab('social')).click();
  await expect(page.locator(TRAITS.tab('social'))).toHaveAttribute('aria-selected', 'true');

  await page.locator(TRAITS.query).fill('curiosity');
  const trait = page.locator(TRAITS.traits).first();
  const name = await trait.getAttribute('data-trait');
  await trait.locator('input[type="range"]').fill('0.9');
  await expect(trait.locator('[data-value]')).toHaveText('0.90 (set)');
  await expect(page.locator(TRAITS.setCount)).toHaveText('1');

  await page.locator(TRAITS.experience).selectOption('learning_achievement');
  await page.locator(TRAITS.evolve).click();
  await page.locator(TRAITS.evolve).click();
  await expect(page.locator(TRAITS.evolutions)).toHaveText('2');
  await expect(page.locator(TRAITS.history)).toHaveCount(2);
  // a set value is pinned: experiences move only the others
  await expect(page.locator(TRAITS.trait(name!)).locator('[data-value]')).toHaveText('0.90 (set)');

  await page.locator(TRAITS.predictions).click();
  await expect(page.locator(TRAITS.behaviours).first()).toBeVisible();

  await page.reload();
  await expect(page.locator(TRAITS.status)).toHaveText(TRAITS.ready);
  await expect(page.locator(TRAITS.evolutions)).toHaveText('2');
  await expect(page.locator(TRAITS.query)).toHaveValue('curiosity');
  await expect(page.locator(TRAITS.behaviours).first()).toBeVisible();

  const download = page.waitForEvent('download');
  await page.getByRole('button', { name: 'Export profile' }).click();
  expect((await download).suggestedFilename()).toBe('sig-traits-demo_agent.json');

  await page.locator(TRAITS.reset).click();
  await expect(page.locator(TRAITS.result)).toHaveText('Agent reset to tabula rasa (blank slate)');
  await expect(page.locator(TRAITS.setCount)).toHaveText('0');
  await expect(page.locator(TRAITS.history)).toHaveCount(1);
  await expect(page.locator(TRAITS.trait(name!)).locator('[data-value]')).toHaveText('0.50');

  await page.locator(TRAITS.maximize).click();
  await expect(page.locator(TRAITS.panel)).toHaveClass(/fixed/);
  await page.keyboard.press('Escape');
  await expect(page.locator(TRAITS.panel)).not.toHaveClass(/fixed/);
  expect(errors).toEqual([]);
});
