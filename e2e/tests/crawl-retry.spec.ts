import { createServer, type Server } from 'node:http';
import type { AddressInfo } from 'node:net';
import { expect, test } from '@playwright/test';
import { crawl } from '../lib/crawl';

// The crawler against a local server it can be made to fail on purpose: a page whose first
// answer is a 503 loads on the retry and is listed as retried, a page that keeps answering 503
// is a problem, and a 404 is reported at once without a retry.
let server: Server;
let base = '';
const hits = new Map<string, number>();

test.beforeAll(async () => {
  server = createServer((req, res) => {
    const path = req.url ?? '/';
    const n = (hits.get(path) ?? 0) + 1;
    hits.set(path, n);
    const html = (body: string) => {
      res.writeHead(200, { 'content-type': 'text/html; charset=utf-8' });
      res.end(`<!doctype html><html lang="en"><head><title>t</title></head><body>${body}</body></html>`);
    };
    if (path === '/site/') {
      html('<a href="once.html">once</a> <a href="always.html">always</a> <a href="gone.html">gone</a>');
    } else if (path === '/site/once.html' && n > 1) {
      html('<p>loaded</p>');
    } else if (path === '/site/once.html' || path === '/site/always.html') {
      res.writeHead(503, { 'content-type': 'text/plain' });
      res.end('busy');
    } else {
      res.writeHead(404, { 'content-type': 'text/plain' });
      res.end('not found');
    }
  });
  await new Promise<void>((r) => server.listen(0, '127.0.0.1', r));
  base = `http://127.0.0.1:${(server.address() as AddressInfo).port}/site/`;
});

test.afterAll(async () => {
  await new Promise((r) => server.close(r));
});

test('a 5xx is retried and listed, a lasting 5xx and a 404 are problems', async ({ browser }) => {
  test.setTimeout(60_000);
  const context = await browser.newContext();
  try {
    const result = await crawl(context, base, base, 2);
    expect(result.retried).toEqual([`${base}once.html`]);
    const broken = result.problems.map((p) => `${p.url} ${p.problem}`).sort();
    expect(broken).toEqual([`${base}always.html HTTP 503`, `${base}gone.html HTTP 404`]);
    expect(hits.get('/site/always.html')).toBe(3);
    expect(hits.get('/site/gone.html')).toBe(1);
  } finally {
    await context.close();
  }
});
