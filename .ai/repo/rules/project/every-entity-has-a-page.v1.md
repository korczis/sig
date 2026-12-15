---
id: project.every-entity-has-a-page
version: 1
kind: rule
title: Every public entity of SIG has one derived, linked, indexed page
description: Every feature, intent, decision, milestone, issue, public knowledge record and related project gets exactly one page, derived by scripts/routes.mjs, reached from every mention through its one link function, and listed in sitemap.xml, llms.txt and api/search.json.
statement: A public entity of SIG's data has exactly one page, derived by scripts/routes.mjs (a KINDS entry and its composition in site()), never by a typed page list; every mention links there through link(); every internal link of every page resolves; every page has its canonical address, OpenGraph, Twitter and JSON-LD; sitemap.xml, robots.txt, llms.txt and api/search.json come from the same routes; and no private or client entity ever gets a route.
status: active
class: blocking
depends_on: [fleet.every-entity-has-a-page@1, project.sig-private-by-default@1, project.no-private-data-public@1]
tags: [site, seo, derived, information-architecture]
---

# Rationale

Rule `fleet.every-entity-has-a-page` (fleet pack v5) and issue I017: the site was one page, and
none of the public entities SIG's data holds could be linked to, searched for or found by a search
engine. This rule is the repository's form of the fleet rule, after homenet's
`project.every-entity-has-a-page`.

# Required behaviour

- **Derived.** `scripts/routes.mjs` yields every page, its route, breadcrumbs, previous and next,
  search entry and schema.org type from the data the build derived (`api/features.json`,
  `api/knowledge.json`, `api/projects.json`, `share/intents`). A new kind of entity is one `KINDS`
  entry and its composition; nothing else lists pages.
- **Composed from data-driven components.** `scripts/components.mjs` renders a page from the specs
  the route module derives; the static markup carries every fact, and Alpine and Flowbite only add
  behaviour.
- **Interconnected.** Every internal address comes from the one link function, which refuses an
  unknown entity or route at build time.
- **Indexed.** Canonical, OpenGraph, Twitter and JSON-LD per page (`scripts/seo.mjs`), a card per
  page (`scripts/og.mjs`), and `sitemap.xml`, `robots.txt`, `llms.txt` and `api/search.json` from
  the same routes.
- **Public only.** Only this repository's public layer reaches the build (`scripts/api.mjs`), so no
  private or client entity can get a route.

# Failure behaviour

`scripts/links.mjs` fails the build (and so the `site` gate and the deploy, whose `needs` include
CI) on a route without a page, a page in no route, an orphan, an internal link or fragment that
does not resolve, a page without its canonical address or its card, or JSON-LD that does not parse.

# Verification

```sh
node --test scripts/routes.test.mjs scripts/links.test.mjs   # derived routes, a planted missing page and broken link refused
just site-check                                             # the build, links.mjs, and every route in a real browser
```
