defmodule SigWeb.Telemetry do
  @moduledoc """
  Telemetry supervisor for Phoenix application metrics and monitoring.

  This module sets up telemetry metrics collection and reporting for the Sig
  application. It defines and starts telemetry pollers and reporters that
  collect application performance data.

  ## Metrics Collected

  - HTTP request metrics (duration, count, status codes)
  - Phoenix LiveView metrics (mount time, render time)
  - VM metrics (memory usage, process count, garbage collection)
  - Database metrics (query time, connection pool)

  ## Configuration

  Metrics are automatically started as part of the application supervision tree.
  The telemetry poller runs periodic measurements every 10 seconds by default.

  The database health measurement (`measure_database_health/0`, a `SELECT 1` on `Sig.Repo`)
  runs only where the database is the application's own
  (`config :sig, :telemetry_database_health`, default `true`). Tests turn it off: under the
  SQL sandbox the poller would borrow a running test's connection, and a test that ends
  during the query takes the connection down with it.

  ## Usage

  This module is typically started by the main application supervisor:

      children = [
        SigWeb.Telemetry,
        # ... other children
      ]
  """

  use Supervisor
  import Telemetry.Metrics

  alias Ecto.Adapters.SQL

  def start_link(arg) do
    Supervisor.start_link(__MODULE__, arg, name: __MODULE__)
  end

  @impl true
  def init(_arg) do
    children = [
      # Telemetry poller will execute the given period measurements
      # every 10_000ms. Learn more here: https://hexdocs.pm/telemetry_metrics
      {:telemetry_poller, measurements: periodic_measurements(), period: 10_000}
      # Add reporters as children of your supervision tree.
      # {Telemetry.Metrics.ConsoleReporter, metrics: metrics()}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end

  def metrics do
    [
      # Phoenix Metrics
      summary("phoenix.endpoint.start.system_time",
        unit: {:native, :millisecond}
      ),
      summary("phoenix.endpoint.stop.duration",
        unit: {:native, :millisecond}
      ),
      summary("phoenix.router_dispatch.start.system_time",
        tags: [:route],
        unit: {:native, :millisecond}
      ),
      summary("phoenix.router_dispatch.exception.duration",
        tags: [:route],
        unit: {:native, :millisecond}
      ),
      summary("phoenix.router_dispatch.stop.duration",
        tags: [:route],
        unit: {:native, :millisecond}
      ),
      summary("phoenix.socket_connected.duration",
        unit: {:native, :millisecond}
      ),
      sum("phoenix.socket_drain.count"),
      summary("phoenix.channel_joined.duration",
        unit: {:native, :millisecond}
      ),
      summary("phoenix.channel_handled_in.duration",
        tags: [:event],
        unit: {:native, :millisecond}
      ),

      # LiveView Enhanced Metrics
      summary("phoenix.live_view.mount.duration",
        tags: [:view, :connected],
        unit: {:native, :millisecond},
        description: "Time spent mounting LiveView"
      ),
      summary("phoenix.live_view.handle_event.duration",
        tags: [:view, :event],
        unit: {:native, :millisecond},
        description: "Time spent handling LiveView events"
      ),
      summary("phoenix.live_view.render.duration",
        tags: [:view, :kind],
        unit: {:native, :millisecond},
        description: "Time spent rendering LiveView templates"
      ),

      # Database Metrics
      summary("sig.repo.query.total_time",
        unit: {:native, :millisecond},
        description: "The sum of the other measurements"
      ),
      summary("sig.repo.query.decode_time",
        unit: {:native, :millisecond},
        description: "The time spent decoding the data received from the database"
      ),
      summary("sig.repo.query.query_time",
        unit: {:native, :millisecond},
        description: "The time spent executing the query"
      ),
      summary("sig.repo.query.queue_time",
        unit: {:native, :millisecond},
        description: "The time spent waiting for a database connection"
      ),
      summary("sig.repo.query.idle_time",
        unit: {:native, :millisecond},
        description:
          "The time the connection spent waiting before being checked out for the query"
      ),

      # Sig/Prismatic Multi-Agent System Metrics
      counter("sig.agent.interaction.count",
        tags: [:agent_type, :interaction_type, :status],
        description: "Total number of agent interactions"
      ),
      summary("sig.agent.interaction.duration",
        tags: [:agent_type, :interaction_type],
        unit: {:native, :millisecond},
        description: "Time spent in agent interactions"
      ),
      counter("sig.agent.error.count",
        tags: [:agent_type, :error_type],
        description: "Total number of agent errors"
      ),

      # LLM Client Metrics
      counter("sig.llm_client.request.count",
        tags: [:adapter, :model, :status],
        description: "Total number of LLM client requests"
      ),
      summary("sig.llm_client.request.duration",
        tags: [:adapter, :model],
        unit: {:native, :millisecond},
        description: "Time spent on LLM client requests"
      ),
      summary("sig.llm_client.token.usage",
        tags: [:adapter, :model, :token_type],
        description: "Token usage for LLM requests"
      ),
      summary("sig.llm_client.cost.total",
        tags: [:adapter, :model],
        description: "Estimated cost of LLM requests"
      ),

      # Blackboard System Metrics
      counter("sig.blackboard.operation.count",
        tags: [:operation, :data_type, :status],
        description: "Total number of blackboard operations"
      ),
      summary("sig.blackboard.operation.duration",
        tags: [:operation, :data_type],
        unit: {:native, :millisecond},
        description: "Time spent on blackboard operations"
      ),
      summary("sig.blackboard.memory.usage",
        unit: {:byte, :kilobyte},
        description: "Memory usage of blackboard system"
      ),
      counter("sig.blackboard.state.changes",
        tags: [:change_type],
        description: "Total number of blackboard state changes"
      ),

      # Documentation System Metrics
      counter("sig.documentation.access.count",
        tags: [:doc_type, :source],
        description: "Documentation access patterns"
      ),
      summary("sig.documentation.processing.duration",
        tags: [:doc_type, :operation],
        unit: {:native, :millisecond},
        description: "Time spent processing documentation"
      ),

      # System Health Metrics
      counter("sig.system.health_check.count",
        tags: [:component, :status],
        description: "System health check results"
      ),
      summary("sig.system.startup.duration",
        tags: [:component],
        unit: {:native, :millisecond},
        description: "Time spent starting system components"
      ),

      # VM Metrics
      summary("vm.memory.total", unit: {:byte, :kilobyte}),
      summary("vm.memory.processes", unit: {:byte, :kilobyte}),
      summary("vm.memory.atom", unit: {:byte, :kilobyte}),
      summary("vm.memory.binary", unit: {:byte, :kilobyte}),
      summary("vm.memory.ets", unit: {:byte, :kilobyte}),
      summary("vm.total_run_queue_lengths.total"),
      summary("vm.total_run_queue_lengths.cpu"),
      summary("vm.total_run_queue_lengths.io"),

      # Enhanced System Metrics
      summary("vm.system_counts.process_count"),
      summary("vm.system_counts.atom_count"),
      summary("vm.system_counts.port_count"),
      summary("vm.system_info.schedulers"),
      summary("vm.system_info.logical_processors")
    ]
  end

  @doc false
  # The poller's measurements; the database one only with `:telemetry_database_health`
  def periodic_measurements(
        database_health? \\ Application.get_env(:sig, :telemetry_database_health, true)
      ) do
    [
      # VM System Metrics
      {__MODULE__, :measure_vm_memory, []},
      {__MODULE__, :measure_vm_system_counts, []},
      {__MODULE__, :measure_vm_system_info, []},

      # Sig System Health Metrics
      {__MODULE__, :measure_system_health, []},
      {__MODULE__, :measure_agent_status, []},
      {__MODULE__, :measure_blackboard_health, []}
    ] ++ if(database_health?, do: [{__MODULE__, :measure_database_health, []}], else: [])
  end

  @doc """
  Executes periodic VM memory measurements.
  """
  def measure_vm_memory do
    memory = :erlang.memory()

    :telemetry.execute([:vm, :memory, :total], %{total: memory[:total]}, %{})
    :telemetry.execute([:vm, :memory, :processes], %{processes: memory[:processes]}, %{})
    :telemetry.execute([:vm, :memory, :atom], %{atom: memory[:atom]}, %{})
    :telemetry.execute([:vm, :memory, :binary], %{binary: memory[:binary]}, %{})
    :telemetry.execute([:vm, :memory, :ets], %{ets: memory[:ets]}, %{})
  end

  @doc """
  Executes periodic VM system count measurements.
  """
  def measure_vm_system_counts do
    process_count = :erlang.system_info(:process_count)
    atom_count = :erlang.system_info(:atom_count)
    port_count = :erlang.system_info(:port_count)

    :telemetry.execute([:vm, :system_counts, :process_count], %{count: process_count}, %{})
    :telemetry.execute([:vm, :system_counts, :atom_count], %{count: atom_count}, %{})
    :telemetry.execute([:vm, :system_counts, :port_count], %{count: port_count}, %{})
  end

  @doc """
  Executes periodic VM system info measurements.
  """
  def measure_vm_system_info do
    schedulers = :erlang.system_info(:schedulers)
    logical_processors = :erlang.system_info(:logical_processors) || 1

    :telemetry.execute([:vm, :system_info, :schedulers], %{count: schedulers}, %{})

    :telemetry.execute(
      [:vm, :system_info, :logical_processors],
      %{count: logical_processors},
      %{}
    )
  end

  @doc """
  Executes periodic system health measurements of the components that need no database.
  """
  def measure_system_health do
    for component <- [:phoenix, :telemetry], do: emit_health(component, :healthy)
  end

  @doc """
  Executes the periodic database health measurement: `:healthy` when `Sig.Repo` answers a
  `SELECT 1`, else `:error`.
  """
  def measure_database_health, do: emit_health(:database, check_database_health())

  defp emit_health(component, status) do
    :telemetry.execute([:sig, :system, :health_check], %{count: 1}, %{
      component: component,
      status: status
    })
  end

  @doc """
  Executes periodic agent status measurements.
  """
  def measure_agent_status do
    # The poller measures once as it starts, before the application starts the registry
    # (a measurement that raises is dropped from the poller for good)
    active_count =
      if Process.whereis(Sig.AgentRegistry), do: Registry.count(Sig.AgentRegistry), else: 0

    :telemetry.execute([:sig, :agent, :status], %{active_count: active_count}, %{})
  end

  @doc """
  Executes periodic blackboard health measurements.
  """
  def measure_blackboard_health do
    # The VM's memory stands in for the blackboard's own until it reports one
    :telemetry.execute(
      [:sig, :blackboard, :health],
      %{memory_usage: :erlang.memory(:total), status: :healthy},
      %{}
    )
  end

  # Private helper functions

  # The repo may not be started yet (the poller measures as it starts, before Sig.Repo); a
  # failed query (no connection, or none this process may use) answers an error tuple
  defp check_database_health do
    with pid when is_pid(pid) <- Process.whereis(Sig.Repo),
         {:ok, _result} <- SQL.query(Sig.Repo, "SELECT 1", []) do
      :healthy
    else
      _not_started_or_error -> :error
    end
  end

  @doc """
  Helper function to emit agent interaction telemetry.

  ## Examples

      SigWeb.Telemetry.emit_agent_interaction(:code_agent, :message_processed, 150, :success)
  """
  def emit_agent_interaction(agent_type, interaction_type, duration_ms, status) do
    :telemetry.execute(
      [:sig, :agent, :interaction],
      %{
        # Convert to nanoseconds
        duration: duration_ms * 1_000_000,
        count: 1
      },
      %{
        agent_type: agent_type,
        interaction_type: interaction_type,
        status: status
      }
    )
  end

  @doc """
  Helper function to emit LLM client request telemetry.

  ## Examples

      SigWeb.Telemetry.emit_llm_request(:openai, :gpt4, 2500, 150, 0.03, :success)
  """
  def emit_llm_request(adapter, model, duration_ms, tokens, cost, status) do
    :telemetry.execute(
      [:sig, :llm_client, :request],
      %{
        # Convert to nanoseconds
        duration: duration_ms * 1_000_000,
        count: 1
      },
      %{
        adapter: adapter,
        model: model,
        status: status
      }
    )

    :telemetry.execute([:sig, :llm_client, :token, :usage], %{tokens: tokens}, %{
      adapter: adapter,
      model: model,
      token_type: :total
    })

    :telemetry.execute([:sig, :llm_client, :cost, :total], %{cost: cost}, %{
      adapter: adapter,
      model: model
    })
  end

  @doc """
  Helper function to emit blackboard operation telemetry.

  ## Examples

      SigWeb.Telemetry.emit_blackboard_operation(:write, :message, 50, :success)
  """
  def emit_blackboard_operation(operation, data_type, duration_ms, status) do
    :telemetry.execute(
      [:sig, :blackboard, :operation],
      %{
        # Convert to nanoseconds
        duration: duration_ms * 1_000_000,
        count: 1
      },
      %{
        operation: operation,
        data_type: data_type,
        status: status
      }
    )
  end

  @doc """
  Helper function to emit documentation access telemetry.

  ## Examples

      SigWeb.Telemetry.emit_documentation_access(:adr, :web_browser)
  """
  def emit_documentation_access(doc_type, source) do
    :telemetry.execute([:sig, :documentation, :access], %{count: 1}, %{
      doc_type: doc_type,
      source: source
    })
  end
end
