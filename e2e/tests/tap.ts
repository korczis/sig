import type { Page } from '@playwright/test';

// The tap targets of a page as a phone reader meets them (issue I028, the owner's bar: mobile
// first with 44 px tap targets). Every visible link, button and input is at least 44x44 CSS px,
// measured the way the site-audit skill's responsive.tap-targets check measures it, so the suite
// refuses what the audit of production would. A link inside running prose is exempt (WCAG 2.2,
// 2.5.8 inline exception): a link displayed inline whose block holds more text than the link.

/** The offenders on the page now, each `tag.class "text" WxH`; empty when every target holds. */
export async function tapOffenders(page: Page): Promise<string[]> {
  return page.evaluate(() => {
    const width = document.documentElement.clientWidth;
    const describe = (el: Element) => {
      const cls = typeof el.className === 'string' ? el.className.trim().split(/\s+/) : [];
      const text = (el.getAttribute('aria-label') || el.textContent || '')
        .replace(/\s+/g, ' ')
        .trim()
        .slice(0, 40);
      return `${el.tagName.toLowerCase()}.${cls.slice(0, 3).join('.')} "${text}"`;
    };
    const visible = (el: Element) => {
      const r = el.getBoundingClientRect();
      if (r.width < 2 || r.height < 2 || r.right <= 0 || r.left >= width) return false;
      if (!el.checkVisibility({ checkOpacity: true, checkVisibilityCSS: true })) return false;
      // Clipped to nothing (sr-only) is not visible, on it or on an ancestor.
      for (let a: Element | null = el; a && a !== document.body; a = a.parentElement) {
        const c = getComputedStyle(a);
        if (/^rect\(0(px)?,? 0(px)?,? 0(px)?,? 0(px)?\)$/.test(c.clip)) return false;
        if (c.clipPath === 'inset(50%)') return false;
      }
      return true;
    };
    const blockOf = (el: Element) => {
      let p = el.parentElement;
      while (p && getComputedStyle(p).display.startsWith('inline')) p = p.parentElement;
      return p;
    };
    const flat = (el: Element | null) => (el?.textContent ?? '').replace(/\s+/g, ' ').trim();
    const out: string[] = [];
    for (const el of document.querySelectorAll('a[href], button, input:not([type="hidden"])')) {
      if (!visible(el)) continue;
      const r = el.getBoundingClientRect();
      if (r.width >= 43.5 && r.height >= 43.5) continue;
      const inline = el.tagName === 'A' && getComputedStyle(el).display === 'inline';
      if (inline && flat(blockOf(el)).length > flat(el).length + 3) continue;
      out.push(`${describe(el)} ${Math.round(r.width)}x${Math.round(r.height)}`);
    }
    return out;
  });
}
