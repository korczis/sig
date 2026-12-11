defmodule Blackboard.Server do
  @moduledoc """
  GenServer that maintains the Blackboard system state.

  This server initializes and maintains the Blackboard system state,
  making it available to the entire application. It handles the coordination
  between storage, WAL, and PubSub systems.

  ## Responsibilities

  - Initialize Blackboard.Core.Ets with proper adapters
  - Maintain system state in a supervised process
  - Provide state access for API calls
  - Handle system lifecycle events
  - Monitor system health and statistics

  ## State Management

  The server maintains the Blackboard state and makes it available through
  the Registry or by direct calls. This ensures that all API operations
  can access the properly initialized system state.
  """

  use GenServer
  require Logger

  alias Blackboard.Core.Ets
  alias Blackboard.Wal.Memory, as: WalMemory
  alias Phoenix.PubSub

  @pubsub_name Sig.PubSub

  # -- Public API --

  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Get the current Blackboard state for API operations.
  """
  def get_state do
    GenServer.call(__MODULE__, :get_state)
  end

  @doc """
  Get system statistics.
  """
  def get_stats do
    GenServer.call(__MODULE__, :get_stats)
  end

  # -- GenServer Callbacks --

  @impl true
  def init(_opts) do
    Logger.info("[Blackboard.Server] Initializing Blackboard system...")

    # Configure adapters
    adapters = %{
      wal: WalMemory,
      storage: Blackboard.Storage.Ets,
      bus: create_pubsub_adapter(),
      # No policy for now - open access
      policy: nil,
      # No schema validation for now
      schema: nil
    }

    # The WAL table is owned by this server, so the log outlives the processes that append
    WalMemory.ensure_table()

    case Ets.init(%{adapters: adapters, name: Blackboard}) do
      {:ok, state} ->
        Logger.info("[Blackboard.Server] Successfully initialized Blackboard system")

        # Set up periodic statistics logging
        schedule_stats_logging()

        {:ok, %{blackboard_state: state, started_at: DateTime.utc_now()}}

      {:error, code, context} ->
        Logger.error(
          "[Blackboard.Server] Failed to initialize: #{inspect(code)}, context: #{inspect(context)}"
        )

        {:stop, {:init_failed, code, context}}
    end
  end

  @impl true
  def handle_call(:get_state, _from, state) do
    {:reply, {:ok, state.blackboard_state}, state}
  end

  @impl true
  def handle_call(:get_stats, _from, state) do
    storage_stats = state.blackboard_state.adapters.storage.stats()

    system_stats = %{
      started_at: state.started_at,
      uptime_seconds: DateTime.diff(DateTime.utc_now(), state.started_at),
      storage: storage_stats,
      description: Ets.describe(state.blackboard_state)
    }

    {:reply, {:ok, system_stats}, state}
  end

  @impl true
  def handle_info(:log_stats, state) do
    case handle_call(:get_stats, self(), state) do
      {:reply, {:ok, stats}, new_state} ->
        Logger.info("[Blackboard.Server] Stats: #{inspect(stats)}")
        schedule_stats_logging()
        {:noreply, new_state}

      _ ->
        schedule_stats_logging()
        {:noreply, state}
    end
  end

  # -- Private Functions --

  defp create_pubsub_adapter do
    %{
      subscribe: fn topic, _opts ->
        PubSub.subscribe(@pubsub_name, "blackboard:#{topic}")
      end,
      broadcast: fn topic, payload, _opts ->
        PubSub.broadcast(@pubsub_name, "blackboard:#{topic}", {:blackboard_event, payload})
      end,
      topic_for: fn scope -> scope end
    }
  end

  defp schedule_stats_logging do
    # Log stats every 5 minutes
    Process.send_after(self(), :log_stats, 5 * 60 * 1000)
  end
end
