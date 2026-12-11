defmodule SigWeb.DevToolsLive do
  @moduledoc """
  LiveView component for comprehensive development tools interface.

  Provides a unified UI for all Mix tasks, git workflow automation,
  system monitoring, and development utilities. Integrates seamlessly
  with the automated git workflow (ADR-0038) and provides real-time
  feedback for all development operations.

  ## Features

  - **Git Workflow Integration** - UI for mix git.commit and git.push.tag
  - **Mix Task Management** - Execute and monitor all custom Mix tasks
  - **Real-time Feedback** - Live output streaming and progress tracking
  - **Task History** - Previous executions and results logging
  - **System Status** - Git status, test results, validation state
  - **Interactive Mode** - Review commits, configure releases, manage hooks
  """

  use SigWeb, :live_view
  require Logger

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      # Subscribe to task execution updates
      Phoenix.PubSub.subscribe(Sig.PubSub, "dev_tools")

      # Schedule periodic updates
      :timer.send_interval(5000, self(), :update_git_status)
    end

    socket =
      socket
      |> assign(:page_title, "Development Tools")
      |> assign(:git_status, nil)
      |> assign(:running_tasks, %{})
      |> assign(:task_history, [])
      |> assign(:selected_tab, "git-workflow")
      |> load_initial_data()

    {:ok, socket}
  end

  @impl true
  def handle_params(_params, _url, socket) do
    {:noreply, socket}
  end

  @impl true
  def handle_event("select_tab", %{"tab" => tab}, socket) do
    {:noreply, assign(socket, :selected_tab, tab)}
  end

  # Git Workflow Events
  def handle_event("git_commit", %{"mode" => mode}, socket) do
    case mode do
      "automatic" ->
        execute_task(socket, "git.commit", [])

      "interactive" ->
        execute_task(socket, "git.commit", ["--interactive"])

      "dry_run" ->
        execute_task(socket, "git.commit", ["--dry-run"])
    end
  end

  def handle_event("git_push_tag", %{"env" => env}, socket) do
    args = if env != "", do: ["--env=#{env}"], else: []
    execute_task(socket, "git.push.tag", args)
  end

  def handle_event("git_install_hooks", %{"type" => type}, socket) do
    args =
      case type do
        "all" -> []
        "pre-commit" -> ["--pre-commit"]
        "pre-push" -> ["--pre-push"]
        "uninstall" -> ["--uninstall"]
      end

    execute_task(socket, "git.install.hooks", args)
  end

  # Mix Task Events
  def handle_event("run_mix_task", %{"task" => task, "args" => args_string}, socket) do
    args = if args_string == "", do: [], else: String.split(args_string, " ")
    execute_task(socket, task, args)
  end

  def handle_event("stop_task", %{"task_id" => task_id}, socket) do
    case Map.get(socket.assigns.running_tasks, task_id) do
      nil ->
        {:noreply, put_flash(socket, :error, "Task not found")}

      %{pid: pid} ->
        Process.exit(pid, :kill)
        running_tasks = Map.delete(socket.assigns.running_tasks, task_id)

        socket =
          socket
          |> assign(:running_tasks, running_tasks)
          |> put_flash(:info, "Task stopped")

        {:noreply, socket}
    end
  end

  # System Status Events  
  def handle_event("refresh_git_status", _params, socket) do
    {:noreply, update_git_status(socket)}
  end

  def handle_event("clear_task_history", _params, socket) do
    {:noreply, assign(socket, :task_history, [])}
  end

  @impl true
  def handle_info(:update_git_status, socket) do
    {:noreply, update_git_status(socket)}
  end

  def handle_info({:task_output, task_id, output}, socket) do
    running_tasks =
      Map.update(socket.assigns.running_tasks, task_id, nil, fn task ->
        if task do
          Map.update(task, :output, [output], &(&1 ++ [output]))
        end
      end)

    {:noreply, assign(socket, :running_tasks, running_tasks)}
  end

  def handle_info({:task_completed, task_id, exit_code, final_output}, socket) do
    case Map.get(socket.assigns.running_tasks, task_id) do
      nil ->
        {:noreply, socket}

      task ->
        # Move to history
        completed_task = %{
          id: task_id,
          name: task.name,
          args: task.args,
          exit_code: exit_code,
          output: task.output ++ [final_output],
          started_at: task.started_at,
          completed_at: DateTime.utc_now()
        }

        running_tasks = Map.delete(socket.assigns.running_tasks, task_id)
        task_history = [completed_task | socket.assigns.task_history] |> Enum.take(50)

        flash_type = if exit_code == 0, do: :info, else: :error
        flash_message = if exit_code == 0, do: "Task completed successfully", else: "Task failed"

        socket =
          socket
          |> assign(:running_tasks, running_tasks)
          |> assign(:task_history, task_history)
          |> put_flash(flash_type, flash_message)
          |> update_git_status()

        {:noreply, socket}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-gray-50 py-8">
      <div class="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8">
        <!-- Header -->
        <div class="mb-8">
          <h1 class="text-3xl font-black text-gray-900 mb-2">Development Tools</h1>
          <p class="text-lg text-gray-600">
            Automated git workflow, Mix tasks, and development utilities
          </p>
        </div>
        
    <!-- Tab Navigation -->
        <div class="border-b border-gray-200 mb-8">
          <nav class="-mb-px flex space-x-8">
            <button
              phx-click="select_tab"
              phx-value-tab="git-workflow"
              class={[
                "py-2 px-1 border-b-2 font-medium text-sm",
                if(@selected_tab == "git-workflow",
                  do: "border-blue-500 text-blue-600",
                  else: "border-transparent text-gray-500 hover:text-gray-700 hover:border-gray-300"
                )
              ]}
            >
              Git Workflow
            </button>
            <button
              phx-click="select_tab"
              phx-value-tab="mix-tasks"
              class={[
                "py-2 px-1 border-b-2 font-medium text-sm",
                if(@selected_tab == "mix-tasks",
                  do: "border-blue-500 text-blue-600",
                  else: "border-transparent text-gray-500 hover:text-gray-700 hover:border-gray-300"
                )
              ]}
            >
              Mix Tasks
            </button>
            <button
              phx-click="select_tab"
              phx-value-tab="system-status"
              class={[
                "py-2 px-1 border-b-2 font-medium text-sm",
                if(@selected_tab == "system-status",
                  do: "border-blue-500 text-blue-600",
                  else: "border-transparent text-gray-500 hover:text-gray-700 hover:border-gray-300"
                )
              ]}
            >
              System Status
            </button>
            <button
              phx-click="select_tab"
              phx-value-tab="task-history"
              class={[
                "py-2 px-1 border-b-2 font-medium text-sm",
                if(@selected_tab == "task-history",
                  do: "border-blue-500 text-blue-600",
                  else: "border-transparent text-gray-500 hover:text-gray-700 hover:border-gray-300"
                )
              ]}
            >
              Task History
              <%= if length(@task_history) > 0 do %>
                <span class="ml-1 bg-gray-100 text-gray-600 py-0.5 px-2 rounded-full text-xs">
                  {length(@task_history)}
                </span>
              <% end %>
            </button>
          </nav>
        </div>
        
    <!-- Tab Content -->
        <div class="tab-content">
          <%= if @selected_tab == "git-workflow" do %>
            <.render_git_workflow_tab {assigns} />
          <% end %>

          <%= if @selected_tab == "mix-tasks" do %>
            <.render_mix_tasks_tab {assigns} />
          <% end %>

          <%= if @selected_tab == "system-status" do %>
            <.render_system_status_tab {assigns} />
          <% end %>

          <%= if @selected_tab == "task-history" do %>
            <.render_task_history_tab {assigns} />
          <% end %>
        </div>
        
    <!-- Running Tasks Panel -->
        <%= if map_size(@running_tasks) > 0 do %>
          <.render_running_tasks_panel {assigns} />
        <% end %>
      </div>
    </div>
    """
  end

  defp render_git_workflow_tab(assigns) do
    ~H"""
    <div class="grid grid-cols-1 lg:grid-cols-2 gap-8">
      <!-- Git Status Card -->
      <div class="bg-white dark:bg-gray-800 rounded-lg shadow-md p-6">
        <div class="flex items-center justify-between mb-4">
          <h3 class="text-xl font-black text-gray-900">Git Status</h3>
          <button
            phx-click="refresh_git_status"
            class="inline-flex items-center px-3 py-1.5 border border-gray-300 dark:border-gray-600 text-sm font-medium rounded-md text-gray-700 dark:text-gray-300 bg-white dark:bg-gray-800 hover:bg-gray-50 dark:hover:bg-gray-700"
          >
            Refresh
          </button>
        </div>

        <.render_git_status_content git_status={@git_status} />
      </div>
      
    <!-- Git Workflow Actions -->
      <div class="bg-white dark:bg-gray-800 rounded-lg shadow-md p-6">
        <h3 class="text-xl font-black text-gray-900 mb-4">Automated Workflow</h3>
        
    <!-- Commit Actions -->
        <div class="mb-6">
          <h4 class="text-lg font-semibold text-gray-800 mb-3">Commit Changes</h4>
          <div class="flex flex-wrap gap-2">
            <button
              phx-click="git_commit"
              phx-value-mode="automatic"
              class="inline-flex items-center px-4 py-2 border border-transparent text-sm font-medium rounded-md text-white bg-blue-600 hover:bg-blue-700"
            >
              🤖 Automatic Commit
            </button>
            <button
              phx-click="git_commit"
              phx-value-mode="interactive"
              class="inline-flex items-center px-4 py-2 border border-gray-300 dark:border-gray-600 text-sm font-medium rounded-md text-gray-700 dark:text-gray-300 bg-white dark:bg-gray-800 hover:bg-gray-50 dark:hover:bg-gray-700"
            >
              👥 Interactive Mode
            </button>
            <button
              phx-click="git_commit"
              phx-value-mode="dry_run"
              class="inline-flex items-center px-4 py-2 border border-gray-300 dark:border-gray-600 text-sm font-medium rounded-md text-gray-700 dark:text-gray-300 bg-white dark:bg-gray-800 hover:bg-gray-50 dark:hover:bg-gray-700"
            >
              🔍 Dry Run
            </button>
          </div>
        </div>
        
    <!-- Push & Tag Actions -->
        <div class="mb-6">
          <h4 class="text-lg font-semibold text-gray-800 mb-3">Push & Tag</h4>
          <div class="flex flex-wrap gap-2">
            <button
              phx-click="git_push_tag"
              phx-value-env="dev"
              class="inline-flex items-center px-4 py-2 border border-transparent text-sm font-medium rounded-md text-white bg-green-600 hover:bg-green-700"
            >
              🚀 Push (Dev)
            </button>
            <button
              phx-click="git_push_tag"
              phx-value-env="rc"
              class="inline-flex items-center px-4 py-2 border border-transparent text-sm font-medium rounded-md text-white bg-yellow-600 hover:bg-yellow-700"
            >
              🧪 Push (RC)
            </button>
            <button
              phx-click="git_push_tag"
              phx-value-env="prod"
              class="inline-flex items-center px-4 py-2 border border-transparent text-sm font-medium rounded-md text-white bg-red-600 hover:bg-red-700"
            >
              🏷️ Push (Prod)
            </button>
            <button
              phx-click="git_push_tag"
              phx-value-env=""
              class="inline-flex items-center px-4 py-2 border border-gray-300 dark:border-gray-600 text-sm font-medium rounded-md text-gray-700 dark:text-gray-300 bg-white dark:bg-gray-800 hover:bg-gray-50 dark:hover:bg-gray-700"
            >
              📤 Push (Auto)
            </button>
          </div>
        </div>
        
    <!-- Git Hooks -->
        <div>
          <h4 class="text-lg font-semibold text-gray-800 mb-3">Git Hooks</h4>
          <div class="flex flex-wrap gap-2">
            <button
              phx-click="git_install_hooks"
              phx-value-type="all"
              class="inline-flex items-center px-4 py-2 border border-transparent text-sm font-medium rounded-md text-white bg-purple-600 hover:bg-purple-700"
            >
              🪝 Install All
            </button>
            <button
              phx-click="git_install_hooks"
              phx-value-type="pre-commit"
              class="inline-flex items-center px-4 py-2 border border-gray-300 dark:border-gray-600 text-sm font-medium rounded-md text-gray-700 dark:text-gray-300 bg-white dark:bg-gray-800 hover:bg-gray-50 dark:hover:bg-gray-700"
            >
              Pre-commit
            </button>
            <button
              phx-click="git_install_hooks"
              phx-value-type="uninstall"
              class="inline-flex items-center px-4 py-2 border border-gray-300 dark:border-gray-600 text-sm font-medium rounded-md text-red-700 dark:text-red-400 bg-white dark:bg-gray-800 hover:bg-red-50 dark:hover:bg-red-900/20"
            >
              🗑️ Uninstall
            </button>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp render_mix_tasks_tab(assigns) do
    ~H"""
    <div class="grid grid-cols-1 lg:grid-cols-3 gap-8">
      <!-- Common Mix Tasks -->
      <.render_mix_task_category
        title="Quality & Testing"
        tasks={[
          %{name: "precommit", description: "Run all precommit checks", icon: "🔍"},
          %{name: "test", description: "Run test suite", icon: "🧪"},
          %{name: "test --cover", description: "Run tests with coverage", icon: "📊"},
          %{name: "format", description: "Format all code", icon: "✨"},
          %{name: "credo --strict", description: "Run strict code analysis", icon: "🔎"}
        ]}
      />

      <.render_mix_task_category
        title="Documentation"
        tasks={[
          %{name: "docs.generate", description: "Generate documentation", icon: "📚"},
          %{name: "docs.validate", description: "Validate documentation", icon: "📋"},
          %{name: "docs.sync", description: "Sync README files", icon: "🔄"},
          %{name: "adr.validate", description: "Validate ADR files", icon: "📐"}
        ]}
      />

      <.render_mix_task_category
        title="Development Tools"
        tasks={[
          %{name: "tunnel.start", description: "Start basic tunnel", icon: "🌐"},
          %{name: "tunnel.demo", description: "Demo tunnel with subdomain", icon: "🎯"},
          %{name: "phx.server", description: "Start Phoenix server", icon: "🔥"},
          %{name: "deps.get", description: "Get dependencies", icon: "📦"}
        ]}
      />
    </div>

    <!-- Custom Task Runner -->
    <div class="mt-8 bg-white dark:bg-gray-800 rounded-lg shadow-md p-6">
      <h3 class="text-xl font-black text-gray-900 mb-4">Custom Task Runner</h3>
      <form phx-submit="run_mix_task" class="flex gap-4">
        <div class="flex-1">
          <input
            type="text"
            name="task"
            placeholder="mix task name (e.g., test, compile, docs.generate)"
            class="w-full px-3 py-2 border border-gray-300 rounded-md focus:outline-none focus:ring-2 focus:ring-blue-500"
            required
          />
        </div>
        <div class="flex-1">
          <input
            type="text"
            name="args"
            placeholder="arguments (optional)"
            class="w-full px-3 py-2 border border-gray-300 rounded-md focus:outline-none focus:ring-2 focus:ring-blue-500"
          />
        </div>
        <button
          type="submit"
          class="inline-flex items-center px-4 py-2 border border-transparent text-sm font-medium rounded-md text-white bg-blue-600 hover:bg-blue-700"
        >
          Run Task
        </button>
      </form>
    </div>
    """
  end

  defp render_mix_task_category(assigns) do
    ~H"""
    <div class="bg-white dark:bg-gray-800 rounded-lg shadow-md p-6">
      <h4 class="text-lg font-semibold text-gray-800 mb-4">{@title}</h4>
      <div class="space-y-3">
        <%= for task <- @tasks do %>
          <div class="p-3 rounded-md border border-gray-200 hover:border-blue-300 hover:bg-blue-50 transition-colors">
            <div class="flex items-center justify-between">
              <div class="flex items-center">
                <span class="text-lg mr-3">{task.icon}</span>
                <div>
                  <div class="font-medium text-gray-900">mix {task.name}</div>
                  <div class="text-sm text-gray-500">{task.description}</div>
                </div>
              </div>
              <div class="flex space-x-2">
                <button
                  phx-click="run_mix_task"
                  phx-value-task={task.name}
                  phx-value-args=""
                  class="px-3 py-1 text-sm bg-blue-600 text-white rounded hover:bg-blue-700 transition-colors"
                >
                  Run
                </button>
                <.link
                  navigate={"/dev/tasks/#{task.name}"}
                  class="px-3 py-1 text-sm bg-gray-600 text-white rounded hover:bg-gray-700 transition-colors"
                >
                  View
                </.link>
              </div>
            </div>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp render_system_status_tab(assigns) do
    ~H"""
    <div class="grid grid-cols-1 gap-8">
      <!-- Git Status Detail -->
      <div class="bg-white dark:bg-gray-800 rounded-lg shadow-md p-6">
        <h3 class="text-xl font-black text-gray-900 mb-4">Repository Status</h3>
        <.render_git_status_content git_status={@git_status} detailed={true} />
      </div>
      <p class="text-sm text-gray-600">
        Application health: <.link navigate="/health" class="text-blue-600 underline">/health</.link>
      </p>
    </div>
    """
  end

  defp render_task_history_tab(assigns) do
    ~H"""
    <div class="bg-white dark:bg-gray-800 rounded-lg shadow-md">
      <div class="px-6 py-4 border-b border-gray-200">
        <div class="flex items-center justify-between">
          <h3 class="text-xl font-black text-gray-900">Task History</h3>
          <%= if length(@task_history) > 0 do %>
            <button
              phx-click="clear_task_history"
              class="text-sm text-red-600 hover:text-red-800"
            >
              Clear History
            </button>
          <% end %>
        </div>
      </div>

      <%= if length(@task_history) == 0 do %>
        <div class="px-6 py-8 text-center text-gray-500">
          No tasks have been executed yet
        </div>
      <% else %>
        <div class="divide-y divide-gray-200">
          <%= for task <- @task_history do %>
            <.render_task_history_item task={task} />
          <% end %>
        </div>
      <% end %>
    </div>
    """
  end

  defp render_task_history_item(assigns) do
    ~H"""
    <div class="px-6 py-4">
      <div class="flex items-center justify-between mb-2">
        <div class="flex items-center">
          <span class={[
            "inline-flex items-center px-2.5 py-0.5 rounded-full text-xs font-medium mr-3",
            if(@task.exit_code == 0,
              do: "bg-green-100 text-green-800",
              else: "bg-red-100 text-red-800"
            )
          ]}>
            {if @task.exit_code == 0, do: "✅ Success", else: "❌ Failed"}
          </span>
          <span class="font-medium text-gray-900">mix {@task.name}</span>
          <%= if @task.args != [] do %>
            <span class="ml-2 text-sm text-gray-500">{Enum.join(@task.args, " ")}</span>
          <% end %>
        </div>
        <div class="text-sm text-gray-500">
          {Calendar.strftime(@task.completed_at, "%H:%M:%S")}
        </div>
      </div>

      <%= if length(@task.output) > 0 do %>
        <details class="mt-2">
          <summary class="text-sm text-gray-600 cursor-pointer">Show output</summary>
          <pre class="mt-2 text-xs bg-gray-50 p-3 rounded overflow-x-auto"><%= Enum.join(@task.output, "\n") %></pre>
        </details>
      <% end %>
    </div>
    """
  end

  defp render_running_tasks_panel(assigns) do
    ~H"""
    <div class="fixed bottom-0 right-0 m-6 bg-white dark:bg-gray-800 rounded-lg shadow-lg border border-gray-200 dark:border-gray-700 max-w-md">
      <div class="px-4 py-3 border-b border-gray-200 dark:border-gray-700">
        <h4 class="text-lg font-medium text-gray-900 dark:text-white">Running Tasks</h4>
      </div>
      <div class="max-h-64 overflow-y-auto">
        <%= for {task_id, task} <- @running_tasks do %>
          <div class="px-4 py-3 border-b border-gray-100 dark:border-gray-600">
            <div class="flex items-center justify-between mb-2">
              <span class="font-medium text-sm">mix {task.name}</span>
              <button
                phx-click="stop_task"
                phx-value-task_id={task_id}
                class="text-xs text-red-600 hover:text-red-800"
              >
                Stop
              </button>
            </div>
            <div class="flex items-center text-xs text-gray-500">
              <div class="animate-spin rounded-full h-3 w-3 border-b-2 border-blue-600 mr-2"></div>
              Running...
            </div>
            <%= if length(task.output) > 0 do %>
              <div class="mt-2 text-xs bg-gray-50 p-2 rounded max-h-20 overflow-y-auto">
                {List.last(task.output)}
              </div>
            <% end %>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp render_git_status_content(assigns) do
    assigns = assign_new(assigns, :detailed, fn -> false end)

    ~H"""
    <%= if @git_status do %>
      <div class="space-y-4">
        <div class="flex items-center justify-between">
          <span class="text-sm font-medium text-gray-700">Branch:</span>
          <span class="text-sm text-gray-900">{@git_status.branch}</span>
        </div>

        <%= if @git_status.ahead > 0 or @git_status.behind > 0 do %>
          <div class="flex items-center justify-between">
            <span class="text-sm font-medium text-gray-700">Sync:</span>
            <span class="text-sm text-gray-900">
              {if @git_status.ahead > 0, do: "↑#{@git_status.ahead} ", else: ""}
              {if @git_status.behind > 0, do: "↓#{@git_status.behind}", else: ""}
            </span>
          </div>
        <% end %>

        <%= if length(@git_status.changed_files) > 0 do %>
          <div>
            <span class="text-sm font-medium text-gray-700">Changed Files:</span>
            <div class="mt-2 space-y-1">
              <%= for file <- Enum.take(@git_status.changed_files, if(@detailed, do: 20, else: 5)) do %>
                <div class="flex items-center text-sm">
                  <span class={[
                    "inline-block w-2 h-2 rounded-full mr-2",
                    case file.status do
                      "M" -> "bg-yellow-400"
                      "A" -> "bg-green-400"
                      "D" -> "bg-red-400"
                      "??" -> "bg-blue-400"
                      _ -> "bg-gray-400"
                    end
                  ]}>
                  </span>
                  <span class="text-gray-900">{file.path}</span>
                </div>
              <% end %>
              <%= if length(@git_status.changed_files) > 5 and not @detailed do %>
                <div class="text-xs text-gray-500">
                  ... and {length(@git_status.changed_files) - 5} more files
                </div>
              <% end %>
            </div>
          </div>
        <% else %>
          <div class="text-sm text-green-600">✅ Working directory clean</div>
        <% end %>
      </div>
    <% else %>
      <div class="text-center text-gray-500">
        <div class="animate-pulse">Loading git status...</div>
      </div>
    <% end %>
    """
  end

  # Private functions

  defp load_initial_data(socket) do
    socket
    |> update_git_status()
  end

  defp update_git_status(socket) do
    git_status = get_git_status()
    assign(socket, :git_status, git_status)
  end

  defp get_git_status do
    try do
      with {branch_output, 0} <-
             System.cmd("git", ["branch", "--show-current"], stderr_to_stdout: true),
           {status_output, 0} <-
             System.cmd("git", ["status", "--porcelain"], stderr_to_stdout: true) do
        branch = String.trim(branch_output)

        changed_files =
          status_output
          |> String.split("\n", trim: true)
          |> Enum.map(fn line ->
            [status, path] = String.split(line, " ", parts: 2)
            %{status: String.trim(status), path: String.trim(path)}
          end)

        # Get ahead/behind info
        {ahead, behind} = get_ahead_behind_count()

        %{
          branch: branch,
          changed_files: changed_files,
          ahead: ahead,
          behind: behind,
          clean?: Enum.empty?(changed_files)
        }
      else
        _ -> nil
      end
    rescue
      _ -> nil
    end
  end

  defp get_ahead_behind_count do
    try do
      case System.cmd("git", ["status", "--porcelain=v1", "--branch"], stderr_to_stdout: true) do
        {output, 0} ->
          case String.split(output, "\n") |> List.first() do
            "## " <> branch_info ->
              cond do
                String.contains?(branch_info, "[ahead ") ->
                  ahead =
                    Regex.run(~r/\[ahead (\d+)/, branch_info, capture: :all_but_first)
                    |> List.first()
                    |> String.to_integer()

                  {ahead, 0}

                String.contains?(branch_info, "[behind ") ->
                  behind =
                    Regex.run(~r/\[behind (\d+)/, branch_info, capture: :all_but_first)
                    |> List.first()
                    |> String.to_integer()

                  {0, behind}

                String.contains?(branch_info, "[ahead ") and
                    String.contains?(branch_info, ", behind ") ->
                  [ahead_str, behind_str] =
                    Regex.run(~r/\[ahead (\d+), behind (\d+)/, branch_info,
                      capture: :all_but_first
                    )

                  {String.to_integer(ahead_str), String.to_integer(behind_str)}

                true ->
                  {0, 0}
              end

            _ ->
              {0, 0}
          end

        _ ->
          {0, 0}
      end
    rescue
      _ -> {0, 0}
    end
  end

  defp execute_task(socket, task_name, args) do
    task_id = :crypto.strong_rand_bytes(8) |> Base.encode16()

    # Start task asynchronously
    parent = self()

    pid =
      spawn_link(fn ->
        run_mix_task_async(parent, task_id, task_name, args)
      end)

    task = %{
      id: task_id,
      name: task_name,
      args: args,
      pid: pid,
      started_at: DateTime.utc_now(),
      output: []
    }

    running_tasks = Map.put(socket.assigns.running_tasks, task_id, task)

    socket =
      socket
      |> assign(:running_tasks, running_tasks)
      |> put_flash(:info, "Started task: mix #{task_name}")

    {:noreply, socket}
  end

  defp run_mix_task_async(parent, task_id, task_name, args) do
    try do
      # Stream output in real-time
      port =
        Port.open({:spawn_executable, System.find_executable("mix")}, [
          :binary,
          :exit_status,
          :stderr_to_stdout,
          args: [task_name | args]
        ])

      stream_output(parent, task_id, port)
    rescue
      error ->
        send(parent, {:task_completed, task_id, 1, "Error: #{inspect(error)}"})
    end
  end

  defp stream_output(parent, task_id, port) do
    receive do
      {^port, {:data, data}} ->
        send(parent, {:task_output, task_id, data})
        stream_output(parent, task_id, port)

      {^port, {:exit_status, exit_code}} ->
        send(parent, {:task_completed, task_id, exit_code, ""})
    after
      # 30 second timeout
      30_000 ->
        Port.close(port)
        send(parent, {:task_completed, task_id, 1, "Task timed out"})
    end
  end
end
