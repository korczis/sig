//! The tools and resources of `sig mcp`: a table of descriptors (name, title, description,
//! input and output schema, hints) and one dispatcher. Each tool calls a Rust port; none
//! reads a file a caller names.

use super::{invalid_params, resource_not_found, schema, Ctx, RpcError};
use serde_json::{json, Value};
use sig_blackboard::doc::Filter;

/// A tool's descriptor: what `tools/list` announces and `tools/call` checks against.
pub struct Tool {
    pub name: &'static str,
    pub title: &'static str,
    pub description: &'static str,
    pub input: fn() -> Value,
    pub output: fn() -> Value,
    pub read_only: bool,
    /// It may replace or remove what is there (`bb_put` replaces a document with its id).
    pub destructive: bool,
    pub open_world: bool,
}

pub(crate) fn object(props: Value, required: &[&str]) -> Value {
    json!({"type": "object", "properties": props, "required": required,
           "additionalProperties": false})
}

/// An output schema: an object with these properties required, others allowed.
pub(crate) fn shape(props: Value, required: &[&str]) -> Value {
    json!({"type": "object", "properties": props, "required": required})
}

/// The three per-entity tools share their input: an id, one provider, a result cap.
macro_rules! entity_tool {
    ($name:literal, $title:literal, $description:literal) => {
        Tool {
            name: $name,
            title: $title,
            description: $description,
            input: || {
                object(
                    json!({
                        "id": {"type": "string", "minLength": 1, "description": "The entity's id at the provider."},
                        "provider": {"type": "string", "minLength": 1, "description": "A provider id (ares)."},
                        "max": {"type": "integer", "minimum": 1, "maximum": 100},
                    }),
                    &["id", "provider"],
                )
            },
            output: || shape(json!({}), &[]),
            read_only: true,
            destructive: false,
            open_world: true,
        }
    };
}

/// The Blackboard tools' common argument: the board (default: the server's `--board`).
fn board_prop() -> Value {
    json!({"type": "string", "minLength": 1,
           "description": "The board: letters, digits, '-' and '_' (default: the server's --board)."})
}

fn filters_prop() -> Value {
    json!({"type": "array", "items": {"type": "object"},
           "description": "Filters, each one key: {\"ns\": s}, {\"kind\": s}, {\"bb_id\": s}, \
               {\"tags_in\": [s]}, {\"index\": [key, value]}, {\"index_in\": [key, [values]]}."})
}

/// A stored Blackboard document: `SigWeb.Schemas.Blackboard.BbMessage` (id, bb_id, ns, kind,
/// meta with its revision and times, value), plus the sequence and insertion time the store
/// gave it (`EmitResponse`'s `seq` and `inserted_at`).
fn doc_schema() -> Value {
    let meta = shape(
        json!({"rev": {"type": "integer"}, "created_at": {"type": "integer"},
               "updated_at": {"type": "integer"}, "ttl": {"type": ["integer", "null"]},
               "tags": {"type": "array", "items": {"type": "string"}}}),
        &["rev", "created_at", "updated_at"],
    );
    shape(
        json!({"id": {"type": "string"}, "bb_id": {"type": "string"}, "ns": {"type": "string"},
               "kind": {"type": "string"}, "meta": meta, "value": {},
               "seq": {"type": "integer", "minimum": 1}, "inserted_at": {"type": "integer"}}),
        &[
            "id",
            "bb_id",
            "ns",
            "kind",
            "meta",
            "value",
            "seq",
            "inserted_at",
        ],
    )
}

/// `SigWeb.Schemas.Blackboard.MessagesResponse`: a page and where the next one starts.
fn page_schema() -> Value {
    shape(
        json!({"items": {"type": "array", "items": doc_schema()},
               "pagination": shape(
                   json!({"next_seq": {"type": "integer", "minimum": 1},
                          "total_count": {"type": "integer", "minimum": 0},
                          "has_more": {"type": "boolean"},
                          "limit": {"type": "integer", "minimum": 1, "maximum": 500}}),
                   &["next_seq", "total_count", "has_more", "limit"])}),
        &["items", "pagination"],
    )
}

