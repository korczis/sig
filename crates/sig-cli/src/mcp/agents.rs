//! The agent and prompt tools of `sig mcp`, over `sig agents` ([`crate::agents`]: the pool
//! and coordinations in `$SIG_HOME/agents/engine.json`, a coordination's tasks on the
//! Blackboard's WAL) and `sig prompts` ([`crate::prompts`]: the prompts under the
//! repository's `prompts/`). A coordination is posted as the server's subject (`--as`), on
//! the server's board unless one is named.

use super::tools::{board_name, object, shape, Refusal, Tool};
use super::Ctx;
use crate::agents::{self, Place};
use crate::prompts;
use serde_json::{json, Value};

fn board_prop() -> Value {
    json!({"type": "string", "minLength": 1,
           "description": "The board: letters, digits, '-' and '_' (default: the server's --board)."})
}

pub const TOOLS: &[Tool] = &[
    Tool {
        name: "agents_list",
        title: "Agents: the pool",
        description: "The registered agents (sig agents list): each agent's id, capabilities, \
            personality traits and status, the ids of the coordinations planned, and the \
            engine's metrics. Agents are registered with sig agents register.",
        input: || object(json!({}), &[]),
        output: || {
            shape(
                json!({"agents": {"type": "array"}, "coordinations": {"type": "array"},
                       "metrics": {"type": "object"}}),
                &["agents", "coordinations", "metrics"],
            )
        },
        read_only: true,
        destructive: false,
        open_world: false,
    },
    Tool {
        name: "agents_traits",
        title: "Agents: the trait catalogue",
        description: "The personality traits agents are composed of (sig agents traits): each \
            trait's name, category and description, optionally one category's.",
        input: || {
            object(
                json!({"category": {"type": "string", "minLength": 1,
                                    "description": "A trait category (cognitive, social, ...)."}}),
                &[],
            )
        },
        output: || shape(json!({}), &[]),
        read_only: true,
        destructive: false,
        open_world: false,
    },
    Tool {
        name: "agents_coordinate",
        title: "Agents: coordinate a task",
        description: "Plan a task over the registered agents (sig agents coordinate): the \
            strategy (given or chosen by the task's shape), the agents that fit its required \
            capabilities, and its work items posted as tasks on the Blackboard's WAL for the \
            agents to claim. No fitting agent is a refusal.",
        input: || {
            object(
                json!({
                    "task": {"type": "object", "description": "The task: {id, type, description?, required_capabilities?, subtasks?, ...}."},
                    "strategy": {"type": "string", "minLength": 1,
                                 "description": "sequential, parallel, pipeline, consensus, hierarchical, ..."},
                    "max_agents": {"type": "integer", "minimum": 1, "maximum": 100},
                    "board": board_prop(),
                }),
                &["task"],
            )
        },
        output: || {
            shape(
                json!({"coordination": {"type": "string"}, "strategy": {"type": "string"},
                       "agents": {"type": "array"}, "tasks": {"type": "array"},
                       "work": {"type": "array"}, "board": {"type": "string"}}),
                &[
                    "coordination",
                    "strategy",
                    "agents",
                    "tasks",
                    "work",
                    "board",
                ],
            )
        },
        read_only: false,
        destructive: false,
        open_world: false,
    },
    Tool {
        name: "agents_status",
        title: "Agents: a coordination's status",
        description: "A coordination's tasks as they stand on the board (sig agents status) \
            and the status they give it: pending, executing, completed or failed.",
        input: || {
            object(
                json!({"coordination": {"type": "string", "minLength": 1}, "board": board_prop()}),
                &["coordination"],
            )
        },
        output: || shape(json!({"status": {"type": "string"}}), &["status"]),
        read_only: false,
        destructive: false,
        open_world: false,
    },
    Tool {
        name: "prompts_list",
        title: "Prompts: the library",
        description: "The versioned prompts under prompts/<category>/ (sig prompts list): name, \
            category, description, tags, version, author, date and size, optionally one \
            category's, those matching a search term or carrying every tag named.",
        input: || {
            object(
                json!({
                    "category": {"type": "string", "minLength": 1},
                    "search": {"type": "string", "minLength": 1, "description": "In the name, description or a tag, case-insensitive."},
                    "tags": {"type": "array", "minItems": 1, "items": {"type": "string", "minLength": 1}},
                }),
                &[],
            )
        },
        output: || {
            shape(
                json!({"prompts": {"type": "array"}, "total_count": {"type": "integer"},
                       "categories": {"type": "object"}}),
                &["prompts", "total_count", "categories"],
            )
        },
        read_only: true,
        destructive: false,
        open_world: false,
    },
    Tool {
        name: "prompts_show",
        title: "Prompts: one prompt",
        description: "One prompt whole (sig prompts show): its metadata and content, by \
            <category>/<name> as prompts_list names it.",
        input: || {
            object(
                json!({"id": {"type": "string", "minLength": 3, "description": "<category>/<name>, e.g. agents/architect_agent.md."}}),
                &["id"],
            )
        },
        output: || {
            shape(
                json!({"prompt": {"type": "object"}, "content": {"type": "string"}}),
                &["prompt", "content"],
            )
        },
        read_only: true,
        destructive: false,
        open_world: false,
    },
];

/// `outcome: failed` from a host function is a refusal, without the outcome.
fn refuse_failed(v: Value) -> Result<Value, Refusal> {
    if v["outcome"] == json!("failed") {
        let mut e = v;
        e.as_object_mut().map(|o| o.remove("outcome"));
        return Err(Refusal(e));
    }
    Ok(v)
}

pub fn run(ctx: &Ctx, name: &str, a: &Value) -> Result<Value, Refusal> {
    let board = a["board"].as_str().unwrap_or(&ctx.board).to_string();
    board_name(&board)?;
    let at = Place {
        home: &ctx.home,
        share: &ctx.share,
        board: &board,
        subject: &ctx.subject,
    };
    let now = agents::now_ms();
    let dir = ctx.root.join("prompts");
    match name {
        "agents_list" => Ok(agents::list(&ctx.home)?),
        "agents_traits" => Ok(agents::traits(a["category"].as_str())?),
        "agents_coordinate" => refuse_failed(agents::coordinate(
            &at,
            a["task"].clone(),
            a["strategy"].as_str(),
            a["max_agents"].as_u64().map(|n| n as usize),
            now,
        )?),
        "agents_status" => Ok(agents::status(
            &at,
            a["coordination"].as_str().unwrap_or_default(),
            now,
        )?),
        "prompts_list" => {
            let found = prompts::discover(&dir, a["category"].as_str());
            let tags: Vec<&str> = a["tags"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(Value::as_str)
                .collect();
            let tags = (!tags.is_empty()).then(|| tags.join(","));
            let found = prompts::with_tags(
                prompts::search(found, a["search"].as_str()),
                tags.as_deref(),
            );
            Ok(json!({"prompts": found, "total_count": found.len(),
                      "categories": prompts::categories(&ctx.share)}))
        }
        "prompts_show" => {
            let id = a["id"].as_str().unwrap_or_default();
            Ok(prompts::show(&dir, id)?)
        }
        other => Err(format!("unknown tool {other}").into()),
    }
}
