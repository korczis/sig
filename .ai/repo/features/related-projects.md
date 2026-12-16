---
schema: feature/v1
id: related-projects
kind: feature
title: The page links every related public project of the owner, derived from GitHub
short_title: Related projects
headline: A visitor sees the owner's other public projects, each linked to its repository and its site, and reaches the owner's hub.
summary: "scripts/projects.mjs reads the owner's public repositories from the GitHub API when the page is built and keeps those that are neither forks nor archived and are supervised by Majordomus (.ai/manifest.yaml) or publish GitHub Pages; it writes api/projects.json, the page renders a card per project with a filter, and the WebMCP tool list_projects serves it. When GitHub refuses for a rate limit or cannot be reached, the build carries the last deployed api/projects.json, marked by fallback and dated to its read; any other API failure refuses the build."
status: stable
weight: 48
docs: [README.md]
adrs: [adr-0003]
rules: [project.no-private-data-public]
related: [sig-page, static-api, webmcp-tools]
tags: [site, github-api, projects]
---

## What it does

`scripts/projects.mjs` lists `GET /users/korczis/repos` and asks for `.ai/manifest.yaml` through
the GraphQL API when `GITHUB_TOKEN` is set (raw.githubusercontent.com otherwise). Descriptions,
topics and languages are the repositories' own; nothing is typed. `scripts/page.mjs` renders the
cards with escaped text and https links only, and `e2e/tests/landing.spec.ts` checks that the page
shows exactly the projects of `api/projects.json`, filters them and links each one.

A transient gateway answer (HTTP 502, 503 or 504) is asked again once after `RETRY_MS`. A rate
limit (HTTP 403 or 429), a gateway answer that repeats or an unreachable GitHub does not fail the
build: it carries the
last deployed copy (`DEPLOYED`, derived from the site's address) as it was read, adds `fallback`
(the copy, the refused address and status, when it was carried) and warns on stderr, and the
landing dates the list to its read and says it was carried. Another status, an answer that is not
JSON, or a deployed copy that fails too still refuses it (`scripts/projects.test.mjs`).

## What it does not do

It lists public repositories only, by the endpoint it reads, and never a private one or another
owner's. It does not run a server: the list is as fresh as the last build.

## Existence

- Terms: `api/projects.json`, `projects.mjs`, `related projects`
