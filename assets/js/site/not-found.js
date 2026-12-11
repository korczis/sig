// The 404 page: a path the site does not serve is matched against the former Phoenix routes
// (`crates/sig-site/src/views/redirects.rs` derives them from the router and the port ledger).
// A route whose page moved here leads there; one that became a `sig` command or was dropped
// says so, with the reason the ledger gives.
const data = document.getElementById('redirect-rules');
const base = data.dataset.base;
const rules = JSON.parse(data.textContent);
const box = document.getElementById('moved');

/** The rule a path (relative to the base, leading slash) matches, if any. */
export function match(path, list) {
  const clean = path.length > 1 ? path.replace(/\/+$/, '') : path;
  return list.find((r) => {
    const re = new RegExp(`^${r.path.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
      .replace(/:[a-z_]+/g, '[^/]+')}$`);
    return re.test(clean);
  });
}

function link(href, text) {
  const a = document.createElement('a');
  a.href = href;
  a.className = 'font-medium underline';
  a.textContent = text;
  return a;
}

let path = location.pathname;
if (path.startsWith(base)) path = `/${path.slice(base.length)}`;
const rule = match(path, rules);
if (rule) {
  box.classList.remove('hidden');
  box.dataset.area = rule.area;
  const where = document.createElement('span');
  if (rule.page !== null) {
    where.append(`${path} was a page of the Phoenix app (${rule.title}). It lives at `,
      link(`${base}${rule.page}`, `${base}${rule.page}`), ' now.');
  } else {
    const fate = rule.kind === 'drop' ? 'was dropped' : `became ${rule.target_label}`;
    where.append(`${path} was a page of the Phoenix app (${rule.title}). It ${fate}: ` +
      `${rule.reason} `, link(`${base}port/#area=${encodeURIComponent(rule.area)}`,
      'See its area in the port ledger.'));
  }
  box.append(where);
}
