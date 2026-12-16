// Tests of scripts/markdown.mjs (node --test; CI requires every line and branch of it to run): the
// records' Markdown becomes HTML with every character escaped, links resolved by the caller, and
// only the constructs the module names.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { anchor, esc, inline, markdown, uncomment } from './markdown.mjs';

const tags = (html) => [...html.matchAll(/<([a-z0-9]+)[\s>]/g)].map((m) => m[1]);

test('esc and anchor', () => {
  assert.equal(
    esc(`<a href="x" title='y'>&</a>`),
    '&lt;a href=&quot;x&quot; title=&#39;y&#39;&gt;&amp;&lt;/a&gt;',
  );
  assert.equal(esc(undefined), '');
  assert.equal(anchor(' The Task, lifecycle! '), 'the-task-lifecycle');
});

test('inline: links resolved by the caller, code inside a label, strong and emphasis', () => {
  const href = (t) => (t.startsWith('x') ? null : `/to/${t}`);
  const html = inline(
    'see [`a.md`](a.md) and [gone](x.md), `<code>` **bold** *em* _em2_ 2*3*4',
    href,
  );
  assert.match(html, /<a class="[^"]+" href="\/to\/a.md"><code[^>]*>a.md<\/code><\/a>/);
  assert.match(html, / gone, /, 'an unresolved link is its label');
  assert.match(html, /<code[^>]*>&lt;code&gt;<\/code>/);
  assert.match(html, /<strong[^>]*>bold<\/strong> <em>em<\/em> <em>em2<\/em> 2\*3\*4$/);
  assert.equal(inline('[a](b)'), 'a', 'with no resolver a link is text');
});

test('blocks: headings, code, rules, quotes, tables, lists and paragraphs', () => {
  const md = [
    '',
    '# Dropped, the page says it',
    '',
    'A paragraph',
    'over two lines.',
    '',
    '# Promoted ##',
    '### Three',
    '#### Four',
    '```sh',
    'echo <x>',
    '```',
    '---',
    '> quoted',
    '> twice',
    '| a | b |',
    '|---|---|',
    '| 1 | [x](x) |',
    '',
    '| lone row, not a table',
    '- one',
    '  continued',
    '  - nested',
    '    nested continued',
    '- two',
    '',
    '1. first',
    '2. second',
  ].join('\r\n');
  const html = markdown(md, { href: (t) => `/${t}` });
  assert.doesNotMatch(html, /Dropped/);
  assert.match(html, /<p class="[^"]+">A paragraph over two lines\.<\/p>/);
  assert.match(html, /<h2 id="promoted" class="[^"]+">Promoted<\/h2>/);
  assert.match(html, /<h3 id="three"/);
  assert.match(html, /<h4 id="four"/);
  assert.match(html, /<pre class="[^"]+" tabindex="0"><code>echo &lt;x&gt;<\/code><\/pre>/);
  assert.match(html, /<hr class=/);
  assert.match(html, /<blockquote class="[^"]+">quoted twice<\/blockquote>/);
  assert.match(html, /<th scope="col" class="[^"]+">a<\/th>/);
  // A table's text is 16 px on a phone and 14 px from sm up (site-audit responsive.font-size).
  assert.match(html, /<table class="[^"]*\btext-base sm:text-sm\b[^"]*">/);
  assert.match(html, /<td class="[^"]+"><a class="[^"]+" href="\/x">x<\/a><\/td>/);
  // A table's link is a 44 px tap target (I028); a link in a paragraph stays a word of prose.
  assert.match(html, /<td class="[^"]+"><a class="inline-flex min-h-11 min-w-11 [^"]+" href/);
  assert.doesNotMatch(markdown('[a](b)', { href: (t) => t }), /min-h-11/);
  assert.match(html, /<p class="[^"]+">\| lone row, not a table<\/p>/);
  assert.match(
    html,
    /<li>one continued<ul class="[^"]+"><li>nested nested continued<\/li><\/ul><\/li><li>two<\/li><\/ul>/,
  );
  assert.match(html, /<ol class="[^"]+"><li>first<\/li><li>second<\/li><\/ol>/);
  assert.deepEqual(tags(markdown('# Only a title')), []);
  assert.equal(markdown(''), '');
  assert.match(markdown('[a](b)'), />a<\/p>$/, 'with no resolver a link is text');
  assert.match(markdown('| the last line'), /<p class="[^"]+">\| the last line<\/p>/);
  assert.match(markdown('Plain', {}), /^<p class="[^"]+">Plain<\/p>$/);
});

test('a list item indented less than the first is text of the item before', () => {
  const html = markdown('  - first\n- shallower\n  more');
  assert.match(html, /<li>first - shallower more<\/li>/);
});

test('an HTML comment is dropped, over lines and beside text, but not from code (I038)', () => {
  const md = [
    '<!-- derived:begin adrs -->',
    '<!-- Derived by scripts/readme.mjs; edit the data, then run `just readme`. -->',
    '| ADR | Decision |',
    '| --- | --- |',
    '| 0001 | One |',
    '<!-- derived:end adrs -->',
    '',
    'before<!-- beside -->after, `<!-- a code span -->` stays, <!-- spanning',
    'two lines --> and the paragraph goes on.',
    '',
    '```html',
    '<!-- in a fence -->',
    '```',
    '<!-- after the fence -->',
    '```',
    '<!-- an unclosed fence -->',
  ].join('\n');
  const html = markdown(md);
  assert.doesNotMatch(html, /derived:|beside|spanning|two lines|after the fence/);
  assert.deepEqual(tags(html).slice(0, 2), ['div', 'table'], 'the table follows the markers');
  assert.match(html, /<p[^>]*>beforeafter, <code[^>]*>&lt;!-- a code span --&gt;<\/code> stays/);
  assert.match(html, /stays,  and the paragraph goes on\.<\/p>/);
  assert.match(html, /<code>&lt;!-- in a fence --&gt;<\/code><\/pre>/);
  assert.match(html, /<code>&lt;!-- an unclosed fence --&gt;<\/code><\/pre>$/);
  assert.equal(uncomment('a <!-- b -->\r\n```'), 'a \r\n```', 'a lone fence at the end');
  assert.equal(uncomment('<!-- unclosed'), '<!-- unclosed', 'an unclosed comment is text');
});
