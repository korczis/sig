// The SIG page's WebMCP tools: the definitions come from api/webmcp.json (built by scripts/api.mjs
// from site/api/webmcp.json and api/openapi.json), the implementations from here, and webmcp.js
// registers them with the browser's agent and publishes them on window.sigTools. A tool the
// catalogue names and this file does not implement, or the reverse, is refused (webmcp.js check),
// so the two cannot drift. Every tool only reads what the page already computes in the browser:
// the knowledge records through sig_core.wasm (core.js), the static API files (the CI model of
// api/ci.json among them) and the site's routes (api/search.json, ranked by search.js as the
// navbar's search ranks them). Every page of the site registers them; on the landing, the status
// line #webmcp-status says whether this browser has WebMCP. Every line runs in
// e2e/tests/webmcp.spec.ts.
import { answer, at, core, fetched, search } from './core.js';
import { rank } from './search.js';
import { provideTools } from './webmcp.js';

const json = async (url) => (await fetched(url)).json();
const words = (text) => (text ?? '').toLowerCase().split(/\s+/).filter(Boolean);
const matches = (haystack, text) => words(text).every((w) => haystack.toLowerCase().includes(w));

/** The implementation of every tool of api/webmcp.json, by name. */
export const IMPLEMENTATIONS = {
  async know_search({ query, limit }) {
    const state = await core();
    const hits = search(state, query, limit);
    const { commit, records } = state.knowledge;
    return { query, commit, records: records.length, hits };
  },
  async know_ask({ question, limit }) {
    return answer(await core(), question, limit);
  },
  async list_features({ text, gap }) {
    const doc = await json('api/features.json');
    const features = doc.features.filter(
      (f) =>
        matches([f.id, f.title, f.short_title, f.headline, f.summary].join(' '), text) &&
        (!gap || f.cells[gap].state === 'gap'),
    );
    const gaps = features.reduce(
      (n, f) => n + doc.columns.filter((c) => f.cells[c].state === 'gap').length,
      0,
    );
    return { ...doc, gaps, features };
  },
  async list_projects({ text, supervised, pages }) {
    const doc = await json('api/projects.json');
    const projects = doc.projects.filter(
      (p) =>
        matches([p.name, p.description, ...p.topics].join(' '), text) &&
        (supervised === undefined || p.supervised === supervised) &&
        (pages === undefined || Boolean(p.pages) === pages),
    );
    return { ...doc, projects };
  },
  async search_site({ query, kind, limit }) {
    const doc = await json('api/search.json');
    const pages = doc.pages.filter((p) => !kind || p.kind === kind);
    const found = rank(pages, query, limit).map((p) => ({ ...p, url: at(p.path) }));
    return { query, commit: doc.commit, pages: found };
  },
  get_health() {
    return json('api/health.json');
  },
  get_ci() {
    return json('api/ci.json');
  },
};

/** Binds the catalogue to the implementations and provides the tools; reports on the page. */
export async function main(win = window) {
  // Only the landing shows the status; every other page registers the tools without saying so.
  const status = win.document.getElementById('webmcp-status') ?? { dataset: {} };
  try {
    const catalogue = await json('api/webmcp.json');
    const tools = catalogue.tools.map((t) => ({ ...t, execute: IMPLEMENTATIONS[t.name] }));
    const extra = Object.keys(IMPLEMENTATIONS).filter((n) => !tools.some((t) => t.name === n));
    if (extra.length) throw new Error(`api/webmcp.json does not declare ${extra.join(', ')}`);
    const provided = await provideTools(tools, { win, name: 'sigTools' });
    const names = tools.map((t) => t.name).join(', ');
    status.textContent = provided.where
      ? `This browser has WebMCP: ${provided.registered.length} tools registered through ` +
        `${provided.where} (${names}).` +
        (provided.errors.length ? ` Refused: ${provided.errors.join('; ')}.` : '')
      : `This browser has no WebMCP; the same ${tools.length} tools are on window.sigTools ` +
        `(${names}).`;
    status.dataset.state = provided.where ? 'registered' : 'local';
    return provided;
  } catch (e) {
    status.textContent = `The WebMCP tools could not start: ${e.message}`;
    status.dataset.state = 'failed';
    return null;
  }
}

main();
