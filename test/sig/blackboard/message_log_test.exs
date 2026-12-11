defmodule Sig.Blackboard.MessageLogTest do
  @moduledoc """
  The blackboard's message log: `Blackboard.Storage.Ets.emit/1` and `fetch/3`, behind
  `Sig.Blackboard`'s keyed values. Replaces a suite for a Mnesia plan (`tmp/Blackboard.md`)
  that was never built; ADR-0058 records that the blackboard has no durable storage.
  """

  # Shares the application's storage process and its telemetry
  use ExUnit.Case, async: false

  alias Blackboard.Storage.Ets, as: Storage

  defp topic, do: "topic_#{System.unique_integer([:positive])}"

  defp attach(event) do
    test_pid = self()
    id = "message-log-#{inspect(event)}-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      id,
      event,
      fn e, m, md, _ -> send(test_pid, {:telemetry, e, m, md}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  describe "tables" do
    test "the log, its sequence counters and the hot cache exist" do
      assert :ets.info(:blackboard_messages, :type) == :ordered_set
      assert :ets.info(:blackboard_seq, :type) == :set
      assert :ets.info(:blackboard_hot_cache, :type) == :set
    end
  end

  describe "sequencing and fetch" do
    test "sequence numbers are monotonic and unique per topic" do
      t = topic()

      seqs =
        for i <- 1..5 do
          {:ok, msg} = Storage.emit(%{ns: "log", topic: t, payload: %{i: i}})
          msg.seq
        end

      assert seqs == [1, 2, 3, 4, 5]
    end

    test "fetch returns messages after since_seq, or the latest from the hot cache" do
      t = topic()
      for i <- 1..5, do: {:ok, _} = Storage.emit(%{ns: "log", topic: t, payload: %{i: i}})

      {after_two, next_seq} = Storage.fetch("log", t, since_seq: 2, limit: 2)
      assert Enum.map(after_two, & &1.payload.i) == [3, 4]
      assert next_seq == 6

      {latest, _next} = Storage.fetch("log", t, limit: 2)
      assert Enum.map(latest, & &1.payload.i) == [4, 5]
    end

    test "emit broadcasts the message on its PubSub topic" do
      t = topic()
      Phoenix.PubSub.subscribe(Sig.PubSub, Storage.topic_key("log", t))

      {:ok, msg} = Storage.emit(%{ns: "log", topic: t, payload: %{hello: true}})

      assert_receive {:blackboard_msg, %{id: id, payload: %{hello: true}}}
      assert id == msg.id
    end
  end

  describe "TTL and garbage collection" do
    test "expired messages leave the log and the hot cache" do
      t = topic()
      {:ok, short} = Storage.emit(%{ns: "log", topic: t, payload: %{short: true}, ttl_ms: 1})
      {:ok, kept} = Storage.emit(%{ns: "log", topic: t, payload: %{kept: true}})

      Process.sleep(5)
      assert Storage.collect_garbage() >= 1

      {from_log, _} = Storage.fetch("log", t, since_seq: 0)
      {from_cache, _} = Storage.fetch("log", t)

      for items <- [from_log, from_cache] do
        ids = Enum.map(items, & &1.id)
        refute short.id in ids
        assert kept.id in ids
      end
    end
  end

  describe "telemetry" do
    test "emit, fetch and gc report their stop events" do
      attach([:blackboard, :emit, :stop])
      attach([:blackboard, :fetch, :stop])
      attach([:blackboard, :gc, :stop])
      t = topic()

      {:ok, _} = Storage.emit(%{ns: "telemetry", topic: t, payload: %{x: 1}})

      assert_receive {:telemetry, [:blackboard, :emit, :stop], %{duration: d, payload_size: size},
                      md}

      assert is_integer(d) and size > 0 and md.ns == "telemetry" and md.status == :ok

      Storage.fetch("telemetry", t)
      assert_receive {:telemetry, [:blackboard, :fetch, :stop], %{count: 1}, %{status: :ok}}

      Storage.collect_garbage()
      assert_receive {:telemetry, [:blackboard, :gc, :stop], %{deleted_count: n}, %{status: :ok}}
      assert is_integer(n)
    end
  end

  describe "latency SLOs" do
    @tag :performance
    test "p95 emit latency is under 50 ms and p95 fetch under 80 ms" do
      t = topic()

      emit_ms =
        for i <- 1..100 do
          {us, {:ok, _}} =
            :timer.tc(fn ->
              Storage.emit(%{
                ns: "perf",
                topic: t,
                payload: %{i: i, data: String.duplicate("x", 100)}
              })
            end)

          us / 1000
        end

      fetch_ms =
        for _ <- 1..100 do
          {us, _} = :timer.tc(fn -> Storage.fetch("perf", t, limit: 20) end)
          us / 1000
        end

      p95 = fn samples -> samples |> Enum.sort() |> Enum.at(94) end
      assert p95.(emit_ms) < 50
      assert p95.(fetch_ms) < 80
    end
  end
end
