// The Markdown of SIG's public records rendered to HTML at build time, with no dependency and
// nothing unsafe: every character of the source is escaped, and only these constructs become
// markup: ATX headings, paragraphs, block quotes, rules, fenced code, pipe tables, bullet and
// numbered lists (nested by indentation), `code`, **strong**, *emphasis* and [links](target).
// A link's target goes through the caller's `href(target)`, which returns the address (an entity
// page through the one link function, or the file on GitHub) or null for plain text, so this
// module never decides where anything lives. A leading `# heading` is dropped: the page's own h1
// says it. Headings start at h2 and carry an id, so a section can be linked. An HTML comment
// (`<!-- ... -->`, a derived region's markers) is dropped before anything is escaped (issue I038).
// Classes are Flowbite v4's semantic tokens (text-heading, text-body, text-fg-brand,
// border-default, bg-neutral-secondary-soft, rounded-base).

/** Text for HTML, attribute-safe. */
export function esc(value) {
  return String(value ?? '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
}

/** An id for a heading: lower case, words joined by dashes. */
export function anchor(text) {
  return String(text)
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-|-$/g, '');
}

const CLASS = {
  h2: 'mt-10 mb-4 scroll-mt-24 text-2xl font-bold tracking-tight text-heading',
  h3: 'mt-8 mb-3 scroll-mt-24 text-xl font-semibold text-heading',
  h4: 'mt-6 mb-2 scroll-mt-24 text-lg font-semibold text-heading',
  p: 'mb-4 text-base leading-7 text-body',
  ul: 'mb-4 list-disc space-y-2 ps-6 text-base leading-7 text-body',
  ol: 'mb-4 list-decimal space-y-2 ps-6 text-base leading-7 text-body',
  quote: 'mb-4 border-s-4 border-default-medium ps-4 text-base italic text-body',
  pre:
    'mb-4 overflow-x-auto rounded-base border border-default bg-neutral-secondary-soft p-4 ' +
    'text-sm leading-6 text-heading',
  code: 'rounded-sm bg-neutral-tertiary px-1 py-0.5 font-mono text-[0.9em] text-heading',
  // A table's text is 16 px on a phone and 14 px from sm up: an index such as the ADRs' is most
  // of its page, and site-audit's responsive.font-size refuses a page whose text is mostly small.
  table: 'w-full text-start text-base sm:text-sm text-body',
  th: 'px-4 py-3 text-start font-medium text-heading',
  td: 'px-4 py-3 align-top',
  a: 'font-medium text-fg-brand underline-offset-2 hover:underline',
  // A link in a table cell is the cell's whole target, not a word of prose: 44x44 CSS px at
  // every width (issue I028). Its padding reaches into the cell's and its negative margin gives
  // it back, so the row keeps the height of its text.
  cellA:
    'inline-flex min-h-11 min-w-11 items-center -my-3 py-3 font-medium text-fg-brand ' +
    'underline-offset-2 hover:underline',
  hr: 'my-8 border-default',
};

/** Code spans, strong and emphasis over escaped text. */
function spans(text) {
  return String(text)
    .split(/(`[^`]+`)/)
    .map((part) =>
      /^`[^`]+`$/.test(part)
        ? `<code class="${CLASS.code}">${esc(part.slice(1, -1))}</code>`
        : emphasis(esc(part)),
    )
    .join('');
}

/** Inline Markdown: links (whose label may hold code) first, then code spans and emphasis. */
export function inline(text, href = () => null, a = CLASS.a) {
  let out = '';
  let rest = String(text);
  const link = /\[([^\]]+)\]\(([^)\s]+)\)/;
  for (let m = link.exec(rest); m; m = link.exec(rest)) {
    out += spans(rest.slice(0, m.index));
    const target = href(m[2]);
    const label = spans(m[1]);
    out += target ? `<a class="${a}" href="${esc(target)}">${label}</a>` : label;
    rest = rest.slice(m.index + m[0].length);
  }
  return out + spans(rest);
}

function emphasis(html) {
  return html
    .replace(/\*\*([^*]+)\*\*/g, '<strong class="font-semibold text-heading">$1</strong>')
    .replace(/(^|[\s(])[*_]([^*_\s][^*_]*)[*_](?=[\s.,;:)!?]|$)/g, '$1<em>$2</em>');
}

const BULLET = /^(\s*)([-*]|\d+\.)\s+(.*)$/;
const indentOf = (line) => line.length - line.trimStart().length;

