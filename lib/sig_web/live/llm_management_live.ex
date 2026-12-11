defmodule SigWeb.LLMManagementLive do
  @moduledoc """
  Comprehensive LLM Management Dashboard for monitoring and controlling
  all LLM backends in the Sig system.

  This LiveView provides real-time monitoring, configuration, and management
  of OpenAI, Anthropic, Ollama, LM Studio, and Test backends.

  ## Features

  - Real-time health monitoring for all backends
  - Model listing and information for each provider
  - Cost tracking and usage analytics
  - Performance metrics and response times
  - Circuit breaker status monitoring
  - Configuration management
  - Live testing interface
  - Request/response logging

  ## Usage

  Access via `/llm` route for comprehensive LLM management interface. The tabs are
  `overview`, `backends`, `testing` and `monitoring` (`/llm?tab=backends` or
  `/llm/backends`); an unknown tab shows the overview. Backend names from the page are
  matched against the known backends, never turned into new atoms.
  """

  use SigWeb, :live_view

  alias Sig.LLM.Client

  require Logger

  @backend_configs %{
    test: %{
      name: "Test Backend",
      icon: "🧪",
      description: "Mock backend for testing and development",
      color: "bg-green-100 text-green-800 dark:bg-green-900 dark:text-green-300"
    },
    openai: %{
      name: "OpenAI",
      icon: "🤖",
      description: "GPT-4, GPT-3.5, and other OpenAI models",
      color: "bg-blue-100 text-blue-800 dark:bg-blue-900 dark:text-blue-300"
    },
    anthropic: %{
      name: "Anthropic",
      icon: "🧠",
      description: "Claude Opus, Sonnet and Haiku models",
      color: "bg-purple-100 text-purple-800 dark:bg-purple-900 dark:text-purple-300"
    },
    ollama: %{
      name: "Ollama",
      icon: "🦙",
      description: "Local LLM inference with Ollama",
      color: "bg-orange-100 text-orange-800 dark:bg-orange-900 dark:text-orange-300"
    },
    lm_studio: %{
      name: "LM Studio",
      icon: "🏠",
      description: "Local LLM inference with LM Studio",
      color: "bg-indigo-100 text-indigo-800 dark:bg-indigo-900 dark:text-indigo-300"
    }
  }

  @tabs ["overview", "backends", "testing", "monitoring"]

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      # Refresh every 5 seconds
      :timer.send_interval(5000, :refresh_status)
    end

    socket =
      socket
      |> assign(:page_title, "LLM Management")
      |> assign(:selected_tab, "overview")
      |> assign(:backend_configs, @backend_configs)
      |> assign(:backend_status, %{})
      |> assign(:backend_models, %{})
      |> assign(:model_errors, %{})
      |> assign(:test_results, %{})
      |> assign(:test_running, MapSet.new())
      |> refresh_all_status()

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"tab" => tab}, _uri, socket) do
    {:noreply, assign(socket, :selected_tab, known_tab(tab))}
  end

  def handle_params(_params, _uri, socket) do
    {:noreply, socket}
  end

  @impl true
  def handle_event("switch_tab", %{"tab" => tab}, socket) do
    {:noreply, push_patch(socket, to: "/llm?tab=#{known_tab(tab)}")}
  end

  def handle_event("refresh_status", _params, socket) do
    {:noreply, refresh_all_status(socket)}
  end

  def handle_event(event, %{"backend" => backend_str}, socket)
      when event in ["refresh_backend", "test_backend", "list_models"] do
    case known_backend(backend_str) do
      {:ok, backend} -> {:noreply, handle_backend_event(event, backend, socket)}
      :error -> {:noreply, socket}
    end
  end

  defp handle_backend_event("refresh_backend", backend, socket),
    do: refresh_backend_status(socket, backend)

  defp handle_backend_event("test_backend", backend, socket) do
    pid = self()

    # Run the test outside the LiveView process; `$callers` keeps its test stubs reachable
    {:ok, _task} = Task.start(fn -> run_backend_test(pid, backend) end)

    assign(socket, :test_running, MapSet.put(socket.assigns.test_running, backend))
  end

  defp handle_backend_event("list_models", backend, socket) do
    case Client.list_models(backend) do
      {:ok, models} ->
        socket
        |> assign(:backend_models, Map.put(socket.assigns.backend_models, backend, models))
        |> assign(:model_errors, Map.delete(socket.assigns.model_errors, backend))

      {:error, reason} ->
        Logger.warning("Failed to list models for #{backend}: #{inspect(reason)}")
        assign(socket, :model_errors, Map.put(socket.assigns.model_errors, backend, reason))
    end
  end

  defp known_tab(tab) when tab in @tabs, do: tab
  defp known_tab(_tab), do: "overview"

  defp known_backend(backend_str) do
    Enum.find_value(Map.keys(@backend_configs), :error, fn backend ->
      if Atom.to_string(backend) == backend_str, do: {:ok, backend}
    end)
  end

  @impl true
  def handle_info(:refresh_status, socket) do
    {:noreply, refresh_all_status(socket)}
  end

  def handle_info({:test_completed, backend, result}, socket) do
    # Remove from running tests
    running_tests = MapSet.delete(socket.assigns.test_running, backend)

    # Add result
    test_results = Map.put(socket.assigns.test_results, backend, result)

    socket =
      socket
      |> assign(:test_running, running_tests)
      |> assign(:test_results, test_results)

    {:noreply, socket}
  end

  def handle_info(_msg, socket), do: {:noreply, socket}

  defp refresh_all_status(socket) do
    backend_status =
      @backend_configs
      |> Map.keys()
      |> Enum.reduce(%{}, fn backend, acc ->
        status = get_backend_status(backend)
        Map.put(acc, backend, status)
      end)

    assign(socket, :backend_status, backend_status)
  end

  defp refresh_backend_status(socket, backend) do
    status = get_backend_status(backend)
    backend_status = Map.put(socket.assigns.backend_status, backend, status)
    assign(socket, :backend_status, backend_status)
  end

  defp get_backend_status(backend) do
    start_time = System.monotonic_time(:millisecond)

    health_status =
      case Client.health_check(backend) do
        :ok -> :healthy
        {:degraded, issues} -> {:degraded, issues}
        {:error, reason} -> {:unhealthy, reason}
        other -> {:unknown, other}
      end

    response_time = System.monotonic_time(:millisecond) - start_time

    circuit_breaker_state = Client.circuit_breaker_state(backend)

    %{
      health: health_status,
      response_time_ms: response_time,
      circuit_breaker: circuit_breaker_state,
      last_checked: DateTime.utc_now()
    }
  end

  defp run_backend_test(pid, backend) do
    test_prompt = "Hello! This is a test message. Please respond briefly."

    start_time = System.monotonic_time(:millisecond)

    result =
      case Client.generate(test_prompt, %{backend: backend, max_tokens: 50}) do
        {:ok, response} ->
          duration = System.monotonic_time(:millisecond) - start_time

          %{
            status: :success,
            response: response.content,
            duration_ms: duration,
            tokens_used: response.metadata.tokens_used,
            model: response.metadata.model
          }

        {:error, reason} ->
          duration = System.monotonic_time(:millisecond) - start_time

          %{
            status: :error,
            error: reason,
            duration_ms: duration
          }
      end

    send(pid, {:test_completed, backend, result})
  end

  defp format_health_status(:healthy), do: {"✅", "Healthy", "text-green-600"}
  defp format_health_status({:degraded, _issues}), do: {"⚠️", "Degraded", "text-yellow-600"}
  defp format_health_status({:unhealthy, _reason}), do: {"❌", "Unhealthy", "text-red-600"}
  defp format_health_status({:unknown, _}), do: {"⚠️", "Unknown", "text-yellow-600"}

  defp format_circuit_breaker_state(:closed), do: {"🟢", "Closed", "text-green-600"}
  defp format_circuit_breaker_state(:open), do: {"🔴", "Open", "text-red-600"}
  defp format_circuit_breaker_state(:half_open), do: {"🟡", "Half-Open", "text-yellow-600"}

  defp format_duration(ms) when ms < 1000, do: "#{ms}ms"
  defp format_duration(ms), do: "#{Float.round(ms / 1000, 2)}s"

  defp format_number(num) when is_integer(num) do
    num
    |> Integer.to_string()
    |> String.graphemes()
    |> Enum.reverse()
    |> Enum.chunk_every(3)
    |> Enum.join(",")
    |> String.reverse()
  end

  defp format_number(num), do: to_string(num)
end
