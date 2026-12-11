defmodule Blackboard.Wal.Memory do
  @moduledoc """
  In-memory Write-Ahead Log implementation for development and testing.

  This module provides a simple in-memory WAL that stores events in ETS
  for fast access during development. Events are not persisted to disk,
  making this suitable for development, testing, and ephemeral deployments.

  ## Features

  - Fast in-memory storage using ETS
  - Sequential event numbering
  - Batch replay capabilities
  - Simple event format for debugging
  - Zero configuration required

  ## Table ownership

  The log lives in a named ETS table, which dies with the process that created it.
  `Blackboard.Server` creates it at init (`ensure_table/0`), so the log outlives the
  processes that append to it (requests, LiveViews, agents) and lasts as long as the
  server.

  ## Limitations

  - Events are lost on restart (of `Blackboard.Server`, which owns the table)
  - No disk persistence
  - Single-node only
  - Memory usage grows with event count

  For production use, consider implementing a disk-based WAL or using
  a distributed event store.
  """

  @behaviour Blackboard.Wal

  @table __MODULE__

  @impl true
  def append(event, _opts \\ %{}) do
    ensure_table()

    seq = next_sequence()

    entry = %{
      seq: seq,
      event: event,
      timestamp: DateTime.utc_now()
    }

    :ets.insert(@table, {seq, entry})
    {:ok, seq}
  end

  @impl true
  def replay(from, to, handler, opts \\ %{}) do
    ensure_table()

    batch_size = Map.get(opts, :batch_size, 1000)
    last_seq = last_seq()

    end_seq =
      case to do
        :end -> last_seq
        n when is_integer(n) -> min(n, last_seq)
      end

    if from > end_seq do
      {:ok, %{from: from, to: from, count: 0}}
    else
      count = replay_range(from, end_seq, handler, batch_size)
      {:ok, %{from: from, to: end_seq, count: count}}
    end
  end

  @impl true
  def snapshot(_cutover, _opts) do
    # Simple implementation - just return current state snapshot
    last = last_seq()

    {:ok,
     %{
       cutover_seq: last,
       created_at: DateTime.utc_now(),
       bytes: 0
     }}
  end

  @impl true
  def gc(_opts) do
    # No-op for memory implementation
    :ok
  end

  @impl true
  def last_seq do
    ensure_table()
    get_last_sequence()
  end

  @impl true
  def integrity_check(_opts) do
    # Memory is always consistent
    {:ok,
     %{
       ok?: true,
       last_good_seq: last_seq()
     }}
  end

  @impl true
  def describe do
    %{
      engine: "memory",
      path: ":memory",
      segment_bytes: 0,
      last_seq: last_seq()
    }
  end

  @doc """
  Creates the log's table unless it exists. The calling process owns it, so call this
  from a long-lived process (the `Blackboard.Server` callback `init/1` does).
  """
  def ensure_table do
    case :ets.whereis(@table) do
      :undefined -> create_table()
      _ -> @table
    end
  end

  # -- Private functions --

  defp create_table do
    :ets.new(@table, [
      :set,
      :public,
      :named_table,
      read_concurrency: true,
      write_concurrency: true
    ])
  rescue
    # Another process created it between the check and the call
    ArgumentError -> @table
  end

  defp next_sequence do
    ensure_table()
    :ets.update_counter(@table, :sequence, {2, 1}, {:sequence, 0})
  end

  defp get_last_sequence do
    case :ets.lookup(@table, :sequence) do
      [{:sequence, seq}] -> seq
      [] -> 0
    end
  end

  defp replay_range(from, to, handler, batch_size) do
    count = 0

    Stream.iterate(from, &(&1 + batch_size))
    |> Stream.take_while(&(&1 <= to))
    |> Enum.reduce(count, fn start_seq, acc ->
      end_seq = min(start_seq + batch_size - 1, to)
      acc + replay_batch(start_seq, end_seq, handler)
    end)
  end

  defp replay_batch(from, to, handler) do
    from..to
    |> Enum.reduce(0, fn seq, count ->
      case :ets.lookup(@table, seq) do
        [{^seq, entry}] ->
          handler.(entry.event)
          count + 1

        [] ->
          # Skip missing sequences
          count
      end
    end)
  end
end
