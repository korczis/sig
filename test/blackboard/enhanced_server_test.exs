defmodule Blackboard.EnhancedServerTest do
  @moduledoc """
  `Blackboard.EnhancedServer` is not part of the application's supervision tree (nothing
  calls it yet), so each test starts its own.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Blackboard.EnhancedServer

  # A storage whose statistics cannot be read, so the state integrity check fails
  defmodule BrokenStorage do
    def describe, do: :ok
    def stats, do: raise("storage unavailable")
  end

  defp start_server(opts \\ []) do
    start_supervised!({EnhancedServer, opts})
  end

  describe "state access" do
    test "get_state returns the blackboard state while the circuit is closed" do
      start_server()

      assert {:ok, %Blackboard.Core.Ets{name: BlackboardEnhanced}} = EnhancedServer.get_state()
    end

    test "get_state refuses while the circuit is open" do
      start_server()

      {result, log} =
        with_log(fn ->
          EnhancedServer.inject_fault(:circuit_break)
          EnhancedServer.get_state()
        end)

      assert result == {:error, :circuit_open}
      assert log =~ "[warning] [Blackboard.Enhanced] Injecting fault: circuit_break"
    end

    test "a corrupted state that cannot be recovered is reported" do
      start_server(storage: BrokenStorage)

      {result, log} = with_log(fn -> EnhancedServer.get_state() end)

      assert {:error, :state_corrupted, %{reason: %RuntimeError{}}} = result

      assert log =~
               "State integrity check failed: %RuntimeError{message: \"storage unavailable\"}"
    end

    test "failures beyond the limit open the circuit and a success closes it" do
      pid = start_server(storage: BrokenStorage)

      log =
        capture_log(fn ->
          for _ <- 1..6, do: EnhancedServer.get_state()
          assert EnhancedServer.get_state() == {:error, :circuit_open}

          GenServer.cast(EnhancedServer, :record_success)
          assert {:error, :state_corrupted, _} = EnhancedServer.get_state()
          # The failure that call records is a cast: let the server handle it here
          :sys.get_state(pid)
        end)

      assert log =~ "[error] [Blackboard.Enhanced] Circuit breaker OPENED - system degraded"
      # Six failures before the circuit opened, one after the success closed it
      assert length(Regex.scan(~r/State integrity check failed/, log)) == 7
    end
  end

  describe "diagnostics" do
    test "health_check and get_metrics describe the server" do
      start_server()

      assert %{status: :healthy, checks: %{storage: :healthy}} = EnhancedServer.health_check()

      assert %{system: %{process_count: count}, blackboard: %{circuit_breaker: circuit}} =
               EnhancedServer.get_metrics()

      assert count > 0
      assert circuit.state == :closed
    end

    test "periodic health and performance checks keep the server running" do
      pid = start_server()

      send(pid, :health_check)
      send(pid, :performance_check)

      assert %{status: :healthy} = EnhancedServer.health_check()
    end
  end

  describe "backups" do
    test "restore without a backup is refused" do
      start_server()

      assert EnhancedServer.restore_from_backup() == {:error, :no_backup_available}
    end

    test "a created backup cannot be restored yet" do
      start_server()

      assert EnhancedServer.create_backup() == {:ok, :backup_created}

      {result, log} = with_log(fn -> EnhancedServer.restore_from_backup() end)

      assert result == {:error, :not_implemented}
      assert log =~ "[error] [Blackboard.Enhanced] Restore failed: :not_implemented"
    end

    test "the periodic backup stores a backup" do
      pid = start_server()

      send(pid, :create_backup)

      {result, log} = with_log(fn -> EnhancedServer.restore_from_backup() end)

      # Not :no_backup_available: the periodic backup was stored
      assert result == {:error, :not_implemented}
      assert log =~ "Restore failed: :not_implemented"
    end
  end

  describe "memory pressure" do
    setup do
      ref = make_ref()
      test_pid = self()

      :telemetry.attach(
        "enhanced-server-test-#{inspect(ref)}",
        [:blackboard, :memory, :pressure],
        fn _event, measurements, _metadata, _config ->
          send(test_pid, {:memory_pressure, measurements})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach("enhanced-server-test-#{inspect(ref)}") end)
    end

    test "a memory check above the threshold collects garbage" do
      pid = start_server(memory_pressure_threshold: 0.0)

      log =
        capture_log(fn ->
          send(pid, :memory_check)
          assert_receive {:memory_pressure, %{usage: usage}}
          assert usage > 0.0
          # Wait until the server has finished the check and logged it
          :sys.get_state(pid)
        end)

      assert log =~ "[warning] [Blackboard.Enhanced] High memory usage: 50.0%"
      assert log =~ "[warning] [Blackboard.Enhanced] Memory pressure detected: 50.0%"
    end

    test "a memory check below the threshold does nothing" do
      pid = start_server(memory_pressure_threshold: 1.0)

      send(pid, :memory_check)

      refute_receive {:memory_pressure, _}, 100
    end
  end

  describe "fault injection" do
    setup do
      ref = make_ref()
      test_pid = self()

      :telemetry.attach(
        "enhanced-server-fault-#{inspect(ref)}",
        [:blackboard, :fault, :injected],
        fn _event, _measurements, metadata, _config ->
          send(test_pid, {:fault_injected, metadata.fault_type})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach("enhanced-server-fault-#{inspect(ref)}") end)
    end

    test "memory pressure, slow responses and unknown faults leave the circuit closed" do
      start_server()

      {result, log} =
        with_log(fn ->
          EnhancedServer.inject_fault(:memory_pressure, duration: 0)
          EnhancedServer.inject_fault(:slow_response, delay: 0)
          EnhancedServer.inject_fault(:unknown_fault)

          assert_receive {:fault_injected, :memory_pressure}
          assert_receive {:fault_injected, :slow_response}
          assert_receive {:fault_injected, :unknown_fault}
          EnhancedServer.get_state()
        end)

      assert {:ok, _state} = result

      for fault <- ~w(memory_pressure slow_response unknown_fault) do
        assert log =~ "[warning] [Blackboard.Enhanced] Injecting fault: #{fault}"
      end

      assert log =~ "[warning] [Blackboard.Enhanced] Unknown fault type: unknown_fault"
    end
  end
end
