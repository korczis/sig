import type { APIRequestContext, BrowserContext, Page } from '@playwright/test';

// The crawler walks what a reader can reach: it starts at the landing page and follows every
// same-origin link under the base path, opening each HTML page in a real browser, and fetches
// every asset a page names (script, stylesheet, icon, image, frame). Nothing is listed by hand,
// so a page nobody links to is not judged and a link nobody checked cannot hide.

/** One thing a reader would hit that is broken, with the pages that lead to it. */
export interface Problem {
  url: string;
  problem: string;
  from: string[];
}

export interface CrawlResult {
  pages: string[];
  resources: string[];
  outside: string[];
  external: number;
  problems: Problem[];
  /** URLs that answered 5xx or failed at the network and loaded on a later attempt. */
  retried: string[];
}

interface Visit {
  status: number;
  html: boolean;
  links: string[];
  assets: string[];
  ids: Set<string>;
  errors: string[];
}

const PAGE_EXT = /\.(?:html?)$/i;
// A link on a page, the asset tags a page loads, and the link relations that load nothing.
const ASSET_SELECTOR = [
  'script[src]',
  'link[href]',
  'img[src]',
  'source[src]',
  'iframe[src]',
  'video[src]',
  'video[poster]',
  'audio[src]',
  'embed[src]',
  'object[data]',
].join(',');
const NO_FETCH_RELS = new Set(['preconnect', 'dns-prefetch', 'canonical', 'alternate', 'me']);
// Fragments that are application state or browser built-ins, not element ids.
const STATE_FRAGMENT = /^(?:$|top$|[/!]|.*[=&])/;
// A line range of a rustdoc source page (`lib.rs.html#12-34`): its script highlights the lines
// from the element of the first one (`id="12"`).
const LINE_RANGE = /^(\d+)-\d+$/;

/**
 * Whether a page with these ids has the element a fragment names. A browser tries the fragment
 * decoded and as the link spells it (rustdoc writes `id="impl-From%3CT%3E-for-T"`).
 */
export function fragmentResolves(ids: Set<string>, decoded: string, raw: string): boolean {
  return [decoded, raw].some((f) => ids.has(f) || ids.has(LINE_RANGE.exec(f)?.[1] ?? ''));
}
const MAX_URLS = 20_000;
/**
 * A 5xx or a network failure is retried this many times, after these pauses: a CDN edge that
 * answers 503 once is not a broken site, while one that keeps answering it is. Every retry
 * that succeeds is listed in the result, never hidden, and a 4xx is never retried.
 */
const RETRY_PAUSES_MS = [1_000, 3_000];
const transient = (status: number | string) =>
  typeof status === 'string' || status === 0 || status >= 500;

function key(url: URL): string {
  return `${url.origin}${url.pathname}${url.search}`;
}

function isPage(url: URL): boolean {
  const last = url.pathname.split('/').pop() ?? '';
  return last === '' || PAGE_EXT.test(last) || !last.includes('.');
}

