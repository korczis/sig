defmodule Blackboard.Core.Ets do
  @moduledoc """
  Blackboard Minimal runnable façade (ETS-backed) with **durable WAL**

  Reference implementation of **`Blackboard.Core`** and **`Blackboard.Api`** using:
  - **`Blackboard.Wal.SegmentedFile`** (or any `Blackboard.Wal`) for durability
  - **ETS Storage Adapter** (`Blackboard.Storage.Ets`) for hot materialized state
  - A pluggable **Bus** adapter (e.g., `Phoenix.PubSub`) for fan-out
  - Optional **Policy** and **Schema** adapters (no-ops by default)

  ## What changed
  This replaces prior in-file stubs and **delegates all persistence** to the configured
  **Storage adapter** (default provided below as `Blackboard.Storage.Ets`). WAL sequencing
  is provided by your chosen `Blackboard.Wal` implementation.

  ⚠️ **Scope**: Dev/acceptance‑grade. Swap the storage for Mnesia/Nebulex when ready; keep WAL durable.

  ## Telemetry
  Core emits `[:bb, :core, :init|:hydrate|:rebuild]`. Adapters emit their own events.
  """

  @behaviour Blackboard.Core
  @behaviour Blackboard.Api

  # -- Internal state ---------------------------------------------------------
  defstruct adapters: %{}, sinks: [], labels: %{}, name: nil

  @type t :: %__MODULE__{
          adapters: map(),
          sinks: list(),
          labels: map(),
          name: atom() | {:via, any, any} | pid
        }

  # -- Core behaviour ---------------------------------------------------------

  @impl Blackboard.Core
  def init(%{adapters: adapters} = opts) when is_map(adapters) do
    state = %__MODULE__{
      adapters: normalize_adapters(adapters),
      sinks: Map.get(opts, :sinks, []),
      labels: Map.get(opts, :labels, %{}),
      name: opts[:name] || __MODULE__
    }

    # Ensure storage is ready (creates ETS table if using the default)
    _ = state.adapters.storage.describe()

    :telemetry.execute([:bb, :core, :init], %{duration_ms: 0}, %{engine: "ets+wal"})
    {:ok, state}
  rescue
    e -> {:error, :internal, %{reason: Exception.message(e)}}
  end

  @impl Blackboard.Core
  def adapters(%__MODULE__{adapters: a}), do: a

  @impl Blackboard.Core
  def hydrate(state, opts) do
    # Pair a storage snapshot (if supplied) with WAL replay to :end.
    with :ok <- maybe_reset_from_snapshot(state, opts),
         {:ok, %{from: from, to: to}} <- replay_into_storage(state, Map.get(opts, :from_seq, 0)) do
      :telemetry.execute([:bb, :core, :hydrate], %{duration_ms: 0}, %{from_seq: from, to_seq: to})
      {:ok, %{from: from, to: to}}
    else
      {:error, code, ctx} -> {:error, code, ctx}
    end
  end

  @impl Blackboard.Core
  def rebuild!(state, opts) do
    # Drop storage → apply snapshot (optional) → WAL replay
    :ok = state.adapters.storage.reset_from_snapshot(Map.get(opts, :snapshot, :empty), %{})
    {:ok, r} = replay_into_storage(state, Map.get(opts, :from_seq, 0))
    {:ok, %{applied: r.to - r.from, duration_ms: 0, from_seq: r.from, to_seq: r.to}}
  end

  @impl Blackboard.Core
  def list_sinks(%__MODULE__{sinks: sinks}), do: sinks

  @impl Blackboard.Core
  def enable_sink(_state, _name), do: :ok

  @impl Blackboard.Core
  def disable_sink(_state, _name), do: :ok

  @impl Blackboard.Core
  def shutdown(_state), do: :ok

  @impl Blackboard.Core
  def describe(%__MODULE__{adapters: adapters, sinks: sinks, labels: labels}) do
    %{
      engine: "ets+wal",
      adapters: %{
        storage: inspect(adapters.storage),
        wal: inspect(adapters.wal),
        bus: "pubsub_adapter",
        schema: if(adapters.schema, do: inspect(adapters.schema), else: nil),
        policy: if(adapters.policy, do: inspect(adapters.policy), else: nil)
      },
      sinks: Enum.map(sinks, &inspect/1),
      labels: labels
    }
  end

  # -- API behaviour ----------------------------------------------------------

  @impl Blackboard.Api
  def put(doc_or_map, opts) do
    with {:ok, state} <- fetch_state(opts),
         {:ok, doc} <- normalize_doc(doc_or_map, opts),
         :ok <- authorize(state, :put, doc, opts),
         {:ok, wal_seq} <- wal_append(state, :upsert, doc, opts),
         :ok <- state.adapters.storage.upsert(doc, storage_opts(state, opts)),
         stored = read_back(state, doc, opts),
         :ok <- bus_broadcast(state, stored, :upsert, wal_seq) do
      {:ok, stored}
    else
      {:error, code, ctx} -> {:error, code, ctx}
      :not_found -> :not_found
    end
  end

  @impl Blackboard.Api
  def get(id, opts) do
    with {:ok, state} <- fetch_state(opts),
         :ok <- authorize(state, :get, %{bb_id: :unknown}, opts),
         resp <- state.adapters.storage.read(id, storage_opts(state, opts)) do
      resp
    else
      {:error, code, ctx} -> {:error, code, ctx}
    end
  end

  @impl Blackboard.Api
  def update(id, patch, opts) do
    with {:ok, state} <- fetch_state(opts),
         {:ok, current} <- state.adapters.storage.read(id, storage_opts(state, opts)),
         :ok <- authorize(state, :update, current, opts),
         :ok <- check_cas(current, opts[:precondition_rev]),
         {:ok, next} <- apply_patch(current, patch),
         {:ok, wal_seq} <- wal_append(state, :upsert, next, opts),
         :ok <- state.adapters.storage.upsert(next, storage_opts(state, opts)),
         stored = read_back(state, next, opts),
         :ok <- bus_broadcast(state, stored, :upsert, wal_seq) do
      {:ok, stored}
    else
      {:error, :conflict, _} = e -> e
      :not_found -> :not_found
      {:error, code, ctx} -> {:error, code, ctx}
    end
  end

  @impl Blackboard.Api
  def delete(id, opts) do
    with {:ok, state} <- fetch_state(opts),
         {:ok, current} <- state.adapters.storage.read(id, storage_opts(state, opts)),
         :ok <- authorize(state, :delete, current, opts),
         {:ok, wal_seq} <- wal_append(state, :delete, current, opts),
         :ok <- state.adapters.storage.delete(id, storage_opts(state, opts)),
         :ok <- bus_broadcast(state, current, :delete, wal_seq) do
      :ok
    else
      :not_found -> :not_found
      {:error, code, ctx} -> {:error, code, ctx}
    end
  end

  @impl Blackboard.Api
  def match(filters, opts) do
    with {:ok, state} <- fetch_state(opts),
         {:ok, shaped} <- shape_filters(state, filters) do
      state.adapters.storage.match(shaped, storage_opts(state, opts))
    else
      {:error, code, ctx} -> {:error, code, ctx}
    end
  end

  @impl Blackboard.Api
  def subscribe(scope, opts) do
    with {:ok, state} <- fetch_state(opts),
         :ok <- authorize(state, :subscribe, %{bb_id: scope}, opts) do
      topic = state.adapters.bus.topic_for.(scope)

      # The Blackboard.Api contract: a subscription reference on success
      case state.adapters.bus.subscribe.(topic, %{}) do
        :ok -> {:ok, make_ref()}
        {:ok, ref} -> {:ok, ref}
        {:error, reason} -> {:error, :subscribe_failed, %{topic: topic, reason: reason}}
      end
    else
      {:error, code, ctx} -> {:error, code, ctx}
    end
  end

  # -- Helpers ----------------------------------------------------------------

  defp fetch_state(%{__core__: %__MODULE__{} = state}), do: {:ok, state}

  defp fetch_state(_),
    do: {:error, :invalid, %{reason: :missing_core_state, how: "pass %{__core__: state} in opts"}}

  # The document as storage holds it (with the fields it adds, such as seq and inserted_at),
  # even if its ttl has already passed; the written document if storage cannot return it
  defp read_back(state, doc, opts) do
    read_opts = state |> storage_opts(opts) |> Map.put(:include_expired, true)

    case state.adapters.storage.read(doc.id, read_opts) do
      {:ok, stored} -> stored
      _other -> doc
    end
  end

  defp storage_opts(_state, opts),
    do: Map.take(opts, [:name, :tenant, :limit, :after, :timeout_ms])

  defp normalize_adapters(a) do
    %{
      wal: Map.fetch!(a, :wal),
      storage: Map.fetch!(a, :storage),
      bus: Map.fetch!(a, :bus),
      schema: Map.get(a, :schema),
      policy: Map.get(a, :policy)
    }
  end

  # A document is its content: a map without `:value` is refused, not stored empty
  defp normalize_doc(map, _opts) when is_map(map) and not is_map_key(map, :value),
    do: {:error, :invalid, %{reason: :missing_value, keys: Map.keys(map)}}

  defp normalize_doc(map, _opts) when is_map(map) do
    now = now()
    id = Map.get(map, :id, gen_msg_id())
    bb = Map.get(map, :bb_id, "bb~default~board")

    defaults = %{
      rev: Map.get(map, :rev, 0),
      created_at: Map.get(map, :created_at, now),
      updated_at: now,
      ttl: Map.get(map, :ttl, nil),
      tags: Map.get(map, :tags, []),
      provenance: Map.get(map, :provenance, %{origin: "core.ets", actor: "system"}),
      content_hash: Map.get(map, :content_hash, <<>>)
    }

    # Meta given with the document (ttl, tags, provenance, ...) is kept, not replaced
    given_meta = map |> Map.get(:meta, %{}) |> Map.reject(fn {_k, v} -> is_nil(v) end)

    doc = %{
      id: id,
      bb_id: bb,
      ns: Map.get(map, :ns, "default"),
      kind: Map.get(map, :kind, "message"),
      meta: defaults |> Map.merge(given_meta) |> Map.put(:updated_at, now),
      value: Map.get(map, :value, %{}),
      indexes: Map.get(map, :indexes, %{}),
      refs: Map.get(map, :refs, [])
    }

    {:ok, doc}
  end

  defp normalize_doc(_, _), do: {:error, :invalid, %{reason: :bad_document}}

  defp bump_timestamps(%{meta: meta} = doc) do
    %{doc | meta: Map.put(meta, :updated_at, now())}
  end

  # Millisecond precision, so updated_at orders updates made within one second
  defp now, do: DateTime.truncate(DateTime.utc_now(), :millisecond)

  defp apply_patch(current, patch) when is_map(patch) do
    next =
      current
      |> put_in([:value], Map.merge(current.value || %{}, Map.get(patch, :value, %{})))
      |> put_in([:indexes], Map.merge(current.indexes || %{}, Map.get(patch, :indexes, %{})))
      |> update_in([:meta, :rev], &(&1 + 1))
      |> bump_timestamps()

    {:ok, next}
  end

  defp apply_patch(_, _), do: {:error, :invalid, %{reason: :bad_patch}}

  defp check_cas(%{meta: %{rev: _rev}}, nil), do: :ok

  defp check_cas(%{meta: %{rev: rev}}, pre) when is_integer(pre) do
    if pre == rev, do: :ok, else: {:error, :conflict, %{expected: rev, got: pre}}
  end

  defp wal_append(%__MODULE__{} = state, op, doc, opts) do
    key = Enum.join([doc.bb_id, doc.id, doc.meta.rev], ":")
    state.adapters.wal.append(%{op: op, doc: doc, key: key}, Map.take(opts, [:name]))
  end

  defp bus_broadcast(%__MODULE__{adapters: %{bus: bus}} = _state, doc, op, wal_seq) do
    topic = bus.topic_for.(doc.bb_id)
    payload = %{topic: topic, key: doc.id, op: op, doc: doc, wal_seq: wal_seq}
    bus.broadcast.(topic, payload, %{async?: true})
  end

  defp authorize(%__MODULE__{adapters: %{policy: nil}}, _action, _res, _opts), do: :ok

  defp authorize(%__MODULE__{adapters: %{policy: policy}}, action, res, ctx)
       when is_atom(policy) do
    subject = Map.get(ctx, :subject, :anonymous)
    policy.authorize(action, subject, res, %{})
  end

  defp shape_filters(%__MODULE__{adapters: %{policy: nil}}, filters), do: {:ok, filters}

  defp shape_filters(%__MODULE__{adapters: %{policy: policy}}, filters) do
    policy.shape_filters(:anonymous, %{bb_id: :any}, filters)
  end

  defp gen_msg_id do
    ts = System.system_time(:millisecond) |> Integer.to_string(36)
    rand = :crypto.strong_rand_bytes(6) |> Base.url_encode64(padding: false)
    "msg~bb~default~board~" <> ts <> rand
  end

  defp maybe_reset_from_snapshot(state, %{snapshot: snap}) do
    state.adapters.storage.reset_from_snapshot(snap, %{})
  end

  defp maybe_reset_from_snapshot(_state, _), do: :ok

  defp replay_into_storage(state, from) do
    handler = fn ev -> state.adapters.storage.apply_event(ev, %{}) end
    state.adapters.wal.replay(from, :end, handler, %{batch_size: 1000})
  end
end
