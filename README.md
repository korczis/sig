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
same answers and SIG's own records, read only, for an MCP client (`sig mcp`), and
[the page](#the-page), which answers public questions in the browser with the same core compiled
to `wasm32` and offers them to the browser's AI agent as WebMCP tools. Counted from the code and
the records, not typed (see [the documents](#the-documents)):

<!-- derived:begin glance -->
<!-- Derived by scripts/readme.mjs from crates/sig-cli/src/main.rs, crates/sig-core/src/lib.rs, share/intents, crates/sig-cli/src/mcp/mod.rs, site/api/webmcp.json, site/api/openapi.json, .ai/repo/features, .ai/repo/ci/gates.yaml, .ai/repo/project/milestones, .ai/repo/project/issues; edit the data, then run `just readme`. -->
- **9 commands** of the `sig` host ([main.rs](crates/sig-cli/src/main.rs)): `sig setup`,
  `sig check`, `sig run`, `sig record`, `sig evidence`, `sig dev`, `sig know`, `sig ask`, `sig mcp`.
- **8 core operations** of `sig_core::eval`, the same natively and in `sig_core.wasm`
  ([lib.rs](crates/sig-core/src/lib.rs)): `policy.read`, `policy.flow`, `draft.compose`,
  `plan.verify`, `dev.envrc`, `know.parse`, `know.search`, `authority.check`.
- **2 intents** as data plus Rhai under [share/intents](share/intents):
  [`receptionist.answer`](share/intents/receptionist.answer.yaml) (6 steps: Draft a reply to a
  question about the owner and the owner's projects from the .ai layers);
  [`slack.proposal`](share/intents/slack.proposal.yaml) (6 steps: Draft a professional initial Slack
  message proposing a small SIG experiment).
- **7 MCP tools** of `sig mcp` ([mcp/mod.rs](crates/sig-cli/src/mcp/mod.rs)): `know_search`,
  `know_ask`, `know_layers`, `dev_registry`, `evidence_read`, `intent_steps`, `intent_drafts`.
- **7 WebMCP tools** of [the page](https://korczis.github.io/sig/)
  ([webmcp.json](site/api/webmcp.json)): `know_search`, `know_ask`, `list_features`,
  `list_projects`, `search_site`, `get_health`, `get_ci`.
- **9 static API files** ([openapi.json](site/api/openapi.json)): `api/health.json`,
  `api/knowledge.json`, `api/features.json`, `api/projects.json`, `api/webmcp.json`, `api/mcp.json`,
  `api/search.json`, `api/ci.json`, `api/openapi.json`.
- **17 features** ([.ai/repo/features](.ai/repo/features)):
  [A page per entity](.ai/repo/features/entity-pages.md),
  [WebMCP tools](.ai/repo/features/webmcp-tools.md), [Ask SIG](.ai/repo/features/ask-sig-page.md),
  [Static API](.ai/repo/features/static-api.md), [The page](.ai/repo/features/sig-page.md),
  [Related projects](.ai/repo/features/related-projects.md),
  [wasm32 core](.ai/repo/features/wasm-core.md), [MCP server](.ai/repo/features/sig-mcp.md),
  [Draft reply](.ai/repo/features/receptionist-answer.md),
  [Ask](.ai/repo/features/receptionist-ask.md), [Search](.ai/repo/features/knowledge-search.md),
  [Dev Federation](.ai/repo/features/dev-federation.md),
  [Knowledge base](.ai/repo/features/knowledge-base.md),
  [Authority](.ai/repo/features/persona-and-delegation.md),
  [Self-hosted runner](.ai/repo/features/self-hosted-runner.md),
  [Evidence](.ai/repo/features/evidence-and-record.md),
  [Intent run](.ai/repo/features/slack-proposal-run.md).
- **28 gates** ([gates.yaml](.ai/repo/ci/gates.yaml)), and the plan: 20 of 57 issues done over 9
  milestones.
<!-- derived:end glance -->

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

### Architecture

Who asks, what answers, and what each part reads. The commands, the core's operations, the
intents, the MCP and WebMCP tools and the API files in the figure are read from the code:

<!-- derived:begin architecture -->
<!-- Derived by scripts/readme.mjs from Cargo.toml, crates/sig-cli/src/main.rs, crates/sig-core/src/lib.rs, share/intents, crates/sig-cli/src/mcp/mod.rs, site/api/webmcp.json, site/api/openapi.json; edit the data, then run `just readme`. -->
```mermaid
flowchart TB
  people(["a visitor, an enquiry, the owner"])
  subgraph share["share/: behaviour as data plus Rhai"]
    intent_receptionist_answer["intent receptionist.answer: 6<br/>steps"]
    intent_slack_proposal["intent slack.proposal: 6 steps"]
  end
  subgraph host["sig-cli: the sig host"]
    cmd_setup["sig setup"]
    cmd_check["sig check"]
    cmd_run["sig run #lt;kind#gt; --text<br/>#quot;#lt;intent#gt;#quot;"]
    cmd_record["sig record #lt;run#gt;<br/>#lt;step#gt; #lt;outcome#gt;<br/>[key=value ...]"]
    cmd_evidence["sig evidence #lt;run#gt;"]
    cmd_dev["sig dev: scan list inspect<br/>doctor diff capabilities<br/>activate verify rollback"]
    cmd_know["sig know: scan layers rollback"]
    cmd_ask["sig ask #lt;question#gt;<br/>[--audience DOMAIN] [--limit<br/>N]"]
    cmd_mcp["sig mcp [--audience DOMAIN]"]
  end
  subgraph pure["sig-core: eval(json), no I/O"]
    ops["policy.read policy.flow<br/>draft.compose plan.verify<br/>dev.envrc know.parse<br/>know.search authority.check"]
  end
  subgraph private["$SIG_HOME: private, never in this repository"]
    home["config.yaml, templates,<br/>ledger/outbox, evidence,<br/>know/ index, dev/ registry"]
  end
  layers[(".ai/repo layers of the<br/>owner's repositories")]
  majordomus["Majordomus: task, scope,<br/>finish contract"]
  algoglyph["AlgoGlyph MCP:<br/>algoglyph_topological-sort"]
  mcp["MCP tools over stdio:<br/>know_search know_ask<br/>know_layers dev_registry<br/>evidence_read intent_steps<br/>intent_drafts"]
  subgraph page["korczis.github.io/sig: static, public records only"]
    wasm["sig_core.wasm"]
    api["static API: api/health.json<br/>api/knowledge.json<br/>api/features.json<br/>api/projects.json<br/>api/webmcp.json api/mcp.json<br/>api/search.json api/ci.json<br/>api/openapi.json"]
    webmcp["WebMCP tools: know_search<br/>know_ask list_features<br/>list_projects search_site<br/>get_health get_ci"]
  end
  people --> host
  people --> page
  share --> host
  layers -- "sig know scan, read only" --> host
  host --> pure
  host <--> majordomus
  host <--> algoglyph
  host --> home
  host --> mcp
  pure -- "wasm32 build" --> wasm
  webmcp --> wasm
  webmcp --> api
```
<!-- derived:end architecture -->

### Layout

The crates, from their `Cargo.toml` (the core's one entry point, `eval(json)`, is also exported
as a wasm32 C ABI: `sig_alloc`, `sig_eval`, `sig_free`, `sig_contract`; see
[crates/README.md](crates/README.md)):

<!-- derived:begin crates -->
<!-- Derived by scripts/readme.mjs from Cargo.toml, crates; edit the data, then run `just readme`. -->
| Crate | What it is |
| --- | --- |
| [`sig-core`](crates/sig-core) | SIG's portable core: source-scoped policy, draft composition, redaction, plan verification, the .envrc reader, knowledge records and their BM25 ranking, one eval(json) entry point identical natively and in wasm32. |
| [`sig-cli`](crates/sig-cli) | The SIG host (sig): private configuration, source retrieval, Majordomus governance, AlgoGlyph over MCP, intents as data plus Rhai, the Dev Federation, the knowledge base, answers bounded by their audience, and an MCP server over stdio. |
<!-- derived:end crates -->

And beside them:

| Path | What it is |
| --- | --- |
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

<!-- derived:names mcp-tools -->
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

### Authority (`authority` in the private configuration)

What SIG may do for the owner is data ([ADR 0009](.ai/repo/adrs/0009-sig-is-the-owner-s-digital-twin-secretary-and-servant-acting-within-delegation.md)):
the `authority` block of `$SIG_HOME/config.yaml` (its shape, with placeholders, is in
`share/config.example.yaml`) holds a Persona, Capabilities, Delegations, the revocation list and
the counterpart rules, and `sig check` judges it first, through `sig-core`'s `authority.check`
(also the wasm32 operation of that name).

- **Persona:** whom SIG represents (`represents`) and its `disclosure`, one line that names SIG:
  SIG speaks as the owner's assistant, never as the owner.
- **Capability:** one operation on one channel with its domain and its effect: `read`, `draft`
  (writes only SIG's own home: the outbox, the ledger, the evidence) or `act` (reaches someone on
  the owner's behalf).
- **Delegation:** what an `act` capability may do without asking: an immutable `id`, the
  `domain` every recipient must be in, `counterparts` (exact or `*@host`), a daily `window`,
  `max_per_day` and `expires` (`YYYY-MM-DD`). A Delegation that names an unknown or non-`act`
  capability, lacks its id or expiry, or reaches a domain its capability's facts may not flow to
  is refused by name. Only the owner writes one; its owner-presence `signature` is verified when
  an action is judged (issue I050), and `revoked` keeps the ids of revoked ones.
- **Counterparts:** the first rule whose pattern matches a counterpart names its domain; a
  counterpart no rule names is `public`, never `personal`.
- **`owner`** is reserved: the audience in which the owner reads every domain, never a domain, an
  output or a Delegation's reach.

`sig check` exits 2 with `authority_refused:` and every refused object, or reports the Persona,
the number of Capabilities, the standing of every Delegation (`live`, `revoked`, `expired`) and
the effect of every host function the Rhai engine offers an intent. Those are declared in
`crates/sig-cli/src/run.rs` (`HOST_FUNCTIONS`): today each one reads or drafts, a registration
that bypasses the declaration fails the build's tests, and no `act` host function exists until
rule `project.sig-acts-only-within-delegation` (issue I049) is in force.

### Setup

```sh
cargo build --release
export SIG_HOME="$HOME/.local/share/sig"     # the default
./target/release/sig setup                    # config.yaml, template, ledger (git + majordomus init)
$EDITOR "$SIG_HOME/config.yaml" "$SIG_HOME/templates/slack.proposal.md"
./target/release/sig check                    # authority, majordomus, AlgoGlyph digests, intent graphs
```

Requirements: `majordomus` on PATH and the AlgoGlyph MCP install
(`~/.local/share/algoglyph/current/algoglyph-mcp.mjs` and `manifest.json`, run with Node 18+).
The recipes of the [Justfile](Justfile), each with its own comment:

<!-- derived:begin recipes -->
<!-- Derived by scripts/readme.mjs from Justfile; edit the data, then run `just readme`. -->
| Recipe | What it does |
| --- | --- |
| `just verify` | Formatting, lints, tests and the wasm proof: what a change to crates/ must pass |
| `just test` | Core unit tests, federation fixtures and the end-to-end runs (real Majordomus, AlgoGlyph) |
| `just wasm` | The wasm32 module of sig-core, proved in Node with the same decisions as the native core |
| `just install` | The release binary on PATH |
| `just check` | Configuration, capability integrity and every intent's step graph |
| `just dev-scan` | SIG Dev Federation: read-only inventory of ~/dev into the private registry, then the doctor |
| `just know-scan` | The knowledge base: every .ai/repo layer under the configured roots into the private index |
| `just ask question audience="public"` | Ask the knowledge base: the top facts with the file each comes from, bounded by the audience |
| `just mcp audience="public"` | The knowledge base as an MCP server over stdio, bounded by the audience |
| `just site` | The site for GitHub Pages (every page, its cards, sitemap, static API), built into _site/; needs rsvg-convert (brew install librsvg) for the Open Graph cards |
| `just site-check` | The site built (scripts/links.mjs judges it), the builders' tests at 100 % coverage, and the Playwright suite in e2e/ against :8099: every route, the landing, Ask SIG, WebMCP, Alpine |
| `just gates` | Every gate that needs no build, with each self-test (README.md, Gates); also coverage, published |
| `just site-audit` | site-audit of a fresh build under /sig/ against its baseline, then the planted defects (Chromium) |
| `just readme` | Rewrite every derived region of the public Markdown (figures, tables, counts) from the data |
| `just readme-check` | Refuse a stale derived region or a tool table that misses a tool (the gate readme) |
| `just privacy` | The privacy gate: gitleaks over HEAD and origin's branches, then its self-test (needs gitleaks) |
| `just coverage` | Line coverage per crate (cargo llvm-cov) against its floor in scripts/gates/coverage-baseline.json |
| `just published head="HEAD"` | Is HEAD (or the given commit) on main, served by production and verified there? 0, 10 or 12 |
<!-- derived:end recipes -->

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

`crates/sig-cli/tests/host.rs` runs the same host code on every machine, with the stand-ins of
`crates/sig-cli/tests/support/` in place of the two capabilities: a `majordomus` script and an
AlgoGlyph MCP server over stdio whose topological sort is Kahn's algorithm in awk, each told to
misbehave through the environment. It covers `sig setup`, `check`, both intents, `record`,
`evidence`, a governed `sig dev scan` and `sig dev verify`, and every refusal on the way: a
wrong, cyclic or missing order, a tampered install, a refused start, finish or ledger, an
unreadable source, a denied flow and a malformed intent. `tests/dev.rs` verifies with the
stand-in server (and a stand-in `asdf`) where the real ones are absent, so a hosted runner skips
only the end-to-end runs, and the coverage gate holds sig-cli to the floor that runner measures.

### CI runner

Every job's `runs-on` is one expression (ADR 0007): while the repository variable
`SIG_RUNNER` names a label (`sig-ci`), CI, the deploy and the production check run on sig's
self-hosted runners; a pull request from a fork, and every job while the variable is unset, runs
on GitHub-hosted `ubuntu-latest`. `scripts/runner.sh` runs on a machine whose `gh` has admin on
the repository: `build` makes the image (`ci/runner/Dockerfile`: GitHub's runner image, a C
toolchain, the Rust of `.tool-versions`, Chromium's libraries, and the Node, yarn and gitleaks
the workflows pin, so a job on it sets up no Node and downloads no gitleaks, and the image tag
names every pin so a changed one builds a new image), `serve` gives each job a
one-time JIT runner in a fresh container under the host name `sig-ci` (3 CPUs and 6 GiB, less on
a smaller host), `install` keeps `serve` running as a systemd user unit, and `status` and
`uninstall` do what they say.

The runner is architecture-neutral (ADR 0008): the container runs on the Docker host that
`DOCKER_HOST` names, x86_64 or arm64, and the image tag and the runner's `X64` or `ARM64` label
follow that host's `docker info`. Each command takes an instance name (`default` when none is
given); an instance has its own unit and container names, and an env file outside the
repository, `~/.config/sig-ci-runner/<instance>.env`, names its Docker host. So one machine
with `gh` drives a second runner on an arm64 host that has Docker and no `gh`:
`scripts/runner.sh install arm64`. The cargo caches are keyed by `runner.arch`, and the privacy
job pins gitleaks per architecture and asks for the label `gitleaks`, which a runner carries only
where the image's gitleaks runs at the pin. On main a job asks for `sig-ci-deploy`, which every
runner carries, and a pull request's job for `sig-ci`, which an instance with
`SIG_RUNNER_ROLE=deploy` in its env file does not: such an instance keeps a slot for deploys, so
a deploy never waits behind pull-request CI (ADR 0007).

The Rust jobs build from a cache on the runner's own host (I022, ADR 0007): every container of a
runner slot mounts the slot's Docker volume `sig-ci-<instance>-cache` at `/var/cache/sig-ci`, and
the step before each `actions/cache`, `scripts/runner.sh cache <kind>`, links `~/.cargo/registry`,
`~/.cargo/git` and the workspace's `target` into it, one `target` per job kind (`rust`, `wasm`,
`coverage`, `site`, the split of the cache keys) and toolchain, so the job restores nothing from
GitHub. On a hosted runner the step answers `host=false` and `actions/cache` restores as before.
A slot runs one container at a time, so no two cargo processes share a volume, and
`cargo llvm-cov` builds into its own `llvm-cov-target`, so instrumented and plain artefacts never
mix. `SIG_RUNNER_CACHE_GB` (default 20) caps a volume: a job that finds it larger clears its build
output and keeps the registry; 0 mounts none. `SIG_RUNNER_PARALLEL=2` in an instance's env file
runs two slots, each with its own volume and half the host's caps.
`bash scripts/runner.sh --self-test` runs in the `gates` job.

### Gates

Every gate is modelled in [`.ai/repo/ci/gates.yaml`](.ai/repo/ci/gates.yaml) with the job of
`.github/workflows/ci.yml` that runs it; its script lives in `scripts/gates/` unless it is the
build itself (`rust`, `wasm`, `site`) or the documents' own (`readme`). `just gates` runs the ones
that need no build, `just coverage` the coverage gate, `just privacy` the privacy gate and
`just published` the publication gate. A baseline may only shrink (gaps) or rise (floors), and
each gate has a self-test that plants the defect it must refuse. The figure and the table are
read from `gates.yaml`, the workflows and the hooks:

<!-- derived:begin gates -->
<!-- Derived by scripts/readme.mjs from .ai/repo/ci/gates.yaml, .github/workflows/ci.yml, .github/workflows/pages.yml, .githooks; edit the data, then run `just readme`. -->
```mermaid
flowchart LR
  change(["a commit, a push"])
  subgraph hooks[".githooks/"]
    hook_pre_commit["pre-commit:<br/>majordomus doctor<br/>scripts/readme.mjs --hook<br/>scripts/gates/markdown.mjs --staged"]
    hook_pre_push["pre-push:<br/>scripts/gates/privacy.sh --pre-push<br/>scripts/gates/surfaces.sh --pre-push<br/>majordomus finish --check"]
  end
  subgraph ci["ci.yml: every pull request"]
    job_rust["job rust:<br/>rust"]
    job_wasm["job wasm:<br/>wasm"]
    job_coverage["job coverage:<br/>coverage"]
    job_gates["job gates:<br/>delivery<br/>runner-self-test<br/>delivery-self-test<br/>ci-runs-once<br/>ci-runs-once-self-test<br/>rules-resolve<br/>rules-resolve-self-test<br/>existence<br/>existence-self-test<br/>coverage-self-test<br/>docs<br/>docs-self-test<br/>readme<br/>readme-self-test<br/>published-test<br/>markdown<br/>markdown-self-test<br/>surfaces-self-test"]
    job_site["job site:<br/>site<br/>site-audit<br/>site-audit-self-test"]
    job_privacy["job privacy:<br/>privacy<br/>privacy-self-test"]
  end
  subgraph pages["pages.yml: a push to main"]
    pages_ci["CI"]
    pages_build["Build the site"]
    pages_surfaces["Site audit and Markdown<br/>gate"]
    pages_deploy["Deploy"]
    pages_verify["Verify production"]
    pages_ci --> pages_build
    pages_build --> pages_surfaces
    pages_build --> pages_deploy
    pages_surfaces --> pages_deploy
    pages_deploy --> pages_verify
  end
  finish["majordomus finish<br/>--outcome completed:<br/>published"]
  change --> hooks
  hooks --> ci
  ci --> pages
  pages --> finish
```

| Gate | Runs in | Command | What must hold |
| --- | --- | --- | --- |
| `rust` | CI job `rust` | `cargo fmt --all -- --check && cargo clippy --workspace --all-targets --locked -- -D warnings && cargo test --workspace --locked` | the Rust workspace is formatted, has no clippy warning and passes its unit, federation and end-to-end tests (the end-to-end runs skip where majordomus or AlgoGlyph is missing) |
| [`wasm`](scripts/wasm.sh) | CI job `wasm` | `./scripts/wasm.sh` | sig-core builds as the wasm32 module and scripts/wasm-check.mjs proves sig_core.wasm in Node with the native decisions |
| `site` | CI job `site` | `just site-check` | scripts/site.sh builds every page scripts/routes.mjs derives and scripts/links.mjs refuses a missing page, an orphan or a broken internal link (rule project.every-entity-has-a-page), the builders' node tests run every line and branch, and the Playwright suite in e2e/ loads every route in a real browser (served commit, content, menu, Alpine, WCAG 2.2 AA) |
| [`privacy`](scripts/gates/privacy.sh) | CI job `privacy`, `pre-push` hook (`--pre-push`) | `bash scripts/gates/privacy.sh` | no secret in any commit GitHub holds (CI's clone, every ref) or this checkout would add (HEAD and origin's branches); the pre-push hook scans what a push sends (rule project.no-private-data-public) |
| [`privacy-self-test`](scripts/gates/privacy.sh) | CI job `privacy` | `bash scripts/gates/privacy.sh --self-test` | the privacy gate passes beside a leaking branch never pushed, refuses a leak at HEAD, a push of that branch and a push of unrelated history, in a temporary repository |
| [`delivery`](scripts/gates/delivery.sh) | CI job `gates` | `bash scripts/gates/delivery.sh` | every plan issue whose status is DONE reads as merged, released or deployed in `majordomus plan delivery --at HEAD`, unless scripts/gates/delivery-baseline.json lists it, which may only shrink |
| [`runner-self-test`](scripts/runner.sh) | CI job `gates` | `bash scripts/runner.sh --self-test` | the runner image is tagged by its pins and its Docker host's architecture, a JIT request names every label a job asks for (X64 or ARM64 from docker info, sig-ci-deploy on every runner, sig-ci off the deploy role, gitleaks only where the image's gitleaks answers the pin), an unknown role is refused, every self-hosted job routes main to the deploy label, an unknown architecture and an unreachable daemon are refused, an instance reads its env file and has its own unit and names, build hands docker the Rust, Playwright, Node, yarn and gitleaks pins and refuses a missing Rust, Node or gitleaks pin and two yarn versions, a job's container mounts its slot's cargo cache volume and is told so through SIG_RUNNER_CACHE (none with SIG_RUNNER_CACHE_GB=0), the job's cache step links registry, git and target into it only on the runner, drops an older toolchain and clears build output over the cap, every actions/cache waits for its answer, a malformed SIG_RUNNER_CACHE_GB, cache kind or SIG_RUNNER_PARALLEL is refused and two slots split the host's caps, no workflow job is pinned past the runs-on expression, and none asks setup-node for a yarn cache |
| [`delivery-self-test`](scripts/gates/delivery.sh) | CI job `gates` | `bash scripts/gates/delivery.sh --self-test` | the delivery gate refuses a DONE issue no merge names, a listed issue that is proven, an unknown id and a grown baseline, against a stub majordomus |
| [`ci-runs-once`](scripts/gates/ci-runs-once.py) | CI job `gates` | `python3 scripts/gates/ci-runs-once.py --worktree .` | no workflow that triggers on pull_request also runs on push to a branch other than main |
| [`ci-runs-once-self-test`](scripts/gates/ci-runs-once.py) | CI job `gates` | `python3 scripts/gates/ci-runs-once.py --self-test` | the check refuses branches-ignore, an unfiltered push and feature patterns, and admits trunk, tags and an exempt line |
| [`rules-resolve`](scripts/gates/rules-resolve.py) | CI job `gates` | `python3 scripts/gates/rules-resolve.py .` | every depends_on of every rule under .ai/repo/rules names an id@version a rule file provides, and no two rule files provide the same id@version |
| [`rules-resolve-self-test`](scripts/gates/rules-resolve.py) | CI job `gates` | `python3 scripts/gates/rules-resolve.py --self-test` | the check refuses a dependency on v1 when only v2 exists (2978649), a duplicate id@version and a malformed dependency, and passes a clean tree, in temporary trees |
| [`existence`](scripts/gates/existence.mjs) | CI job `gates` | `node scripts/gates/existence.mjs` | every feature of .ai/repo/features is tested, documented, enforced, on the page, deployed, and served by API and MCP, or its gap is in scripts/gates/existence-baseline.json, which may only shrink |
| [`existence-self-test`](scripts/gates/existence.mjs) | CI job `gates` | `node scripts/gates/existence.mjs --self-test` | the existence gate refuses a planted gap, a grown baseline and a stale entry in a temporary copy of the tree |
| [`coverage`](scripts/gates/coverage.sh) | CI job `coverage` | `cargo llvm-cov --workspace --locked --json --summary-only --output-path target/coverage.json && bash scripts/gates/coverage.sh target/coverage.json` | cargo llvm-cov line coverage of each crate is at least its floor in scripts/gates/coverage-baseline.json |
| [`coverage-self-test`](scripts/gates/coverage.sh) | CI job `gates` | `bash scripts/gates/coverage.sh --self-test` | the coverage gate refuses a crate below its floor and a crate without one, on fake reports |
| [`docs`](scripts/gates/docs.sh) | CI job `gates` | `bash scripts/gates/docs.sh` | every sig subcommand dispatched in crates/sig-cli/src/main.rs is named in README.md and every relative Markdown link resolves |
| [`docs-self-test`](scripts/gates/docs.sh) | CI job `gates` | `bash scripts/gates/docs.sh --self-test` | the docs gate refuses a planted undocumented command and a planted broken link |
| [`readme`](scripts/readme.mjs) | CI job `gates`, `pre-commit` hook (`--hook`) | `node scripts/readme.mjs --check` | every derived region of the public Markdown (the figures, tables and counts scripts/readme.mjs writes from the repository's data; `just readme` rewrites them) is current, and a table marked with a set of names (the MCP tools, the WebMCP tools, the API files) names exactly that set |
| [`readme-self-test`](scripts/readme.mjs) | CI job `gates` | `node scripts/readme.mjs --self-test` | the readme check refuses a hand edit inside a region, an unknown region, a region without its end, a plan issue not yet derived and a tool table that misses a tool, and a rewrite makes a stale tree current, in a temporary copy of the tree |
| [`published-test`](scripts/gates/published.test.sh) | CI job `gates` | `bash scripts/gates/published.test.sh` | the publication gate answers 10, 0 and 12 against a local origin, a local production and a stub gh |
| [`published`](scripts/gates/published.sh) | `majordomus finish` | `bash scripts/gates/published.sh` | HEAD is on origin/main, https://korczis.github.io/sig/revision.txt names a build that contains it, and that build's pages.yml run passed Verify production (0 done, 10 not yet, 12 cannot tell) |
| [`markdown`](scripts/gates/markdown.mjs) | CI job `gates`, `pre-commit` hook (`--staged`) | `node scripts/gates/markdown.mjs` | every published Markdown file (README.md and the public layer outside .ai/repo/rules/vendor) has no broken relative link or anchor, no skipped heading level and no stale derived region, unless scripts/gates/markdown-baseline.json lists it, which may only shrink |
| [`markdown-self-test`](scripts/gates/markdown.mjs) | CI job `gates` | `node scripts/gates/markdown.mjs --self-test` | the Markdown gate refuses a planted broken link, a broken anchor (in the file and into another), a skipped heading level, a stale derived region, a listed check that passes, a grown baseline and an entry without its issue, and judges only what is staged in the hook, in a temporary copy of the tree |
| [`site-audit`](scripts/gates/site-audit.mjs) | CI job `site` | `just site && node scripts/gates/site-audit.mjs --build _site` | site-audit (Chromium, axe-core, sig's in-page functions) of the build served under /sig/ fails no check that scripts/gates/site-audit-baseline.json does not list by check id and page, lists no check or page that passes, and the baseline did not grow; the vendored audit matches its recorded sha256 |
| [`site-audit-self-test`](scripts/gates/site-audit.mjs) | CI job `site` | `just site && node scripts/gates/site-audit.mjs --self-test --build _site` | the site gate refuses, on planted reports, an unlisted failure, a listed check that passes, a grown baseline, evidence cut short, an ERROR, an incomplete audit and an edited vendored audit; then the build passes with its baseline and fails without it (passes, while the baseline lists nothing), and a copy with a page without a canonical, a tap target under 44 px and a broken link is refused for each |
| [`surfaces-self-test`](scripts/gates/surfaces.sh) | CI job `gates` | `bash scripts/gates/surfaces.sh --self-test` | the pre-push hook runs the Markdown gate and site-audit when a push changes site/ or published Markdown and neither for anything else, refuses the push on either refusal, and reads the pushed range (a new branch from its merge base, a deletion as nothing) |
| [`site-audit-production`](scripts/gates/site-audit.mjs) | CI job `verify` | `node scripts/gates/site-audit.mjs --url https://korczis.github.io/sig/` | after each deploy, verify.yml runs the same site-audit against production from a GitHub runner and judges it by the same baseline |
<!-- derived:end gates -->

The site has its own gate, run by `scripts/site.sh` on every build: `node scripts/links.mjs _site`
refuses a route without a page, a page in no route, an orphan, a broken internal link or
fragment, a missing canonical address or card, and JSON-LD that does not parse (rule
`project.every-entity-has-a-page`); `scripts/links.test.mjs` plants each defect and sees it
refused. It runs in the `site` gate (`just site-check`), in CI's `site` job and in every deploy.

What the table does not say:

- **existence** judges each feature of `.ai/repo/features/` on every column of the matrix; a
  feature is served by MCP when the `tools/list` server of `sig mcp` or the page's WebMCP
  catalogue `site/api/webmcp.json` names it, and a cell that does not apply carries its reason
  in the record. `node scripts/gates/existence.mjs --shrink` removes the gaps a change paid from
  the baseline.
- **docs** also requires every `sig dev` subcommand to be named here and in the usage text.
- **delivery**: work that delivers an issue merges from the branch `feature/<slug>` (the issue's
  slug) with `(I0xx)` in its title: Majordomus 1.5.0 reads a three-digit id from no title (rule
  `project.landed-work-names-its-issue`). A merge that only files or edits the issue's record is
  no delivery, though Majordomus 1.5.0 counts it as one (I5048): such a reading is treated as
  `none` by the reviewer until I5048 lands (fleet rule `fleet.landed-work-names-its-issue`).
  Its self-test runs against a stub `majordomus`.
- **site-audit** and **markdown** (fleet rule `fleet.public-surfaces-stay-modern`): the owner's
  site-audit, vendored at a recorded version and checksum in
  [`scripts/vendor/site-audit/`](scripts/vendor/site-audit/VERSION), audits the build in
  Chromium in every pull request (the `site` job of `ci.yml`, on the build that job makes), again
  before every deploy (the `surfaces` job of `pages.yml`, a `needs` of `deploy`) and on
  production after it (`verify.yml`); the Markdown gate judges the published Markdown in the
  `gates` job of `ci.yml` and in the same `surfaces` job, so a green pull request is not refused
  at its deploy (I037). Each reads
  a baseline that lists what fails today by check id and page or file, with the issue that fixes
  it ([site-audit](scripts/gates/site-audit-baseline.json),
  [Markdown](scripts/gates/markdown-baseline.json)); a listed check that passes must leave it,
  and it may not grow. The pre-commit hook judges the staged Markdown; the pre-push hook runs both
  gates on a fresh build when a push changes `site/` or published Markdown
  (`scripts/gates/surfaces.sh`). `just site-audit` runs the site gate and its planted defects.
- **ci-runs-once** (fleet rule `fleet.ci-runs-once-per-change`): a branch without a pull request
  runs CI by `workflow_dispatch`.
- **rules-resolve** refuses in CI, before a merge, what `majordomus doctor` refuses at pre-commit:
  2978649 named `project.no-private-data-public@1` when only v2 exists.
- **privacy** reads, locally, `HEAD` and the branches of `origin`, never the archived GitLab refs
  a local `--all` also reads; `--pre-push`, wired in `.githooks/pre-push`, refuses a secret in
  the commits a push sends and any history that shares no commit with `origin/main`. Its
  self-test uses a local origin and a generated token.
- **published** is asked by `majordomus finish --outcome completed` (`publication_current`), not
  by CI: before a merge nothing is served. Its test uses a local origin, a local production and a
  stub `gh`.
- **readme** is also the pre-commit hook (see [the documents](#the-documents)).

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
catalogue per kind (`features/`, `intents/`, `decisions/`, `milestones/`, `issues/`, `rules/`,
`gates/`, `workflows/`, `jobs/`, `records/`, `projects/`) with a filter and an order kept in the
address, and a page per public entity: every feature of `.ai/repo/features`, every intent of
`share/intents`, every ADR, milestone and issue of the plan, every project rule (its statement,
class, validator, dependencies and the gates that enforce it), every CI gate of
`.ai/repo/ci/gates.yaml` (what must hold, its command, its job, its self-test and the rules it
enforces), every workflow of `.github/workflows` (its triggers and its jobs in the order their
needs give) and every job (what it needs, where `runs-on` routes it, the self-hosted runner or
GitHub-hosted, its timeout and why, its steps and the gates it runs), read by `scripts/ci.mjs`,
every other record of the public knowledge layer (`api/knowledge.json`), and every related
project. A rule id named in a record's text links to its rule's page. A record that is also a
feature, a decision, a milestone, an issue or a project rule is that entity's page.
`scripts/components.mjs` renders each page from the specs the route module derives (facts, the
record rendered from its Markdown by `scripts/markdown.mjs`, the surfaces of a feature, the steps
of an intent, related entities, breadcrumbs, previous and next); every internal address comes from its one link function, which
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

<!-- derived:names api-files -->
| File | What it holds | Built by |
| --- | --- | --- |
| `api/health.json` | `{"status": "ok", "commit": ...}`: the commit the page was built from | `scripts/site.sh` |
| `api/knowledge.json` | this repository's public `.ai` layer at that commit, as `sig know` records | `scripts/knowledge.sh` |
| `api/features.json` | every feature record and its row of the existence matrix | `scripts/features.mjs` |
| `api/projects.json` | the owner's related public projects | `scripts/projects.mjs` |
| `api/webmcp.json` | the page's WebMCP tools, with their schemas resolved | `scripts/api.mjs webmcp` |
| `api/mcp.json` | the tools of the local MCP server `sig mcp`, read from its source | `scripts/mcp.mjs build` |
| `api/search.json` | every page of the site: its route, kind, title and description, as the search reads it | `scripts/page.mjs` (`scripts/routes.mjs`) |
| `api/ci.json` | the CI model: every gate, project rule, workflow and job, each with its page, and where each job runs (the self-hosted runner or GitHub-hosted) | `scripts/page.mjs` (`scripts/ci.mjs`) |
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
repositories' own, and a link is kept only when it is https. A gateway error (HTTP 502, 503 or
504) is asked again once after a pause; when GitHub refuses for a rate limit (HTTP 403 or 429),
repeats the gateway error or cannot be reached, the build carries the last deployed copy,
https://korczis.github.io/sig/api/projects.json, with a warning on stderr: its list, `source` and
`fetched_at` stay as they were read, `fallback` names the copy, the refused address and when it was
carried, and the page dates the list to its read and says it was carried. Any other failure of the
API, or a deployed copy that fails too, refuses the build, so a deploy never ships a partial or
invented list. `SIG_PROJECTS_FIXTURE=<file>` reads a recorded answer instead
(`scripts/fixtures/github.json`, invented repositories, one per rule).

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

<!-- derived:names webmcp-tools -->
| Tool | What it does |
| --- | --- |
| `know_search` | the best public records for a query, ranked by `sig_core.wasm`, each cited |
| `know_ask` | the answer to a question with its citations, as Ask SIG shows it |
| `list_features` | `api/features.json`, filtered by words and by a surface's gap |
| `list_projects` | `api/projects.json`, filtered by words, supervision and Pages |
| `search_site` | every page of the site (`api/search.json`) that matches a query, ranked as the navbar's search ranks it |
| `get_health` | `api/health.json`: the commit the page was built from |
| `get_ci` | `api/ci.json`: the gates, project rules, workflows and jobs, and the self-hosted runner each job runs on |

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
no sideways scroll, at 1280 and 390 px and in the dark; `tap.spec.ts` refuses a link, button or
input under 44x44 CSS px at 390 px on any page of the sitemap, but a link inside prose;
`ci.spec.ts` loads the page of every gate, project rule, workflow and job of `api/ci.json` and
follows the links between them; `site.spec.ts`, `app.spec.ts`,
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

## The plan

What SIG is for comes in milestones; each milestone is reached by issues, and the dependency
edges between issues decide what runs next (`majordomus plan status`, `majordomus plan next`).
No status is stored: an issue is done once it records its completion, active once it records its
start, ready when everything it depends on is done, and blocked otherwise. This section is read
from [`.ai/repo/project/`](.ai/repo/project/):

<!-- derived:begin plan -->
<!-- Derived by scripts/readme.mjs from .ai/repo/project/milestones, .ai/repo/project/issues; edit the data, then run `just readme`. -->
57 issues over 9 milestones: 20 done, 0 active, 21 ready, 16 blocked; the next ready issue is I020,
The SIG page enforces its information architecture at build time.

| Milestone | Outcome | Progress | Status |
| --- | --- | --- | --- |
| [M001](.ai/repo/project/milestones/M001.yaml) | SIG alone is on the trunk, deployed and verified | `██████████` 3/3 | done |
| [M002](.ai/repo/project/milestones/M002.yaml) | The .ai layers become SIG's knowledge base | `██████████` 3/3 | done |
| [M003](.ai/repo/project/milestones/M003.yaml) | SIG answers with evidence | `██████████` 3/3 | done |
| [M004](.ai/repo/project/milestones/M004.yaml) | Every surface: MCP, API and the page | `████░░░░░░` 6/14 | active |
| [M005](.ai/repo/project/milestones/M005.yaml) | Debt converges to zero and stays there | `███░░░░░░░` 5/17 | active |
| [M006](.ai/repo/project/milestones/M006.yaml) | The twin knows whom it represents and remembers when each fact held | `░░░░░░░░░░` 0/3 | planned |
| [M007](.ai/repo/project/milestones/M007.yaml) | The secretary reads mail, calendar and Slack and drafts for the owner | `░░░░░░░░░░` 0/8 | planned |
| [M008](.ai/repo/project/milestones/M008.yaml) | The servant acts within the owner's Delegation | `░░░░░░░░░░` 0/4 | planned |
| [M009](.ai/repo/project/milestones/M009.yaml) | SIG explains what it did and answers an enquiry with evidence | `░░░░░░░░░░` 0/2 | planned |

```mermaid
flowchart TB
  subgraph M001["M001 SIG alone is on the trunk, deployed<br/>and verified"]
    I001["I001 Land ADR 0006 and the<br/>split#59; production serves<br/>the SIG page"]
    I002["I002 finish asks production:<br/>an at-finish publication<br/>gate"]
    I003["I003 Doctor is clean on main<br/>and the hooks run everywhere"]
  end
  subgraph M002["M002 The .ai layers become SIG's<br/>knowledge base"]
    I004["I004 sig-core reads a<br/>context document into<br/>knowledge records"]
    I005["I005 sig know scan builds<br/>the private index from the<br/>.ai layers"]
    I006["I006 Every knowledge record<br/>carries a domain, client<br/>never public"]
  end
  subgraph M003["M003 SIG answers with evidence"]
    I007["I007 Deterministic retrieval<br/>in sig-core"]
    I008["I008 sig ask answers with<br/>citations, bounded by the<br/>audience"]
    I009["I009 The receptionist.answer<br/>intent drafts the reply"]
  end
  subgraph M004["M004 Every surface: MCP, API and the<br/>page"]
    I010["I010 sig mcp: a stdio MCP<br/>server over the same core"]
    I011["I011 A static JSON API with<br/>OpenAPI on Pages"]
    I012["I012 Ask SIG on the page: an<br/>interactive demo on<br/>sig_core.wasm"]
    I017["I017 Every public entity of<br/>SIG has its own derived page"]
    I018["I018 The landing: derived<br/>features and projects, the<br/>existence heatmap, and<br/>WebMCP tools"]
    I020["I020 The SIG page enforces<br/>its information architecture<br/>at build time"]
    I021["I021 The SIG page and<br/>Markdown stay modern under a<br/>site-audit and a Markdown<br/>gate"]
    I023["I023 The landing and the API<br/>name every MCP tool sig mcp<br/>serves"]
    I028["I028 Every link on the<br/>record pages is a 44 px tap<br/>target at 390 px"]
    I032["I032 Every CI gate has its<br/>own page"]
    I033["I033 Every project rule has<br/>its own page"]
    I034["I034 Every CI workflow and<br/>job has its own page"]
    I035["I035 The self-hosted runner<br/>is a feature on the page and<br/>in the existence matrix"]
    I037["I037 Pull-request CI runs<br/>the site-audit and Markdown<br/>gates the deploy runs"]
  end
  subgraph M005["M005 Debt converges to zero and stays<br/>there"]
    I013["I013 A derived existence<br/>matrix with a ratchet gate"]
    I014["I014 Coverage is measured<br/>and may only rise"]
    I015["I015 Every command is<br/>documented, and the docs are<br/>checked"]
    I016["I016 sig mcp serves dev<br/>federation, evidence and the<br/>intent run"]
    I019["I019 An evidence line names<br/>the domain of every<br/>repository it names"]
    I022["I022 The self-hosted runner<br/>builds Rust from a cache on<br/>its own host"]
    I024["I024 The self-hosted runner<br/>runs on an arm64 host beside<br/>the x86_64 one"]
    I025["I025 The runner image<br/>carries gitleaks, so Privacy<br/>needs no download at job<br/>time"]
    I026["I026 The runner image<br/>carries the pinned Node, so<br/>a job sets up no Node on the<br/>runner"]
    I027["I027 A deploy's jobs go<br/>ahead of pull-request CI on<br/>the self-hosted runner"]
    I029["I029 sig-cli's coverage<br/>floor rises to 75 percent"]
    I030["I030 The Open Graph<br/>renderer's early-exit path<br/>has a deterministic test"]
    I031["I031 sig makes its first<br/>public release, and the<br/>release check reads sig's<br/>own history"]
    I036["I036 Privacy runs on any<br/>runner where gitleaks runs,<br/>not only on x86_64"]
    I038["I038 Record pages render no<br/>HTML comment"]
    I039["I039 The site builds when<br/>the GitHub API refuses for a<br/>rate limit"]
    I040["I040 The cached target link<br/>is ignored"]
  end
  subgraph M006["M006 The twin knows whom it represents<br/>and remembers when each fact held"]
    I041["I041 Persona, Capability and<br/>Delegation are data the core<br/>checks"]
    I042["I042 Every knowledge record<br/>carries when it held and<br/>whether it still holds"]
    I043["I043 SIG speaks as the<br/>owner's assistant in every<br/>draft and reply"]
  end
  subgraph M007["M007 The secretary reads mail, calendar<br/>and Slack and drafts for the owner"]
    I044["I044 An inbound item is<br/>classified by its proven<br/>counterpart"]
    I045["I045 The secretary triages<br/>mail and drafts replies into<br/>the outbox"]
    I046["I046 The secretary prepares<br/>the calendar and proposes<br/>slots"]
    I047["I047 The secretary triages<br/>Slack mentions and direct<br/>messages"]
    I048["I048 A daily briefing over<br/>mail, calendar, Slack and<br/>the owner's projects, one<br/>artifact per domain"]
    I055["I055 Gmail is read with a<br/>read-only token"]
    I056["I056 Google Calendar is read<br/>with a read-only token"]
    I057["I057 Slack is read with<br/>read-only scopes"]
  end
  subgraph M008["M008 The servant acts within the owner's<br/>Delegation"]
    I049["I049 A rule enforces that<br/>SIG acts only within a<br/>Delegation or an approval"]
    I050["I050 The core judges every<br/>action against the signed<br/>Delegations"]
    I051["I051 The owner approves,<br/>rejects, lists and pauses,<br/>with their presence proved"]
    I052["I052 The first delegated<br/>actions: send a reply,<br/>answer an invitation, post a<br/>message"]
  end
  subgraph M009["M009 SIG explains what it did and<br/>answers an enquiry with evidence"]
    I053["I053 sig explain shows a<br/>run's decision path"]
    I054["I054 An enquiry gets an<br/>evidenced fit assessment"]
  end
  I001 --> I002
  I001 --> I003
  I001 --> I004
  I004 --> I005
  I005 --> I006
  I004 --> I007
  I006 --> I008
  I007 --> I008
  I008 --> I009
  I008 --> I010
  I005 --> I011
  I007 --> I012
  I011 --> I012
  I001 --> I013
  I001 --> I014
  I001 --> I015
  I010 --> I016
  I013 --> I016
  I011 --> I017
  I012 --> I017
  I011 --> I018
  I012 --> I018
  I013 --> I018
  I016 --> I019
  I017 --> I020
  I017 --> I021
  I022 --> I040
  I041 --> I043
  I041 --> I044
  I043 --> I045
  I055 --> I045
  I043 --> I046
  I056 --> I046
  I043 --> I047
  I057 --> I047
  I045 --> I048
  I046 --> I048
  I047 --> I048
  I050 --> I049
  I041 --> I050
  I044 --> I050
  I049 --> I051
  I045 --> I052
  I046 --> I052
  I047 --> I052
  I051 --> I052
  I016 --> I053
  I050 --> I053
  I042 --> I054
  I043 --> I054
  I053 --> I054
  I044 --> I055
  I044 --> I056
  I044 --> I057
  classDef done fill:#dcfce7,stroke:#15803d,color:#14532d
  classDef active fill:#fef9c3,stroke:#a16207,color:#713f12
  classDef ready fill:#dbeafe,stroke:#1d4ed8,color:#1e3a8a
  classDef blocked fill:#f3f4f6,stroke:#6b7280,color:#374151,stroke-dasharray:4 3
  classDef planned fill:#f3f4f6,stroke:#6b7280,color:#374151
  class I001,I002,I003,I004,I005,I006,I007,I008,I009,I010,I011,I012,I013,I014,I015,I016,I017,I018,I019,I023 done
  class I020,I021,I022,I024,I025,I026,I027,I028,I029,I030,I031,I032,I033,I034,I035,I036,I037,I038,I039,I041,I042 ready
  class I040,I043,I044,I045,I046,I047,I048,I049,I050,I051,I052,I053,I054,I055,I056,I057 blocked
```

<details><summary>Every issue, its status and what it waits for</summary>

| Issue | Milestone | Title | Status | Depends on |
| --- | --- | --- | --- | --- |
| [I001](.ai/repo/project/issues/I001.yaml) | M001 | Land ADR 0006 and the split; production serves the SIG page | done | none |
| [I002](.ai/repo/project/issues/I002.yaml) | M001 | finish asks production: an at-finish publication gate | done | I001 |
| [I003](.ai/repo/project/issues/I003.yaml) | M001 | Doctor is clean on main and the hooks run everywhere | done | I001 |
| [I004](.ai/repo/project/issues/I004.yaml) | M002 | sig-core reads a context document into knowledge records | done | I001 |
| [I005](.ai/repo/project/issues/I005.yaml) | M002 | sig know scan builds the private index from the .ai layers | done | I004 |
| [I006](.ai/repo/project/issues/I006.yaml) | M002 | Every knowledge record carries a domain, client never public | done | I005 |
| [I007](.ai/repo/project/issues/I007.yaml) | M003 | Deterministic retrieval in sig-core | done | I004 |
| [I008](.ai/repo/project/issues/I008.yaml) | M003 | sig ask answers with citations, bounded by the audience | done | I006, I007 |
| [I009](.ai/repo/project/issues/I009.yaml) | M003 | The receptionist.answer intent drafts the reply | done | I008 |
| [I010](.ai/repo/project/issues/I010.yaml) | M004 | sig mcp: a stdio MCP server over the same core | done | I008 |
| [I011](.ai/repo/project/issues/I011.yaml) | M004 | A static JSON API with OpenAPI on Pages | done | I005 |
| [I012](.ai/repo/project/issues/I012.yaml) | M004 | Ask SIG on the page: an interactive demo on sig_core.wasm | done | I007, I011 |
| [I013](.ai/repo/project/issues/I013.yaml) | M005 | A derived existence matrix with a ratchet gate | done | I001 |
| [I014](.ai/repo/project/issues/I014.yaml) | M005 | Coverage is measured and may only rise | done | I001 |
| [I015](.ai/repo/project/issues/I015.yaml) | M005 | Every command is documented, and the docs are checked | done | I001 |
| [I016](.ai/repo/project/issues/I016.yaml) | M005 | sig mcp serves dev federation, evidence and the intent run | done | I010, I013 |
| [I017](.ai/repo/project/issues/I017.yaml) | M004 | Every public entity of SIG has its own derived page | done | I011, I012 |
| [I018](.ai/repo/project/issues/I018.yaml) | M004 | The landing: derived features and projects, the existence heatmap, and WebMCP tools | done | I011, I012, I013 |
| [I019](.ai/repo/project/issues/I019.yaml) | M005 | An evidence line names the domain of every repository it names | done | I016 |
| [I020](.ai/repo/project/issues/I020.yaml) | M004 | The SIG page enforces its information architecture at build time | ready | I017 |
| [I021](.ai/repo/project/issues/I021.yaml) | M004 | The SIG page and Markdown stay modern under a site-audit and a Markdown gate | ready | I017 |
| [I022](.ai/repo/project/issues/I022.yaml) | M005 | The self-hosted runner builds Rust from a cache on its own host | ready | none |
| [I023](.ai/repo/project/issues/I023.yaml) | M004 | The landing and the API name every MCP tool sig mcp serves | done | none |
| [I024](.ai/repo/project/issues/I024.yaml) | M005 | The self-hosted runner runs on an arm64 host beside the x86_64 one | ready | none |
| [I025](.ai/repo/project/issues/I025.yaml) | M005 | The runner image carries gitleaks, so Privacy needs no download at job time | ready | none |
| [I026](.ai/repo/project/issues/I026.yaml) | M005 | The runner image carries the pinned Node, so a job sets up no Node on the runner | ready | none |
| [I027](.ai/repo/project/issues/I027.yaml) | M005 | A deploy's jobs go ahead of pull-request CI on the self-hosted runner | ready | none |
| [I028](.ai/repo/project/issues/I028.yaml) | M004 | Every link on the record pages is a 44 px tap target at 390 px | ready | none |
| [I029](.ai/repo/project/issues/I029.yaml) | M005 | sig-cli's coverage floor rises to 75 percent | ready | none |
| [I030](.ai/repo/project/issues/I030.yaml) | M005 | The Open Graph renderer's early-exit path has a deterministic test | ready | none |
| [I031](.ai/repo/project/issues/I031.yaml) | M005 | sig makes its first public release, and the release check reads sig's own history | ready | none |
| [I032](.ai/repo/project/issues/I032.yaml) | M004 | Every CI gate has its own page | ready | none |
| [I033](.ai/repo/project/issues/I033.yaml) | M004 | Every project rule has its own page | ready | none |
| [I034](.ai/repo/project/issues/I034.yaml) | M004 | Every CI workflow and job has its own page | ready | none |
| [I035](.ai/repo/project/issues/I035.yaml) | M004 | The self-hosted runner is a feature on the page and in the existence matrix | ready | none |
| [I036](.ai/repo/project/issues/I036.yaml) | M005 | Privacy runs on any runner where gitleaks runs, not only on x86_64 | ready | none |
| [I037](.ai/repo/project/issues/I037.yaml) | M004 | Pull-request CI runs the site-audit and Markdown gates the deploy runs | ready | none |
| [I038](.ai/repo/project/issues/I038.yaml) | M005 | Record pages render no HTML comment | ready | none |
| [I039](.ai/repo/project/issues/I039.yaml) | M005 | The site builds when the GitHub API refuses for a rate limit | ready | none |
| [I040](.ai/repo/project/issues/I040.yaml) | M005 | The cached target link is ignored | blocked | I022 |
| [I041](.ai/repo/project/issues/I041.yaml) | M006 | Persona, Capability and Delegation are data the core checks | ready | none |
| [I042](.ai/repo/project/issues/I042.yaml) | M006 | Every knowledge record carries when it held and whether it still holds | ready | none |
| [I043](.ai/repo/project/issues/I043.yaml) | M006 | SIG speaks as the owner's assistant in every draft and reply | blocked | I041 |
| [I044](.ai/repo/project/issues/I044.yaml) | M007 | An inbound item is classified by its proven counterpart | blocked | I041 |
| [I045](.ai/repo/project/issues/I045.yaml) | M007 | The secretary triages mail and drafts replies into the outbox | blocked | I043, I055 |
| [I046](.ai/repo/project/issues/I046.yaml) | M007 | The secretary prepares the calendar and proposes slots | blocked | I043, I056 |
| [I047](.ai/repo/project/issues/I047.yaml) | M007 | The secretary triages Slack mentions and direct messages | blocked | I043, I057 |
| [I048](.ai/repo/project/issues/I048.yaml) | M007 | A daily briefing over mail, calendar, Slack and the owner's projects, one artifact per domain | blocked | I045, I046, I047 |
| [I049](.ai/repo/project/issues/I049.yaml) | M008 | A rule enforces that SIG acts only within a Delegation or an approval | blocked | I050 |
| [I050](.ai/repo/project/issues/I050.yaml) | M008 | The core judges every action against the signed Delegations | blocked | I041, I044 |
| [I051](.ai/repo/project/issues/I051.yaml) | M008 | The owner approves, rejects, lists and pauses, with their presence proved | blocked | I049 |
| [I052](.ai/repo/project/issues/I052.yaml) | M008 | The first delegated actions: send a reply, answer an invitation, post a message | blocked | I045, I046, I047, I051 |
| [I053](.ai/repo/project/issues/I053.yaml) | M009 | sig explain shows a run's decision path | blocked | I016, I050 |
| [I054](.ai/repo/project/issues/I054.yaml) | M009 | An enquiry gets an evidenced fit assessment | blocked | I042, I043, I053 |
| [I055](.ai/repo/project/issues/I055.yaml) | M007 | Gmail is read with a read-only token | blocked | I044 |
| [I056](.ai/repo/project/issues/I056.yaml) | M007 | Google Calendar is read with a read-only token | blocked | I044 |
| [I057](.ai/repo/project/issues/I057.yaml) | M007 | Slack is read with read-only scopes | blocked | I044 |

</details>
<!-- derived:end plan -->

## The documents

Every public document of this repository, and who it is for:

| Document | For |
| --- | --- |
| `README.md` (this file) | anyone: what SIG is, how it works, how to build, use and verify it |
| [AGENTS.md](AGENTS.md), [CLAUDE.md](CLAUDE.md), [GEMINI.md](GEMINI.md) | a worker, person or agent: the bootstrap into the rules under `.ai/` |
| [crates/README.md](crates/README.md) | the two crates |
| [e2e/README.md](e2e/README.md) | the Playwright suite that checks the page, locally and on production |
| [.ai/README.md](.ai/README.md) | the protocol of the AI layer |
| [.ai/repo/adrs/](.ai/repo/adrs/README.md) | the architecture decisions, indexed |
| [.ai/repo/features/](.ai/repo/features/README.md) | the product's features, indexed |
| [.ai/repo/ci/](.ai/repo/ci/README.md) | the CI model the gates come from |
| [.github/pull_request_template.md](.github/pull_request_template.md) | a pull request's checklist |

Nothing that the repository's data can give is typed by hand. A Markdown file opts in with a
region, `<!-- derived:begin <name> -->` up to `<!-- derived:end <name> -->`, and
[`scripts/readme.mjs`](scripts/readme.mjs) writes each region from the files it names in its
first line: the figures (Mermaid, which GitHub renders natively), the tables and the counts.
Above a hand-written table, `<!-- derived:names <set> -->` holds its first column to a set the
code gives: `mcp-tools` (the `tools/list` of `sig mcp`), `webmcp-tools` (`site/api/webmcp.json`)
and `api-files` (the paths of `site/api/openapi.json`). No clock and no network take part, so the
same tree always gives the same bytes.

```sh
just readme        # rewrite every stale region
just readme-check  # refuse a stale region or a table that misses a name (the gate readme)
node scripts/readme.mjs --self-test   # plant each defect in a temporary copy, see it refused
```

The pre-commit hook (`.githooks/pre-commit`, after `majordomus doctor`) runs the same check
whenever a commit stages Markdown or data a region reads (`node scripts/readme.mjs --sources`
lists them); a stale region is rewritten in the work tree and the commit refused until the file is
staged too. `scripts/readme.test.mjs` runs every line and branch of the generator (`just
site-check` requires 100 %).
