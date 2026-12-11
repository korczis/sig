defmodule Blackboard.Storage.Ets do
  @moduledoc """
  ETS storage for the blackboard (ADR-0010), with two stores:

  * the **document store**, the `Blackboard.Storage` behaviour that `Blackboard.Core.Ets`
    (and so the `Blackboard` facade) drives: whole documents keyed by `id`, filtered by
    `match/2`;
  * the **message log**: `emit/1` and `fetch/3`, an append-only `{ns, topic, seq}` log
    with a hot cache and PubSub, used by `Sig.Blackboard`'s keyed values.

  Both stores live in named ETS tables owned by this GenServer, which the application
  starts.
  """

  @behaviour Blackboard.Storage

  use GenServer
  alias Phoenix.PubSub
  alias Blackboard.Telemetry, as: T
  alias Blackboard.Envelope

  @table :blackboard_messages
  @seq_table :blackboard_seq
  @hot_cache :blackboard_hot_cache
  @documents :blackboard_documents
  @document_seq :blackboard_document_seq
  @hot_limit 200
  @gc_interval 60_000

  # Public API

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  Emit a message. Returns {:ok, msg_map}.
  msg expects: %{ns, topic, payload, ttl_ms?, meta?}
  """
  def emit(%{ns: ns, topic: topic, payload: payload} = m)
      when is_binary(ns) and is_binary(topic) do
    t0 = System.monotonic_time()

    try do
      ttl_ms = Map.get(m, :ttl_ms, Map.get(m, "ttl_ms", 0)) || 0
      meta = Map.get(m, :meta, Map.get(m, "meta", %{})) || %{}

      {seq, id, inserted_at} =
        GenServer.call(__MODULE__, {:emit, ns, topic, ttl_ms, meta, payload})

      msg = %{
        id: id,
        ns: ns,
        topic: topic,
        seq: seq,
        inserted_at: inserted_at,
        ttl_ms: ttl_ms,
        meta: meta,
        payload: payload
      }

      # PubSub broadcast
      PubSub.broadcast(Sig.PubSub, topic_key(ns, topic), {:blackboard_msg, msg})

      # ADR-compliant envelope and event broadcast
      board_id = "#{ns}:#{topic}"

      envelope = %Envelope{
        id: id,
        blackboard_id: board_id,
        meta:
          Map.merge(
            %{
              schema: Map.get(meta, :schema, Map.get(meta, "schema", "message")),
              version: Map.get(meta, :version, Map.get(meta, "version", "1.0")),
              revision: Map.get(meta, :revision, Map.get(meta, "revision", 1)),
              created_at: inserted_at,
              updated_at: inserted_at
            },
            Map.new(meta)
          ),
        value: payload
      }

      PubSub.broadcast(
        Sig.PubSub,
        "blackboard:" <> board_id,
        {:blackboard_event, {:message_created, envelope}}
      )

      T.emit_stop(
        %{
          duration: System.monotonic_time() - t0,
          payload_size: byte_size(Jason.encode!(payload))
        },
        %{ns: ns, topic: topic, seq: seq, id: id, status: :ok}
      )

      {:ok, msg}
    rescue
      e ->
        T.emit_stop(%{duration: System.monotonic_time() - t0}, %{
          status: :error,
          error?: true,
          reason: inspect(e)
        })

        reraise e, __STACKTRACE__
    end
  end

  @doc """
  Fetch latest messages for {ns, topic}.
  Options: since_seq, limit (default 100). Returns {items, next_seq}.
  """
  def fetch(ns, topic, opts \\ []) do
    t0 = System.monotonic_time()
    since_seq = Keyword.get(opts, :since_seq)
    limit = min(Keyword.get(opts, :limit, 100), 500)

    {items, next_seq, from_cache?} =
      GenServer.call(__MODULE__, {:fetch, ns, topic, since_seq, limit})

    T.fetch_stop(
      %{duration: System.monotonic_time() - t0, count: length(items)},
      %{
        ns: ns,
        topic: topic,
        since_seq: since_seq,
        limit: limit,
        from_cache?: from_cache?,
        status: :ok
      }
    )

    {items, next_seq}
  end

  @doc """
  Runs garbage collection now (it also runs every #{div(@gc_interval, 1000)} s): removes
  expired messages, from the log and the hot cache, and expired documents. Returns how many
  were removed.
  """
  def collect_garbage, do: GenServer.call(__MODULE__, :collect_garbage)

  @doc """
  Subscribe helper (returns PubSub topic).
  """
  def topic_key(ns, topic), do: "sig:blackboard:#{ns}:#{topic}"

  # GenServer

  @impl true
  def init(_opts) do
    # message store: key {ns, topic, seq} => %{...}
    :ets.new(@table, [:ordered_set, :named_table, :public, read_concurrency: true])
    # sequence counters: key {ns, topic} => last_seq
    :ets.new(@seq_table, [:set, :named_table, :public, write_concurrency: true])
    # hot cache: key {ns, topic} => :queue of msgs
    :ets.new(@hot_cache, [:set, :named_table, :public])
    # document store: key id => document
    :ets.new(@documents, [:set, :named_table, :public, read_concurrency: true])
    # document sequence counters: key {ns, bb_id} => last_seq
    :ets.new(@document_seq, [:set, :named_table, :public, write_concurrency: true])

    Process.send_after(self(), :gc, @gc_interval)
    {:ok, %{}}
  end

  @impl true
  def handle_call(:collect_garbage, _from, state), do: {:reply, collect(), state}

  @impl true
  def handle_call({:emit, ns, topic, ttl_ms, meta, payload}, _from, state) do
    key = {ns, topic}
    seq = :ets.update_counter(@seq_table, key, {2, 1}, {key, 0})
    id = ulid()
    now = System.system_time(:millisecond)

    msg = %{
      id: id,
      ns: ns,
      topic: topic,
      seq: seq,
      inserted_at: now,
      ttl_ms: ttl_ms,
      meta: meta,
      payload: payload
    }

    :ets.insert(@table, {{ns, topic, seq}, msg})
    put_hot_cache(ns, topic, msg)

    {:reply, {seq, id, now}, state}
  end

  @impl true
  def handle_call({:fetch, ns, topic, since_seq, limit}, _from, state) do
    next_seq =
      (:ets.lookup(@seq_table, {ns, topic})
       |> case do
         [] -> 0
         [{_, s}] -> s
       end) + 1

    {items, from_cache?} =
      if is_integer(since_seq) and since_seq >= 0 do
        # Range fetch from ETS
        items =
          :ets.select(@table, [
            {{{:"$1", :"$2", :"$3"}, :"$4"},
             [
               {:andalso, {:andalso, {:==, :"$1", ns}, {:==, :"$2", topic}},
                {:>, :"$3", since_seq}}
             ], [:"$4"]}
          ])
          |> Enum.take(limit)

        {items, false}
      else
        # Bootstrap from hot cache
        items =
          case :ets.lookup(@hot_cache, {ns, topic}) do
            [] -> []
            [{_, q}] -> :queue.to_list(q)
          end
          |> Enum.take(-limit)

        {items, true}
      end

    {:reply, {items, next_seq, from_cache?}, state}
  end

  @impl true
  def handle_info(:gc, state) do
    collect()
    Process.send_after(self(), :gc, @gc_interval)
    {:noreply, state}
  end

  # Removes expired messages (log and hot cache) and expired documents; returns the count
  defp collect do
    t0 = System.monotonic_time()
    now = System.system_time(:millisecond)

    expired_messages =
      for {key, msg} <- :ets.tab2list(@table), message_expired?(msg, now) do
        :ets.delete(@table, key)
      end

    for {key, queue} <- :ets.tab2list(@hot_cache) do
      live = queue |> :queue.to_list() |> Enum.reject(&message_expired?(&1, now))
      :ets.insert(@hot_cache, {key, :queue.from_list(live)})
    end

    expired_docs =
      for {id, doc} <- :ets.tab2list(@documents), expired?(doc) do
        :ets.delete(@documents, id)
      end

    deleted_count = length(expired_messages) + length(expired_docs)

    T.gc_stop(%{duration: System.monotonic_time() - t0, deleted_count: deleted_count}, %{
      status: :ok
    })

    deleted_count
  end

  defp message_expired?(msg, now) do
    ttl = Map.get(msg, :ttl_ms, 0) || 0
    ttl > 0 and (Map.get(msg, :inserted_at, 0) || 0) + ttl < now
  end

  # Helpers

  defp put_hot_cache(ns, topic, msg) do
    key = {ns, topic}

    # Always create a fresh queue for now to avoid corruption
    q = :queue.new()

    # Get existing messages from cache if any
    existing_msgs =
      case :ets.lookup(@hot_cache, key) do
        [] ->
          []

        [{_, existing}] when is_list(existing) ->
          existing

        [{_, existing}] ->
          try do
            case :queue.is_queue(existing) do
              true -> :queue.to_list(existing)
              false -> []
            end
          rescue
            _ -> []
          end
      end

    # Build new queue with existing messages plus new message
    final_q =
      (existing_msgs ++ [msg])
      |> Enum.take(-@hot_limit)
      |> Enum.reduce(q, fn m, acc_q -> :queue.in(m, acc_q) end)

    :ets.insert(@hot_cache, {key, final_q})
  end

  # -- Document store (Blackboard.Storage) -------------------------------------
  #
  # The materialized document view behind Blackboard.Core.Ets, and so behind the
  # `Blackboard` facade (post_message, get_message, claim_task, find_messages). Documents
  # are kept whole, keyed by `id`. Each new document gets a sequence number within its
  # `{ns, bb_id}` and an insertion time (Unix ms); an update keeps both.

  @doc """
  Read one document by `id`: `{:ok, doc}`, or `:not_found` when it is absent or expired.
  With `include_expired: true` an expired document that is still stored is returned (the
  writer of a document whose ttl has already passed reads back what it stored).
  """
  @impl Blackboard.Storage
  def read(id, opts \\ %{}) do
    case :ets.lookup(@documents, id) do
      [{^id, doc}] ->
        if expired?(doc) and not Map.get(opts, :include_expired, false),
          do: :not_found,
          else: {:ok, doc}

      [] ->
        :not_found
    end
  end

  @doc """
  Insert or replace a document, keeping all of its fields (`kind`, `meta`, `indexes`, ...).
  """
  @impl Blackboard.Storage
  def upsert(doc, _opts \\ %{})

  def upsert(%{id: id} = doc, _opts) when is_binary(id) and id != "" do
    # Every stored document has the ns and bb_id its seq is counted under
    doc = Map.merge(%{ns: "default", bb_id: "default"}, doc)

    stored =
      case :ets.lookup(@documents, id) do
        [{^id, %{seq: seq, inserted_at: inserted_at}}] ->
          Map.merge(doc, %{seq: seq, inserted_at: inserted_at})

        [] ->
          key = {doc.ns, doc.bb_id}
          seq = :ets.update_counter(@document_seq, key, {2, 1}, {key, 0})
          Map.merge(doc, %{seq: seq, inserted_at: System.system_time(:millisecond)})
      end

    true = :ets.insert(@documents, {id, Map.put(stored, :topic, Map.get(stored, :bb_id))})
    :ok
  end

  # The id must be a non-empty string (as Blackboard.Envelope.validate/1 requires)
  def upsert(_doc, _opts), do: {:error, :invalid, %{reason: :missing_id}}

  @doc """
  Delete a document by `id`: `:ok`, or `:not_found` when there was none.
  """
  @impl Blackboard.Storage
  def delete(id, _opts \\ %{}) do
    case :ets.take(@documents, id) do
      [{^id, _doc}] -> :ok
      [] -> :not_found
    end
  end

  @doc """
  Bounded scan over the documents, oldest first. Filters (all must hold): `{:ns, ns}`,
  `{:kind, kind}`, `{:bb_id, id}` (or its alias `{:topic, id}`), `{:tags_in, tags}`,
  `{:index, key, value}`, `{:index_in, key, values}` and `{:since_seq, n}`. Unknown
  filters are ignored. With `:since_seq` the first `limit` documents after it are
  returned, otherwise the latest `limit`.
  """
  @impl Blackboard.Storage
  def match(filters, opts \\ %{}) do
    limit = Map.get(opts, :limit, 100)
    filters = List.wrap(filters)

    docs =
      @documents
      |> :ets.tab2list()
      |> Enum.map(fn {_id, doc} -> doc end)
      |> Enum.reject(&expired?/1)
      |> Enum.filter(&filter_match?(&1, filters))
      |> Enum.sort_by(&{&1.inserted_at, &1.seq})

    if List.keymember?(filters, :since_seq, 0),
      do: Enum.take(docs, limit),
      else: Enum.take(docs, -limit)
  end

  @doc """
  Apply one WAL event in WAL order. Re-applying an event is a no-op.
  """
  @impl Blackboard.Storage
  def apply_event(event, opts \\ %{})

  def apply_event(%{op: op, doc: doc}, opts) when op in [:upsert, :create, :update],
    do: upsert(doc, opts)

  def apply_event(%{op: op, doc: %{id: id}}, opts) when op in [:delete, :expire] do
    delete(id, opts)
    :ok
  end

  def apply_event(_event, _opts), do: :ok

  @doc """
  Reset the document store before a WAL replay. Only the empty snapshot exists.
  """
  @impl Blackboard.Storage
  def reset_from_snapshot(_snapshot, _opts \\ %{}) do
    :ets.delete_all_objects(@documents)
    :ets.delete_all_objects(@document_seq)
    :ok
  end

  @impl Blackboard.Storage
  def describe do
    %{
      engine: "ets",
      table: inspect(@documents),
      tables: [@documents, @document_seq, @table, @seq_table, @hot_cache],
      hot_limit: @hot_limit,
      gc_interval_ms: @gc_interval
    }
  end

  @impl Blackboard.Storage
  def stats do
    word = :erlang.system_info(:wordsize)

    tables = %{
      documents: @documents,
      messages: @table,
      sequences: @seq_table,
      hot_cache: @hot_cache
    }

    sizes =
      Map.new(tables, fn {name, table} ->
        {name, %{size: :ets.info(table, :size), memory_bytes: :ets.info(table, :memory) * word}}
      end)

    %{
      docs: sizes.documents.size,
      memory_bytes: sizes |> Map.values() |> Enum.map(& &1.memory_bytes) |> Enum.sum(),
      engine: "ets",
      tables: sizes,
      config: %{hot_limit: @hot_limit, gc_interval_ms: @gc_interval}
    }
  end

  defp expired?(%{meta: %{ttl: ttl}}) when is_integer(ttl),
    do: System.system_time(:second) > ttl

  defp expired?(%{meta: %{ttl: %DateTime{} = at}}),
    do: DateTime.compare(DateTime.utc_now(), at) == :gt

  defp expired?(_doc), do: false

  defp filter_match?(doc, filters) do
    Enum.all?(filters, fn
      {:ns, ns} ->
        Map.get(doc, :ns) == ns

      {:kind, kind} ->
        Map.get(doc, :kind) == kind

      {:bb_id, bb_id} ->
        Map.get(doc, :bb_id) == bb_id

      {:topic, bb_id} ->
        Map.get(doc, :bb_id) == bb_id

      {:since_seq, seq} ->
        is_integer(seq) and doc.seq > seq

      {:tags_in, tags} ->
        doc |> tags() |> Enum.any?(&(&1 in tags))

      {:index, key, value} ->
        index_value(doc, key) == {:ok, value}

      {:index_in, key, values} ->
        case index_value(doc, key) do
          {:ok, value} -> value in values
          :error -> false
        end

      _unknown ->
        true
    end)
  end

  defp tags(doc), do: doc |> Map.get(:meta, %{}) |> Map.get(:tags) |> List.wrap()

  # Index keys may be atoms or strings on either side
  defp index_value(doc, key) do
    doc
    |> Map.get(:indexes)
    |> Kernel.||(%{})
    |> Enum.find_value(:error, fn {k, v} -> if to_string(k) == to_string(key), do: {:ok, v} end)
  end

  defp ulid do
    <<a::48, b::80>> = :crypto.strong_rand_bytes(16)
    Base.encode32(<<a::48, b::80>>, case: :lower, padding: false)
  end
end
