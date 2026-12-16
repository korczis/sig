---
schema: context/v1
id: ai.repo.features
kind: context
title: Product features
description: What this repository's product does for a person, one feature per file, each made of things the other registries already own; every surface that presents a feature is derived from these files.
status: active
scope: subtree
providers: ["*"]
audience: [human, agent]
composition: extend
order: 100
---

# Product features

A **feature** is one thing this repository's product does for a person, stated once, in one
Markdown file here (`schema: feature/v1`). The front matter names what the feature is made
of — capability modules, commands, object kinds, rules, documents, decisions, claims, use
cases — each a typed reference the tool validates, and the presentation decisions nothing
can infer: the headline, the order, whether it is featured. Everything else a page or an
API says about a feature is derived from those references and never written here.

The contract is `share/schemas/majordomus/feature/feature.v1.schema.json` of the tool
distribution; a key it does not declare is an error, and a `schema:` version the tool does
not know is refused rather than guessed. The file name is the `id` is the route.

## Discovery

Nothing registers a feature. Declare the source class in `../knowledge/sources.yaml` and
every file here is discovered through the version-control index:

```yaml
  - id: feature
    kind: feature
    discovery: vcs
    pathspec: ':(glob).ai/repo/features/*.md'
    required: false
```

From then on, adding a file is the whole act: `majordomus product list` shows it,
`/api/v1/product/features` returns it, `majordomus://feature/<id>` serves it.

## Checking it

```bash
majordomus product validate     # schema, references with the nearest candidate, floors
```

## The features

Heaviest first, read from each record's front matter (`scripts/readme.mjs`; `just readme`
rewrites the index). `scripts/gates/existence.mjs` judges every one on every surface, and the
page shows the same records with their row of the existence matrix:

<!-- derived:begin features -->
<!-- Derived by scripts/readme.mjs from .ai/repo/features; edit the data, then run `just readme`. -->
| Feature | Status | What it does for a person |
| --- | --- | --- |
| [A page per entity](entity-pages.md) | stable | Every feature, intent, decision, milestone, issue, knowledge record and related project has its own page, linked from every mention and found by search engines and the site's search. |
| [WebMCP tools](webmcp-tools.md) | stable | An AI agent in the visitor's browser can search SIG's public knowledge, ask it, and read its features, projects and build, through tools the page itself provides. |
| [Ask SIG](ask-sig-page.md) | stable | A visitor types a question on the page and gets cited public records, with no server and no language model. |
| [Static API](static-api.md) | stable | Anyone can read SIG's public records and health as JSON, each file described by OpenAPI. |
| [The page](sig-page.md) | stable | Anyone can read what SIG is, how it works and where it stands, on a page that proves which build it is. |
| [Related projects](related-projects.md) | stable | A visitor sees the owner's other public projects, each linked to its repository and its site, and reaches the owner's hub. |
| [wasm32 core](wasm-core.md) | stable | SIG's policy decisions are one pure core that runs the same on the command line and in a browser. |
| [MCP server](sig-mcp.md) | stable | An AI client asks SIG over MCP and gets only what its declared audience may see. |
| [Draft reply](receptionist-answer.md) | stable | A question to the owner gets a draft reply built from cited facts, waiting for the owner's approval. |
| [Ask](receptionist-ask.md) | stable | Whoever asks gets facts they may see, each with the file it comes from, and is told what was withheld. |
| [Search](knowledge-search.md) | stable | A question finds the records that answer it, the same way on the command line, over MCP and in the browser. |
| [Dev Federation](dev-federation.md) | stable | SIG knows every repository, toolchain and credential reference on the machine without ever reading a secret. |
| [Knowledge base](knowledge-base.md) | stable | SIG knows what the owner's projects record about themselves, and never mixes a client's records with anyone else's. |
| [Authority](persona-and-delegation.md) | stable | What SIG may read, draft or do for the owner is written down, checked, and never decided by SIG itself. |
| [Self-hosted runner](self-hosted-runner.md) | stable | Every trusted CI job and every deploy runs in a fresh container on the owner's own runner (ADR 0007), and a fork's pull request never reaches it. |
| [Evidence](evidence-and-record.md) | stable | Every step SIG takes, and every step the owner takes after it, leaves a line that can be read back. |
| [Intent run](slack-proposal-run.md) | stable | SIG turns a request into a draft the owner approves, reading only what the owner granted. |
<!-- derived:end features -->
