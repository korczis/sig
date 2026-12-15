// Every package this public repository installs resolves from a public registry.
// A machine-local npm mirror wrote its private host into site/yarn.lock once, and CI could not
// reach it (2026-12-15); this test refuses any `resolved` URL outside the public registries.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const LOCKFILES = ['site/yarn.lock', 'e2e/yarn.lock'];
const PUBLIC = /^https:\/\/registry\.(yarnpkg\.com|npmjs\.org)\//;

export function foreignResolved(text) {
  return [...text.matchAll(/^\s*resolved "([^"]+)"/gm)]
    .map((m) => m[1])
    .filter((url) => !PUBLIC.test(url));
}

test('a lockfile entry on a private host is refused', () => {
  const planted = 'alpinejs@^3:\n  resolved "https://mirror.internal:9453/npm/alpinejs/-/a.tgz#00"\n';
  assert.deepEqual(foreignResolved(planted).length, 1);
  assert.deepEqual(foreignResolved('  resolved "https://registry.yarnpkg.com/a/-/a.tgz#00"\n'), []);
});

for (const file of LOCKFILES) {
  test(`${file} resolves every package from a public registry`, () => {
    const path = join(ROOT, file);
    assert.ok(existsSync(path), `${file} exists`);
    const foreign = foreignResolved(readFileSync(path, 'utf8'));
    // The URL itself is not printed: a private host must not reach a public CI log either.
    assert.equal(foreign.length, 0, `${file}: ${foreign.length} entries resolve outside the public registries`);
  });
}