async function visit(page: Page, url: string): Promise<Visit> {
  const errors: string[] = [];
  const onConsole = (msg: { type(): string; text(): string; location(): { url: string } }) => {
    // A failed load is reported once, by the response or request handler, with its URL.
    if (msg.type() === 'error' && !msg.text().startsWith('Failed to load resource')) {
      const where = msg.location().url;
      errors.push(`console error: ${msg.text()}${where ? ` (${where})` : ''}`);
    }
  };
  const onPageError = (err: Error) => errors.push(`uncaught exception: ${err.message}`);
  const onFailed = (req: { url(): string; failure(): { errorText: string } | null }) => {
    const text = req.failure()?.errorText ?? 'failed';
    // A request the browser cancels itself (navigation, media preload) is not a server fault.
    if (!text.includes('ERR_ABORTED')) errors.push(`request failed: ${req.url()} (${text})`);
  };
  // The page's own status is judged by the caller; this reports what the page loads.
  const onResponse = (res: { url(): string; status(): number }) => {
    if (res.status() >= 400 && res.url() !== url) errors.push(`HTTP ${res.status()}: ${res.url()}`);
  };
  page.on('console', onConsole);
  page.on('pageerror', onPageError);
  page.on('requestfailed', onFailed);
  page.on('response', onResponse);
  try {
    const response = await page.goto(url, { waitUntil: 'load', timeout: 45_000 });
    const status = response?.status() ?? 0;
    const type = (await response?.headerValue('content-type')) ?? '';
    const html = type.includes('text/html');
    if (!html) return { status, html, links: [], assets: [], ids: new Set(), errors };
    // Pages that build their links in script (rustdoc's sidebar, Swagger UI) finish after `load`.
    await page.waitForLoadState('networkidle', { timeout: 8_000 }).catch(() => {});
    const found = await page.evaluate(
      ({ assetSelector, noFetch }) => {
        const links = [...document.querySelectorAll<HTMLAnchorElement | HTMLAreaElement>(
          'a[href], area[href]',
        )].map((a) => a.href);
        const assets: string[] = [];
        for (const el of document.querySelectorAll(assetSelector)) {
          if (el instanceof HTMLLinkElement) {
            const rels = el.rel.toLowerCase().split(/\s+/);
            if (rels.some((r) => noFetch.includes(r))) continue;
            assets.push(el.href);
          } else if (el instanceof HTMLVideoElement && el.poster) {
            assets.push(el.poster);
            if (el.getAttribute('src')) assets.push(el.src);
          } else if (el instanceof HTMLObjectElement) {
            assets.push(el.data);
          } else {
            const src = (el as HTMLImageElement).src;
            if (src) assets.push(src);
          }
        }
        const ids = [
          ...[...document.querySelectorAll('[id]')].map((el) => el.id),
          ...[...document.querySelectorAll('a[name]')].map((el) => el.getAttribute('name') ?? ''),
        ];
        return { links, assets, ids };
      },
      { assetSelector: ASSET_SELECTOR, noFetch: [...NO_FETCH_RELS] },
    );
    const ids = new Set(found.ids);
    return { status, html, links: found.links, assets: found.assets, ids, errors };
  } catch (err) {
    errors.push(`navigation failed: ${(err as Error).message.split('\n')[0]}`);
    return { status: 0, html: false, links: [], assets: [], ids: new Set(), errors };
  } finally {
    page.off('console', onConsole);
    page.off('pageerror', onPageError);
    page.off('requestfailed', onFailed);
    page.off('response', onResponse);
  }
}

async function fetchStatus(request: APIRequestContext, url: string): Promise<number | string> {
  try {
    const res = await request.get(url, { timeout: 45_000, maxRedirects: 5 });
    return res.status();
  } catch (err) {
    return (err as Error).message.split('\n')[0];
  }
}

/**
 * Crawls from `start` (the landing page), following links under `base`, with `concurrency`
 * browser pages at once. Same-origin URLs outside the base are checked once and not followed;
 * other origins are counted and left alone.
 */