/** A list from `lines` (all at or below the first item's indent), nested by indentation. */
function list(lines, href) {
  const base = indentOf(lines[0]);
  const ordered = /^\d+\./.test(lines[0].trim());
  const items = [];
  for (const line of lines) {
    const m = BULLET.exec(line);
    if (m && m[1].length === base) items.push({ text: [m[3]], children: [] });
    else if (m && m[1].length > base) items[items.length - 1].children.push(line);
    else if (items[items.length - 1].children.length) items[items.length - 1].children.push(line);
    else items[items.length - 1].text.push(line.trim());
  }
  const html = items
    .map((item) => {
      const nested = item.children.length ? list(item.children, href) : '';
      return `<li>${inline(item.text.join(' '), href)}${nested}</li>`;
    })
    .join('');
  return ordered ? `<ol class="${CLASS.ol}">${html}</ol>` : `<ul class="${CLASS.ul}">${html}</ul>`;
}

const cells = (row) =>
  row
    .trim()
    .replace(/^\||\|$/g, '')
    .split('|')
    .map((c) => c.trim());

function table(lines, href) {
  const [head, , ...rows] = lines;
  const cell = (c) => inline(c, href, CLASS.cellA);
  const th = cells(head).map((c) => `<th scope="col" class="${CLASS.th}">${cell(c)}</th>`);
  const body = rows.map((r) => {
    const td = cells(r).map((c) => `<td class="${CLASS.td}">${cell(c)}</td>`);
    return `<tr class="border-b border-default">${td.join('')}</tr>`;
  });
  return (
    '<div class="mb-4 overflow-x-auto rounded-base border border-default" tabindex="0" ' +
    `role="region" aria-label="${esc(cells(head).join(', '))}">` +
    `<table class="${CLASS.table}"><thead class="bg-neutral-secondary-soft">` +
    `<tr class="border-b border-default">${th.join('')}</tr></thead><tbody>${body.join('')}` +
    '</tbody></table></div>'
  );
}

// A fenced code block, from its opening line to its closing one or to the end of the text.
const FENCE = /(^```.*(?:\n[\s\S]*?(?:^```.*$|(?![\s\S])))?)/m;

/**
 * The Markdown without its HTML comments, over several lines too: a reader never sees the markers
 * of a derived region (issue I038; production showed `<!-- derived:begin adrs -->` as text). A
 * comment in a fenced code block or a code span is text, and stays.
 */
export function uncomment(text) {
  return String(text)
    .split(FENCE)
    .map((part, i) =>
      i % 2
        ? part
        : part.replace(/`[^`\n]+`|<!--[\s\S]*?-->/g, (m) => (m.startsWith('`') ? m : '')),
    )
    .join('');
}

/** A Markdown document as HTML; `href(target)` resolves every link target. */
export function markdown(text, { href = () => null } = {}) {
  const lines = uncomment(String(text).replace(/\r\n?/g, '\n')).split('\n');
  const out = [];
  let i = 0;
  // The page's h1 is its title: a leading `# heading` would say it twice.
  while (i < lines.length && !lines[i].trim()) i++;
  if (/^#\s/.test(lines[i] ?? '')) i++;
  const take = (test) => {
    const block = [];
    while (i < lines.length && test(lines[i])) block.push(lines[i++]);
    return block;
  };
  while (i < lines.length) {
    const line = lines[i];
    const heading = /^(#{1,4})\s+(.*)$/.exec(line);
    if (!line.trim()) i++;
    else if (heading) {
      const level = Math.min(Math.max(heading[1].length, 2), 4);
      const text2 = heading[2].replace(/\s+#+\s*$/, '');
      out.push(
        `<h${level} id="${anchor(text2)}" class="${CLASS[`h${level}`]}">` +
          `${inline(text2, href)}</h${level}>`,
      );
      i++;
    } else if (/^```/.test(line)) {
      i++;
      const code = take((l) => !/^```/.test(l));
      i++;
      out.push(`<pre class="${CLASS.pre}" tabindex="0"><code>${esc(code.join('\n'))}</code></pre>`);
    } else if (/^\s*(---|\*\*\*)\s*$/.test(line)) {
      out.push(`<hr class="${CLASS.hr}">`);
      i++;
    } else if (/^>/.test(line)) {
      const quote = take((l) => /^>/.test(l)).map((l) => l.replace(/^>\s?/, ''));
      out.push(`<blockquote class="${CLASS.quote}">${inline(quote.join(' '), href)}</blockquote>`);
    } else if (/^\|/.test(line) && /^\|?\s*:?-{3,}/.test(lines[i + 1] ?? '')) {
      out.push(
        table(
          take((l) => /^\|/.test(l)),
          href,
        ),
      );
    } else if (BULLET.test(line)) {
      const block = take((l) => l.trim() !== '' && (BULLET.test(l) || /^\s+\S/.test(l)));
      out.push(list(block, href));
    } else {
      // The first line belongs to the paragraph whatever it starts with (a lone `|` row too).
      const para = [lines[i++]].concat(
        take((l) => l.trim() !== '' && !/^(#{1,4}\s|```|>|\|)/.test(l) && !BULLET.test(l)),
      );
      out.push(`<p class="${CLASS.p}">${inline(para.map((l) => l.trim()).join(' '), href)}</p>`);
    }
  }
  return out.join('\n');
}
