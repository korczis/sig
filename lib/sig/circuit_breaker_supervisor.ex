defmodule Sig.CircuitBreakerSupervisor do
  @moduledoc """
  Dynamic supervisor for managing circuit breaker processes.

  This supervisor manages circuit breaker instances that are created on-demand
  when LLM backends need fault tolerance. Each circuit breaker is a separate
  GenServer process that tracks the health of a specific backend.

  ## Architecture

  The supervisor uses a `:one_for_one` restart strategy, meaning if a circuit
  breaker process crashes, only that specific process is restarted. This ensures
  that failures in one backend's circuit breaker don't affect others.

  ## Usage

  Circuit breakers are started automatically by the `Sig.CircuitBreaker` module
  when needed. This supervisor is added to the application supervision tree to
  manage these dynamic processes.

  """

  use DynamicSupervisor

  require Logger

  ## Public API

  @doc """
  Start the CircuitBreakerSupervisor.
  """
  def start_link(init_arg \\ []) do
    DynamicSupervisor.start_link(__MODULE__, init_arg, name: __MODULE__)
  end

  @doc """
  Start a new circuit breaker under this supervisor.

  ## Parameters

  - `circuit_breaker_name` - Atom identifying the circuit breaker
  - `opts` - Optional configuration for the circuit breaker

  ## Returns

  - `{:ok, pid}` - Circuit breaker started successfully
  - `{:error, reason}` - Failed to start circuit breaker

  """
  def start_circuit_breaker(circuit_breaker_name, opts \\ [])
      when is_atom(circuit_breaker_name) do
    child_spec = {
      Sig.CircuitBreaker,
      Keyword.put(opts, :name, circuit_breaker_name)
    }

    case DynamicSupervisor.start_child(__MODULE__, child_spec) do
      {:ok, pid} ->
        Logger.debug("Started circuit breaker",
          name: circuit_breaker_name,
          pid: inspect(pid)
        )

        {:ok, pid}

      {:error, {:already_started, pid}} ->
        Logger.debug("Circuit breaker already started",
          name: circuit_breaker_name,
          pid: inspect(pid)
        )

        {:ok, pid}

      {:error, reason} = error ->
        Logger.error("Failed to start circuit breaker",
          name: circuit_breaker_name,
          reason: inspect(reason)
        )

        error
    end
  end

  @doc """
  Stop a circuit breaker.

  ## Parameters

  - `circuit_breaker_name` - Atom identifying the circuit breaker

  ## Returns

  - `:ok` - Circuit breaker stopped successfully
  - `{:error, reason}` - Failed to stop circuit breaker

  """
  def stop_circuit_breaker(circuit_breaker_name) when is_atom(circuit_breaker_name) do
    case Registry.lookup(Sig.CircuitBreaker.Registry, circuit_breaker_name) do
      [{pid, _}] when is_pid(pid) ->
        case DynamicSupervisor.terminate_child(__MODULE__, pid) do
          :ok ->
            Logger.debug("Stopped circuit breaker", name: circuit_breaker_name)
            :ok

          {:error, reason} = error ->
            Logger.error("Failed to stop circuit breaker",
              name: circuit_breaker_name,
              reason: inspect(reason)
            )

            error
        end

      [] ->
        Logger.debug("Circuit breaker not found", name: circuit_breaker_name)
        :ok
    end
  end

  @doc """
  List all running circuit breakers.

  ## Returns

  List of `{name, pid}` tuples for all active circuit breakers.

  """
  def list_circuit_breakers do
    Registry.select(Sig.CircuitBreaker.Registry, [{{:"$1", :"$2", :_}, [], [{{:"$1", :"$2"}}]}])
  end

  @doc """
  Get count of active circuit breakers.

  ## Returns

  Integer count of currently running circuit breaker processes.

  """
  def count_circuit_breakers do
    DynamicSupervisor.count_children(__MODULE__)
  end

  ## DynamicSupervisor Callbacks

  @impl DynamicSupervisor
  def init(_init_arg) do
    Logger.info("CircuitBreakerSupervisor started")

    DynamicSupervisor.init(
      strategy: :one_for_one,
      max_restarts: 10,
      max_seconds: 60
    )
  end
end
