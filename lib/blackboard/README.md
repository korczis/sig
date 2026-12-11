# 📝 Blackboard Subsystem

The **Blackboard subsystem** is the _communication backbone_ of the Prismatic framework.
It provides a **shared knowledge space** where multiple agents, societies, and services can publish, subscribe, and coordinate using predictable, composable, and fault-tolerant primitives.

## Architecture Decision Record (ADR) Foundation

This subsystem implements the blackboard architecture established in:

- [`ADR-0001`](../../docs/adrs/adr-0001-core-system-instructions.md) — Core System Instructions (Elixir-first, rich @moduledoc, no fabrication)
- [`ADR-0002`](../../docs/adrs/adr-0002-project-instructions-and-workflow.md) — Project Instructions & Workflow (alpine-climbing, traceability)
- [`ADR-0010`](../../docs/adrs/adr-0010-blackboard-system-architecture.md) — **Blackboard System Architecture** (comprehensive multi-agent communication backbone)

**Integration with Other Systems**:

- **Traits/Modalities**: Blackboard stores cognitive state following [`ADR-0003`](../../docs/adrs/adr-0003-traits-vs-modalities.md) hybrid design
- **Replay & Scoring**: All blackboard events feed into [`ADR-0004`](../../docs/adrs/adr-0004-replay-and-scoring-engine.md) replay system
- **LLM Client**: Agent communication uses [`ADR-0005`](../../docs/adrs/adr-0005-llm-client-architecture.md) unified client

---

## 📋 Overview

The Blackboard enables:

- **Multi-Agent Coordination**: shared knowledge space for AI agents, human operators, and system components
- **Hierarchical Addressing**: predictable `/blackboards/{id}/messages/{id}` URI scheme
- **Event-Driven Architecture**: real-time pub/sub notifications with pattern matching
- **Persistent Storage**: ETS (ephemeral), Mnesia (durable), and Nebulex (cached) backends
- **Protocol-Based Design**: extensible contracts for identity, encoding, search, and access control
- **Fault Tolerance**: OTP supervision with self-healing and graceful degradation
- **External Integration**: automatic relay to Meilisearch (search) and KuzuDB (graph reasoning)

---

## Storage as built (ADR-0058)

One working path: the `Blackboard` facade, `Blackboard.Core.Ets` (the `Blackboard.Api`
implementation), `Blackboard.Storage.Ets` (the `Blackboard.Storage` behaviour),
`Blackboard.Wal.Memory` and PubSub on `Sig.PubSub`. Nothing is durable: the stores are ETS
tables, and the WAL table belongs to `Blackboard.Server`, so it survives the processes that
write to it. `Blackboard.Storage.Ets` holds two stores:

- **Documents** (`post_message/3`, `get_message/2`, `find_messages/2`): each document keeps
  its `id`, `kind`, `ns`, `bb_id`, tags and indexes, plus a `seq` per `{ns, bb_id}` and an
  `inserted_at` in milliseconds. `find_messages/2` returns a list (or `{:error, code, ctx}`)
  filtered by `ns`, `kind`, `bb_id`, `tags_in`, `index`/`index_in` and `since_seq`, oldest
  first: the first `limit` after `since_seq`, otherwise the latest `limit`.
- **Message log** (`emit/1`, `fetch/3`): per-topic sequenced messages with a hot cache, used
  by `Sig.Blackboard`'s keyed values.

`ttl` (an absolute expiry) hides an expired document from reads; garbage collection removes
expired documents and log messages, from the log and the hot cache, every minute or on
`Blackboard.Storage.Ets.collect_garbage/0`, and reports `[:blackboard, :gc, :stop]`.

The REST API (`/api/blackboard/*`, `Blackboard.ApiService`) pages documents with
`since_seq`, `limit`, `next_seq`, `total_count` and `has_more`, derives per-topic `stats`
(`"ns:topic" => %{count, last_seq}`) from the stored documents, and serves values that JSON
cannot carry (PIDs, tuples, ...) through `SigWeb.JSONSafe`.

## 🏗️ Architecture

The Blackboard follows the **classic blackboard pattern**, modernized for Elixir/OTP:

