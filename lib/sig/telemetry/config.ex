defmodule Sig.Telemetry.Config do
  @moduledoc """
  Composable TelemetryUI configuration that aggregates metrics from various sources.

  This module provides a centralized way to configure TelemetryUI by importing
  metrics from different modules, each responsible for specific domains or dependencies.
  """

  @doc """
  Returns the complete TelemetryUI configuration with all metrics for dashboard.
  """
  def config do
    [
      metrics: collect_all_metrics(),
      backend: backend_config(),
      theme: theme_config()
    ]
  end

  # Collect all metrics from individual modules
  defp collect_all_metrics do
    Sig.Telemetry.VM.metrics() ++
      Sig.Telemetry.Phoenix.metrics() ++
      Sig.Telemetry.Database.metrics() ++
      Sig.Telemetry.LiveView.metrics() ++
      Sig.Telemetry.Blackboard.metrics() ++
      Sig.Telemetry.LLM.metrics() ++
      Sig.Telemetry.Agents.metrics()
  end

  # Backend configuration for TelemetryUI using EctoPostgres.
  defp backend_config do
    %TelemetryUI.Backend.EctoPostgres{
      repo: Sig.Repo,
      pruner_threshold: [months: -1],
      pruner_interval_ms: 3_600_000,
      max_buffer_size: 10_000,
      flush_interval_ms: 5_000
    }
  end

  # Theme configuration for TelemetryUI dashboard.
  defp theme_config do
    %{
      title: "Sig Multi-Agent System - Metrics Dashboard",
      header_color: "#1e40af",
      primary_color: "#3b82f6",
      logo: """
      <svg viewBox="0 0 24 24" fill="currentColor" width="24" height="24">
        <path d="M12 2L13.09 8.26L22 9L13.09 9.74L12 16L10.91 9.74L2 9L10.91 8.26L12 2Z"/>
      </svg>
      """
    }
  end
end
