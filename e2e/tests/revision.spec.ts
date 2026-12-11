import { expect, test } from '@playwright/test';
import { expectedSha } from '../lib/env';
import { servedRevision } from '../lib/revision';

// The pin itself runs in global-setup.ts (start) and global-teardown.ts (end, void on a
// redeploy). This spec states it in the report next to the other checks.
test('revision.txt is a 40-hex commit and equals EXPECTED_SHA', async () => {
  const served = await servedRevision();
  expect(served).toMatch(/^[0-9a-f]{40}$/);
  expect(served).toBe(expectedSha());
});