- **Layered Architecture**: Core orchestration, storage adapters, protocol contracts
- **Behavior Contracts**: standardized `Blackboard` behavior for CRUD operations
- **Protocol System**: extensible contracts for identity, encoding, policy, search, projection, rendering
- **Storage Backends**: the `Blackboard.Storage` behaviour; ETS is the only implementation
- **Event Distribution**: Phoenix.PubSub with WAL-guaranteed durability
- **Envelope Pattern**: all messages wrapped in `Blackboard.Envelope` with metadata
- **Supervision Strategy**: OTP fault tolerance with graceful recovery and restart policies

**Addressing Scheme:**

```
/blackboards/{BLACKBOARD_ID}/messages/{MESSAGE_ID}
```

This hierarchical addressing enables:

- **Predictable CRUD operations** and GraphQL/REST API endpoints
- **Namespace isolation** between blackboard instances
- **Access control patterns** with hierarchical permissions
- **Subscription filtering** by blackboard or message patterns

---

## 📜 Core Architecture

### Behavior Contracts

- `Blackboard` – main behavior contract defining CRUD operations and subscription management
- `Blackboard.Core` – orchestration behavior for adapter composition and lifecycle management

### Protocol System

- `Blackboard.Identifiable` – predictable identifier generation and validation
- `Blackboard.Encodable` – canonical serialization and deserialization contracts
- `Blackboard.Projectable` – GraphQL/REST API projection and field selection
- `Blackboard.Searchable` – indexing metadata and query optimization hints
- `Blackboard.Renderable` – UI visualization and debug representation
- `Blackboard.Policy` – fine-grained access control and permission enforcement

### Implementation Modules

- `Blackboard.Api` – public façade implementing the Blackboard behavior
- `Blackboard.Wal` – write-ahead logging for durability guarantees
- `Blackboard.Storage` – the storage behaviour; `Blackboard.Storage.Ets` implements it
- `Blackboard.Bus` – Phoenix.PubSub integration and event distribution
- `Blackboard.Sink` – external system connectors (Meilisearch, KuzuDB)
- `Blackboard.Schema` – schema validation and version management
- `Blackboard.Envelope` – message wrapper with metadata and routing information

---

## 🔌 Message Envelope System

All blackboard entries are wrapped in `Blackboard.Envelope` structures:

```elixir
%Blackboard.Envelope{
  id: message_id,
  blackboard_id: blackboard_id,
  meta: %{
    schema: "agent_state",
    version: "1.0",
    revision: 1,
    created_at: DateTime.utc_now(),
    updated_at: DateTime.utc_now()
  },
  value: actual_payload
}
```

This envelope pattern ensures:

- **Consistent metadata** across all blackboard messages
- **Version tracking** and schema evolution support
- **Audit trails** with creation and modification timestamps
- **Routing information** for distributed coordination
- **Type safety** through schema validation

---

## ✅ Integration Requirements

For agent and system integration, implementations must:

- [ ] **Behavior Compliance**: Implement `Blackboard` behavior for storage backends
- [ ] **Protocol Support**: Use protocol contracts (`Identifiable`, `Encodable`, etc.) for type safety
- [ ] **Envelope Pattern**: Wrap all data in `Blackboard.Envelope` structures with proper metadata
- [ ] **Event Broadcasting**: Emit PubSub events for all mutations (create, update, delete)
- [ ] **Error Handling**: Provide comprehensive error types and graceful failure modes
- [ ] **Telemetry Integration**: Emit standardized telemetry events for observability
- [ ] **Documentation Standards**: Rich @moduledoc and @doc for LLM agent compatibility
- [ ] **Access Control**: Implement policy-based permissions for sensitive operations
- [ ] **External Sinks**: Support relay to Meilisearch (search) and KuzuDB (graph reasoning)
- [ ] **Testing Coverage**: Property-based tests for idempotence, determinism, and encoding roundtrips

---

## 🎯 Implementation Status

### Phase 1: Foundation (Completed ✅)

- [x] **Behavior Contracts**: Core `Blackboard` and `Blackboard.Core` behaviors defined
- [x] **Protocol System**: All protocol contracts implemented (`Identifiable`, `Encodable`, etc.)
- [x] **Envelope Pattern**: Message wrapping with metadata and routing information
- [x] **ETS Backend**: High-performance in-memory storage for ephemeral data

### Phase 2: Enhanced Persistence (In Progress 🔄)

