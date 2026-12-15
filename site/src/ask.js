// Ask SIG: the page answers a question from this repository's public knowledge records, in the
// browser. core.js loads sig_core.wasm and api/knowledge.json, on the first focus, question or
// link that asks (never with the page itself, which stays light), and ranks the records with the
// core's `know.search` op (BM25); this script renders the best record as the answer and every hit
// as a cited card. The question lives in the address (?q=): a link reopens the same answer, and
// Back returns to the previous one. The form is also a declarative WebMCP tool (its toolname
// attributes): when an agent submits it (SubmitEvent.agentInvoked), the answer goes back to the
// agent through SubmitEvent.respondWith() as well as onto the page. A cited record links to its own
// page of the site as well as to its file. Built by scripts/site.sh into assets/ask.js; every line
// runs in e2e/tests/ask.spec.ts.
import { answer as answerOf, core } from './core.js';

// Flowbite Pro classes in Flowbite v4's semantic tokens: the blog-section card, its badge, muted
// text and the inline link.
const CARD = 'rounded-base border border-default bg-neutral-primary-soft p-6 shadow-xs';
const BADGE = 'rounded-sm bg-brand-softer px-2 py-0.5 text-sm font-medium text-fg-brand-strong';
const MUTED = 'text-sm text-body-subtle';
const LINK = 'font-medium text-fg-brand underline-offset-2 hover:underline';

const form = document.getElementById('ask-form');
const input = document.getElementById('ask-q');
const button = document.getElementById('ask-submit');
const status = document.getElementById('ask-status');
const answer = document.getElementById('ask-answer');
const results = document.getElementById('ask-results');

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function citation(hit) {
  const link = el(
    'a',
    `inline-flex min-h-11 items-center break-all font-mono text-sm ${LINK}`,
    hit.path,
  );
  link.href = hit.url;
  return link;
}

/** A Flowbite card (the Pro blog-section card) for the n-th cited record, linked to its page. */
function card(hit, n) {
  const item = el('li');
  const article = el('article', `flex h-full flex-col gap-3 ${CARD}`);
  const head = el('div', `flex items-center justify-between gap-2 ${MUTED}`);
  head.append(el('span', BADGE, hit.kind), el('span', '', `[${n}] score ${hit.score}`));
  const title = el('h3', 'text-xl font-bold tracking-tight text-heading');
  if (hit.page) {
    const page = el(
      'a',
      'inline-flex min-h-11 items-center hover:text-fg-brand hover:underline',
      hit.title,
    );
    page.href = hit.page;
    title.append(page);
  } else title.textContent = hit.title;
  const summary = el('p', 'line-clamp-4 text-base leading-7 text-body', hit.summary);
  const foot = el('div', 'mt-auto flex flex-col gap-1 border-t border-default pt-3');
  foot.append(citation(hit), el('span', MUTED, `Matched: ${hit.matched.join(', ')}`));
  article.append(head, title, summary, foot);
  item.append(article);
  return item;
}

/** The answer: the best record's summary, cited as [1]. */
function lead(text, hit) {
  const article = el('article', 'rounded-base border border-brand bg-brand-softer p-6 shadow-xs');
  article.setAttribute('aria-labelledby', 'ask-answer-title');
  const title = el('h3', 'mb-2 text-lg font-semibold text-heading', 'Answer');
  title.id = 'ask-answer-title';
  const body = el('p', 'mb-3 text-base leading-7 text-heading', text);
  const from = el('p', 'text-sm text-heading', `[1] ${hit.title}: `);
  from.append(citation(hit));
  article.append(title, body, from);
  return article;
}

/** What the status says once the records are loaded and no question is asked. */
const readyText = ({ knowledge }) =>
  `Ready: ${knowledge.records.length} public records from commit ${knowledge.commit.slice(0, 7)}.`;

/** Renders the answer to `query` and returns it, or the reason there is none. */
function render(state, query) {
  answer.replaceChildren();
  answer.hidden = true;
  results.replaceChildren();
  const { records, commit } = state.knowledge;
  if (!query) {
    status.textContent = readyText(state);
    return { question: query, commit, answer: null, citations: [] };
  }
  let found;
  try {
    found = answerOf(state, query);
  } catch (e) {
    status.textContent = `Ask SIG could not rank the records: ${e.message}`;
    return { question: query, commit, error: status.textContent };
  }
  const { citations } = found;
  if (!citations.length) {
    status.textContent = `No public record matches "${query}". Try other words.`;
    return found;
  }
  const n = records.length;
  status.textContent = `${citations.length} records cited for "${query}", ranked over ${n}.`;
  answer.append(lead(found.answer, citations[0]));
  answer.hidden = false;
  results.append(...citations.map((hit, i) => card(hit, i + 1)));
  return found;
}

function asked() {
  return (new URLSearchParams(window.location.search).get('q') ?? '').trim();
}

let loading = null;
/** The core and the records, fetched on the first use (focus, a question, a link with ?q=). */
function load() {
  loading ??= core().then(
    (state) => {
      status.textContent = readyText(state);
      return state;
    },
    (e) => {
      status.textContent = `Ask SIG could not load: ${e.message}`;
      button.disabled = true;
      return null;
    },
  );
  return loading;
}

/** The answer to `query`, once the records are there. */
async function answerTo(query) {
  const state = await load();
  return state ? render(state, query) : { question: query, error: status.textContent };
}

function main() {
  input.value = asked();
  input.addEventListener('focus', load, { once: true });
  form.addEventListener('submit', (event) => {
    event.preventDefault();
    const query = input.value.trim();
    const url = new URL(window.location.href);
    if (query) url.searchParams.set('q', query);
    else url.searchParams.delete('q');
    url.hash = 'ask';
    window.history.pushState(null, '', url);
    const found = answerTo(query);
    // A declarative WebMCP call: the agent gets the answer the page shows.
    if (event.agentInvoked && typeof event.respondWith === 'function') event.respondWith(found);
  });
  window.addEventListener('popstate', () => {
    input.value = asked();
    answerTo(input.value);
  });
  // A link that asks is answered at once; otherwise nothing loads until the reader asks.
  if (input.value) answerTo(input.value);
}

main();
