---
schema: feature/v1
id: entity-pages
kind: feature
title: Every public entity of SIG has its own derived, linked and indexed page
short_title: A page per entity
headline: Every feature, intent, decision, milestone, issue, knowledge record and related project has its own page, linked from every mention and found by search engines and the site's search.
summary: "scripts/routes.mjs derives one route per public entity from the data the build already holds (api/features.json, api/knowledge.json, api/projects.json, share/intents), with breadcrumbs, previous and next, a search entry and a schema.org type; scripts/page.mjs renders each page from data-driven components in the one Flowbite Pro shell with canonical, OpenGraph, Twitter and JSON-LD, an OG card per page, sitemap.xml, robots.txt, llms.txt and api/search.json from the same routes, and scripts/links.mjs refuses a missing page, an orphan or a broken internal link."
status: stable
weight: 57
docs: [README.md]
adrs: [adr-0006, adr-0003]
rules: [project.sig-private-by-default, project.no-private-data-public]
related: [sig-page, static-api, webmcp-tools]
tags: [site, seo, routes, flowbite]
---

## What it does

One route module, `scripts/routes.mjs`, reads the public data and yields every page: the landing,
a catalogue per kind (`features/`, `intents/`, `decisions/`, `milestones/`, `issues/`, `rules/`,
`gates/`, `workflows/`, `jobs/`, `records/`, `projects/`) and a page per entity, the CI gates,
workflows and jobs read by `scripts/ci.mjs` from `.ai/repo/ci/gates.yaml` and `.github/workflows`
and served again as `api/ci.json`. A knowledge record that is also a feature, a decision, a
milestone, an issue or a project rule is that entity's page, never a second one. Every internal
address comes from its one link function, so a stale mention fails the build. `scripts/components.mjs` renders each
page from the specs the route module derives (facts, the record rendered from its Markdown, the
surfaces, the steps of an intent, related entities, previous and next), with Flowbite v4's semantic
tokens; `scripts/seo.mjs` gives each page its canonical address, OpenGraph and Twitter cards and
JSON-LD (WebSite, SoftwareSourceCode and FAQPage on the landing, CollectionPage, TechArticle,
HowTo, CreativeWork or SoftwareSourceCode below it, and a BreadcrumbList); `scripts/og.mjs` draws
its 1200x630 card. `sitemap.xml`, `robots.txt`, `llms.txt` and `api/search.json` come from the same
routes; the navbar's search and the WebMCP tool `search_site` rank `api/search.json` in the
browser. `scripts/links.mjs` checks the built site after every build, and
`e2e/tests/routes.spec.ts` loads every route at 390 and 1280 px.

## What it does not do

No private or client record, domain or channel gets a page: only this repository's public layer
reaches the build (rule project.sig-private-by-default).

## Existence

- Terms: `api/search.json`, `scripts/routes.mjs`, `sitemap.xml`
