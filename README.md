# SIG

SIG is the owner's private receptionist. It answers the people who ask about the owner and the
owner's projects (visitors, enquiries, calls), and its knowledge base is what the owner's
repositories document about themselves in their Majordomus `.ai/` layers: why each one exists,
its decisions, its plan and its curated notes. It is neither Majordomus nor the other projects'
code. It keeps public, personal and client domains apart, and it drafts; the owner sends.
[ADR 0006](.ai/repo/adrs/0006-sig-is-the-owner-s-receptionist-answering-from-the-ai-layers.md)
records this, and https://korczis.github.io/sig/ explains it. A worker, person or agent, starts
at [AGENTS.md](AGENTS.md) (Claude Code at [CLAUDE.md](CLAUDE.md)), which leads to the rules
under `.ai/`.

What runs today: the runtime below the receptionist, the knowledge base it answers from
(`sig know`), the answer itself, the top facts for a question with the file each comes from,
bounded by the audience (`sig ask`), the draft reply (the intent `receptionist.answer`), the
same answers and SIG's own records, read only, for an MCP client (`sig mcp`), and [the page](#the-page), which answers public
questions in the browser with the same core compiled to `wasm32` and offers them to the
browser's AI agent as WebMCP tools.

## The runtime

SIG is a private, identity-aware agent runtime. It owns identity, scoped sources and
authorization, and consumes two existing platforms instead of reimplementing them:

- **Majordomus** governs the work: every run is a task with a write scope, a verification
  command and a finish contract (`majordomus start`, `finish --verify-command`).
- **AlgoGlyph** computes: SIG asks its MCP server's `algoglyph_topological-sort` to order an
  intent's steps and verifies the answer independently before running them.

Same shape as both: a portable Rust core shipped natively and as wasm32, a host CLI, and
behaviour as data plus Rhai under `share/`. Private by default: nothing private lives in this
repository.

### Layout

| Path | What it is |
| --- | --- |
| `crates/sig-core` | Pure core (no I/O): source-scoped policy, draft composition, redaction, plan verification, knowledge records. One entry point, `eval(json)`, also exported as a wasm32 C ABI (`sig_alloc`, `sig_eval`, `sig_free`, `sig_contract`). |
| `crates/sig-cli` | The `sig` host: private config, sources, Majordomus CLI, AlgoGlyph MCP client (stdio), Rhai engine, evidence. |
| `share/intents/<kind>.yaml` | An intent as data: requested domains, output, Majordomus task and scope, steps with dependencies. |
| `share/intents/<kind>.rhai` | The intent's steps as Rhai functions (`majordomus.start` runs `majordomus_start`). |
| `share/config.example.yaml` | The private configuration's shape, with placeholder values. |
| `share/dev/federation.yaml` | The SIG Dev Federation as data: file families and how each is read, secret names, providers (detect, probe, resolve), integrations, tenants, capability dependencies. |
| `$SIG_HOME` (default `~/.local/share/sig`) | Private: `config.yaml`, `templates/`, `ledger/` (a git repository with a Majordomus layer, one task per run), `evidence/<run>.jsonl`, `notes/`, `dev/` (the federation registry), `know/` (the knowledge index). |

A new intent is a YAML file plus a Rhai file. It needs no Rust change.

### How a run works

1. The owner's grant for the intent kind (`grants:` in the private config) is checked. With no
   grant, nothing runs.
2. The readable domains are what the intent requests and the owner grants, nothing more.
3. AlgoGlyph's install manifest digests are checked, then `algoglyph_topological-sort` orders
   the steps over MCP. SIG accepts the order only if it is a permutation with every dependency
   edge forward.
4. The steps run in that order as Rhai functions. Host functions hold the facts and the draft
   and enforce the policy, so a script orders work but cannot bypass a read or flow decision:
   - a source outside the readable domains is never retrieved (recorded as `denied`);
   - a draft whose facts come from a domain that may not flow to the output's domain is refused
     (a client domain flows only to itself);
   - fact values are sanitised (no `<!channel>`, `<@U…>` or broadcast mentions, no line breaks);
   - the draft is written to `ledger/outbox/<run>/` with `approved: false`.
5. Majordomus finishes the task with `shasum -a 256 -c` over the draft as its verification. A
   task that was started is always finished, with the outcome that happened (`failed`
   included).
6. Every invocation and decision is a redacted line in `evidence/<run>.jsonl`. Command
   outputs are digested, not kept.