pub const TOOLS: &[Tool] = &[
    Tool {
        name: "osint_providers",
        title: "OSINT providers",
        description: "The OSINT provider catalogue (share/osint/providers): id, name, country, \
            region, category, features, live, the operations each defines and the environment \
            variables it reads (names only). Filters: live, country (ISO code), feature, region, \
            category.",
        input: || {
            object(
                json!({
                    "live": {"type": "boolean", "description": "Only live (true) or stub (false) providers."},
                    "country": {"type": "string", "minLength": 2, "description": "Country code, case-insensitive (CZ)."},
                    "feature": {"type": "string", "minLength": 1, "description": "A feature the provider declares (entity_search)."},
                    "region": {"type": "string", "minLength": 1, "description": "A region (Central Europe)."},
                    "category": {"type": "string", "minLength": 1, "description": "A category (business_registry)."},
                }),
                &[],
            )
        },
        output: || {
            shape(
                json!({"count": {"type": "integer"}, "providers": {"type": "array"}}),
                &["count", "providers"],
            )
        },
        read_only: true,
        destructive: false,
        open_world: false,
    },
    Tool {
        name: "osint_normalize",
        title: "Classify an OSINT query",
        description: "Classify a query as the OSINT core does before it plans a search: \
            ico (with the IČO check digit judged), dic, email, url, phone, address, name or \
            empty, with the trimmed value and the region and IČO it names.",
        input: || {
            object(
                json!({"query": {"type": "string", "description": "The query (00177041, CZ00177041, a name)."}}),
                &["query"],
            )
        },
        output: || {
            shape(
                json!({"type": {"type": "string"}, "value": {"type": "string"}}),
                &["type", "value"],
            )
        },
        read_only: true,
        destructive: false,
        open_world: false,
    },
    Tool {
        name: "osint_search",
        title: "Search OSINT providers",
        description: "A coordinated search of public registries (sig osint search): every \
            live provider, or the ones named (a stub answers only when named, with no results), \
            in the strategy's phases, through retries, a rate limit and a cache. \
            Answers the merged, deduplicated results (each with __provider__), the metadata \
            (totals, successful and failed providers) and each provider's status, count and \
            error. Makes HTTP requests to the providers' public endpoints.",
        input: || {
            object(
                json!({
                    "query": {"type": "string", "minLength": 1, "description": "An IČO, DIČ or name."},
                    "providers": {"type": "array", "minItems": 1, "items": {"type": "string", "minLength": 1},
                                  "description": "Provider ids (default: every live provider)."},
                    "max": {"type": "integer", "minimum": 1, "maximum": 100, "description": "Results per provider."},
                    "timeout_ms": {"type": "integer", "minimum": 1, "maximum": 120000, "description": "Deadline of the whole search (default 30000)."},
                    "strategy": {"type": "string", "enum": ["all", "any", "primary_first", "prioritized"],
                                 "description": "all waits for every provider; any stops at the first with results; primary_first asks the primary providers first; prioritized goes by priority."},
                    "type": {"type": "string", "enum": ["all", "entity", "document", "relationship"],
                             "description": "The providers whose features fit (default all)."},
                    "dedup": {"type": "boolean", "description": "Merge duplicates (default true)."},
                }),
                &["query"],
            )
        },
        output: || {
            shape(
                json!({"query": {"type": "string"}, "results": {"type": "array"},
                       "metadata": {"type": "object"}, "providers": {"type": "object"}}),
                &["query", "results", "metadata", "providers"],
            )
        },
        read_only: true,
        destructive: false,
        open_world: true,
    },
    entity_tool!(
        "osint_entity",
        "OSINT entity",
        "One entity by its id (an IČO for ARES) from \
        one provider (sig osint entity): the first record the provider's entity operation \
        yields; not_found is a refusal."
    ),
    entity_tool!(
        "osint_relationships",
        "OSINT relationships",
        "An entity's relationships \
        from one provider (sig osint relationships): {provider, id, count, relationships}; a \
        provider without the operation answers none."
    ),
    entity_tool!(
        "osint_documents",
        "OSINT documents",
        "An entity's documents from one \
        provider (sig osint documents): {provider, id, count, documents}; a provider without \
        the operation answers none."
    ),
    Tool {
        name: "osint_report",
        title: "OSINT intelligence report",
        description: "The unified search's intelligence report (sig osint report): the input \
            (an IČO, a name, or {ico, name, ...}) searched over the providers that fit it, the \
            entities found with confidence, and on request their relationships, financial \
            and document sections. mode quick answers the first ten entities; investigate \
            includes every section.",
        input: || {
            object(
                json!({
                    "input": {"type": ["string", "object"], "description": "A query, or an object such as {\"ico\": \"00177041\"}."},
                    "mode": {"type": "string", "enum": ["default", "quick", "investigate"]},
                    "relationships": {"type": "boolean"},
                    "financial": {"type": "boolean"},
                    "documents": {"type": "boolean"},
                    "max": {"type": "integer", "minimum": 1, "maximum": 1000},
                    "timeout_ms": {"type": "integer", "minimum": 1, "maximum": 120000},
                }),
                &["input"],
            )
        },
        output: || shape(json!({"query": {}}), &["query"]),
        read_only: true,
        destructive: false,
        open_world: true,
    },
    Tool {
        name: "osint_health",
        title: "OSINT provider health",
        description: "The health of the named providers, or of all (sig osint health): a stub \
            at once, a live provider by a probe search within its timeout, all in parallel. \
            Answers {summary, providers}.",
        input: || {
            object(
                json!({"providers": {"type": "array", "minItems": 1,
                                     "items": {"type": "string", "minLength": 1}}}),
                &[],
            )
        },
        output: || {
            shape(
                json!({"summary": {"type": "object"}, "providers": {"type": "object"}}),
                &["summary", "providers"],
            )
        },
        read_only: true,
        destructive: false,
        open_world: true,
    },
    Tool {
        name: "osint_stats",
        title: "OSINT registry statistics",
        description: "The provider registry's statistics (sig osint stats): counts by \
            country, region, category, feature and liveness. No request is made.",
        input: || object(json!({}), &[]),
        output: || shape(json!({}), &[]),
        read_only: true,
        destructive: false,
        open_world: false,
    },
    Tool {
        name: "osint_validate",
        title: "Validate the OSINT providers",
        description: "Every provider file against the provider contract (sig osint validate): \
            errors, and with strict the warnings (a stale generated stub), outcome completed \
            or failed. A failed report is an answer, not a refusal.",
        input: || {
            object(
                json!({"provider": {"type": "string", "minLength": 1},
                       "strict": {"type": "boolean"}}),
                &[],
            )
        },
        output: || shape(json!({"outcome": {"type": "string"}}), &["outcome"]),
        read_only: true,
        destructive: false,
        open_world: false,
    },
    Tool {
        name: "port_status",
        title: "Port ledger",
        description: "The derived ledger of SIG's port from Elixir to Rust (sig port status, \
            schema sig.port.ledger/v1): totals, waves, areas and the check. With `area`, that \
            area's modules too; with `full`, every module and marker.",
        input: || {
            object(
                json!({
                    "area": {"type": "string", "minLength": 1, "description": "An area id of share/port/map.yaml (osint, api-live)."},
                    "full": {"type": "boolean", "description": "The whole ledger, modules and markers included."},
                }),
                &[],
            )
        },
        output: || {
            shape(
                json!({"schema": {"type": "string"}, "totals": {"type": "object"},
                       "waves": {"type": "array"}, "areas": {"type": "array"},
                       "check": {"type": "object"}}),
                &["schema", "totals", "waves", "areas", "check"],
            )
        },
        read_only: true,
        destructive: false,
        open_world: false,
    },
    Tool {
        name: "bb_put",
        title: "Blackboard: put a document",
        description: "Create or replace a document on the Blackboard (sig bb put; the port of \
            POST /api/blackboard/emit): the policy decides for the server's subject, the write \
            is appended to the board's hash-chained WAL in $SIG_HOME and fsynced. A document \
            needs `value`; id (generated when absent), bb_id (the topic), ns, kind, meta \
            (tags, ttl), indexes and refs are optional. Answers the stored document and its \
            WAL sequence; a policy denial or a corrupt WAL is a refusal.",
        input: || {
            object(
                json!({"doc": {"type": "object", "required": ["value"],
                               "description": "The document: {value, id?, bb_id?, ns?, kind?, meta?, indexes?, refs?}."},
                       "board": board_prop()}),
                &["doc"],
            )
        },
        output: || {
            shape(
                json!({"doc": doc_schema(), "wal_seq": {"type": "integer", "minimum": 1}}),
                &["doc", "wal_seq"],
            )
        },
        read_only: false,
        destructive: true,
        open_world: false,
    },
    Tool {
        name: "bb_get",
        title: "Blackboard: get a document",
        description: "One document by id (sig bb get), as the server's subject may read it; an \
            unknown or expired id is a not_found refusal.",
        input: || {
            object(
                json!({"id": {"type": "string", "minLength": 1}, "board": board_prop()}),
                &["id"],
            )
        },
        output: || shape(json!({"doc": doc_schema()}), &["doc"]),
        read_only: true,
        destructive: false,
        open_world: false,
    },
    Tool {
        name: "bb_list",
        title: "Blackboard: list documents",
        description: "One page of documents, oldest first (sig bb list; the port of GET \
            /api/blackboard/messages and /entries): ns and topic (bb_id) narrow it, `since` \
            starts after a sequence number, limit is at most 500 (default 100). Poll from \
            pagination.next_seq to follow a topic, as the SSE subscription did.",
        input: || {
            object(
                json!({
                    "ns": {"type": "string", "minLength": 1},
                    "topic": {"type": "string", "minLength": 1, "description": "The board topic (bb_id)."},
                    "kind": {"type": "string", "minLength": 1},
                    "filters": filters_prop(),
                    "since": {"type": "integer", "minimum": 0, "description": "Only documents with a greater seq."},
                    "limit": {"type": "integer", "minimum": 1, "maximum": 500},
                    "board": board_prop(),
                }),
                &[],
            )
        },
        output: page_schema,
        read_only: true,
        destructive: false,
        open_world: false,
    },
    Tool {
        name: "bb_search",
        title: "Blackboard: search documents",
        description: "Documents whose search text holds every term of the query, most \
            occurrences first (sig bb search), narrowed by filters.",
        input: || {
            object(
                json!({"query": {"type": "string", "minLength": 1}, "filters": filters_prop(),
                       "limit": {"type": "integer", "minimum": 1, "maximum": 500},
                       "board": board_prop()}),
                &["query"],
            )
        },
        output: || {
            shape(
                json!({"items": {"type": "array", "items": doc_schema()}}),
                &["items"],
            )
        },
        read_only: true,
        destructive: false,
        open_world: false,
    },
    Tool {
        name: "bb_verify",
        title: "Blackboard: verify the WAL",
        description: "The integrity of the board's WAL (sig bb verify): the hash chain, the \
            last sequence and head, and outcome ok or failed with the first broken lines. A \
            broken WAL is reported, not refused; `sig bb repair` keeps its good prefix.",
        input: || object(json!({"board": board_prop()}), &[]),
        output: || {
            shape(
                json!({"integrity": {"type": "object"}, "last_seq": {"type": "integer"},
                       "head": {"type": "string"}, "outcome": {"type": "string", "enum": ["ok", "failed"]}}),
                &["integrity", "last_seq", "head", "outcome"],
            )
        },
        read_only: true,
        destructive: false,
        open_world: false,
    },
    Tool {
        name: "bb_stats",
        title: "Blackboard: statistics",
        description: "The board's statistics (sig bb stats; the port of GET \
            /api/blackboard/health and /stats): documents, their bytes and average size, the \
            engine, documents and last sequence per ns:topic, and the WAL's last sequence and \
            head.",
        input: || object(json!({"board": board_prop()}), &[]),
        output: || {
            shape(
                json!({"docs": {"type": "integer", "minimum": 0},
                       "memory_bytes": {"type": "integer", "minimum": 0},
                       "avg_doc_bytes": {"type": "number", "minimum": 0},
                       "engine": {"type": "string"},
                       "topics": {"type": "object"},
                       "wal": shape(
                           json!({"last_seq": {"type": "integer"},
                                  "head": {"type": "string"}}),
                           &["last_seq", "head"])}),
                &[
                    "docs",
                    "memory_bytes",
                    "avg_doc_bytes",
                    "engine",
                    "topics",
                    "wal",
                ],
            )
        },
        read_only: true,
        destructive: false,
        open_world: false,
    },
    Tool {
        name: "dev_envrc",
        title: "Read an .envrc as data",
        description: "Classify the text of a direnv .envrc the caller passes (sig dev's reader, \
            the core's dev.envrc): per line an export (name, the kind of its value: literal, \
            reference, command or empty; secret-like names flagged), PATH_add, layout, use, \
            source_env, dotenv or opaque shell, with credential-provider references detected. \
            Never a value; nothing is executed and no file is read.",
        input: || {
            object(
                json!({"text": {"type": "string", "description": "The .envrc text."}}),
                &["text"],
            )
        },
        output: || {
            shape(
                json!({"lines": {"type": "array"}, "opaque": {"type": "integer"},
                       "confidence": {"type": "string"}, "review_required": {"type": "boolean"}}),
                &["lines", "opaque", "confidence", "review_required"],
            )
        },
        read_only: true,
        destructive: false,
        open_world: false,
    },
    Tool {
        name: "plan_verify",
        title: "Verify a plan order",
        description: "Accept an order of steps only if it is a permutation of the steps with \
            every dependency edge pointing forward (sig_core::plan, how SIG checks the order \
            AlgoGlyph's topological sort returns). Answers ok, or the first reason it is not.",
        input: || {
            object(
                json!({
                    "steps": {"type": "array", "items": object(
                        json!({"id": {"type": "string", "minLength": 1},
                               "requires": {"type": "array", "items": {"type": "string"}}}),
                        &["id"])},
                    "order": {"type": "array", "items": {"type": "integer", "minimum": 0},
                              "description": "Step indexes in the proposed order."},
                }),
                &["steps", "order"],
            )
        },
        output: || {
            shape(
                json!({"ok": {"type": "boolean"}, "error": {"type": "string"},
                       "edges": {"type": "array"}}),
                &["ok"],
            )
        },
        read_only: true,
        destructive: false,
        open_world: false,
    },
];