- [ ] **Mnesia Integration**: Distributed persistent storage backend
- [ ] **WAL Implementation**: Write-ahead logging for consistency guarantees
- [ ] **Advanced Subscriptions**: Pattern matching and filtered event delivery
- [ ] **Policy Framework**: Role-based access control and permission enforcement

### Phase 3: Distributed Coordination (Planned ⏳)

- [ ] **Multi-Node Clustering**: Cross-node blackboard synchronization
- [ ] **Consensus Mechanisms**: Distributed state coordination and conflict resolution
- [ ] **Advanced Query DSL**: Sophisticated pattern matching and content queries
- [ ] **Performance Optimization**: Caching layers and query optimization

### Phase 4: Advanced Integration (Future 🔮)

- [ ] **LiveView Dashboard**: Real-time blackboard visualization and monitoring
- [ ] **External Sinks**: Meilisearch indexing and KuzuDB graph integration
- [ ] **Replay Integration**: Scenario recording and playback capabilities
- [ ] **AI Enhancement**: Semantic search and intelligent content classification

---

## 🔗 Related Documentation

### Architecture Decision Records

- [`ADR-0010: Blackboard System Architecture`](../../docs/adrs/adr-0010-blackboard-system-architecture.md) – Comprehensive architectural specification
- [`ADR-0001: Core System Instructions`](../../docs/adrs/adr-0001-core-system-instructions.md) – Foundational development constraints
- [`ADR-0002: Project Instructions & Workflow`](../../docs/adrs/adr-0002-project-instructions-and-workflow.md) – Alpine-climbing methodology

### Implementation Documentation

- [Agent System](../sig/agents/README.md) – Agent-blackboard integration patterns
- [Phoenix PubSub](../sig_web/README.md) – Web layer event distribution
- [Multi-Agent Coordination](../../AGENTS.md#blackboard-communication-system) – Agent development guidelines

### Development Resources

- [MVP Status](../../MVP.md) – Project status and priorities
- [Development Tooling](../mix/README.md) – Mix tasks and utilities
- [Architecture Overview](../../README.md) – System-wide architectural summary

---

## 🎯 Usage Examples

### Basic Agent Integration

```elixir
# Subscribe to blackboard events
Blackboard.subscribe("agent_coordination")

# Publish agent state
{:ok, envelope} = Blackboard.put_message(
  "agent_coordination",
  %Blackboard.Envelope{
    id: "agent_#{agent_id}_state",
    blackboard_id: "agent_coordination",
    meta: %{schema: "agent_state", version: "1.0"},
    value: %{status: :active, task: current_task}
  }
)

# Query messages with pattern
{:ok, messages} = Blackboard.list_messages(
  "agent_coordination",
  pattern: %{meta: %{schema: "agent_state"}}
)
```

### Keyed values

```elixir
# One value per key in the "sig:blackboard" namespace; the latest post wins
:ok = Blackboard.write("lab:42", %{status: :active})
{:ok, %{status: :active}} = Blackboard.read("lab:42")
:ok = Blackboard.delete("lab:42")
{:error, :not_found} = Blackboard.read("lab:42")
```

`Blackboard.write/2`, `read/1` and `delete/1` delegate to `Sig.Blackboard.post/2`, `read/1` and
`delete/1`, over the application's ETS store (`Blackboard.Storage.Ets`).

### `Blackboard.EnhancedServer`

A circuit-breaking wrapper with health checks, metrics, backups and fault injection. It is not
in the application's supervision tree (nothing calls it yet); start it with
`{Blackboard.EnhancedServer, opts}`, where `:storage` names the storage adapter (default
`Blackboard.Storage.Ets`) and `:memory_pressure_threshold` the share of memory above which a
memory check collects garbage (default 0.8). Backup restore and auto-recovery are not
implemented yet and report `{:error, :not_implemented}`.

### Multi-Agent Coordination

```elixir
# Agents can coordinate through shared blackboards
defmodule CoordinationAgent do
  def handle_blackboard_event(%{type: :message_created, payload: envelope}, state) do
    case envelope.meta.schema do
      "task_assignment" -> handle_task_assignment(envelope, state)
      "coordination_request" -> handle_coordination_request(envelope, state)
      _ -> {:noreply, state}
    end
  end
end
```

---

_The Blackboard subsystem is the **communication backbone** of Sig — enabling sophisticated multi-agent coordination through shared knowledge spaces with predictable addressing, fault-tolerant persistence, and real-time event distribution._