SIG never sends. Saving the draft into Slack is an operator step, recorded with `sig record`.

### Dev Federation (`sig dev`)

One read-only view of every repository under a development root (default `~/dev`), its
toolchains, tasks, environment files, credential-provider references and MCP servers, as a
versioned capability registry; and activation of one repository's environment for one child
process, without credentials crossing between repositories.

```sh
sig dev scan [--root DIR]          # inventory -> $SIG_HOME/dev/registry.{json,md}
sig dev list                       # repositories
sig dev inspect <repo>             # files, toolchains, envrc statements, providers, findings, plan
sig dev doctor                     # commands, findings, missing dependencies (exit 10 on high)
sig dev diff <repo-a> <repo-b>     # declarations that differ (names, never values)
sig dev capabilities [--status S]  # discovered|available|configured|verified|unavailable|conflict|requires-approval
sig dev activate <repo> [-- cmd]   # the layered plan, or run cmd inside it
sig dev verify [<repo>]            # capability checks in AlgoGlyph's topological order
sig dev rollback                   # restore the previous registry
```

What it never does: source or execute an `.envrc` (it is read as text: `export`, `PATH_add`,
`layout`, `use`, `source_env`, `dotenv`, `watch_file`, `load_prefix` and conditionals are
classified, dynamic shell stays opaque), run a repository script, open a secret file (secret
files are found by name, Majordomus's `scope.yaml` list first), follow a symbolic link, write
under the root, approve a direnv file, or print a value: an export keeps its name and the kind
of its right-hand side (literal, reference, command, empty), a remote URL loses its userinfo.

- **Git, not guesses:** ignore rules are judged by `git check-ignore --no-index` (global,
  nested, negated rules included), tracked secret files by `git ls-files`.
- **Registry:** deterministic JSON (sorted, no clock in the body) with the SHA-256 of its
  canonical body; the Markdown report is generated from it. Each scan keeps the previous
  registry; an edited registry is refused. A scan runs as a Majordomus task in the SIG ledger
  when one exists, finished with `shasum -a 256 -c` over the registry body.
- **States:** VERIFIED comes only from `sig dev verify`, never from configuration.
- **Activation layers**, for one child process: global safe defaults (a whitelist of the
  caller's variables; every other one, credentials included, is dropped), toolchain shims,
  `direnv exec` only if the owner allowed the `.envrc`, tenant (`SIG_TENANT`, `SIG_REPO`), and
  execution grants. A grant (private overlay only) names one repository, tenant, variable and
  provider reference, optionally an expiry; it is resolved at execution into that child and
  nowhere else. A grant for another repository or tenant, an expired one, or one whose provider
  cannot resolve is refused, and nothing runs when a grant fails.
- **AlgoGlyph** orders verification over the capability dependency graph; the order is
  re-checked by `sig_core::plan::verify`, and a cycle is reported, not broken.
- **Evidence names a repository with its domain:** the `dev.activate` line (repository,
  tenant, command, grant names) and the `dev.verify` line of one repository carry the
  repository's `domain` from the `knowledge.domains` rules of the private config (a repository
  a client rule matches is that client's), or `null` without a config. `sig mcp`'s
  `evidence_read` judges a run by it: a client's run reaches no other audience, and a line
  without a declared domain none at all. The `dev.scan` line names no repository (counts only).
- **wasm32:** the `.envrc` reader is also the core's `dev.envrc` operation.

The private overlay `$SIG_HOME/dev/federation.yaml` adds tenants and grants; lists are
prepended, so its tenant rules win.

### Knowledge base (`sig know`)

What the owner's repositories document about themselves in their Majordomus `.ai/repo` layers,
read into one private index, each layer in one domain (ADR 0006).

```sh
sig know scan [--root DIR]...  # every layer under each root -> $SIG_HOME/know/index.json
sig know layers                # repositories with their domain and record counts by kind
sig know rollback              # restore the previous index
```

- **Roots:** `--root`, repeatable, else `knowledge.roots` in the private config, else `~/dev`.
  Repositories are found by the federation's bounded walk (`share/dev/federation.yaml`: depths
  and skipped directories); a linked worktree (`*-wt/`, or a `.git` file into `worktrees/`) is
  never entered and a symbolic link never followed.
- **What is read:** in a repository with `.ai/manifest.yaml`, only files `git ls-files .ai/repo`
  lists: Markdown, and the plan's `project/milestones/*.yaml` and `project/issues/*.yaml`. Never
  `.ai/local/`, never an untracked file, never the vendored rules (`rules/vendor/`, the same in
  every repository), never a file whose name is a secret name (Majordomus's `scope.yaml` list,
  then the federation's), never a symbolic link. A skipped file is listed with its reason.
- **Records:** `sig-core`'s `know.parse` (also the wasm32 operation of the same name) reads one
  document into `{id, kind, title, summary, text, path}`: kind `context`, `adr`, `rule`,
  `knowledge` (a curated note), `milestone`, `issue` or `document`; the summary is the
  `description`, `statement`, `objective` or `outcome`, else the first paragraph. Malformed
  front matter is an error naming the path, kept in the layer's `errors`; the scan goes on.
- **Domains:** `knowledge.domains` is an ordered list of `{glob, domain}` over the
  repository's path under its root (`*` crosses `/`); the first match wins, no match is
  `personal`, and every domain must be one `domains` declares. A client-class domain (named
  `client`, or `class: client`) keeps its repositories: a configuration whose rule order would
  classify a client's repository public, personal or another client's is refused before
  anything is read, and so is a repository that would be. Every record carries its domain.
- **Index:** deterministic JSON (sorted, no clock in the body) with the SHA-256 of its canonical
  body (`index.body.json`, checked by `shasum -a 256 -c index.sha256`), readable by the owner
  only; each scan keeps the previous index as `index.prev.json`, and an edited index is refused.

`crates/sig-cli/tests/know.rs` proves it on repositories built with `git init` in a temporary
directory: nested repositories, worktrees skipped, `.ai/local`, untracked, secret-named and
linked files never read, deterministic output, an idempotent rescan that writes nothing under
the root, rollback, the default `personal`, a glob to a client domain, a client repository
mapped to public refused, and an unknown domain refused.

### Asking (`sig ask`)

```sh
sig ask <question> [--audience DOMAIN] [--limit N]   # the top facts, each with its file
```

`sig ask` reads the index `sig know scan` wrote and returns the best facts for the question
(`sig-core`'s `know.search`, BM25; default 5, at most 50), each with the file it comes from:
`path` (the repository's path under its root, then the file's), `root`, `repo`, `domain`,
`kind`, `id`, `title`, `score` and the terms it matched; `fact` is the record's summary, else
its title.

- **Audience:** a domain the private config declares, `public` unless named. Only layers whose
  domain lists the audience in `flows_to` are read, so a personal record never reaches a public
  answer and a client's record reaches only that client.
- **Refusals are reported, never silently dropped:** `refused` lists every domain that was not
  read with its reason (`flow_denied`, `domain_undeclared`, or `read_denied` under an intent's
  grant) and its layer and record counts. A client domain that is not the audience is reported
  by its class, `client`, so an answer never names one client to anyone else.
- **Evidence:** every answer is a line in `evidence/<run>.jsonl` with each fact's file and
  domain and every refusal; the question is kept only as its SHA-256.

`crates/sig-cli/tests/know.rs` (`k12` to `k15`) proves it on invented layers in a temporary
directory: a personal record never reaches a public audience, a client record reaches only its
client (another client is refused by class), every fact names a file that exists, a domain the
configuration no longer declares is refused, and the arguments are checked.

### The MCP server (`sig mcp`)

```sh
sig mcp [--audience DOMAIN]     # an MCP server over stdio, bounded by the audience (default public)
```

`sig mcp` serves an MCP client (newline-delimited JSON-RPC 2.0 over stdio: `initialize`,
`ping`, `tools/list`, `tools/call`) three tools over the knowledge base, the same core as
`sig ask`, and four that read SIG's own records back without changing them:

| Tool | Arguments | Result |
| --- | --- | --- |
| `know_search` | `query`, `limit` (1-50, default 5) | the ranked records, each with its file, and `refused` |
| `know_ask` | `question`, `limit` | the answer of `sig ask`: the facts with their files, and `refused` |
| `know_layers` | none | the repositories the session may read, with record counts by kind, and `refused` |
| `dev_registry` | none | the registry of `sig dev` as `sig dev list` shows it, without tenant or enclosing repository: only repositories whose domain (the `knowledge.domains` rules) flows to the audience, and `refused` |
| `evidence_read` | `run` (optional), `limit` | `sig evidence <run>`, or the newest runs with their line counts; evidence is the owner's (`personal`), so a run is read only when `personal` and every domain its lines name (as a value or a key) flow to the audience, and `refused` counts the rest. A line that names a repository carries its domain beside it, so a run that touched a client's repository reaches no other audience, the owner's included; a repository named without a declared domain is refused as `unclassified` |
| `intent_steps` | `kind` (`slack.proposal`, `receptionist.answer`) | the steps `sig run` executes, each with its dependencies and Rhai function, and whether the declared order keeps them (AlgoGlyph orders them at run time) |
| `intent_drafts` | `kind` (optional), `limit` | the drafts `sig run` left in `ledger/outbox/`, newest first: message, facts, `approved`, and `intact` (the draft still matches its SHA-256); only drafts whose domain flows to the audience, never the channel, and `refused` |

No tool writes, runs, sends or approves anything: `sig run`, `sig record` and `sig dev scan`
stay on the command line.

- **Bounded by the audience the client declares** when it starts the server, `public` unless
  named, as in a client's configuration:
  `{"mcpServers": {"sig": {"command": "sig", "args": ["mcp", "--audience", "public"]}}}`.
  Only what flows to it is read, and every refused domain is reported (a client other than the
  audience by its class only). A call may name `audience` only to repeat that
  bound; any other is refused (`audience_refused`), so a client cannot widen its session.
- **Refused before it serves:** no private config, an audience the config does not declare, or
  an unknown argument exits 2 with the reason and serves nothing.
- **Errors:** an unknown method is `-32601`, an unknown tool `-32602`, a line that is not JSON
  `-32700`; a tool's own refusal (no index or registry, a missing or empty question, an unknown
  run or intent, a limit out of range, an unknown argument) is a result with `isError: true`
  and the reason.
- **Evidence:** the session's start and every call are lines in `evidence/<run>.jsonl`, a
  question only as its SHA-256.

`crates/sig-cli/tests/mcp.rs` starts the real binary over invented layers in a temporary
directory and calls every tool: the public default, a personal layer refused and reported, a
call that names another audience refused, a client session that reads its own layer and sees
the other client only as `client`, the protocol and argument errors, and the refusals at start.
`m05` to `m07` do the same for the records: a dev registry scanned from the invented
repositories (a public session lists only the public one), evidence that a public session may
not read and a client's run the owner's session sees only as `client` (`m08`: `sig dev
activate` in a client's repository leaves a run the owner's session is refused by class, while
the same activation in the owner's notes is read back), the steps of
`slack.proposal`, and drafts in a temporary outbox (a client's draft refused to the public, an
edited draft reported as not `intact`, an unreadable one counted, the channel never shown).

### Setup

```sh
cargo build --release
export SIG_HOME="$HOME/.local/share/sig"     # the default
./target/release/sig setup                    # config.yaml, template, ledger (git + majordomus init)
$EDITOR "$SIG_HOME/config.yaml" "$SIG_HOME/templates/slack.proposal.md"
./target/release/sig check                    # majordomus, AlgoGlyph install digests, intent graphs
```

Requirements: `majordomus` on PATH and the AlgoGlyph MCP install
(`~/.local/share/algoglyph/current/algoglyph-mcp.mjs` and `manifest.json`, run with Node 18+).

### Use

```sh
sig run slack.proposal --text "Draft a professional initial message proposing a small experiment"
sig run receptionist.answer --text "What does the owner work on?"
sig evidence <run>
sig record <run> slack.draft_saved ok channel_link=<link>
```

`sig run` prints the summary: run id, outcome, the Majordomus task id, the step order
AlgoGlyph produced, and the draft and evidence paths. It exits 0 when completed and 10 when
failed.

**The receptionist's reply** is the intent `receptionist.answer`
(`share/intents/receptionist.answer.{yaml,rhai}`): the run's text is the question, and the
audience is the domain of the output `reply` in the private config (`public` in the example).
Its steps: `majordomus.start`; `know.ask`, the facts of `sig ask` from the layers the grant
lets it read and whose domain flows to the audience, every refused domain recorded as evidence;
`draft.compose`, the owner's template (`templates/receptionist.answer.md`, from
`share/templates/receptionist.answer.example.md`) with `{{question}}` and `{{facts}}`, one
numbered line per fact ending with the file it comes from, its flow judged again; then
`draft.write` (`approved: false`), `majordomus.finish` and `ledger.commit`. A question that no
readable layer answers fails the run rather than answer from a refused one. SIG never sends the
reply.

### Verify

```sh
just verify     # fmt, clippy -D warnings, unit + end-to-end tests, wasm32 build proved in Node
```

`crates/sig-cli/tests/dev.rs` proves the federation on synthetic fixtures: nested
repositories, worktrees, symlink loops, inaccessible directories, conflicting runtime
versions and variables, malformed and dynamic `.envrc`, gitignore negation, nested and global
rules, tracked secret files, a missing provider, cross-project and cross-tenant grants,
verification never inferred, redaction, determinism, idempotent scans that write nothing under
the root, rollback, and a malicious `.envrc` that is never executed.

The end-to-end tests run the real `majordomus` and the real AlgoGlyph MCP server (no stubs):
a completed run, a client-to-personal flow refused by policy, a draft written outside the
task scope refused by Majordomus, a receptionist reply drafted from invented layers with each
fact's file and the personal and client layers refused, and a question only a refused layer
answers failing the run. A machine without those capabilities skips them and prints why; the
answering host functions are also unit-tested in `crates/sig-cli/src/run.rs` without them.

### CI runner

Every job's `runs-on` is one expression (ADR 0007): while the repository variable
`SIG_RUNNER` names a label (`sig-ci`), CI, the deploy and the production check run on sig's
self-hosted runner; a pull request from a fork, and every job while the variable is unset, runs
on GitHub-hosted `ubuntu-latest`. `scripts/runner.sh` runs on the host: `build` makes the image
(`ci/runner/Dockerfile`: GitHub's runner image, a C toolchain and the Rust of
`.tool-versions`), `serve` gives each job a one-time JIT runner in a fresh container under the
host name `sig-ci` (3 CPUs, 6 GB), `install` keeps `serve` running as a systemd user unit, and
`status` and `uninstall` do what they say. `bash scripts/runner.sh --self-test` runs in the
`gates` job.

### Gates

Every gate lives in `scripts/gates/`, is modelled in `.ai/repo/ci/gates.yaml` and runs in
`.github/workflows/ci.yml`; `just gates` runs the ones that need no build, `just coverage` the
coverage gate, `just privacy` the privacy gate and `just published` the publication gate. A baseline may only shrink (gaps) or
rise (floors), and each gate has a self-test that plants the defect it must refuse.

| Gate | Command | Refuses | CI job |
| --- | --- | --- | --- |
| existence | `node scripts/gates/existence.mjs` | a feature of `.ai/repo/features/` that is not tested, documented, enforced, on the page, deployed, served by API and MCP (the `tools/list` server of `sig mcp` or the page's WebMCP catalogue `site/api/webmcp.json`), unless its gap is in `scripts/gates/existence-baseline.json` or the record gives its reason; a listed gap that is paid; a baseline that grew | `gates` |
| coverage | `bash scripts/gates/coverage.sh target/coverage.json` | a crate whose `cargo llvm-cov` line coverage is below its floor in `scripts/gates/coverage-baseline.json`, a crate without a floor, a lowered floor | `coverage` |
| docs | `bash scripts/gates/docs.sh` | a `sig` subcommand (and `sig dev` subcommand) not named here or in the usage text, a relative Markdown link that resolves to nothing | `gates` |
| delivery | `bash scripts/gates/delivery.sh` | a plan issue whose status is DONE that `majordomus plan delivery --at HEAD` does not read as merged, released or deployed, unless `scripts/gates/delivery-baseline.json` lists it; a listed issue that is proven; an unknown id; a baseline that grew. Work that delivers an issue merges from the branch `feature/<slug>` (the issue's slug) with `(I0xx)` in its title: Majordomus 1.5.0 reads a three-digit id from no title (rule `project.landed-work-names-its-issue`). A merge that only files or edits the issue's record is no delivery, though Majordomus 1.5.0 counts it as one (I5048): such a reading is treated as `none` by the reviewer until I5048 lands (fleet rule `fleet.landed-work-names-its-issue`) | `gates` |
| ci-runs-once | `python3 scripts/gates/ci-runs-once.py --worktree .` | a workflow that triggers on `pull_request` and also on `push` to a branch other than main, which runs every pull request's head twice (fleet rule `fleet.ci-runs-once-per-change`; a branch without a pull request runs CI by `workflow_dispatch`) | `gates` |
| privacy | `bash scripts/gates/privacy.sh` | a secret gitleaks finds in what GitHub holds (in CI every ref of its clone; locally `HEAD` and the branches of `origin`, never the archived GitLab refs a local `--all` also reads); `--pre-push`, wired in `.githooks/pre-push`, refuses a secret in the commits a push sends and any history that shares no commit with `origin/main` (rule `project.no-private-data-public`) | `privacy` |
| published | `bash scripts/gates/published.sh [<head>]` | work called done that is not on `origin/main`, not served by https://korczis.github.io/sig/ (`revision.txt`) or not verified there (the Pages run's Verify production job): 0 done, 10 not yet, 12 cannot tell | asked by `majordomus finish --outcome completed` (`publication_current`) |

The site has its own gate, run by `scripts/site.sh` on every build: `node scripts/links.mjs _site`
refuses a route without a page, a page in no route, an orphan, a broken internal link or
fragment, a missing canonical address or card, and JSON-LD that does not parse (rule
`project.every-entity-has-a-page`); `scripts/links.test.mjs` plants each defect and sees it
refused. It runs in the `site` gate (`just site-check`), in CI's `site` job and in every deploy.

The self-tests are `node scripts/gates/existence.mjs --self-test`,
`bash scripts/gates/coverage.sh --self-test`, `bash scripts/gates/docs.sh --self-test`,
`bash scripts/gates/delivery.sh --self-test` (a stub `majordomus`),
`python3 scripts/gates/ci-runs-once.py --self-test`,
`bash scripts/gates/privacy.sh --self-test` (a local origin and a generated token) and
`bash scripts/gates/published.test.sh` (a local origin, a local production and a stub `gh`).
`node scripts/gates/existence.mjs --shrink` removes the gaps a change paid from the baseline.

## The page

https://korczis.github.io/sig/ is a static site on the owner's Flowbite Pro (Tailwind 4, Flowbite
4 with its v4 semantic design tokens, light and dark), mobile first, built by `scripts/site.sh`
into `_site/` with `revision.txt` and `api/health.json` naming the commit. Every page shares one
shell, `site/layout.html`: the Pro marketing navbar (fixed; under `lg` Flowbite's collapse opens
the menu, with the Explore dropdown of every catalogue and the site's search) and the Pro sitemap
footer. Alpine.js (self-hosted from `site/package.json`, `site/src/app.js`) runs the theme toggle,
the filters, the search and the tabs; Flowbite JS keeps its own components (the collapse, the
dropdown, the FAQ accordion). Inter is self-hosted too: nothing loads from a CDN.

Nothing on it is typed twice. **A page per entity:** one route module, `scripts/routes.mjs`,
derives every page from the data the build already holds: the landing (`site/landing.html`), a
catalogue per kind (`features/`, `intents/`, `decisions/`, `milestones/`, `issues/`,
`records/`, `projects/`) with a filter and an order kept in the address, and a page per public
entity: every feature of `.ai/repo/features`, every intent of `share/intents`, every ADR,
milestone and issue of the plan, every other record of the public knowledge layer
(`api/knowledge.json`), and every related project. A record that is also a feature, a decision,
a milestone or an issue is that entity's page. `scripts/components.mjs` renders each page from
the specs the route module derives (facts, the record rendered from its Markdown by
`scripts/markdown.mjs`, the surfaces of a feature, the steps of an intent, related entities,
breadcrumbs, previous and next); every internal address comes from its one link function, which
refuses an unknown entity or route at build time (rule `project.every-entity-has-a-page`). Only
this repository's public layer reaches the build, so no private or client entity can get a page.

**Search engines and programs:** `scripts/seo.mjs` gives every page its title, description,
canonical address, OpenGraph and Twitter cards and schema.org JSON-LD (WebSite,
SoftwareSourceCode and FAQPage on the landing, CollectionPage on a catalogue, TechArticle, HowTo,
CreativeWork or SoftwareSourceCode on an entity, a BreadcrumbList below the landing);
`scripts/og.mjs` draws each page's 1200x630 card (`og/<name>.png`, rendered by `rsvg-convert`);
`sitemap.xml`, `robots.txt`, [`llms.txt`](https://korczis.github.io/sig/llms.txt) and
`api/search.json` come from the same routes, and `404.html` answers any other address.
`scripts/links.mjs` judges every build: a route without a page, a page in no route, an orphan,
an internal link or fragment that resolves to nothing, a page without its canonical address or
its card, or JSON-LD that does not parse, fails it. The landing's sections:

- **Ask SIG** (`#ask`) answers a typed question in the browser (below).
- **What SIG is now** (`#now`) and **How a run works** (`#how`) explain the receptionist, the
  knowledge base, the answer, the `wasm32` core, `sig mcp`, the static API, WebMCP and the pages.
- **Every feature, on every surface** (`#features`): a card per feature record of
  `.ai/repo/features/` with its state on every column of the existence matrix, and the matrix
  itself as an ECharts heatmap (`site/src/viz.js`, the page's one chart layer) whose cells open
  their feature's page. Both come from `api/features.json` (`scripts/features.mjs`, which joins
  each record with `scripts/gates/existence.mjs`). A filter by words and by gap narrows the grid
  and the heatmap; the heatmap maximizes to the viewport (Escape restores it).
- **Every entity has its own page** (`#explore`): a card per catalogue, with its count.
- **Related projects** (`#projects`): the owner's public repositories that Majordomus supervises
  (`.ai/manifest.yaml`) or that publish a Pages site, neither forks nor archived, read from the
  GitHub API at build time by `scripts/projects.mjs` into `api/projects.json`, each linked to its
  page, its repository and its site, with a filter; the owner's hub is https://korczis.github.io/.
- **API, MCP and WebMCP** (`#api`): the static API, the WebMCP tools and `sig mcp`, as tabs.
- **Questions, answered** (`#faq`): the questions a visitor asks, also as FAQPage JSON-LD.

Every filter, the open tab and the maximized heatmap live in the address (`?feature=`,
`?surface=`, `?project=`, `?kind=`, `?tab=`, `?matrix=max`, and `?filter=`, `?sort=` on a
catalogue), so a view is a link; the dark-mode toggle is remembered as Flowbite does
(`localStorage` `color-theme`, read before the first paint). `.github/workflows/pages.yml`
deploys the site from `main` after CI, and `verify.yml` then checks production in a real browser
with the Playwright suite in `e2e/` (see `e2e/README.md`). CI runs the same suite against the
site it builds.

The page publishes a static JSON API under `api/`, described by
[`api/openapi.json`](https://korczis.github.io/sig/api/openapi.json) (OpenAPI 3.1, from
`site/api/openapi.json`); `scripts/api.mjs check` refuses a build whose `api/` files and
documented paths differ:

| File | What it holds | Built by |
| --- | --- | --- |
| `api/health.json` | `{"status": "ok", "commit": ...}`: the commit the page was built from | `scripts/site.sh` |
| `api/knowledge.json` | this repository's public `.ai` layer at that commit, as `sig know` records | `scripts/knowledge.sh` |
| `api/features.json` | every feature record and its row of the existence matrix | `scripts/features.mjs` |
| `api/projects.json` | the owner's related public projects | `scripts/projects.mjs` |
| `api/webmcp.json` | the page's WebMCP tools, with their schemas resolved | `scripts/api.mjs webmcp` |
| `api/search.json` | every page of the site: its route, kind, title and description, as the search reads it | `scripts/page.mjs` (`scripts/routes.mjs`) |
| `api/openapi.json` | the document itself | `site/api/openapi.json` |

`api/knowledge.json` is written by `scripts/knowledge.sh`: `git archive <commit> .ai` into an
empty temporary root, read by `sig know scan --root` with `site/api/know.config.yaml`, which maps
this repository to `public` and anything else to `personal`. `scripts/api.mjs` then refuses
any index that holds another layer, another domain or a record outside `.ai/repo/`. Nothing else
under `~/dev`, and nothing from the private `$SIG_HOME`, is read: `scripts/api.test.mjs` proves
it with a canary, and `e2e/tests/api.spec.ts` validates every `api/` file against its schema in
CI and on production.

`api/projects.json` reads `GET /users/korczis/repos` and, with `GITHUB_TOKEN` set (CI passes the
job's token), one GraphQL query per 100 repositories for `.ai/manifest.yaml`;
without a token it asks raw.githubusercontent.com. Descriptions, topics and languages are the
repositories' own, a link is kept only when it is https, and any failure of the API refuses the
build, so a deploy never ships a partial list. `SIG_PROJECTS_FIXTURE=<file>` reads a recorded
answer instead (`scripts/fixtures/github.json`, invented repositories, one per rule).

**Ask SIG** (the page's `#ask` section, `site/src/ask.js` over `site/src/core.js`) answers a
typed question in the browser: it loads `assets/sig_core.wasm` (sig-core built by
`scripts/wasm.sh`) and `api/knowledge.json`, ranks the records with the core's `know.search` op
(BM25), and shows the best record as the answer and every hit as a Flowbite card citing its file
at the built commit. The question lives in the address (`?q=`), so a link reopens the answer and
Back returns to the previous one; no server or language model takes part, and only public
records are read.

**WebMCP**: the page offers the same core to an AI agent in the visitor's browser, following the
[WebMCP explainer](https://github.com/webmachinelearning/webmcp) (`document.modelContext`).
`site/src/webmcp.js` is generic and has no dependency: given tools
`{name, title, description, inputSchema, execute}`, it registers each through
`document.modelContext.registerTool()` where the browser has WebMCP (`navigator.modelContext`,
with `registerTool()` or `provideContext()`, for earlier drafts), checks every call against the
tool's input schema, answers MCP tool results, keeps a refused registration (Permissions Policy
`tools`) in its report, and publishes the same tools on `window.sigTools` in every browser.
`site/api/webmcp.json` names each tool once; `scripts/api.mjs webmcp` derives its description
and output schema from the OpenAPI path it reads and resolves its input schema from
`site/api/openapi.json`, so the tools and the API cannot disagree. `site/src/tools.js`
implements exactly those names and refuses any drift:

| Tool | What it does |
| --- | --- |
| `know_search` | the best public records for a query, ranked by `sig_core.wasm`, each cited |
| `know_ask` | the answer to a question with its citations, as Ask SIG shows it |
| `list_features` | `api/features.json`, filtered by words and by a surface's gap |
| `list_projects` | `api/projects.json`, filtered by words, supervision and Pages |
| `search_site` | every page of the site (`api/search.json`) that matches a query, ranked as the navbar's search ranks it |
| `get_health` | `api/health.json`: the commit the page was built from |

The Ask SIG form is also a declarative WebMCP tool (`toolname="ask_sig"`, `tooldescription`,
`toolautosubmit`, `toolparamdescription`): an agent's submit gets the shown answer back through
`SubmitEvent.respondWith()`. Every tool only reads what the page already serves.

Tests: `scripts/*.test.mjs` (`node --test`) prove the builders (`api.mjs`, `features.mjs`,
`projects.mjs`, `routes.mjs`, `components.mjs`, `markdown.mjs`, `yaml.mjs`, `seo.mjs`,
`og.mjs`, `page.mjs`, `links.mjs`) over a planted site (`scripts/fixtures/site.mjs`), with
negative controls (a missing page, a broken link, a wrong canonical are refused), and
`site/src/webmcp.js` and `site/src/search.js`; CI requires every line and branch of each to run.
In a real browser, `e2e/tests/routes.spec.ts` loads every route of `api/search.json` and
requires its components mounted, its canonical address, JSON-LD and breadcrumb, WCAG 2.2 AA and
no sideways scroll, at 1280 and 390 px and in the dark; `site.spec.ts`, `app.spec.ts`,
`ask.spec.ts`, `landing.spec.ts`, `webmcp.spec.ts` and `api.spec.ts` check the shell and its
menu, the Alpine theme, filters, search and tabs, the derived grid, cards and heatmap (a cell
opens its feature's page), dark mode, the WebMCP tools registered with a fake
`document.modelContext` and answering from the real wasm, and require every line of `app.js`,
`search.js`, `ask.js`, `core.js`, `landing.js`, `viz.js`, `tools.js` and `webmcp.js` to run (V8
coverage).

```sh
just site        # build _site/ (needs `yarn --cwd site install` once, cargo and rsvg-convert)
just site-check  # build (links.mjs judges it), the builders' tests, then Playwright against :8099
```

On a machine that cannot build Rust, `SIG_SITE_PREBUILT=<dir> scripts/site.sh` copies
`<dir>/sig_core.wasm` and `<dir>/knowledge.json` (for example those of the live page) instead of
building them, and the page names the commit those records came from. It is refused wherever
`CI` or `GITHUB_ACTIONS` is set, so every deployed page builds both itself
(`scripts/site.test.mjs`).

The OSINT application that used to share this repository, with its Rust port, lives in its own
private repository since ADR 0006.
