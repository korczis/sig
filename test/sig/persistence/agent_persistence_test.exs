defmodule Sig.Persistence.AgentPersistenceTest do
  # The DETS table names are global atoms, so one instance runs at a time
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Sig.Persistence.AgentPersistence

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    storage_dir = Path.join(tmp_dir, "persistence")

    capture_log(fn ->
      start_supervised!({AgentPersistence, storage_dir: storage_dir})
    end)

    %{storage_dir: storage_dir, backup: Path.join(tmp_dir, "backup.bin")}
  end

  test "opens its tables under :storage_dir", %{storage_dir: storage_dir} do
    for file <- ~w(agents.dets societies.dets channels.dets messages.dets) do
      assert File.exists?(Path.join(storage_dir, file))
    end
  end

  test "backup reads every table and restore brings the data back", %{backup: backup} do
    assert :ok = AgentPersistence.store_agent("agent_1", %{mood: :calm})
    assert :ok = AgentPersistence.store_society("society_1", %{size: 2})
    assert :ok = AgentPersistence.store_channel("channel_1", %{topic: "t"})
    assert :ok = AgentPersistence.store_message("message_1", %{channel: "channel_1"})

    capture_log(fn -> assert :ok = AgentPersistence.backup(backup) end)

    %{tables: tables} = backup |> File.read!() |> :erlang.binary_to_term()
    assert [{"agent_1", %{agent_id: "agent_1", state: %{mood: :calm}}}] = tables.agents
    assert [{"society_1", _}] = tables.societies
    assert [{"channel_1", _}] = tables.channels
    assert [{"message_1", %{id: "message_1"}}] = tables.messages

    capture_log(fn -> assert :ok = AgentPersistence.restore(backup) end)
    assert {:ok, %{agent_id: "agent_1"}} = AgentPersistence.get_agent("agent_1")
  end

  test "backup reports a table that cannot be read", %{storage_dir: storage_dir, backup: backup} do
    for n <- 1..50, do: :ok = AgentPersistence.store_agent("agent_#{n}", %{n: n})
    capture_log(fn -> assert :ok = AgentPersistence.backup(backup) end)

    # Truncate the agents table under the open DETS handle
    File.write!(Path.join(storage_dir, "agents.dets"), "")

    log =
      capture_log(fn ->
        assert {:error, %RuntimeError{message: message}} = AgentPersistence.backup(backup)
        assert message =~ "cannot read dets table"
        assert message =~ "premature_eof"
      end)

    assert log =~ "Backup failed"
  end
end
