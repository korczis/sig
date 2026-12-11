defmodule Sig.ApplicationTest do
  use ExUnit.Case, async: false

  describe "supervision tree" do
    test "runs the coordinators the web layer calls" do
      for name <- [
            Sig.Agents.CoordinationEngine,
            Sig.Orchestration.AgentSocietyCoordinator,
            Sig.OSINT.AgentIntegration
          ] do
        assert is_pid(Process.whereis(name)), "#{inspect(name)} is not running"
      end
    end

    test "Oban runs no queues in tests" do
      assert Oban.config(Oban).testing == :manual
    end
  end

  describe "telemetry_ui_children/0" do
    setup do
      previous = Application.get_env(:sig, :telemetry_ui_enabled)
      on_exit(fn -> Application.put_env(:sig, :telemetry_ui_enabled, previous) end)
    end

    test "is empty when TelemetryUI is disabled, as in tests" do
      Application.put_env(:sig, :telemetry_ui_enabled, false)

      assert Sig.Application.telemetry_ui_children() == []
      refute Process.whereis(TelemetryUI)
    end

    test "starts TelemetryUI when enabled" do
      Application.put_env(:sig, :telemetry_ui_enabled, true)

      assert [{TelemetryUI, config}] = Sig.Application.telemetry_ui_children()
      assert config == Sig.Telemetry.Config.config()
    end
  end
end
