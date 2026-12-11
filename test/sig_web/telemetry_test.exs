defmodule SigWeb.TelemetryTest do
  @moduledoc """
  The periodic measurements of `SigWeb.Telemetry`'s poller, and the database health
  measurement that tests keep out of it (`config :sig, :telemetry_database_health`).

  Repo queries are seen through Ecto's telemetry (`[:sig, :repo, :query]`), emitted in the
  process that queries; events are told apart by that process.
  """

  use Sig.DataCase, async: true

  alias SigWeb.Telemetry

  @database_health {Telemetry, :measure_database_health, []}

  setup do
    test_pid = self()
    handler = "sig-web-telemetry-test-#{System.unique_integer([:positive])}"

    :telemetry.attach_many(
      handler,
      [
        [:sig, :repo, :query],
        [:sig, :system, :health_check],
        [:sig, :agent, :status],
        [:sig, :blackboard, :health]
      ],
      # Measurements and metadata in one map: the tests match on either
      fn event, measurements, metadata, _config ->
        send(test_pid, {self(), event, Map.merge(measurements, metadata)})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)
  end

  defp running_measurements do
    [poller] =
      for {_id, pid, :worker, [:telemetry_poller]} <- Supervisor.which_children(Telemetry),
          do: pid

    :telemetry_poller.list_measurements(poller)
  end

  test "the test supervision tree runs no periodic measurement that touches Sig.Repo" do
    me = self()
    measurements = running_measurements()

    refute @database_health in measurements
    assert {Telemetry, :measure_system_health, []} in measurements

    for {module, function, args} <- measurements, do: apply(module, function, args)

    refute_received {^me, [:sig, :repo, :query], _metadata}
    refute_received {^me, [:sig, :system, :health_check], %{component: :database}}

    assert_received {^me, [:sig, :system, :health_check],
                     %{component: :phoenix, status: :healthy}}

    assert_received {^me, [:sig, :agent, :status], %{active_count: count}}
    assert is_integer(count)
    assert_received {^me, [:sig, :blackboard, :health], %{status: :healthy, memory_usage: memory}}
    assert memory > 0
  end

  test "the database health measurement is in the poller where the flag is on" do
    assert @database_health in Telemetry.periodic_measurements(true)
    refute @database_health in Telemetry.periodic_measurements(false)
  end

  test "the database health measurement queries the repo and reports it healthy" do
    me = self()
    Telemetry.measure_database_health()

    assert_received {^me, [:sig, :repo, :query], %{query: "SELECT 1"}}

    assert_received {^me, [:sig, :system, :health_check],
                     %{component: :database, status: :healthy}}
  end

  test "the database health measurement reports an error where the repo cannot answer" do
    me = self()

    # After a failed statement Postgres refuses every further one in the transaction
    Repo.transaction(fn ->
      assert {:error, %Postgrex.Error{}} = Repo.query("SELECT 1/0")
      Telemetry.measure_database_health()
    end)

    assert_received {^me, [:sig, :system, :health_check], %{component: :database, status: :error}}
  end
end