export async function crawl(
  context: BrowserContext,
  start: string,
  base: string,
  concurrency = 6,
): Promise<CrawlResult> {
  const baseUrl = new URL(base);
  const referrers = new Map<string, Set<string>>();
  const seen = new Set<string>();
  const queue: { url: string; page: boolean; inside: boolean }[] = [];
  const problems: Problem[] = [];
  const idsByPage = new Map<string, Set<string>>();
  const fragments: { target: string; fragment: string; raw: string; from: string }[] = [];
  const pages: string[] = [];
  const resources: string[] = [];
  const outside: string[] = [];
  const retried: string[] = [];
  let external = 0;

  const refer = (target: string, from: string) => {
    if (!referrers.has(target)) referrers.set(target, new Set());
    if (from) referrers.get(target)!.add(from);
  };
  const report = (url: string, problem: string) =>
    problems.push({ url, problem, from: [...(referrers.get(url) ?? [])].sort() });

  const enqueue = (raw: string, from: string, asAsset: boolean) => {
    let url: URL;
    try {
      url = new URL(raw);
    } catch {
      problems.push({ url: raw, problem: 'unparseable URL', from: [from] });
      return;
    }
    if (url.protocol !== 'http:' && url.protocol !== 'https:') return;
    if (url.origin !== baseUrl.origin) {
      external += 1;
      return;
    }
    const k = key(url);
    refer(k, from);
    if (url.hash.length > 1 && !asAsset) {
      const raw = url.hash.slice(1);
      fragments.push({ target: k, fragment: decodeURIComponent(raw), raw, from });
    }
    if (seen.has(k)) return;
    if (seen.size >= MAX_URLS) {
      throw new Error(`crawl exceeded ${MAX_URLS} URLs; a link generator loops (last: ${k})`);
    }
    seen.add(k);
    const inside = url.pathname.startsWith(baseUrl.pathname);
    queue.push({ url: k, page: inside && !asAsset && isPage(url), inside });
  };

  enqueue(start, '', false);

  const request = context.request;
  const worker = async () => {
    const page = await context.newPage();
    try {
      for (;;) {
        const item = queue.shift();
        if (!item) {
          // Another worker may still be visiting a page that adds links: wait for it.
          if (active === 0) return;
          await new Promise((r) => setTimeout(r, 50));
          continue;
        }
        active += 1;
        try {
          if (!item.page) {
            (item.inside ? resources : outside).push(item.url);
            let status = await fetchStatus(request, item.url);
            for (const pause of RETRY_PAUSES_MS) {
              if (!transient(status)) break;
              await new Promise((r) => setTimeout(r, pause));
              status = await fetchStatus(request, item.url);
              if (status === 200) retried.push(item.url);
            }
            if (status !== 200) report(item.url, `HTTP ${status}`);
            continue;
          }
          pages.push(item.url);
          let v = await visit(page, item.url);
          for (const pause of RETRY_PAUSES_MS) {
            if (!transient(v.status)) break;
            await new Promise((r) => setTimeout(r, pause));
            v = await visit(page, item.url);
            if (v.status === 200) retried.push(item.url);
          }
          if (v.status !== 200) report(item.url, `HTTP ${v.status}`);
          for (const e of v.errors) problems.push({ url: item.url, problem: e, from: [] });
          if (!v.html) continue;
          idsByPage.set(item.url, v.ids);
          for (const link of v.links) enqueue(link, item.url, false);
          for (const asset of v.assets) enqueue(asset, item.url, true);
        } finally {
          active -= 1;
        }
      }
    } finally {
      await page.close();
    }
  };
  let active = 0;
  await Promise.all(Array.from({ length: concurrency }, worker));

  // A link to `page#id` resolves only when that page has the id.
  const missing = new Map<string, Set<string>>();
  for (const { target, fragment, raw, from } of fragments) {
    if (STATE_FRAGMENT.test(fragment)) continue;
    const ids = idsByPage.get(target);
    if (!ids || fragmentResolves(ids, fragment, raw)) continue;
    const k = `${target}#${fragment}`;
    if (!missing.has(k)) missing.set(k, new Set());
    missing.get(k)!.add(from);
  }
  for (const [url, from] of missing) {
    const problem = 'fragment names no element id on the page';
    problems.push({ url, problem, from: [...from].sort() });
  }

  problems.sort((a, b) => a.url.localeCompare(b.url) || a.problem.localeCompare(b.problem));
  pages.sort();
  resources.sort();
  outside.sort();
  retried.sort();
  return { pages, resources, outside, external, problems, retried };
}

/** The broken list as a reader-oriented text block, one problem per line with its referrers. */
export function formatProblems(problems: Problem[]): string {
  return problems
    .map((p) => {
      const more = p.from.length > 5 ? ` (+${p.from.length - 5} more)` : '';
      const list = `${p.from.slice(0, 5).join(', ')}${more}`;
      const from = p.from.length ? `\n      linked from: ${list}` : '';
      return `  - ${p.url}\n      ${p.problem}${from}`;
    })
    .join('\n');
}
