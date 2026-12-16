// The shrink-only baseline of the surface gates (rule fleet.public-surfaces-stay-modern, I021),
// shared by scripts/gates/site-audit.mjs and scripts/gates/markdown.mjs. A baseline lists what
// fails today, by check id and location pattern (a page path or a file path), each entry with the
// plan issue that will fix it:
//   { "version": 1, "about": "...", "entries": [
//       { "check": "<id>", "<key>": ["<pattern>", ...], "issue": "I028" } ] }
// judge() refuses
//   - a failure at a location no entry of its check covers (a regression);
//   - a failure without a location (or with evidence cut short) unless its entry lists `*`;
//   - an entry whose check passes, and a pattern that no failure matches any more (remove it);
//   - an entry without an issue, for a check the gate does not know, or listed twice;
//   - a (check, pattern) pair that the base commit's baseline does not hold (it may only shrink).
// A pattern is a path where `*` matches within one segment and `**` across segments.
// Node only, no dependency.
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';

/** A pattern as a RegExp: `**` any characters, `*` any but `/`, the rest literal. */
export function patternRe(pattern) {
  if (pattern === '*') return /^[\s\S]*$/;
  const body = pattern
    .split('**')
    .map((part) =>
      part
        .split('*')
        .map((s) => s.replace(/[.+?^${}()|[\]\\]/g, '\\$&'))
        .join('[^/]*'),
    )
    .join('.*');
  return new RegExp(`^${body}$`);
}

/** Read a baseline file: { entries } or throws with the reason. */
export function readBaseline(file) {
  const data = JSON.parse(fs.readFileSync(file, 'utf8'));
  if (!data || !Array.isArray(data.entries)) throw new Error(`${file}: no "entries" array`);
  return data;
}

/**
 * The baseline at the base commit, or null when the base has none (the adoption change) or no
 * base can be found. base: an explicit ref, else the merge base of HEAD with origin/main.
 */
export function baseBaseline(root, rel, base) {
  const git = (args) =>
    execFileSync('git', args, { cwd: root, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] });
  let ref = base;
  try {
    if (!ref) ref = git(['merge-base', 'HEAD', 'origin/main']).trim();
    return JSON.parse(git(['show', `${ref}:${rel}`]));
  } catch {
    return null;
  }
}

/**
 * Judge failures against a baseline.
 *   failures: Map<check id, { locations: string[], unlocated: boolean }>
 *   known:    Set of every check id the gate reports (a baseline entry must name one)
 *   baseline: { entries }, key: the location field ("pages" or "files")
 *   base:     the base commit's baseline or null
 * Returns { refusals: string[], covered: string[] } (covered: what the baseline excuses).
 */
export function judge({ failures, known, baseline, key, base }) {
  const refusals = [];
  const covered = [];
  const entries = new Map();
  for (const [i, e] of baseline.entries.entries()) {
    const where = `baseline entry ${i + 1} (${e && e.check})`;
    if (!e || typeof e.check !== 'string' || !Array.isArray(e[key]) || e[key].length === 0) {
      refusals.push(`${where}: needs "check" and a non-empty "${key}" list`);
      continue;
    }
    if (!/^I\d{3}$/.test(String(e.issue))) {
      refusals.push(`${where}: needs "issue", the plan issue that fixes it (I0nn)`);
    }
    if (!known.has(e.check)) refusals.push(`${where}: no check ${e.check} is reported`);
    if (entries.has(e.check)) {
      refusals.push(`${where}: ${e.check} is listed twice; one entry per check`);
      continue;
    }
    entries.set(e.check, e);
  }
  for (const [check, f] of failures) {
    const e = entries.get(check);
    const res = e ? e[key].map((p) => [p, patternRe(p)]) : [];
    if (f.unlocated && !(e && e[key].includes('*'))) {
      refusals.push(`${check}: fails${e ? ' where the baseline cannot see' : ''} ` +
        '(evidence without a location or cut short) and the baseline does not list it with "*"');
    }
    for (const loc of f.locations) {
      if (res.some(([, re]) => re.test(loc))) covered.push(`${check} ${loc} (${e.issue})`);
      else refusals.push(`${check}: fails at ${loc}, which the baseline does not list`);
    }
  }
  for (const [check, e] of entries) {
    const f = failures.get(check);
    if (!f) {
      refusals.push(`${check}: passes now; remove its baseline entry (${e.issue})`);
      continue;
    }
    for (const p of e[key]) {
      if (p === '*') continue;
      const re = patternRe(p);
      if (!f.locations.some((loc) => re.test(loc))) {
        refusals.push(`${check}: passes at ${p} now; remove that pattern from the baseline`);
      }
    }
  }
  if (base && Array.isArray(base.entries)) {
    const had = new Set();
    for (const e of base.entries) {
      for (const p of (e && Array.isArray(e[key]) ? e[key] : [])) had.add(`${e.check}\0${p}`);
    }
    for (const e of entries.values()) {
      for (const p of e[key]) {
        if (!had.has(`${e.check}\0${p}`)) {
          refusals.push(`${e.check} ${p}: the baseline grew against the base commit; ` +
            'fix the regression instead of listing it');
        }
      }
    }
  }
  return { refusals, covered };
}
