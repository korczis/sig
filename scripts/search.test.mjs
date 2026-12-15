// Tests of site/src/search.js (node --test; CI requires every line and branch of it to run): the
// ranking the navbar's search and the WebMCP tool search_site share.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { rank, words } from '../site/src/search.js';

const page = (title, extra = {}) => ({ title, kind: 'Page', description: '', text: '', ...extra });

test('every word must match; an exact title first, then by where the first word is', () => {
  assert.deepEqual(words('  Two  words '), ['two', 'words']);
  const pages = [
    page('Beta alpha'),
    page('Gamma', { text: 'alpha' }),
    page('Alpha beta'),
    page('Alpha'),
    page('Delta', { kind: 'Issue', description: 'alpha' }),
    page('Nothing'),
  ];
  assert.deepEqual(
    rank(pages, 'alpha').map((p) => p.title),
    ['Alpha', 'Alpha beta', 'Beta alpha', 'Delta', 'Gamma'],
  );
  assert.deepEqual(
    rank(pages, 'alpha issue').map((p) => p.title),
    ['Delta'],
  );
  assert.deepEqual(
    rank(pages, 'alpha', 2).map((p) => p.title),
    ['Alpha', 'Alpha beta'],
  );
  assert.deepEqual(rank(pages, '   '), []);
  assert.deepEqual(rank(pages, 'zzz'), []);
});
