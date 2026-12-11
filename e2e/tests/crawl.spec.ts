import { writeFileSync } from 'node:fs';
import { expect, test } from '@playwright/test';
import { baseUrl } from '../lib/env';
import { crawl, formatProblems } from '../lib/crawl';

// Every page a reader can reach from the landing page answers 200, logs no console error, loads
// every request it makes, and every internal link and fragment on it resolves. The list of what
// is broken is printed and attached in full; the test fails on that list, not on progress.
test('every page reachable from the landing loads cleanly and every internal link resolves', async (
  { context },
  testInfo,
) => {
  test.setTimeout(30 * 60_000);
  const base = baseUrl();
  const result = await crawl(context, base, base, Number(process.env.CRAWL_CONCURRENCY ?? 6));

  const summary =
    `crawled ${result.pages.length} pages, ${result.resources.length} assets/files under ` +
    `${base}, ${result.outside.length} same-origin URLs outside it, ${result.external} ` +
    `external links not followed; ${result.problems.length} problems` +
    (result.retried.length ? `; loaded after a retry: ${result.retried.join(', ')}` : '');
  console.log(summary);
  // The whole result as a file next to the trace (uploaded with test-results/ on failure).
  const file = testInfo.outputPath('crawl.json');
  writeFileSync(file, JSON.stringify(result, null, 2));
  await testInfo.attach('crawl.json', { path: file, contentType: 'application/json' });
  if (result.problems.length) {
    console.log(`BROKEN (${result.problems.length}):\n${formatProblems(result.problems)}`);
  }

  // The landing page alone is not a site.
  expect(result.pages.length, summary).toBeGreaterThan(1);
  expect(result.problems.length, `${summary}\n${formatProblems(result.problems)}`).toBe(0);
});
