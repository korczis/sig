defmodule Sig.CircuitBreaker do
  @moduledoc """
  Simple circuit breaker implementation for fault tolerance.

  This module provides a basic circuit breaker pattern to prevent cascade
  failures when calling external services like LLM APIs. It maintains state
  for service health and fails fast when the service is unhealthy.

  ## States

  - `:closed` - Normal operation, calls are passed through
  - `:open` - Service is unhealthy, calls fail immediately
  - `:half_open` - Testing if service has recovered

  ## Configuration

      config :sig, Sig.CircuitBreaker,
        failure_threshold: 5,      # Failures before opening circuit
        recovery_timeout: 60_000,  # Time before trying recovery (ms)
        call_timeout: 30_000       # Individual call timeout (ms)

  ## Usage

      # Call a function with circuit breaker protection
      CircuitBreaker.call(:my_service, fn ->
        external_service_call()
      end)

      # With timeout
      CircuitBreaker.call(:my_service, fn ->
        external_service_call()
      end, timeout: 5_000)

      # With a result classifier: only a server error counts towards opening the breaker
      CircuitBreaker.call(:my_service, &fetch/0,
        failure?: &match?({:error, {:http, status}} when status >= 500, &1)
      )

  ## Failures

  A call fails when its function raises, throws, exits or is killed, when it times out,
  and when its result is a failure by the call's `:failure?` classifier. The default
  classifier, `failed_result?/1`, takes an `{:error, _}` tuple for a failure, so a service
  that answers with errors opens the breaker as one that crashes does.

  """

  use GenServer

  require Logger

  alias Sig.CallerBoundTask

  @type state :: :closed | :open | :half_open
  @type circuit_breaker :: atom()
  @type call_result :: {:ok, term()} | {:error, term()}

  @default_config %{
    failure_threshold: 5,
    recovery_timeout: 60_000,
    call_timeout: 30_000
  }

  @registry_name Sig.CircuitBreaker.Registry

  ## Public API

  @doc """
  Call a function with circuit breaker protection.

  ## Parameters

  - `circuit_breaker` - Atom identifying the circuit breaker
  - `function` - Function to call
  - `opts` - Optional configuration:
    - `:timeout` - how long the call may run, in ms (default 30_000)
    - `:failure?` - `(result -> boolean)`, whether a returned result is a failure
      (default `failed_result?/1`)

  ## Returns

  - `{:ok, result}` - Function returned `result`; a result the classifier takes for a
    failure is still returned, and counts towards opening the breaker
  - `{:error, reason}` - Function failed or circuit breaker is open: `{:exception, e}`,
    `{:throw, value}`, `{:exit, reason}`, `:timeout` or `:circuit_breaker_open`

  The function runs in a task unlinked from the caller, so a function that raises, exits
  or is killed fails the call instead of taking the caller down; a caller that goes away
  stops the task. Every such failure, a timeout (after which the task is shut down) and a
  failed result count towards opening the breaker.
  """
  @spec call(circuit_breaker(), (-> term()), keyword()) :: call_result()
  def call(circuit_breaker, function, opts \\ [])
      when is_atom(circuit_breaker) and is_function(function, 0) do
    timeout = Keyword.get(opts, :timeout, @default_config.call_timeout)
    failure? = Keyword.get(opts, :failure?, &failed_result?/1)

    case get_circuit_state(circuit_breaker) do
      :closed ->
        circuit_breaker |> execute_call(function, timeout, failure?) |> elem(1)

      :open ->
        {:error, :circuit_breaker_open}

      :half_open ->
        execute_test_call(circuit_breaker, function, timeout, failure?)

      {:error, reason} ->
        {:error, {:circuit_breaker_error, reason}}
    end
  end

  @doc """
  The default result classifier of `call/3`: an `{:error, _}` tuple is a failure,
  anything else a success.

      iex> Sig.CircuitBreaker.failed_result?({:error, :service_unavailable})
      true
      iex> Sig.CircuitBreaker.failed_result?({:ok, "answer"})
      false
  """
  @spec failed_result?(term()) :: boolean()
  def failed_result?({:error, _reason}), do: true
  def failed_result?(_result), do: false

  @doc """
  Get the current state of a circuit breaker.

  ## Parameters

  - `circuit_breaker` - Atom identifying the circuit breaker

  ## Returns

  - `:closed` - Normal operation
  - `:open` - Failing fast
  - `:half_open` - Testing recovery
  - `{:error, reason}` - Error getting state

  """
  @spec state(circuit_breaker()) :: state() | {:error, term()}
  def state(circuit_breaker) when is_atom(circuit_breaker) do
    get_circuit_state(circuit_breaker)
  end

  @doc """
  Reset a circuit breaker to closed state.

  ## Parameters

  - `circuit_breaker` - Atom identifying the circuit breaker

  """
  @spec reset(circuit_breaker()) :: :ok | {:error, term()}
  def reset(circuit_breaker) when is_atom(circuit_breaker) do
    case lookup_circuit_breaker(circuit_breaker) do
      {:ok, pid} ->
        try do
          GenServer.call(pid, :reset, 5_000)
        catch
          :exit, {:timeout, _} ->
            {:error, :timeout}

          :exit, reason ->
            {:error, {:exit, reason}}
        end

      {:error, :not_found} ->
        :ok
    end
  end

  @doc """
  Get statistics for a circuit breaker.

  ## Parameters

  - `circuit_breaker` - Atom identifying the circuit breaker

  ## Returns

  Map containing circuit breaker statistics.

  """
  @spec stats(circuit_breaker()) :: map() | {:error, term()}
  def stats(circuit_breaker) when is_atom(circuit_breaker) do
    case lookup_circuit_breaker(circuit_breaker) do
      {:ok, pid} ->
        try do
          GenServer.call(pid, :get_stats, 5_000)
        catch
          :exit, {:timeout, _} ->
            {:error, :timeout}

          :exit, reason ->
            {:error, {:exit, reason}}
        end

      {:error, :not_found} ->
        {:error, :not_found}
    end
  end

  ## Child Spec for Supervision

  @doc false
  def child_spec(opts) do
    name = Keyword.fetch!(opts, :name)

    %{
      id: {__MODULE__, name},
      start: {__MODULE__, :start_link, [opts]},
      type: :worker,
      restart: :permanent,
      shutdown: 5_000
    }
  end

  ## GenServer Implementation

  @doc false
  def start_link(opts) do
    name = Keyword.fetch!(opts, :name)
    registry_name = Keyword.get(opts, :registry, @registry_name)

    GenServer.start_link(
      __MODULE__,
      opts,
      name: {:via, Registry, {registry_name, name}}
    )
  end

  @impl true
  def init(opts) do
    name = Keyword.fetch!(opts, :name)
    custom_config = Keyword.get(opts, :config, %{})
    config = Map.merge(@default_config, Map.new(custom_config))

    state = %{
      name: name,
      state: :closed,
      failure_count: 0,
      success_count: 0,
      last_failure_time: nil,
      last_success_time: nil,
      config: config,
      half_open_calls: 0
    }

    Logger.debug("Circuit breaker started", name: name, config: config)

    {:ok, state}
  end

  @impl true
  def handle_call(:get_state, _from, state) do
    current_state = maybe_transition_to_half_open(state)
    {:reply, current_state.state, current_state}
  end

  def handle_call(:reset, _from, state) do
    new_state = %{
      state
      | state: :closed,
        failure_count: 0,
        last_failure_time: nil,
        half_open_calls: 0
    }

    Logger.info("Circuit breaker reset", name: state.name)
    {:reply, :ok, new_state}
  end

  def handle_call(:get_stats, _from, state) do
    current_state = maybe_transition_to_half_open(state)

    stats = %{
      name: current_state.name,
      state: current_state.state,
      failure_count: current_state.failure_count,
      success_count: current_state.success_count,
      last_failure_time: current_state.last_failure_time,
      last_success_time: current_state.last_success_time,
      config: current_state.config
    }

    {:reply, stats, current_state}
  end

  def handle_call({:record_success}, _from, state) do
    current_time = System.monotonic_time(:millisecond)

    new_state = %{
      state
      | state: :closed,
        failure_count: 0,
        success_count: state.success_count + 1,
        last_failure_time: nil,
        last_success_time: current_time,
        half_open_calls: 0
    }

    {:reply, :ok, new_state}
  end

  def handle_call({:record_failure}, _from, state) do
    new_failure_count = state.failure_count + 1
    current_time = System.monotonic_time(:millisecond)

    new_state =
      if new_failure_count >= state.config.failure_threshold do
        Logger.warning("Circuit breaker opened",
          name: state.name,
          failures: new_failure_count,
          threshold: state.config.failure_threshold
        )

        %{
          state
          | state: :open,
            failure_count: new_failure_count,
            last_failure_time: current_time,
            half_open_calls: 0
        }
      else
        %{
          state
          | failure_count: new_failure_count,
            last_failure_time: current_time
        }
      end

    {:reply, :ok, new_state}
  end

  def handle_call({:record_half_open_attempt}, _from, state) do
    new_state = %{state | half_open_calls: state.half_open_calls + 1}
    {:reply, :ok, new_state}
  end

  ## Private Functions

  defp get_circuit_state(circuit_breaker) do
    case lookup_circuit_breaker(circuit_breaker) do
      {:ok, pid} ->
        try do
          GenServer.call(pid, :get_state, 5_000)
        catch
          :exit, {:timeout, _} ->
            {:error, :timeout}

          :exit, reason ->
            {:error, {:exit, reason}}
        end

      {:error, :not_found} ->
        case ensure_circuit_breaker_started(circuit_breaker) do
          :ok -> :closed
          {:error, reason} -> {:error, reason}
        end
    end
  end

  defp lookup_circuit_breaker(circuit_breaker) do
    case Registry.lookup(@registry_name, circuit_breaker) do
      [{pid, _}] when is_pid(pid) ->
        if Process.alive?(pid) do
          {:ok, pid}
        else
          {:error, :not_found}
        end

      [] ->
        {:error, :not_found}
    end
  end

  # Runs the call, records its outcome and answers `{outcome, reply}`: the outcome is
  # `:success` or `:failure`, the reply what call/3 returns
  defp execute_call(circuit_breaker, function, timeout, failure?) do
    # Unlinked from the caller and stopped when the caller goes away (killed, or a cancelled
    # LiveView task): nothing waits for its result then
    task = CallerBoundTask.async(function)

    {outcome, reply} =
      case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
        {:ok, result} -> {classify(failure?, result), {:ok, result}}
        {:exit, reason} -> {:failure, {:error, failure(reason)}}
        nil -> {:failure, {:error, :timeout}}
      end

    case outcome do
      :success -> record_success(circuit_breaker)
      :failure -> record_failure(circuit_breaker)
    end

    {outcome, reply}
  end

  # The call's result classifier decides; a classifier that cannot judge a result counts
  # it as a failure
  defp classify(failure?, result) do
    if failure?.(result), do: :failure, else: :success
  rescue
    _exception -> :failure
  end

  # How the task ended, in the terms call/3 reports
  defp failure({{:nocatch, value}, _stacktrace}), do: {:throw, value}

  defp failure({exception, stacktrace}) when is_exception(exception) and is_list(stacktrace),
    do: {:exception, exception}

  defp failure(reason), do: {:exit, reason}

  defp execute_test_call(circuit_breaker, function, timeout, failure?) do
    record_half_open_attempt(circuit_breaker)

    case execute_call(circuit_breaker, function, timeout, failure?) do
      {:success, reply} ->
        Logger.info("Circuit breaker test call succeeded, closing circuit",
          name: circuit_breaker
        )

        reply

      {:failure, reply} ->
        Logger.warning("Circuit breaker test call failed, reopening circuit",
          name: circuit_breaker
        )

        reply
    end
  end

  defp record_success(circuit_breaker) do
    case lookup_circuit_breaker(circuit_breaker) do
      {:ok, pid} ->
        try do
          GenServer.call(pid, {:record_success}, 5_000)
        catch
          :exit, _ -> :ok
        end

      {:error, :not_found} ->
        :ok
    end
  end

  defp record_failure(circuit_breaker) do
    case lookup_circuit_breaker(circuit_breaker) do
      {:ok, pid} ->
        try do
          GenServer.call(pid, {:record_failure}, 5_000)
        catch
          :exit, _ -> :ok
        end

      {:error, :not_found} ->
        :ok
    end
  end

  defp record_half_open_attempt(circuit_breaker) do
    case lookup_circuit_breaker(circuit_breaker) do
      {:ok, pid} ->
        try do
          GenServer.call(pid, {:record_half_open_attempt}, 5_000)
        catch
          :exit, _ -> :ok
        end

      {:error, :not_found} ->
        :ok
    end
  end

  defp maybe_transition_to_half_open(%{state: :open} = state) do
    current_time = System.monotonic_time(:millisecond)
    time_since_failure = current_time - (state.last_failure_time || 0)

    if time_since_failure >= state.config.recovery_timeout do
      Logger.info("Circuit breaker transitioning to half-open", name: state.name)
      %{state | state: :half_open, half_open_calls: 0}
    else
      state
    end
  end

  defp maybe_transition_to_half_open(state), do: state

  defp ensure_circuit_breaker_started(name) do
    case lookup_circuit_breaker(name) do
      {:ok, _pid} ->
        :ok

      {:error, :not_found} ->
        start_circuit_breaker(name)
    end
  end

  defp start_circuit_breaker(name) do
    spec = {__MODULE__, [name: name]}

    case DynamicSupervisor.start_child(Sig.CircuitBreakerSupervisor, spec) do
      {:ok, _pid} ->
        :ok

      {:error, {:already_started, _pid}} ->
        :ok

      {:error, reason} ->
        Logger.error("Failed to start circuit breaker", name: name, reason: reason)
        {:error, reason}
    end
  rescue
    error ->
      Logger.error("Exception starting circuit breaker", name: name, error: inspect(error))
      {:error, {:exception, error}}
  end
end
