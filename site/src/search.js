// The ranking of the site's search over api/search.json (scripts/routes.mjs searchIndex), shared by
// the navbar's search (app.js) and the WebMCP tool search_site (tools.js): every word of the query
// must be in a page's title, kind, description or text; an exact title ranks first, then a title
// that starts with the first word, then one that contains it, then the rest, each by title. Pure;
// runs in the browser and in Node (scripts/search.test.mjs).

/** The lower-case words of `text`. */
export const words = (text) => String(text).toLowerCase().split(/\s+/).filter(Boolean);

/** The pages that match `query`, best first, at most `limit`. */
export function rank(pages, query, limit = 8) {
  const want = words(query);
  if (!want.length) return [];
  const phrase = want.join(' ');
  return pages
    .map((page) => {
      const hay = `${page.title} ${page.kind} ${page.description} ${page.text}`.toLowerCase();
      if (!want.every((w) => hay.includes(w))) return null;
      const title = page.title.toLowerCase();
      let score = 3;
      if (title === phrase) score = 0;
      else if (title.startsWith(want[0])) score = 1;
      else if (title.includes(want[0])) score = 2;
      return { page, score };
    })
    .filter(Boolean)
    .sort((a, b) => a.score - b.score || a.page.title.localeCompare(b.page.title))
    .slice(0, limit)
    .map((r) => r.page);
}