/// Every tool: this table's, then the LLM, chat, agent and prompt tools' own tables.
pub fn all() -> impl Iterator<Item = &'static Tool> {
    TOOLS
        .iter()
        .chain(super::llm::TOOLS)
        .chain(super::chat::TOOLS)
        .chain(super::agents::TOOLS)
}

/// `tools/list`.
pub fn list() -> Vec<Value> {
    all()
        .map(|t| {
            json!({
                "name": t.name,
                "title": t.title,
                "description": t.description,
                "inputSchema": (t.input)(),
                "outputSchema": (t.output)(),
                "annotations": {
                    "title": t.title,
                    "readOnlyHint": t.read_only,
                    "destructiveHint": t.destructive,
                    "idempotentHint": t.read_only,
                    "openWorldHint": t.open_world,
                },
            })
        })
        .collect()
}

/// A tool's failure that is not the caller's protocol error: shown to the model as a result.
pub struct Refusal(pub Value);

impl From<String> for Refusal {
    fn from(e: String) -> Refusal {
        Refusal(json!({"error": e}))
    }
}

fn redact(v: &Value) -> Value {
    sig_core::redact::value(v, std::env::var("HOME").ok().as_deref())
}

/// `tools/call`: an unknown tool or arguments that fail the input schema are `-32602`; the
/// tool's own answer is a result, `isError` when it refused.
pub fn call(ctx: &Ctx, params: &Value) -> Result<Value, RpcError> {
    let name = params["name"].as_str().unwrap_or_default();
    let tool = all()
        .find(|t| t.name == name)
        .ok_or_else(|| invalid_params(format!("unknown tool '{name}'")))?;
    let args = match params.get("arguments") {
        None | Some(Value::Null) => json!({}),
        Some(a) => a.clone(),
    };
    schema::check(&(tool.input)(), &args, "arguments").map_err(invalid_params)?;
    Ok(match run(ctx, name, &args) {
        Ok(v) => {
            let v = redact(&v);
            json!({"content": [{"type": "text", "text": v.to_string()}],
                   "structuredContent": v, "isError": false})
        }
        Err(Refusal(e)) => {
            json!({"content": [{"type": "text", "text": redact(&e).to_string()}],
                   "isError": true})
        }
    })
}

