import { expect, type Page } from '@playwright/test';

// V8 block coverage of the page's own scripts in a real browser, shared by the specs that require
// every line of a script to run (ask.spec.ts, landing.spec.ts, webmcp.spec.ts). A page load's
// coverage is gone once the page navigates away, so each load is measured on its own and the
// loads are merged: an offset ran if any load ran it. A line is uncovered when a character on it
// that is not whitespace or closing punctuation never ran.

type Range = { startOffset: number; endOffset: number; count: number };
type Entry = { url: string; source?: string; functions: { ranges: Range[] }[] };

export function uncovered(entries: Entry[]): string[] {
  const source = entries[0].source!;
  const ran = new Uint8Array(source.length);
  for (const entry of entries) {
    const count = new Array<number>(source.length).fill(0);
    const ranges = entry.functions.flatMap((f) => f.ranges);
    ranges.sort((a, b) => b.endOffset - b.startOffset - (a.endOffset - a.startOffset));
    for (const r of ranges) count.fill(r.count, r.startOffset, r.endOffset);
    count.forEach((c, i) => {
      if (c > 0) ran[i] = 1;
    });
  }
  const lines: string[] = [];
  let start = 0;
  source.split('\n').forEach((line, n) => {
    const missed = [...line].some((ch, i) => !ran[start + i] && !/[\s})\];,]/.test(ch));
    if (missed) lines.push(`${n + 1}: ${line}`);
    start += line.length + 1;
  });
  return lines;
}

/** Coverage of `scripts` (file names under assets/) over the page loads `measured` runs. */
export function coverage(page: Page, scripts: string[]) {
  const seen = new Map<string, Entry[]>(scripts.map((s) => [s, []]));
  return {
    async measured(load: () => Promise<void>) {
      await page.coverage.startJSCoverage();
      await load();
      for (const entry of await page.coverage.stopJSCoverage()) {
        const script = scripts.find((s) => new URL(entry.url).pathname.endsWith(`/assets/${s}`));
        if (script) seen.get(script)!.push(entry);
      }
    },
    /** Every script was loaded `loads` times, and every line of each ran in one of them. */
    check(loads: number) {
      for (const [script, entries] of seen) {
        expect(entries.length, `loads of assets/${script}`).toBe(loads);
        expect(uncovered(entries), `lines of assets/${script} that never ran`).toEqual([]);
      }
    },
  };
}

/** Every console error and uncaught exception of the page, as it happens. */
export function consoleErrors(page: Page): string[] {
  const errors: string[] = [];
  page.on('console', (message) => {
    if (message.type() === 'error') errors.push(message.text());
  });
  page.on('pageerror', (error) => errors.push(error.message));
  return errors;
}
