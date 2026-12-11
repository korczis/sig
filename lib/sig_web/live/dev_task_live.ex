defmodule SigWeb.DevTaskLive do
  @moduledoc """
  LiveView for individual Mix task execution with streaming output.

  Provides dedicated pages for running individual Mix tasks with:
  - Real-time streaming output
  - Progress tracking
  - Task termination capabilities
  - Historical task runs
  - Direct deep-linking to specific tasks

  ## Features

  - **Isolated Execution** - Each task gets its own dedicated interface
  - **Streaming Output** - Real-time stdout/stderr streaming
  - **Process Control** - Start, stop, and monitor task processes
  - **History Tracking** - Previous runs and their results
  - **Deep Linking** - Direct URLs for specific tasks
  - **Multi-session** - Support multiple concurrent task instances
  """

  use SigWeb, :live_view
  require Logger

  @impl true
  def mount(%{"task" => task_name}, _session, socket) do
    if connected?(socket) do
      # Subscribe to task execution updates for this specific task
      Phoenix.PubSub.subscribe(Sig.PubSub, "dev_task:#{task_name}")
    end

    socket =
      socket
      |> assign(:page_title, "Task: #{task_name}")
      |> assign(:task_name, task_name)
      |> assign(:task_display_name, format_task_display_name(task_name))
      |> assign(:running_instances, %{})
      |> assign(:task_history, [])
      |> assign(:task_args, "")
      |> assign(:selected_action, :show)
      |> load_task_metadata(task_name)
      |> load_task_history(task_name)

    {:ok, socket}
  end

  @impl true
  def handle_params(%{"task" => task_name}, _url, socket) do
    action =
      if String.contains?(socket.private.connect_info.request_path, "/stream"),
        do: :stream,
        else: :show

    socket =
      socket
      |> assign(:task_name, task_name)
      |> assign(:selected_action, action)

    {:noreply, socket}
  end

  @impl true
  def handle_event("start_task", %{"args" => args}, socket) do
    task_name = socket.assigns.task_name
    instance_id = generate_instance_id()

    # Parse arguments
    parsed_args = if String.trim(args) == "", do: [], else: String.split(String.trim(args), " ")

    # Start task execution
    case start_task_execution(task_name, parsed_args, instance_id) do
      {:ok, pid} ->
        instance = %{
          id: instance_id,
          pid: pid,
          args: parsed_args,
          output: [],
          status: :running,
          started_at: DateTime.utc_now(),
          exit_code: nil
        }

        running_instances = Map.put(socket.assigns.running_instances, instance_id, instance)

        socket =
          socket
          |> assign(:running_instances, running_instances)
          |> put_flash(:info, "Task started with ID: #{instance_id}")

        {:noreply, socket}

      {:error, reason} ->
        socket = put_flash(socket, :error, "Failed to start task: #{inspect(reason)}")
        {:noreply, socket}
    end
  end

  def handle_event("stop_task", %{"instance_id" => instance_id}, socket) do
    case Map.get(socket.assigns.running_instances, instance_id) do
      nil ->
        {:noreply, put_flash(socket, :error, "Task instance not found")}

      instance ->
        Process.exit(instance.pid, :kill)

        updated_instance = %{instance | status: :killed, exit_code: -1}

        running_instances =
          Map.put(socket.assigns.running_instances, instance_id, updated_instance)

        socket =
          socket
          |> assign(:running_instances, running_instances)
          |> put_flash(:info, "Task stopped")

        {:noreply, socket}
    end
  end

  def handle_event("clear_output", %{"instance_id" => instance_id}, socket) do
    case Map.get(socket.assigns.running_instances, instance_id) do
      nil ->
        {:noreply, socket}

      instance ->
        updated_instance = %{instance | output: []}

        running_instances =
          Map.put(socket.assigns.running_instances, instance_id, updated_instance)

        {:noreply, assign(socket, :running_instances, running_instances)}
    end
  end

  def handle_event("remove_instance", %{"instance_id" => instance_id}, socket) do
    running_instances = Map.delete(socket.assigns.running_instances, instance_id)
    {:noreply, assign(socket, :running_instances, running_instances)}
  end

  def handle_event("update_args", %{"args" => args}, socket) do
    {:noreply, assign(socket, :task_args, args)}
  end

  def handle_event("clear_history", _params, socket) do
    # In a real implementation, this would clear from persistent storage
    {:noreply, assign(socket, :task_history, [])}
  end

  @impl true
  def handle_info({:task_output, instance_id, output}, socket) do
    case Map.get(socket.assigns.running_instances, instance_id) do
      nil ->
        {:noreply, socket}

      instance ->
        updated_instance = %{instance | output: instance.output ++ [output]}

        running_instances =
          Map.put(socket.assigns.running_instances, instance_id, updated_instance)

        {:noreply, assign(socket, :running_instances, running_instances)}
    end
  end

  def handle_info({:task_completed, instance_id, exit_code}, socket) do
    case Map.get(socket.assigns.running_instances, instance_id) do
      nil ->
        {:noreply, socket}

      instance ->
        completed_instance = %{
          instance
          | status: if(exit_code == 0, do: :completed, else: :failed),
            exit_code: exit_code,
            completed_at: DateTime.utc_now()
        }

        # Add to history
        history_entry = %{
          id: instance_id,
          task: socket.assigns.task_name,
          args: instance.args,
          exit_code: exit_code,
          output: instance.output,
          started_at: instance.started_at,
          completed_at: completed_instance.completed_at,
          status: completed_instance.status
        }

        running_instances =
          Map.put(socket.assigns.running_instances, instance_id, completed_instance)

        task_history = [history_entry | socket.assigns.task_history] |> Enum.take(20)

        flash_type = if exit_code == 0, do: :info, else: :error
        flash_msg = if exit_code == 0, do: "Task completed successfully", else: "Task failed"

        socket =
          socket
          |> assign(:running_instances, running_instances)
          |> assign(:task_history, task_history)
          |> put_flash(flash_type, flash_msg)

        {:noreply, socket}
    end
  end

  def handle_info(_msg, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-gray-50 dark:bg-gray-900">
      <div class="max-w-7xl mx-auto py-6 px-4 sm:px-6 lg:px-8">
        <!-- Header -->
        <div class="mb-8">
          <div class="flex items-center justify-between">
            <div>
              <nav class="text-sm breadcrumbs mb-2">
                <.link navigate="/dev" class="text-blue-600 hover:text-blue-800">
                  Developer Tools
                </.link>
                <span class="text-gray-500 mx-2">/</span>
                <span class="text-gray-900 dark:text-white">Task: {@task_display_name}</span>
              </nav>
              <h1 class="text-3xl font-bold text-gray-900 dark:text-white flex items-center">
                <span class="mr-3">⚙️</span> {@task_display_name}
              </h1>
              <p class="mt-2 text-lg text-gray-600 dark:text-gray-400">
                {get_task_description(@task_metadata)}
              </p>
            </div>
            <div class="flex space-x-3">
              <.link
                navigate="/dev/tools"
                class="inline-flex items-center px-4 py-2 bg-gray-600 text-white rounded-lg hover:bg-gray-700 transition-colors"
              >
                ← Back to Tools
              </.link>
            </div>
          </div>
        </div>
        
    <!-- Task Controls -->
        <div class="mb-8 bg-white dark:bg-gray-800 rounded-lg shadow-sm border border-gray-200 dark:border-gray-700 p-6">
          <h2 class="text-xl font-semibold text-gray-900 dark:text-white mb-4">Task Execution</h2>

          <form phx-submit="start_task" class="flex gap-4 items-end">
            <div class="flex-1">
              <label class="block text-sm font-medium text-gray-700 dark:text-gray-300 mb-2">
                Arguments (optional)
              </label>
              <input
                type="text"
                name="args"
                value={@task_args}
                phx-change="update_args"
                placeholder="--strict --verbose"
                class="w-full px-3 py-2 border border-gray-300 dark:border-gray-600 rounded-lg bg-white dark:bg-gray-700 text-gray-900 dark:text-white focus:ring-2 focus:ring-blue-500 focus:border-blue-500"
              />
            </div>
            <button
              type="submit"
              class="inline-flex items-center px-6 py-2 bg-blue-600 text-white rounded-lg hover:bg-blue-700 focus:ring-2 focus:ring-blue-500 disabled:opacity-50 disabled:cursor-not-allowed transition-colors"
            >
              🚀 Start Task
            </button>
          </form>
        </div>
        
    <!-- Running Instances -->
        <%= if map_size(@running_instances) > 0 do %>
          <div class="mb-8">
            <h2 class="text-xl font-semibold text-gray-900 dark:text-white mb-4">Active Instances</h2>
            <div class="space-y-4">
              <%= for {instance_id, instance} <- @running_instances do %>
                <div class="bg-white dark:bg-gray-800 rounded-lg shadow-sm border border-gray-200 dark:border-gray-700">
                  <!-- Instance Header -->
                  <div class="p-4 border-b border-gray-200 dark:border-gray-700 flex items-center justify-between">
                    <div class="flex items-center">
                      <span class={[
                        "inline-flex items-center px-2.5 py-0.5 rounded-full text-xs font-medium mr-3",
                        case instance.status do
                          :running ->
                            "bg-blue-100 text-blue-800 dark:bg-blue-900 dark:text-blue-300"

                          :completed ->
                            "bg-green-100 text-green-800 dark:bg-green-900 dark:text-green-300"

                          :failed ->
                            "bg-red-100 text-red-800 dark:bg-red-900 dark:text-red-300"

                          :killed ->
                            "bg-gray-100 text-gray-800 dark:bg-gray-900 dark:text-gray-300"
                        end
                      ]}>
                        <%= case instance.status do %>
                          <% :running -> %>
                            <div class="animate-spin rounded-full h-3 w-3 border border-current border-t-transparent mr-1">
                            </div>
                            Running
                          <% :completed -> %>
                            ✅ Completed
                          <% :failed -> %>
                            ❌ Failed
                          <% :killed -> %>
                            🛑 Killed
                        <% end %>
                      </span>

                      <div class="text-sm">
                        <div class="font-medium text-gray-900 dark:text-white">
                          mix {@task_name} {Enum.join(instance.args, " ")}
                        </div>
                        <div class="text-gray-500">
                          Started: {Calendar.strftime(instance.started_at, "%H:%M:%S")}
                          <%= if instance.exit_code do %>
                            • Exit code: {instance.exit_code}
                          <% end %>
                        </div>
                      </div>
                    </div>

                    <div class="flex space-x-2">
                      <%= if instance.status == :running do %>
                        <button
                          phx-click="stop_task"
                          phx-value-instance_id={instance_id}
                          class="text-sm px-3 py-1 bg-red-600 text-white rounded hover:bg-red-700 transition-colors"
                        >
                          Stop
                        </button>
                      <% end %>
                      <button
                        phx-click="clear_output"
                        phx-value-instance_id={instance_id}
                        class="text-sm px-3 py-1 bg-gray-500 text-white rounded hover:bg-gray-600 transition-colors"
                      >
                        Clear
                      </button>
                      <%= if instance.status != :running do %>
                        <button
                          phx-click="remove_instance"
                          phx-value-instance_id={instance_id}
                          class="text-sm px-3 py-1 bg-gray-600 text-white rounded hover:bg-gray-700 transition-colors"
                        >
                          Remove
                        </button>
                      <% end %>
                    </div>
                  </div>
                  
    <!-- Output Display -->
                  <div class="p-4">
                    <div class="bg-black rounded-lg p-4 max-h-96 overflow-y-auto font-mono text-sm">
                      <%= if Enum.empty?(instance.output) do %>
                        <div class="text-gray-500">No output yet...</div>
                      <% else %>
                        <%= for line <- instance.output do %>
                          <div class="text-green-400">{line}</div>
                        <% end %>
                      <% end %>
                    </div>
                  </div>
                </div>
              <% end %>
            </div>
          </div>
        <% end %>
        
    <!-- Task History -->
        <%= if not Enum.empty?(@task_history) do %>
          <div class="mb-8">
            <div class="flex items-center justify-between mb-4">
              <h2 class="text-xl font-semibold text-gray-900 dark:text-white">Recent Runs</h2>
              <button
                phx-click="clear_history"
                class="text-sm text-red-600 hover:text-red-800"
              >
                Clear History
              </button>
            </div>

            <div class="bg-white dark:bg-gray-800 rounded-lg shadow-sm border border-gray-200 dark:border-gray-700 divide-y divide-gray-200 dark:divide-gray-700">
              <%= for entry <- Enum.take(@task_history, 10) do %>
                <div class="p-4">
                  <div class="flex items-center justify-between mb-2">
                    <div class="flex items-center">
                      <span class={[
                        "inline-flex items-center px-2.5 py-0.5 rounded-full text-xs font-medium mr-3",
                        if(entry.exit_code == 0,
                          do: "bg-green-100 text-green-800",
                          else: "bg-red-100 text-red-800"
                        )
                      ]}>
                        {if entry.exit_code == 0, do: "✅ Success", else: "❌ Failed"}
                      </span>
                      <span class="font-medium text-gray-900 dark:text-white">
                        mix {entry.task} {Enum.join(entry.args, " ")}
                      </span>
                    </div>
                    <div class="text-sm text-gray-500">
                      {Calendar.strftime(entry.completed_at, "%H:%M:%S")}
                    </div>
                  </div>

                  <%= if length(entry.output) > 0 do %>
                    <details class="mt-2">
                      <summary class="text-sm text-gray-600 cursor-pointer">
                        Show output ({length(entry.output)} lines)
                      </summary>
                      <pre class="mt-2 text-xs bg-gray-50 dark:bg-gray-900 p-3 rounded overflow-x-auto max-h-40">
                        {Enum.join(entry.output, "\n")}
                      </pre>
                    </details>
                  <% end %>
                </div>
              <% end %>
            </div>
          </div>
        <% end %>
        
    <!-- Task Information -->
        <div class="bg-white dark:bg-gray-800 rounded-lg shadow-sm border border-gray-200 dark:border-gray-700 p-6">
          <h2 class="text-xl font-semibold text-gray-900 dark:text-white mb-4">Task Information</h2>

          <dl class="grid grid-cols-1 md:grid-cols-2 gap-4">
            <div>
              <dt class="text-sm font-medium text-gray-700 dark:text-gray-300">Task Name</dt>
              <dd class="text-sm text-gray-900 dark:text-white font-mono">{@task_name}</dd>
            </div>
            <div>
              <dt class="text-sm font-medium text-gray-700 dark:text-gray-300">Category</dt>
              <dd class="text-sm text-gray-900 dark:text-white">
                {Map.get(@task_metadata, :category, "Unknown")}
              </dd>
            </div>
            <div>
              <dt class="text-sm font-medium text-gray-700 dark:text-gray-300">Description</dt>
              <dd class="text-sm text-gray-900 dark:text-white">
                {Map.get(@task_metadata, :description, "No description available")}
              </dd>
            </div>
            <div>
              <dt class="text-sm font-medium text-gray-700 dark:text-gray-300">Direct Link</dt>
              <dd class="text-sm">
                <code class="text-blue-600 dark:text-blue-400 bg-gray-100 dark:bg-gray-900 px-2 py-1 rounded">
                  /dev/tasks/{@task_name}
                </code>
              </dd>
            </div>
          </dl>
        </div>
      </div>
    </div>
    """
  end

  # Private Functions

  defp format_task_display_name(task_name) do
    task_name
    |> String.replace("_", " ")
    |> String.split(".")
    |> Enum.map(&String.capitalize/1)
    |> Enum.join(" ")
  end

  defp load_task_metadata(socket, task_name) do
    # Get task metadata from the same source as DevLive
    metadata = get_task_metadata(task_name)
    assign(socket, :task_metadata, metadata)
  end

  defp get_task_metadata(task_name) do
    # This would normally load from a database or configuration
    # For now, we'll use the same task list from DevLive
    tasks = [
      %{
        name: "precommit",
        description: "Run pre-commit validations",
        category: "Quality",
        icon: "✅"
      },
      %{name: "test", description: "Run the test suite", category: "Testing", icon: "🧪"},
      %{
        name: "compile",
        description: "Compile with strict warnings",
        category: "Build",
        icon: "🏗️"
      },
      %{
        name: "docs.sync",
        description: "Synchronize documentation",
        category: "Documentation",
        icon: "🔄"
      },
      %{name: "format", description: "Format Elixir source code", category: "Build", icon: "🎨"},
      %{name: "credo", description: "Run Credo static analysis", category: "Quality", icon: "🔍"},
      %{
        name: "adr.validate",
        description: "Validate Architecture Decision Records",
        category: "Documentation",
        icon: "✅"
      }
    ]

    Enum.find(tasks, %{}, fn task -> task.name == task_name end)
  end

  defp get_task_description(metadata) do
    Map.get(metadata, :description, "Execute Mix task with real-time output streaming")
  end

  defp load_task_history(socket, _task_name) do
    # In a real implementation, this would load from persistent storage
    # For now, we'll start with an empty history
    assign(socket, :task_history, [])
  end

  defp generate_instance_id do
    :crypto.strong_rand_bytes(8) |> Base.encode16() |> String.downcase()
  end

  defp start_task_execution(task_name, args, instance_id) do
    parent = self()

    pid =
      spawn_link(fn ->
        run_mix_task_streaming(parent, instance_id, task_name, args)
      end)

    {:ok, pid}
  rescue
    error -> {:error, error}
  end

  defp run_mix_task_streaming(parent, instance_id, task_name, args) do
    try do
      # Use Port for streaming output
      port =
        Port.open(
          {:spawn_executable, System.find_executable("mix")},
          [
            :binary,
            :exit_status,
            :stderr_to_stdout,
            args: [task_name | args]
          ]
        )

      stream_task_output(parent, instance_id, port)
    rescue
      error ->
        send(parent, {:task_output, instance_id, "Error: #{inspect(error)}"})
        send(parent, {:task_completed, instance_id, 1})
    end
  end

  defp stream_task_output(parent, instance_id, port) do
    receive do
      {^port, {:data, data}} ->
        # Send each line separately for better UX
        data
        |> String.split("\n")
        |> Enum.each(fn line ->
          if String.trim(line) != "" do
            send(parent, {:task_output, instance_id, line})
          end
        end)

        stream_task_output(parent, instance_id, port)

      {^port, {:exit_status, exit_code}} ->
        send(parent, {:task_completed, instance_id, exit_code})
    after
      # 30 second timeout
      30_000 ->
        Port.close(port)
        send(parent, {:task_output, instance_id, "Task timed out after 30 seconds"})
        send(parent, {:task_completed, instance_id, 124})
    end
  end
end
