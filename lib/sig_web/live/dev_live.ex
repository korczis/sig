defmodule SigWeb.DevLive do
  @moduledoc """
  Comprehensive Developer Tools Interface

  Enhanced developer tools providing access to system diagnostics, Mix tasks,
  and multichat functionality for testing LLM backends. Integrates with the
  Blackboard system and provides real-time updates.
  """

  use SigWeb, :live_view
  on_mount SigWeb.LiveHelpers

  alias Sig.LLM.Client, as: LLMClient
  alias Phoenix.PubSub

  # The LLM backends the chat's selector offers
  @backends ~w(test openai anthropic ollama lm_studio)

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      # Subscribe to system events for real-time updates
      PubSub.subscribe(Sig.PubSub, "system:status")
    end

    {:ok,
     socket
     |> assign(:page_title, "Developer Tools")
     |> assign(:current_page, "dev")
     |> assign_system_info()
     |> assign_mix_tasks()
     |> assign_chat_state()
     |> assign(:guidelines_collapsed, true)
     |> assign(:typing_indicator, nil)}
  end

  @impl true
  def handle_info({:agent_typing, agent_name}, socket) do
    # Update typing indicator when a typing message is received
    socket = assign(socket, :typing_indicator, "#{agent_name} is typing...")

    # Remove the typing indicator after a short delay
    Process.send_after(self(), :clear_typing_indicator, 1500)

    {:noreply, socket}
  end

  def handle_info(:clear_typing_indicator, socket) do
    {:noreply, assign(socket, :typing_indicator, nil)}
  end

  def handle_info({:system_update, _data}, socket) do
    # Refresh system info on updates
    {:noreply, assign_system_info(socket)}
  end

  def handle_info(
        {:llm_timeout, ref},
        %{assigns: %{is_loading: true, current_task_ref: ref}} = socket
      ) do
    error_message = %{
      id: generate_id(),
      role: "error",
      content: "Request timed out after 20 seconds",
      backend: "timeout",
      timestamp: DateTime.utc_now()
    }

    socket =
      socket
      |> update(:chat_history, &[error_message | &1])
      |> assign(:is_loading, false)
      |> assign(:current_task_ref, nil)

    {:noreply, socket}
  end

  def handle_info({:llm_timeout, _old_ref}, socket) do
    # Ignore timeout for old requests
    {:noreply, socket}
  end

  def handle_info({:task_output, task_id, line}, socket) do
    task_output =
      socket.assigns.task_output
      |> Map.update!(task_id, fn task ->
        %{task | output: task.output ++ [line]}
      end)

    {:noreply, assign(socket, :task_output, task_output)}
  end

  def handle_info({:task_completed, task_id, exit_code}, socket) do
    task_output =
      socket.assigns.task_output
      |> Map.update!(task_id, fn task ->
        %{
          task
          | status: if(exit_code == 0, do: :success, else: :error),
            exit_code: exit_code,
            completed_at: DateTime.utc_now()
        }
      end)

    running_tasks = MapSet.delete(socket.assigns.running_tasks, task_id)

    socket
    |> assign(:task_output, task_output)
    |> assign(:running_tasks, running_tasks)
    |> then(&{:noreply, &1})
  end

  def handle_info(_msg, socket), do: {:noreply, socket}

  @impl true
  def handle_event("send_message", %{"message" => content}, socket) do
    backend = socket.assigns.selected_backend

    if String.trim(content) != "" do
      # Add user message to chat history
      user_message = %{
        id: generate_id(),
        role: "user",
        content: content,
        backend: backend,
        timestamp: DateTime.utc_now()
      }

      # Update chat history and show loading
      socket =
        socket
        |> update(:chat_history, &[user_message | &1])
        |> assign(:message_input, "")
        |> assign(:is_loading, true)

      # The LLM answers in a task the view waits on, with a safety timeout
      task_ref = make_ref()

      socket =
        socket
        |> assign(:current_task_ref, task_ref)
        |> start_async({:llm_reply, task_ref}, fn -> llm_reply(content, backend) end)

      Process.send_after(self(), {:llm_timeout, task_ref}, 20_000)

      {:noreply, socket}
    else
      {:noreply, socket}
    end
  end

  # Clearing also stops a pending request
  def handle_event("clear_chat", _params, socket) do
    socket =
      case socket.assigns.current_task_ref do
        nil -> socket
        ref -> cancel_async(socket, {:llm_reply, ref})
      end

    socket =
      socket
      |> assign(:chat_history, [])
      |> assign(:is_loading, false)
      |> assign(:current_task_ref, nil)

    {:noreply, socket}
  end

  def handle_event("toggle_guidelines", _params, socket) do
    {:noreply, assign(socket, :guidelines_collapsed, !socket.assigns.guidelines_collapsed)}
  end

  def handle_event("run_mix_task", %{"task" => task}, socket) do
    task_id = generate_task_id()

    # Add task to running set
    running_tasks = MapSet.put(socket.assigns.running_tasks, task_id)
    socket = assign(socket, :running_tasks, running_tasks)

    # Initialize task output
    task_output =
      Map.put(socket.assigns.task_output, task_id, %{
        task: task,
        status: :running,
        output: [],
        started_at: DateTime.utc_now()
      })

    socket = assign(socket, :task_output, task_output)

    # Run the task asynchronously
    pid = self()

    spawn(fn ->
      run_mix_task_async(pid, task_id, task)
    end)

    {:noreply, socket}
  end

  def handle_event("clear_task_output", %{"task_id" => task_id}, socket) do
    task_output = Map.delete(socket.assigns.task_output, task_id)
    running_tasks = MapSet.delete(socket.assigns.running_tasks, task_id)

    socket
    |> assign(:task_output, task_output)
    |> assign(:running_tasks, running_tasks)
    |> then(&{:noreply, &1})
  end

  # FIX: Robust input handler for ALL shapes of update_message_input
  def handle_event("update_message_input", params, socket) when is_map(params) do
    value = Map.get(params, "message") || Map.get(params, "value") || ""
    {:noreply, assign(socket, :message_input, value)}
  end

  # Only a backend the selector offers is taken: send_message turns it into an atom
  def handle_event("update_backend", %{"backend" => backend}, socket)
      when backend in @backends do
    {:noreply, assign(socket, :selected_backend, backend)}
  end

  def handle_event("update_backend", _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(
        {:llm_reply, ref},
        {:ok, message},
        %{assigns: %{current_task_ref: ref}} = socket
      ) do
    socket =
      socket
      |> update(:chat_history, &[message | &1])
      |> assign(:is_loading, false)
      |> assign(:current_task_ref, nil)

    {:noreply, socket}
  end

  # A request the chat no longer waits for (cleared, or timed out) is dropped. A task that
  # failed outright is left to the safety timeout: llm_reply/2 answers every error itself
  def handle_async({:llm_reply, _ref}, _result, socket), do: {:noreply, socket}

  defp llm_reply(content, backend) do
    context = %{backend: String.to_existing_atom(backend), max_tokens: 1000, timeout: 15_000}

    case LLMClient.generate(content, context) do
      {:ok, response} ->
        %{
          id: generate_id(),
          role: "assistant",
          content: response.content,
          backend: backend,
          timestamp: DateTime.utc_now(),
          metadata: response.metadata || %{}
        }

      {:error, reason} ->
        error_message(backend, reason)
    end
  end

  defp error_message(backend, reason) do
    %{
      id: generate_id(),
      role: "error",
      content: "Error: #{inspect(reason)}",
      backend: backend,
      timestamp: DateTime.utc_now()
    }
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-gray-50 dark:bg-gray-900">
      <div class="max-w-7xl mx-auto py-6 px-4 sm:px-6 lg:px-8">
        <!-- Header -->
        <div class="mb-8">
          <div class="flex items-center justify-between">
            <div>
              <h1 class="text-3xl font-bold text-gray-900 dark:text-white flex items-center">
                <span class="mr-3">🔧</span> Developer Tools
              </h1>
              <p class="mt-2 text-lg text-gray-600 dark:text-gray-400">
                System diagnostics, LLM testing, and development utilities
              </p>
            </div>
            <div class="flex space-x-3">
              <.link
                navigate="/dev/dashboard"
                class="inline-flex items-center px-4 py-2 bg-blue-600 text-white rounded-lg hover:bg-blue-700 transition-colors"
              >
                📊 Live Dashboard
              </.link>
            </div>
          </div>
        </div>
        
    <!-- System Status Cards -->
        <div class="mb-8">
          <h2 class="text-xl font-semibold text-gray-900 dark:text-white mb-4">System Status</h2>
          <div class="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-4">
            <div class="bg-white dark:bg-gray-800 rounded-lg shadow-sm border border-gray-200 dark:border-gray-700 p-6">
              <div class="flex items-center">
                <div class="p-2 bg-purple-100 dark:bg-purple-900 rounded-lg mr-3">
                  <span class="text-2xl">⚡</span>
                </div>
                <div>
                  <h3 class="text-sm font-medium text-gray-600 dark:text-gray-400">Elixir</h3>
                  <p class="text-lg font-semibold text-gray-900 dark:text-white">
                    {@system_info.elixir_version}
                  </p>
                </div>
              </div>
            </div>

            <div class="bg-white dark:bg-gray-800 rounded-lg shadow-sm border border-gray-200 dark:border-gray-700 p-6">
              <div class="flex items-center">
                <div class="p-2 bg-blue-100 dark:bg-blue-900 rounded-lg mr-3">
                  <span class="text-2xl">🏗️</span>
                </div>
                <div>
                  <h3 class="text-sm font-medium text-gray-600 dark:text-gray-400">OTP</h3>
                  <p class="text-lg font-semibold text-gray-900 dark:text-white">
                    {@system_info.otp_version}
                  </p>
                </div>
              </div>
            </div>

            <div class="bg-white dark:bg-gray-800 rounded-lg shadow-sm border border-gray-200 dark:border-gray-700 p-6">
              <div class="flex items-center">
                <div class="p-2 bg-green-100 dark:bg-green-900 rounded-lg mr-3">
                  <span class="text-2xl">🌍</span>
                </div>
                <div>
                  <h3 class="text-sm font-medium text-gray-600 dark:text-gray-400">Environment</h3>
                  <p class="text-lg font-semibold text-gray-900 dark:text-white">
                    {@system_info.environment}
                  </p>
                </div>
              </div>
            </div>

            <div class="bg-white dark:bg-gray-800 rounded-lg shadow-sm border border-gray-200 dark:border-gray-700 p-6">
              <div class="flex items-center">
                <div class="p-2 bg-orange-100 dark:bg-orange-900 rounded-lg mr-3">
                  <span class="text-2xl">🤖</span>
                </div>
                <div>
                  <h3 class="text-sm font-medium text-gray-600 dark:text-gray-400">LLM Status</h3>
                  <p class="text-lg font-semibold text-green-600 dark:text-green-400">
                    {@system_info.llm_status}
                  </p>
                </div>
              </div>
            </div>
          </div>
        </div>

        <div class="grid grid-cols-1 lg:grid-cols-2 gap-8">
          <!-- Multichat Interface -->
          <div class="bg-white dark:bg-gray-800 rounded-lg shadow-sm border border-gray-200 dark:border-gray-700">
            <div class="p-6 border-b border-gray-200 dark:border-gray-700">
              <h2 class="text-xl font-semibold text-gray-900 dark:text-white flex items-center">
                <span class="mr-2">💬</span> LLM Multichat
              </h2>
              <p class="text-sm text-gray-600 dark:text-gray-400 mt-1">
                Test different LLM backends and see responses
              </p>
            </div>
            
    <!-- Chat History -->
            <div
              id="chat-messages"
              class="h-96 overflow-y-auto p-4 space-y-4 bg-gray-50 dark:bg-gray-900"
              phx-hook="ScrollToBottom"
            >
              <%= if Enum.empty?(@chat_history) do %>
                <div class="text-center text-gray-500 dark:text-gray-400 py-8">
                  <span class="text-4xl mb-2 block">🤖</span>
                  <p>Start a conversation with an LLM backend</p>
                  <p class="text-sm">Select a backend and type your message below</p>
                </div>
              <% else %>
                <%= for message <- Enum.reverse(@chat_history) do %>
                  <div class={[
                    "max-w-sm p-3 rounded-lg",
                    if(message.role == "user",
                      do: "ml-auto bg-blue-600 text-white",
                      else:
                        "mr-auto bg-white dark:bg-gray-800 border border-gray-200 dark:border-gray-700"
                    )
                  ]}>
                    <%= if message.role != "user" do %>
                      <div class="flex items-center mb-1">
                        <span class="text-xs font-medium text-gray-600 dark:text-gray-400 uppercase">
                          {message.backend}
                        </span>
                        <%= if message.role == "error" do %>
                          <span class="ml-2 text-red-500 text-xs">⚠️ Error</span>
                        <% end %>
                      </div>
                    <% end %>
                    <p class={[
                      "text-sm",
                      if(message.role == "user",
                        do: "text-white",
                        else:
                          if(message.role == "error",
                            do: "text-red-600 dark:text-red-400",
                            else: "text-gray-900 dark:text-white"
                          )
                      )
                    ]}>
                      {message.content}
                    </p>
                    <p class={[
                      "text-xs mt-1",
                      if(message.role == "user", do: "text-blue-200", else: "text-gray-500")
                    ]}>
                      {Calendar.strftime(message.timestamp, "%H:%M:%S")}
                    </p>
                  </div>
                <% end %>
              <% end %>

              <%= if @is_loading do %>
                <div
                  id="chat-loading"
                  class="mr-auto max-w-sm p-3 rounded-lg bg-white dark:bg-gray-800 border border-gray-200 dark:border-gray-700"
                >
                  <div class="flex items-center space-x-2">
                    <div class="animate-spin rounded-full h-4 w-4 border-b-2 border-blue-600"></div>
                    <span class="text-sm text-gray-600 dark:text-gray-400">
                      Generating response...
                    </span>
                  </div>
                </div>
              <% end %>
            </div>
            
    <!-- Chat Input -->
            <div class="p-4 border-t border-gray-200 dark:border-gray-700">
              <form phx-submit="send_message" class="flex space-x-2">
                <select
                  name="backend"
                  value={@selected_backend}
                  phx-change="update_backend"
                  class="flex-shrink-0 px-3 py-2 border border-gray-300 dark:border-gray-600 rounded-lg bg-white dark:bg-gray-700 text-gray-900 dark:text-white text-sm focus:ring-2 focus:ring-blue-500 focus:border-blue-500"
                >
                  <option value="test" selected={@selected_backend == "test"}>🧪 Test</option>
                  <option value="openai" selected={@selected_backend == "openai"}>🤖 OpenAI</option>
                  <option value="anthropic" selected={@selected_backend == "anthropic"}>
                    🧠 Anthropic
                  </option>
                  <option value="ollama" selected={@selected_backend == "ollama"}>🦙 Ollama</option>
                  <option value="lm_studio" selected={@selected_backend == "lm_studio"}>
                    🏠 LM Studio
                  </option>
                </select>

                <input
                  type="text"
                  name="message"
                  value={@message_input}
                  phx-change="update_message_input"
                  placeholder="Type your message..."
                  class="flex-grow px-3 py-2 border border-gray-300 dark:border-gray-600 rounded-lg bg-white dark:bg-gray-700 text-gray-900 dark:text-white focus:ring-2 focus:ring-blue-500 focus:border-blue-500"
                  disabled={@is_loading}
                />

                <button
                  type="submit"
                  disabled={@is_loading or String.trim(@message_input) == ""}
                  class="px-4 py-2 bg-blue-600 text-white rounded-lg hover:bg-blue-700 focus:ring-2 focus:ring-blue-500 disabled:opacity-50 disabled:cursor-not-allowed transition-colors"
                >
                  Send
                </button>

                <button
                  type="button"
                  phx-click="clear_chat"
                  class="px-3 py-2 bg-gray-500 text-white rounded-lg hover:bg-gray-600 focus:ring-2 focus:ring-gray-500 transition-colors"
                  title="Clear chat history"
                >
                  🗑️
                </button>
              </form>
              <%= if @typing_indicator do %>
                <div class="text-gray-500 text-sm mt-2">{@typing_indicator}</div>
              <% end %>
            </div>
          </div>
          
    <!-- Mix Tasks -->
          <div class="bg-white dark:bg-gray-800 rounded-lg shadow-sm border border-gray-200 dark:border-gray-700">
            <div class="p-6 border-b border-gray-200 dark:border-gray-700">
              <h2 class="text-xl font-semibold text-gray-900 dark:text-white flex items-center">
                <span class="mr-2">⚙️</span> Mix Tasks
              </h2>
              <p class="text-sm text-gray-600 dark:text-gray-400 mt-1">
                Interactive development commands with real-time output
              </p>
              <div class="mt-2 flex items-center space-x-4">
                <.link
                  navigate="/dev/coverage"
                  class="text-blue-600 dark:text-blue-400 hover:text-blue-800 dark:hover:text-blue-300 text-sm font-medium"
                >
                  📊 Test Coverage Reports
                </.link>
                <.link
                  navigate="/dev/dashboard"
                  class="text-green-600 dark:text-green-400 hover:text-green-800 dark:hover:text-green-300 text-sm font-medium"
                >
                  📈 Live Dashboard
                </.link>
                <.link
                  navigate="/dev/telemetry"
                  class="text-purple-600 dark:text-purple-400 hover:text-purple-800 dark:hover:text-purple-300 text-sm font-medium"
                >
                  📡 Telemetry UI
                </.link>
              </div>
            </div>

            <div class="p-6 space-y-4">
              <!-- Quick Actions -->
              <div class="grid grid-cols-2 gap-3">
                <button
                  phx-click="run_mix_task"
                  phx-value-task="mix precommit"
                  class="flex items-center justify-center px-4 py-3 bg-green-600 text-white rounded-lg hover:bg-green-700 transition-colors text-sm font-medium disabled:opacity-50"
                  disabled={!Enum.empty?(@running_tasks)}
                >
                  <%= if !Enum.empty?(@running_tasks) do %>
                    <div class="animate-spin rounded-full h-4 w-4 border-b-2 border-white mr-2"></div>
                  <% else %>
                    <span class="mr-2">✅</span>
                  <% end %>
                  mix precommit
                </button>
                <button
                  phx-click="run_mix_task"
                  phx-value-task="mix test"
                  class="flex items-center justify-center px-4 py-3 bg-blue-600 text-white rounded-lg hover:bg-blue-700 transition-colors text-sm font-medium disabled:opacity-50"
                  disabled={!Enum.empty?(@running_tasks)}
                >
                  <%= if !Enum.empty?(@running_tasks) do %>
                    <div class="animate-spin rounded-full h-4 w-4 border-b-2 border-white mr-2"></div>
                  <% else %>
                    <span class="mr-2">🧪</span>
                  <% end %>
                  mix test
                </button>
                <button
                  phx-click="run_mix_task"
                  phx-value-task="mix compile --strict"
                  class="flex items-center justify-center px-4 py-3 bg-purple-600 text-white rounded-lg hover:bg-purple-700 transition-colors text-sm font-medium disabled:opacity-50"
                  disabled={!Enum.empty?(@running_tasks)}
                >
                  <%= if !Enum.empty?(@running_tasks) do %>
                    <div class="animate-spin rounded-full h-4 w-4 border-b-2 border-white mr-2"></div>
                  <% else %>
                    <span class="mr-2">🏗️</span>
                  <% end %>
                  mix compile
                </button>
                <button
                  phx-click="run_mix_task"
                  phx-value-task="mix docs.sync"
                  class="flex items-center justify-center px-4 py-3 bg-orange-600 text-white rounded-lg hover:bg-orange-700 transition-colors text-sm font-medium disabled:opacity-50"
                  disabled={!Enum.empty?(@running_tasks)}
                >
                  <%= if !Enum.empty?(@running_tasks) do %>
                    <div class="animate-spin rounded-full h-4 w-4 border-b-2 border-white mr-2"></div>
                  <% else %>
                    <span class="mr-2">📚</span>
                  <% end %>
                  mix docs.sync
                </button>
              </div>
              
    <!-- Task Categories -->
              <div class="space-y-3">
                <%= for category <- @task_categories do %>
                  <details class="group">
                    <summary class="flex items-center justify-between p-3 bg-gray-50 dark:bg-gray-900 rounded-lg cursor-pointer hover:bg-gray-100 dark:hover:bg-gray-700 transition-colors">
                      <span class="font-medium text-gray-900 dark:text-white flex items-center">
                        <span class="mr-2">{category.icon}</span>
                        {category.name} ({length(category.tasks)})
                      </span>
                      <span class="text-gray-400 group-open:rotate-90 transition-transform">▶</span>
                    </summary>
                    <div class="mt-2 space-y-2 pl-4">
                      <%= for task <- category.tasks do %>
                        <button
                          phx-click="run_mix_task"
                          phx-value-task={task.command}
                          disabled={!Enum.empty?(@running_tasks)}
                          class="w-full text-left p-3 bg-white dark:bg-gray-800 rounded border border-gray-200 dark:border-gray-700 hover:bg-gray-50 dark:hover:bg-gray-700 transition-colors disabled:opacity-50 disabled:cursor-not-allowed"
                        >
                          <div class="flex items-center justify-between">
                            <div class="flex items-center">
                              <span class="mr-2">{task.icon}</span>
                              <code class="text-sm font-mono text-blue-600 dark:text-blue-400">
                                {task.command}
                              </code>
                            </div>
                            <%= if !Enum.empty?(@running_tasks) do %>
                              <div class="animate-spin rounded-full h-4 w-4 border-b-2 border-blue-600 dark:border-blue-400">
                              </div>
                            <% else %>
                              <span class="text-gray-400">▶</span>
                            <% end %>
                          </div>
                          <p class="text-xs text-gray-600 dark:text-gray-400 mt-1 ml-6">
                            {task.description}
                          </p>
                        </button>
                      <% end %>
                    </div>
                  </details>
                <% end %>
              </div>
              
    <!-- Task Output Display -->
              <%= if not Enum.empty?(@task_output) do %>
                <div class="mt-6">
                  <h3 class="text-lg font-semibold text-gray-900 dark:text-white mb-4 flex items-center">
                    <span class="mr-2">📄</span> Task Output
                  </h3>
                  <div class="space-y-4">
                    <%= for {task_id, task_data} <- @task_output do %>
                      <div class="bg-gray-50 dark:bg-gray-900 rounded-lg border border-gray-200 dark:border-gray-700">
                        <div class="p-4 border-b border-gray-200 dark:border-gray-700 flex items-center justify-between">
                          <div class="flex items-center">
                            <span class={[
                              "inline-flex items-center px-2.5 py-0.5 rounded-full text-xs font-medium mr-3",
                              case task_data.status do
                                :running ->
                                  "bg-blue-100 text-blue-800 dark:bg-blue-900 dark:text-blue-300"

                                :success ->
                                  "bg-green-100 text-green-800 dark:bg-green-900 dark:text-green-300"

                                :error ->
                                  "bg-red-100 text-red-800 dark:bg-red-900 dark:text-red-300"
                              end
                            ]}>
                              <%= case task_data.status do %>
                                <% :running -> %>
                                  <div class="animate-spin rounded-full h-3 w-3 border border-current border-t-transparent mr-1">
                                  </div>
                                  Running
                                <% :success -> %>
                                  ✅ Success
                                <% :error -> %>
                                  ❌ Error
                              <% end %>
                            </span>
                            <code class="text-sm font-mono text-gray-700 dark:text-gray-300">
                              {task_data.task}
                            </code>
                          </div>
                          <button
                            phx-click="clear_task_output"
                            phx-value-task_id={task_id}
                            class="text-gray-400 hover:text-gray-600 dark:hover:text-gray-300"
                          >
                            ✕
                          </button>
                        </div>
                        <div class="p-4">
                          <div class="max-h-64 overflow-y-auto">
                            <pre class="text-xs text-gray-800 dark:text-gray-200 whitespace-pre-wrap font-mono">
                              <%= for line <- task_data.output do %>
                                {line}
                              <% end %>
                            </pre>
                          </div>
                        </div>
                      </div>
                    <% end %>
                  </div>
                </div>
              <% end %>
            </div>
          </div>
        </div>
        
    <!-- Development Guidelines -->
        <div class="mt-8">
          <div class="bg-white dark:bg-gray-800 rounded-lg shadow-sm border border-gray-200 dark:border-gray-700">
            <button
              phx-click="toggle_guidelines"
              class="w-full px-6 py-4 text-left border-b border-gray-200 dark:border-gray-700 hover:bg-gray-50 dark:hover:bg-gray-700 transition-colors focus:outline-none focus:ring-2 focus:ring-blue-500 focus:ring-inset"
            >
              <div class="flex items-center justify-between">
                <h2 class="text-xl font-semibold text-gray-900 dark:text-white flex items-center">
                  <span class="mr-2">📋</span> Development Guidelines
                </h2>
                <span class={[
                  "text-gray-400 transition-transform",
                  if(@guidelines_collapsed, do: "", else: "rotate-90")
                ]}>
                  ▶
                </span>
              </div>
            </button>

            <%= unless @guidelines_collapsed do %>
              <div class="p-6">
                <div class="grid grid-cols-1 md:grid-cols-2 gap-6">
                  <div class="space-y-4">
                    <div class="border-l-4 border-green-400 pl-4">
                      <h3 class="font-medium text-gray-900 dark:text-white">
                        ✅ Required: mix precommit
                      </h3>
                      <p class="text-sm text-gray-600 dark:text-gray-400 mt-1">
                        Must pass before every commit - no exceptions!
                      </p>
                    </div>

                    <div class="border-l-4 border-blue-400 pl-4">
                      <h3 class="font-medium text-gray-900 dark:text-white">📋 ADR Compliance</h3>
                      <p class="text-sm text-gray-600 dark:text-gray-400 mt-1">
                        Follow Architecture Decision Records - read ADR-0001 Core System Instructions
                      </p>
                    </div>

                    <div class="border-l-4 border-purple-400 pl-4">
                      <h3 class="font-medium text-gray-900 dark:text-white">🔄 Alpine Workflow</h3>
                      <p class="text-sm text-gray-600 dark:text-gray-400 mt-1">
                        Small, safe steps - Alignment → Plan → Implementation → Verification → Reflection
                      </p>
                    </div>
                  </div>

                  <div class="space-y-4">
                    <div class="border-l-4 border-yellow-400 pl-4">
                      <h3 class="font-medium text-gray-900 dark:text-white">📚 Documentation Sync</h3>
                      <p class="text-sm text-gray-600 dark:text-gray-400 mt-1">
                        Keep README/PLAN/ADR in sync with code changes
                      </p>
                    </div>

                    <div class="border-l-4 border-red-400 pl-4">
                      <h3 class="font-medium text-gray-900 dark:text-white">🧪 Regression Tests</h3>
                      <p class="text-sm text-gray-600 dark:text-gray-400 mt-1">
                        Required for every bug fix to prevent reoccurrence
                      </p>
                    </div>

                    <div class="border-l-4 border-indigo-400 pl-4">
                      <h3 class="font-medium text-gray-900 dark:text-white">🏞️ Garden Read-Only</h3>
                      <p class="text-sm text-gray-600 dark:text-gray-400 mt-1">
                        Contract-first adoption only - no direct execution
                      </p>
                    </div>
                  </div>
                </div>

                <div class="mt-6 flex flex-wrap gap-3">
                  <.link
                    navigate="/adrs"
                    class="inline-flex items-center px-3 py-2 bg-purple-600 text-white rounded-lg hover:bg-purple-700 transition-colors text-sm"
                  >
                    📋 View ADRs
                  </.link>
                  <.link
                    navigate="/blackboard"
                    class="inline-flex items-center px-3 py-2 bg-green-600 text-white rounded-lg hover:bg-green-700 transition-colors text-sm"
                  >
                    📋 Blackboard Status
                  </.link>
                  <.link
                    navigate="/docs"
                    class="inline-flex items-center px-3 py-2 bg-blue-600 text-white rounded-lg hover:bg-blue-700 transition-colors text-sm"
                  >
                    📚 Documentation
                  </.link>
                </div>
              </div>
            <% end %>
          </div>
        </div>
      </div>
    </div>
    """
  end

  ## Private Functions

  defp assign_system_info(socket) do
    system_info = %{
      elixir_version: System.version(),
      otp_version: System.otp_release(),
      environment: Application.get_env(:sig, :environment, :prod),
      node: Node.self(),
      llm_status: get_llm_status(),
      memory: format_memory(:erlang.memory()),
      uptime: format_uptime(System.monotonic_time(:second))
    }

    assign(socket, :system_info, system_info)
  end

  defp assign_mix_tasks(socket) do
    # Get all custom Mix tasks
    custom_tasks = get_custom_mix_tasks()

    # Group tasks by category and sort alphabetically
    task_categories = group_and_sort_tasks(custom_tasks)

    socket
    |> assign(:task_categories, task_categories)
    |> assign(:custom_tasks, custom_tasks)
    |> assign(:task_output, %{})
    |> assign(:running_tasks, MapSet.new())
  end

  defp get_custom_mix_tasks do
    [
      # ADR Tasks
      %{
        command: "mix adr.comment",
        description: "Add comment to ADR",
        category: "Documentation",
        icon: "💬"
      },
      %{
        command: "mix adr.create",
        description: "Create new ADR",
        category: "Documentation",
        icon: "📝"
      },
      %{
        command: "mix adr.cross.ref",
        description: "Cross-reference ADRs",
        category: "Documentation",
        icon: "🔗"
      },
      %{
        command: "mix adr.list",
        description: "List all ADRs",
        category: "Documentation",
        icon: "📋"
      },
      %{
        command: "mix adr.validate",
        description: "Validate Architecture Decision Records for compliance",
        category: "Documentation",
        icon: "✅"
      },

      # Archive & Changelog
      %{
        command: "mix archive.changes",
        description: "Archive change records",
        category: "Archive",
        icon: "📦"
      },
      %{
        command: "mix changelog.generate",
        description: "Generate changelog",
        category: "Documentation",
        icon: "📝"
      },
      %{
        command: "mix changelog.validate",
        description: "Validate changelog format",
        category: "Documentation",
        icon: "✅"
      },

      # Build & Quality  
      %{
        command: "mix anti_proc.check",
        description: "Check anti-procedural patterns",
        category: "Quality",
        icon: "🔍"
      },
      %{
        command: "mix compile --strict",
        description: "Compile with strict warnings",
        category: "Build",
        icon: "🏗️"
      },
      %{
        command: "mix credo --strict",
        description: "Run Credo static analysis",
        category: "Quality",
        icon: "🔍"
      },
      %{
        command: "mix dialyzer",
        description: "Run Dialyzer type checking",
        category: "Quality",
        icon: "🔍"
      },
      %{
        command: "mix format",
        description: "Format Elixir source code",
        category: "Build",
        icon: "🎨"
      },

      # Deployment
      %{
        command: "mix deploy.check",
        description: "Check deployment readiness",
        category: "Deployment",
        icon: "🚀"
      },
      %{
        command: "mix deploy.execute",
        description: "Execute deployment",
        category: "Deployment",
        icon: "🚀"
      },
      %{
        command: "mix deploy.gigalixir",
        description: "Deploy to Gigalixir",
        category: "Deployment",
        icon: "☁️"
      },
      %{
        command: "mix deploy.prepare",
        description: "Prepare deployment",
        category: "Deployment",
        icon: "📦"
      },
      %{
        command: "mix deploy.rollback",
        description: "Rollback deployment",
        category: "Deployment",
        icon: "⏪"
      },
      %{
        command: "mix deploy.status",
        description: "Check deployment status",
        category: "Deployment",
        icon: "📊"
      },

      # Development
      %{
        command: "mix dev.setup",
        description: "Setup development environment",
        category: "Development",
        icon: "⚙️"
      },

      # Documentation
      %{
        command: "mix docs.generate",
        description: "Generate project documentation",
        category: "Documentation",
        icon: "📚"
      },
      %{
        command: "mix docs.sync",
        description: "Synchronize documentation",
        category: "Documentation",
        icon: "🔄"
      },
      %{
        command: "mix docs.validate",
        description: "Validate documentation",
        category: "Documentation",
        icon: "✅"
      },

      # Environment & Health
      %{
        command: "mix env.check",
        description: "Check environment configuration",
        category: "Health",
        icon: "🌍"
      },
      %{
        command: "mix health.check",
        description: "System health check",
        category: "Health",
        icon: "🩺"
      },
      %{
        command: "mix health.db",
        description: "Database health check",
        category: "Health",
        icon: "🗄️"
      },

      # Git
      %{
        command: "mix git.clean",
        description: "Clean git repository",
        category: "Git",
        icon: "🧹"
      },
      %{
        command: "mix git.status",
        description: "Enhanced git status",
        category: "Git",
        icon: "📊"
      },
      %{
        command: "mix gitlab.info",
        description: "GitLab project information",
        category: "Git",
        icon: "🦊"
      },

      # Ideas & Models
      %{
        command: "mix ideas.create",
        description: "Create new idea record",
        category: "Development",
        icon: "💡"
      },
      %{
        command: "mix models.build",
        description: "Build data models",
        category: "Development",
        icon: "🏗️"
      },
      %{
        command: "mix models.smoke",
        description: "Smoke test models",
        category: "Testing",
        icon: "💨"
      },

      # Naming & Validation
      %{
        command: "mix naming.fix",
        description: "Fix naming issues",
        category: "Quality",
        icon: "🔧"
      },
      %{
        command: "mix naming.report",
        description: "Generate naming report",
        category: "Quality",
        icon: "📊"
      },
      %{
        command: "mix naming.validate",
        description: "Validate file naming conventions",
        category: "Quality",
        icon: "✅"
      },

      # Essential Tasks
      %{
        command: "mix precommit",
        description: "Run pre-commit validations",
        category: "Quality",
        icon: "✅"
      },
      %{
        command: "mix prompts.list",
        description: "List available prompts",
        category: "Development",
        icon: "📋"
      },

      # Testing
      %{command: "mix test", description: "Run the test suite", category: "Testing", icon: "🧪"},
      %{
        command: "mix test --cover",
        description: "Run tests with coverage",
        category: "Testing",
        icon: "🧪"
      },

      # Tunneling
      %{
        command: "mix tunnel.start",
        description: "Start development tunnel",
        category: "Development",
        icon: "🌐"
      },

      # Validation System
      %{
        command: "mix validate",
        description: "Umbrella validation system",
        category: "Quality",
        icon: "✅"
      },
      %{
        command: "mix validate.dot.notation",
        description: "Validate dot notation usage",
        category: "Quality",
        icon: "✅"
      },

      # Version Management
      %{
        command: "mix version.bump",
        description: "Bump project version",
        category: "Version",
        icon: "⬆️"
      },
      %{
        command: "mix version.current",
        description: "Show current version",
        category: "Version",
        icon: "📋"
      }
    ]
    |> Enum.sort_by(& &1.command)
  end

  defp group_and_sort_tasks(tasks) do
    tasks
    |> Enum.group_by(& &1.category)
    |> Enum.map(fn {category, tasks} ->
      %{
        name: category,
        icon: get_category_icon(category),
        tasks: Enum.sort_by(tasks, & &1.command)
      }
    end)
    |> Enum.sort_by(& &1.name)
  end

  defp get_category_icon(category) do
    case category do
      "Documentation" -> "📚"
      "Quality" -> "🔍"
      "Build" -> "🏗️"
      "Testing" -> "🧪"
      "Deployment" -> "🚀"
      "Development" -> "⚙️"
      "Health" -> "🩺"
      "Git" -> "🔗"
      "Archive" -> "📦"
      "Version" -> "📋"
      _ -> "⚙️"
    end
  end

  defp assign_chat_state(socket) do
    socket
    |> assign(:chat_history, [])
    |> assign(:message_input, "")
    |> assign(:selected_backend, "test")
    |> assign(:is_loading, false)
    |> assign(:current_task_ref, nil)
  end

  defp get_llm_status do
    case LLMClient.health_check() do
      {:ok, _} -> "Ready"
      {:error, _} -> "Error"
      _ -> "Unknown"
    end
  rescue
    _ -> "Not Configured"
  end

  defp format_memory(memory) when is_list(memory) do
    total = Keyword.get(memory, :total, 0)
    "#{Float.round(total / 1_048_576, 1)} MB"
  end

  defp format_uptime(seconds) when is_integer(seconds) do
    hours = div(seconds, 3600)
    minutes = div(rem(seconds, 3600), 60)
    "#{hours}h #{minutes}m"
  end

  defp generate_id, do: :crypto.strong_rand_bytes(8) |> Base.encode64() |> binary_part(0, 8)

  defp generate_task_id, do: "task_#{:rand.uniform(999_999)}"

  defp run_mix_task_async(pid, task_id, task) do
    # Parse the task command to get the actual mix task name
    task_parts = String.split(task, " ", parts: 2)
    mix_task = List.first(task_parts)

    args =
      case task_parts do
        [_] -> []
        [_, args_str] -> String.split(args_str, " ")
      end

    # Remove "mix " prefix if present
    actual_task = String.replace_prefix(mix_task, "mix ", "")

    try do
      case System.cmd("mix", [actual_task] ++ args, stderr_to_stdout: true) do
        {output, exit_code} ->
          # Send output line by line
          output
          |> String.split("\n")
          |> Enum.each(fn line ->
            send(pid, {:task_output, task_id, line})
          end)

          send(pid, {:task_completed, task_id, exit_code})

        error ->
          send(pid, {:task_output, task_id, "Error executing task: #{inspect(error)}"})
          send(pid, {:task_completed, task_id, 1})
      end
    rescue
      e ->
        send(pid, {:task_output, task_id, "Exception: #{Exception.message(e)}"})
        send(pid, {:task_completed, task_id, 1})
    end
  end
end
