defmodule Blackboard.Core do
  @moduledoc """
  Blackboard Orchestration Behaviour & Wiring Contract (ADR-0007)

  ## Purpose & Scope
  `Blackboard.Core` defines the **composition and orchestration contract** for a
  production façade that implements the **`Blackboard.Api` behaviour** using the
  configured adapters (WAL, Storage, Bus, Schema, Policy, Cache, and Sinks).

  This module is a **behaviour (interface)** — it contains no business logic. It
  standardizes how an implementation wires dependencies, enforces sequencing
  (WAL → Storage → Bus), applies Policy, and exposes lifecycle hooks. Any concrete
  Core module MUST also declare `@behaviour Blackboard.Api` and implement that API
  using the dependencies returned by this behaviour.

  ## Why separate from `Blackboard.Api`?
  * `Blackboard.Api` specifies **what** the public façade must do.
  * `Blackboard.Core` specifies **how** the façade is **wired** and **managed** —
    i.e., which adapters are used, how lifecycle and replay/snapshot hydration are
    coordinated, and how sinks are driven.

  ## Composition Model
  A Core implementation is expected to:
  * Resolve and hold **adapter modules** (WAL, Storage, Bus, Schema, Policy, Cache).
  * Provide **lifecycle** hooks (`init/1`, `hydrate/2`, `shutdown/1`).
  * Expose **replay/snapshot** orchestration (`rebuild!/2`).
  * Provide **sink management** (list/enable/disable) without knowing sink internals.

  ## Telemetry (SHOULD emit)
  * `[:bb, :core, :init]` — duration_ms, tags: engine
  * `[:bb, :core, :hydrate]` — duration_ms, tags: snapshot?, from_seq
  * `[:bb, :core, :rebuild]` — counts, duration_ms

  ## LLM Notes
  * Treat this as the **DI contract**; keep adapters and orchestration pure/config-driven.
  * Core implementations MUST be restart-safe and idempotent on `init/1` and `hydrate/2`.
  """

  alias Blackboard.Types

  @typedoc "Adapter modules required by a Core implementation."
  @type adapters :: %{
          required(:wal) => module(),
          required(:storage) => module(),
          required(:bus) => module(),
          required(:schema) => module(),
          optional(:policy) => module() | nil,
          optional(:cache) => module() | nil
        }

  @typedoc "Sink registry entry identifying a sink module and label."
  @type sink_entry :: %{
          required(:name) => String.t(),
          required(:module) => module(),
          optional(:labels) => map(),
          optional(:enabled?) => boolean()
        }

  @typedoc "Opaque state returned by a Core implementation."
  @type state :: term()

  @typedoc "Initialization options for Core orchestration."
  @type init_opts :: %{
          required(:adapters) => adapters(),
          optional(:sinks) => [sink_entry()],
          optional(:hydrate) =>
            :auto
            | :skip
            | %{optional(:snapshot) => term(), optional(:from_seq) => non_neg_integer()},
          optional(:labels) => map()
        }

  @typedoc "Hydration options for snapshot + WAL catch-up."
  @type hydrate_opts :: %{
          optional(:snapshot) => term(),
          optional(:from_seq) => non_neg_integer(),
          optional(:timeout_ms) => pos_integer()
        }

  @typedoc "Rebuild result stats."
  @type rebuild_stats :: %{
          required(:applied) => non_neg_integer(),
          required(:duration_ms) => non_neg_integer(),
          optional(:from_seq) => non_neg_integer(),
          optional(:to_seq) => non_neg_integer()
        }

  @typedoc "Runtime description for observability."
  @type description :: %{
          required(:engine) => String.t(),
          required(:adapters) => adapters(),
          optional(:sinks) => [sink_entry()],
          optional(:labels) => map()
        }

  @doc """
  Initialize the Core orchestration with adapter modules and optional sinks.
  MUST be idempotent — calling with the same configuration should be safe.

  **Returns:** `{:ok, state}` | `{:error, code, ctx}`.
  """
  @callback init(init_opts()) ::
              {:ok, state()} | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Return the set of adapter modules used by this Core instance.
  """
  @callback adapters(state()) :: adapters()

  @doc """
  Perform **snapshot hydration** and **WAL catch-up** to materialize the storage to a
  consistent point. MUST be safe to invoke multiple times and resume if interrupted.

  **Returns:** `{:ok, %{from: wal_seq, to: wal_seq}} | {:error, code, ctx}`.
  """
  @callback hydrate(state(), hydrate_opts()) ::
              {:ok, %{from: non_neg_integer(), to: non_neg_integer()}}
              | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Run a full **rebuild** of storage from scratch (drop → snapshot apply → WAL replay).
  Suitable for disaster recovery or corruption remediation.
  """
  @callback rebuild!(state(), hydrate_opts()) ::
              {:ok, rebuild_stats()} | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  List registered sink entries with enablement flags and labels.
  """
  @callback list_sinks(state()) :: [sink_entry()]

  @doc """
  Enable a sink by name. Implementations SHOULD start sink supervision if not already running.
  """
  @callback enable_sink(state(), name :: String.t()) ::
              :ok | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Disable a sink by name. Implementations SHOULD gracefully stop the sink process.
  """
  @callback disable_sink(state(), name :: String.t()) ::
              :ok | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Shutdown the Core instance, releasing resources. MUST be idempotent.
  """
  @callback shutdown(state()) :: :ok | {:error, Types.error_code(), Types.error_ctx()}

  @doc """
  Describe the running Core (engine, adapters, sinks, labels) for observability.
  MUST NOT expose secrets.
  """
  @callback describe(state()) :: description()
end
