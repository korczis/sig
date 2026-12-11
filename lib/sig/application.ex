defmodule Sig.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  # Load custom JSON encoder for telemetry data
  require Sig.Telemetry.JsonEncoder

  @impl true
  def start(_type, _args) do
    children =
      [
        SigWeb.Telemetry,
        Sig.Repo,
        {DNSCluster, query: Application.get_env(:sig, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: Sig.PubSub},
        # Circuit Breaker Registry for LLM fault tolerance
        {Registry, keys: :unique, name: Sig.CircuitBreaker.Registry},
        # Circuit Breaker Supervisor for dynamic fault tolerance management
        Sig.CircuitBreakerSupervisor,
        # The tasks circuit-breaker calls run in, unlinked from their callers
        {Task.Supervisor, name: Sig.CircuitBreaker.TaskSupervisor},
        # Nebulex cache for markdown optimization (ADR-0039)
        Sig.Cache,
        # Blackboard storage (documents and message log), then the blackboard system that
        # drives it - the multi-agent communication backbone (ADR-0010, ADR-0058)
        Blackboard.Storage.Ets,
        Blackboard.Server,
        # OSINT Provider Registry - Real provider management with blackboard integration
        Sig.OSINT.ProviderRegistry,
        Sig.Chat,
        # Agent Registry for intelligent agent management
        {Registry, keys: :unique, name: Sig.AgentRegistry},
        # Agent system components
        Sig.Agents.Registry,
        Sig.Agents.CoordinationEngine,
        # Investigation societies over the blackboard, chat and OSINT (ADR-0055)
        Sig.Orchestration.AgentSocietyCoordinator,
        # OSINT-specialised agents for the labs (SigWeb.LabsLive.Index)
        Sig.OSINT.AgentIntegration
      ] ++
        telemetry_ui_children() ++
        [
          # Oban for background job processing
          {Oban, oban_config()},
          # The API rate limit table, before the endpoint serves requests
          SigWeb.Plugs.RateLimit.Table,
          # Start to serve requests, typically the last entry
          SigWeb.Endpoint
        ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Sig.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    SigWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  # TelemetryUI for the metrics dashboard. It writes to Postgres on a timer, so it is
  # disabled where the database is not its own (`config :sig, :telemetry_ui_enabled`).
  @doc false
  def telemetry_ui_children do
    if Application.get_env(:sig, :telemetry_ui_enabled, true) do
      [{TelemetryUI, telemetry_ui_config()}]
    else
      []
    end
  end

  defp telemetry_ui_config do
    Sig.Telemetry.Config.config()
  end

  defp oban_config do
    Application.fetch_env!(:sig, Oban)
  end
end