fn run(ctx: &Ctx, name: &str, a: &Value) -> Result<Value, Refusal> {
    match name {
        n if n.starts_with("osint_") => super::osint::run(ctx, n, a),
        n if n.starts_with("llm_") => super::llm::run(ctx, n, a),
        n if n.starts_with("chat_") => super::chat::run(ctx, n, a),
        n if n.starts_with("agents_") || n.starts_with("prompts_") => super::agents::run(ctx, n, a),
        "port_status" => port_status(ctx, a),
        "bb_put" | "bb_get" | "bb_list" | "bb_search" | "bb_verify" | "bb_stats" => {
            bb(ctx, name, a)
        }
        "dev_envrc" => {
            let spec = crate::dev::spec::load(&ctx.share, &ctx.home)?;
            let text = a["text"].as_str().unwrap_or_default();
            Ok(json!(sig_core::dev::parse_envrc(
                text,
                &spec.detectors(),
                &spec.secret_vars
            )))
        }
        "plan_verify" => {
            let steps: Vec<sig_core::plan::Step> = a["steps"]
                .as_array()
                .into_iter()
                .flatten()
                .map(|s| {
                    let requires = s["requires"].as_array().into_iter().flatten();
                    let requires = requires.filter_map(Value::as_str).map(String::from);
                    (
                        s["id"].as_str().unwrap_or_default().to_string(),
                        requires.collect(),
                    )
                })
                .collect();
            let order: Vec<usize> = a["order"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(Value::as_u64)
                .map(|n| n as usize)
                .collect();
            Ok(match sig_core::plan::edges(&steps) {
                Err(e) => json!({"ok": false, "error": e}),
                Ok(edges) => match sig_core::plan::verify(&order, steps.len(), &edges) {
                    Ok(()) => json!({"ok": true, "edges": edges}),
                    Err(e) => json!({"ok": false, "error": e, "edges": edges}),
                },
            })
        }
        other => Err(format!("unknown tool {other}").into()),
    }
}

/// A Blackboard tool through `sig bb`'s own path (WAL, lock, policy), as the server's subject.
///
/// `Blackboard.ApiService` and its contract `Blackboard.Api.Behaviour` were the service layer
/// between the Blackboard's HTTP controller and the board; here the tools are that layer:
///
/// - `emit_message` (ns, topic, payload, ttl, metadata kind/tags/actor) is `bb_put` with
///   `{ns, bb_id, value, kind, meta: {tags, ttl}}`; its answer's `doc` holds the id, ns, topic
///   (`bb_id`), `seq` and `inserted_at` (`ttl` is absolute, Unix seconds).
/// - `query_messages` (since_seq, a limit of at most 500, default 100) is `bb_list` with `ns`,
///   `topic`, `since` and `limit`; `list_entries` (the latest across every topic) is `bb_list`
///   without filters.
/// - `prepare_subscription` is `bb_list` polled from `pagination.next_seq`: stdio holds no
///   PubSub topic, so its ns/topic format check (a PubSub topic name) has nothing to guard.
/// - `get_health_info` is `bb_verify` (the WAL's integrity, last sequence and head) with
///   `bb_stats`; `get_statistics` (documents, bytes, engine, per-topic count and last
///   sequence, average size) is `bb_stats`. The throughput and latency it returned were
///   constant 0.0 placeholders and are not carried.
/// - The error codes: `invalid_params` is JSON-RPC `-32602` from the input schema, before
///   anything runs; `emit_failed`, `query_failed` and `internal_error` are a result with
///   `isError: true` and `{"error": ...}` (a policy denial, a corrupt WAL, an unknown filter).
///
/// The output schemas are `SigWeb.Schemas.Blackboard`'s: `BbMessage` the stored document,
/// `EmitRequest` and `EmitResponse` `bb_put`'s input and answer, `MessagesResponse` `bb_list`'s
/// page, `HealthResponse` and `StatsResponse` `bb_verify` and `bb_stats`, `ErrorResponse` the
/// refusal.
///
/// The telemetry spans and audit log lines the contract asked for are the WAL itself: every
/// write is a hash-chained record (`sig bb tail`, `bb_verify`).
///
/// port: Blackboard.ApiService, Blackboard.Api.Behaviour
/// port: SigWeb.Schemas.Blackboard, SigWeb.Schemas.Blackboard.BbMessage
/// port: SigWeb.Schemas.Blackboard.EmitRequest, SigWeb.Schemas.Blackboard.EmitResponse
/// port: SigWeb.Schemas.Blackboard.MessagesResponse, SigWeb.Schemas.Blackboard.ErrorResponse
/// port: SigWeb.Schemas.Blackboard.HealthResponse, SigWeb.Schemas.Blackboard.StatsResponse
fn bb(ctx: &Ctx, name: &str, a: &Value) -> Result<Value, Refusal> {
    let cmd = name.trim_start_matches("bb_");
    let operand = match cmd {
        "put" => vec![a["doc"].to_string()],
        "get" => vec![str(a, "id")],
        "search" => vec![str(a, "query")],
        _ => vec![],
    };
    let mut args = crate::bb::Args::new(cmd, &operand);
    args.subject = ctx.subject.clone();
    args.board = a["board"].as_str().unwrap_or(&ctx.board).to_string();
    let mut filters = a["filters"].as_array().cloned().unwrap_or_default();
    for (k, key) in [("ns", "ns"), ("topic", "bb_id"), ("kind", "kind")] {
        if let Some(v) = a[k].as_str() {
            filters.push(json!({key: v}));
        }
    }
    for f in &filters {
        // the store ignores a filter it does not know; a caller is told instead
        if matches!(Filter::parse(f), Filter::Unknown) {
            return Err(format!("unknown_filter: {f}").into());
        }
    }
    args.filters = Filter::parse_all(Some(&Value::Array(filters)));
    args.since = a["since"].as_u64();
    args.limit = a["limit"].as_u64().map(|n| n as usize);
    let v = crate::bb::exec(&ctx.home, &ctx.share, &args)?.unwrap_or(Value::Null);
    if v["outcome"] == json!("failed") && cmd != "verify" {
        let mut e = v;
        e.as_object_mut().map(|o| o.remove("outcome"));
        return Err(Refusal(e));
    }
    Ok(v)
}

fn api_openapi(ctx: &Ctx) -> Result<Value, Refusal> {
    let registry = crate::osint::load(&ctx.share.join("osint/providers"))?;
    let ledger = json!({});
    Ok(crate::api::openapi(&crate::api::Inputs {
        registry: &registry,
        ledger: &ledger,
        revision: "unknown",
        base: "/sig/",
    }))
}

fn str(a: &Value, k: &str) -> String {
    a[k].as_str().unwrap_or_default().to_string()
}

fn port_status(ctx: &Ctx, a: &Value) -> Result<Value, Refusal> {
    let ledger = crate::port::status(&ctx.root, &ctx.root.join("share/port/map.yaml"))?;
    let mut v = serde_json::to_value(&ledger).map_err(|e| e.to_string())?;
    if a["full"] == json!(true) {
        return Ok(v);
    }
    let modules = v["modules"].take();
    let o = v.as_object_mut().unwrap();
    o.remove("markers");
    o.remove("modules");
    if let Some(area) = a["area"].as_str() {
        if !v["areas"]
            .as_array()
            .is_some_and(|l| l.iter().any(|x| x["id"] == json!(area)))
        {
            return Err(format!("unknown area: {area}").into());
        }
        let rows: Vec<Value> = modules
            .as_array()
            .into_iter()
            .flatten()
            .filter(|m| m["area"] == json!(area))
            .cloned()
            .collect();
        v["modules"] = json!(rows);
    }
    Ok(v)
}

/// The resources: data a client reads whole.
const RESOURCES: &[(&str, &str, &str)] = &[
    (
        "sig://osint/providers",
        "OSINT provider catalogue",
        "Every provider of share/osint/providers, as osint_providers lists them.",
    ),
    (
        "sig://api/openapi.json",
        "Static JSON API (OpenAPI 3.1)",
        "The OpenAPI document of the JSON API the Pages site serves (sig api build).",
    ),
    (
        "sig://port/ledger",
        "Port ledger",
        "The whole derived Elixir-to-Rust port ledger (sig.port.ledger/v1).",
    ),
];

/// `resources/list`.
pub fn resources() -> Vec<Value> {
    RESOURCES
        .iter()
        .map(|(uri, name, description)| {
            json!({"uri": uri, "name": name, "title": name, "description": description,
                   "mimeType": "application/json"})
        })
        .collect()
}

/// `resources/read`.
pub fn read_resource(ctx: &Ctx, params: &Value) -> Result<Value, RpcError> {
    let uri = params["uri"]
        .as_str()
        .ok_or_else(|| invalid_params("resources/read needs a uri".into()))?;
    let body = match uri {
        "sig://osint/providers" => run(ctx, "osint_providers", &json!({})),
        "sig://port/ledger" => run(ctx, "port_status", &json!({"full": true})),
        "sig://api/openapi.json" => api_openapi(ctx),
        _ => return Err(resource_not_found(uri)),
    }
    .map_err(|Refusal(e)| (-32603, "resource failed".to_string(), e))?;
    Ok(
        json!({"contents": [{"uri": uri, "mimeType": "application/json",
        "text": redact(&body).to_string()}]}),
    )
}

/// A board name, as `sig bb` accepts it: letters, digits, `-` and `_`.
pub fn board_name(name: &str) -> Result<(), String> {
    if !name.is_empty()
        && name
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
    {
        Ok(())
    } else {
        Err("--board: letters, digits, '-' and '_' only".into())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_schema_uses_only_the_checked_subset() {
        let mut names = std::collections::BTreeSet::new();
        for t in all() {
            assert!(names.insert(t.name), "duplicate tool {}", t.name);
            let mut bad = vec![];
            schema::unsupported(&(t.input)(), t.name, &mut bad);
            assert!(bad.is_empty(), "{bad:?}");
            assert_eq!((t.input)()["type"], "object");
            assert_eq!((t.output)()["type"], "object");
            schema::unsupported(&(t.output)(), t.name, &mut bad);
            assert!(bad.is_empty(), "{bad:?}");
        }
    }

    /// Every Blackboard tool's answer conforms to its output schema, the schemas that take the
    /// place of `SigWeb.Schemas.Blackboard` (an empty board and one with documents).
    #[test]
    fn the_blackboard_answers_conform_to_their_output_schemas() {
        let tmp = tempfile::tempdir().unwrap();
        let repo = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
        let ctx = Ctx {
            home: tmp.path().to_path_buf(),
            share: repo.join("share"),
            root: repo.clone(),
            subject: "owner".into(),
            board: "default".into(),
        };
        let conforms = |name: &str, args: Value| -> Value {
            let reply = call(&ctx, &json!({"name": name, "arguments": args})).unwrap();
            assert_eq!(reply["isError"], false, "{name}: {reply}");
            let v = reply["structuredContent"].clone();
            let tool = TOOLS.iter().find(|t| t.name == name).unwrap();
            schema::check(&(tool.output)(), &v, name).unwrap_or_else(|e| panic!("{e}: {v}"));
            v
        };
        let empty = conforms("bb_stats", json!({}));
        assert_eq!(
            (empty["docs"].as_u64(), empty["avg_doc_bytes"].as_f64()),
            (Some(0), Some(0.0))
        );
        assert_eq!(empty["topics"], json!({}));
        conforms("bb_list", json!({}));
        let doc = json!({"id": "m1", "ns": "agents", "bb_id": "coordination",
                         "kind": "api_message", "meta": {"tags": ["api"]},
                         "value": {"text": "hello"}});
        conforms("bb_put", json!({"doc": doc}));
        conforms("bb_get", json!({"id": "m1"}));
        conforms("bb_list", json!({"ns": "agents", "topic": "coordination"}));
        conforms("bb_search", json!({"query": "hello"}));
        conforms("bb_verify", json!({}));
        let stats = conforms("bb_stats", json!({}));
        assert_eq!(
            stats["topics"]["agents:coordination"],
            json!({"count": 1, "last_seq": 1})
        );
    }
}
