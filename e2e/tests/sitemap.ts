import type { Page } from '@playwright/test';

/** Every page of the built sitemap, as a path below the site's root ('' is the landing). */
export async function sitemapRoutes(page: Page): Promise<string[]> {
  const sitemap = await (await page.request.get('sitemap.xml')).text();
  return [...sitemap.matchAll(/<loc>https:\/\/korczis\.github\.io\/sig\/([^<]*)<\/loc>/g)].map(
    (m) => m[1],
  );
}
