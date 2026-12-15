---
schema: feature/v1
id: sig-page
kind: feature
title: The page explains SIG and names the commit it was built from
short_title: The page
headline: Anyone can read what SIG is, how it works and where it stands, on a page that proves which build it is.
summary: "https://korczis.github.io/sig/ is site/landing.html in the Flowbite Pro shell site/layout.html, built by scripts/site.sh with revision.txt and api/health.json naming the commit, deployed by pages.yml after CI and checked on production by the Playwright suite in e2e/."
status: stable
weight: 50
docs: [README.md]
adrs: [adr-0003, adr-0006]
rules: [project.no-private-data-public]
related: [wasm-core]
tags: [site, github-pages, playwright]
---

## What it does

The page says what SIG does, how a run works and its status, on the owner's Flowbite Pro (the
marketing navbar and footer of `site/layout.html`, Flowbite v4's semantic tokens) with Alpine.js,
mobile first, light and dark. `scripts/site.sh` writes `revision.txt` and `api/health.json` with the commit; `pages.yml`
deploys only after CI passed, and `verify.yml` checks production in a real browser: the served
commit, the content, the menu at desktop and phone widths, no console error and WCAG 2.2 AA.

## What it does not do

It holds no private data and runs no part of the private runtime.

## Existence

- Terms: `revision.txt`, `api/health.json`, `korczis.github.io/sig`
- page: not applicable, this feature is the page itself
