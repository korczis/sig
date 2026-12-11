# sig-agents

SIG's agents, ported from the Elixir `Sig.Agents.*`, `Sig.Traits.Engine` and `Sig.Chat`
modules (ADR-0003, ADR-0005, ADR-0023). Pure: no I/O, no clock, no randomness. The caller
gives the time and the ids, the LLM is reached through [sig-llm](../sig-llm/README.md)'s host
trait, and tasks live on [sig-blackboard](../sig-blackboard/README.md). The same requests give
the same answers natively, in wasm32 (sig-core's `agents.*` operations) and in the tests.

## What it holds

| Module | Ported from | What it does |
| --- | --- | --- |
| `traits` | `Sig.Traits.Engine` | the trait catalogue (68 traits in 14 categories, defaults, experiences, interactions, emergent patterns, behaviours) and an agent's profile: tabula rasa, evolution by experience (clamped to [0, 1], newest 100 kept), validated sets, categories, emergent behaviours |
| `registry` | `Sig.Agents.Registry` | agents by id, each composed of capabilities and trait values, with status, current tasks and performance history; templates that compose an agent from traits |
| `engine` | `Sig.Agents.CoordinationEngine` | requirements (capabilities by type and keyword, complexity, duration, resources), agent selection (a task that names agents is assigned exactly those, each registered and available, else `Agents not registered with the coordination engine: <ids>`; otherwise suitability 0.5 capability + 0.3 personality + 0.2 performance above 0.3, best first, at most 5), plans by strategy (hierarchical, specialist, consensus, swarm, pipeline), announcements, conflicts escalated to a human, metrics |
| `lifecycle` | the engine's Blackboard posts | a coordination's tasks on the Blackboard: assigned, claimed by their agent, done or failed; a pipeline's next stage waits for the previous one; the coordination's status derived from its tasks; every write under the board's policy and in its WAL |
| `chat` | `Sig.Chat`, `Sig.Chat.Server` | channels (defaults, joins), messages and their types, direct messages, presence tied to a session, the LLM that answers in its channels (`#claude` Anthropic, `#chatgpt` OpenAI, `#ollama`, `#lm-studio`) and its apology on failure; the agents' channel interface |
| `prompts` | `Sig.Agents.PromptLibrary` | the agent prompt library: prompts per agent type and OSINT role, investigation scenarios, coordination patterns (unknown ones get the defaults), the contextual prompt an agent gets in its scenario and pattern, search and analysis prompts filled from the context, and the prompt quality checks (length, clarity, specificity, actionability) |
| `ops` | (JSON surface) | `agents.contract`, `agents.traits`, `agents.templates`, `agents.profile`, `agents.requirements`, `agents.assign`, `agents.announce`, `agents.run`, `agents.chat`, `agents.prompt`, `agents.prompt_quality` |

Traits are the composition unit: an agent template (`share/agents/agents.yaml`) is a set of
capabilities and trait values; the coordination engine reads traits (`leadership` chooses a
hierarchical leader, `efficiency`, `analytical_rigor`, `systematic_thinking` + `persistence`,
`strategic_thinking` + `leadership` fit simple to very complex tasks).

Behaviour as data, under `share/agents/`:

- `traits.yaml`: the catalogue, extracted from the Elixir module.
- `coordination.yaml`: the engine's vocabulary (capabilities, keywords, complexity bands,
  durations, resources, priorities, responsibilities, approach options, handoff criteria,
  escalation rules, channels).
- `agents.yaml`: agent templates (analyst, researcher, coordinator, designer, engineer).
- `chat.yaml`: default channels, the backend per channel, the LLM request and the prompts.
- `prompt_library.yaml`: the prompt library, extracted from the Elixir module's attributes.

## Deliberate divergences

- A task without subtasks is planned with its description as its one subtask (the Elixir
  engine passed the whole task map and could not render it in a message).
- Announcements carry no emoji; `coordinations_started` and `coordinations_completed` count.
- A process tied to an agent's presence is a session id.
- The prompt library's context hash is SHA-256 over canonical JSON (16 upper-case hex
  digits), not over the Erlang term.

## Tests

`tests/parity.rs` ports the coordination engine's tests (named agents are assigned exactly;
an unknown one is refused with its id), the chat's and its regression tests, the trait
engine's semantics and the lifecycle under the repository's Blackboard policy, with the
chat's LLM answering through a recording host. No test touches a network. The wasm32 build
answers the same `agents.*` cases in Node (`scripts/wasm-check.mjs`).

`tests/prompt_library.rs` compares 18 prompt library answers with
`fixtures/prompt_library.golden.json`, recorded by running the Elixir module itself on the
same inputs (`elixir` with `Code.require_file`), minus the clock and the context hash.

The `sig agents` command (crates/sig-cli) runs the engine and the lifecycle with the host's
effects: the pool and coordinations in `$SIG_HOME/agents/engine.json`, the tasks on the
Blackboard WAL.
