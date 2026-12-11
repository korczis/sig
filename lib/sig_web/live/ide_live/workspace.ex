defmodule SigWeb.IDELive.Workspace do
  @moduledoc """
  Smalltalk-like IDE for live inspection of the running node (`/dev/ide`, routed only with
  `dev_routes`: it evaluates the code it is given).

  - **System Browser**: the application's modules (`Application.spec(:sig, :modules)`),
    grouped by namespace; a module opens in the inspector with its exported functions.
  - **Workspace**: evaluates Elixir code, keeping the bindings between evaluations; every
    result becomes a live object listed under Recent Objects.
  - **Inspector**: a live object, a module or a process (`Process.info/1`).
  - **Transcript**: evaluations, garbage collections and the messages sent to the
    `"ide:workspace:<workspace_id>"` PubSub topic (`{:blackboard_message, msg}`,
    `{:agent_event, event}`), newest first, capped at 100 entries.
  - **Agents**: the agents in `Sig.Agents.Registry`.
  - **Blackboard**: the latest documents on the blackboard.
  """

  use SigWeb, :live_view
  require Logger

  @transcript_limit 100
  @live_object_limit 10
  @blackboard_limit 20
  @agent_types [:coordinator, :intelligence_gatherer, :semantic_analyzer, :reporter]

  defstruct [:workspace_id, :evaluation_context, :transcript_messages]

  @impl true
  def mount(_params, _session, socket) do
    workspace_id = "workspace_#{System.unique_integer([:positive])}"

    if connected?(socket) do
      Phoenix.PubSub.subscribe(Sig.PubSub, "ide:workspace:#{workspace_id}")
    end

    {:ok,
     socket
     |> assign(:workspace, %__MODULE__{
       workspace_id: workspace_id,
       evaluation_context: %{bindings: []},
       transcript_messages: []
     })
     |> assign(:current_view, :system_browser)
     |> assign(:code_input, "")
     |> assign(:evaluation_result, nil)
     |> assign(:module_categories, module_categories())
     |> assign(:expanded_category, nil)
     |> assign(:live_objects, [])
     |> assign(:inspector_target, nil)
     |> assign(:blackboard_docs, [])
     |> assign(:workspace_tabs, [
       %{id: "system_browser", name: "System Browser", active: true},
       %{id: "workspace", name: "Workspace", active: false},
       %{id: "inspector", name: "Inspector", active: false},
       %{id: "transcript", name: "Transcript", active: false},
       %{id: "agents", name: "Agents", active: false},
       %{id: "blackboard", name: "Blackboard", active: false}
     ])}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="ide-workspace min-h-screen bg-gray-900 text-green-400 font-mono">
      <!-- IDE Header -->
      <div class="ide-header bg-gray-800 border-b border-gray-700 px-4 py-2 flex items-center justify-between">
        <div class="flex items-center space-x-4">
          <h1 class="text-xl font-bold text-green-300">🖥️ Sig IDE</h1>
          <div class="text-sm text-gray-400">
            Workspace: {@workspace.workspace_id}
          </div>
        </div>
      </div>
      
    <!-- IDE Tab Bar -->
      <div class="ide-tabs bg-gray-800 border-b border-gray-700 px-4">
        <div class="flex space-x-1">
          <%= for tab <- @workspace_tabs do %>
            <button
              phx-click="switch_tab"
              phx-value-tab={tab.id}
              class={[
                "px-4 py-2 text-sm transition-colors border-b-2",
                if tab.active do
                  "text-green-300 border-green-500 bg-gray-700"
                else
                  "text-gray-400 border-transparent hover:text-green-200 hover:bg-gray-750"
                end
              ]}
            >
              {tab.name}
            </button>
          <% end %>
        </div>
      </div>
      
    <!-- IDE Main Content -->
      <div class="ide-content flex flex-1 h-full">
        <div class="ide-left-panel w-1/3 bg-gray-850 border-r border-gray-700 flex flex-col">
          {render_left_panel(assigns)}
        </div>

        <div class="ide-main-panel flex-1 bg-gray-900 flex flex-col">
          {render_main_panel(assigns)}
        </div>

        <div class="ide-right-panel w-1/3 bg-gray-850 border-l border-gray-700 flex flex-col">
          {render_right_panel(assigns)}
        </div>
      </div>
      
    <!-- IDE Status Bar -->
      <div class="ide-status-bar bg-gray-800 border-t border-gray-700 px-4 py-2 flex items-center justify-between text-xs">
        <div class="flex items-center space-x-4">
          <span class="text-gray-400">BEAM: {System.version()}</span>
          <span class="text-gray-400">Processes: {length(Process.list())}</span>
          <span class="text-gray-400">Memory: {format_memory(:erlang.memory(:total))}</span>
        </div>

        <div class="flex items-center space-x-4">
          <span class="text-gray-400">Live objects: {length(@live_objects)}</span>
          <span class="text-gray-400">
            Bindings: {length(@workspace.evaluation_context.bindings)}
          </span>
        </div>
      </div>
    </div>
    """
  end

  # Left panel content based on current view
  defp render_left_panel(%{current_view: :system_browser} = assigns) do
    ~H"""
    <div class="system-browser h-full flex flex-col">
      <div class="panel-header bg-gray-800 px-4 py-3 border-b border-gray-700">
        <h3 class="text-sm font-semibold text-green-300">System Browser</h3>
      </div>

      <div class="panel-content flex-1 overflow-auto p-4">
        <!-- Module Categories -->
        <div class="mb-4">
          <h4 class="text-xs font-semibold text-gray-400 mb-2 uppercase tracking-wide">Modules</h4>
          <%= for {category, modules} <- @module_categories do %>
            <div class="mb-2">
              <button
                type="button"
                phx-click="expand_category"
                phx-value-category={category}
                class="w-full text-left px-2 py-1 text-sm hover:bg-gray-700 rounded transition-colors"
              >
                📁 {category} <span class="text-gray-500">({length(modules)})</span>
              </button>
              <%= if @expanded_category == category do %>
                <div class="ml-4 mt-1 space-y-1">
                  <%= for module <- modules do %>
                    <div
                      phx-click="inspect_module"
                      phx-value-module={inspect(module)}
                      class="px-2 py-1 text-xs cursor-pointer hover:bg-gray-700 rounded transition-colors"
                    >
                      {inspect(module)}
                    </div>
                  <% end %>
                </div>
              <% end %>
            </div>
          <% end %>
        </div>
        
    <!-- Recent Objects -->
        <div class="mb-4">
          <h4 class="text-xs font-semibold text-gray-400 mb-2 uppercase tracking-wide">
            Recent Objects
          </h4>
          <%= if @live_objects == [] do %>
            <div class="text-xs text-gray-500">Evaluate code in the Workspace to create one.</div>
          <% end %>
          <%= for object <- @live_objects do %>
            <div
              phx-click="inspect_object"
              phx-value-object-id={object.id}
              class="px-2 py-1 text-sm cursor-pointer hover:bg-gray-700 rounded transition-colors mb-1"
            >
              🔍 {object.name}
            </div>
          <% end %>
        </div>
      </div>
    </div>
    """
  end

  defp render_left_panel(%{current_view: :agents} = assigns) do
    assigns =
      assigns
      |> assign(:agents, registered_agents())
      |> assign(:agent_types, @agent_types)

    ~H"""
    <div class="agents-browser h-full flex flex-col">
      <div class="panel-header bg-gray-800 px-4 py-3 border-b border-gray-700">
        <h3 class="text-sm font-semibold text-green-300">Agent Societies</h3>
      </div>

      <div class="panel-content flex-1 overflow-auto p-4">
        <div class="mb-4">
          <h4 class="text-xs font-semibold text-gray-400 mb-2 uppercase tracking-wide">
            Registered Agents
          </h4>
          <%= if @agents == [] do %>
            <div class="text-xs text-gray-500">No agent is registered in Sig.Agents.Registry.</div>
          <% end %>
          <div class="space-y-2">
            <%= for {agent_id, info} <- @agents do %>
              <div class="px-3 py-2 bg-gray-800 rounded">
                <div class="text-sm font-medium text-green-300">🤖 {inspect(agent_id)}</div>
                <div class="text-xs text-gray-400 mt-1">{inspect(info, limit: 5)}</div>
              </div>
            <% end %>
          </div>
        </div>

        <div class="mb-4">
          <h4 class="text-xs font-semibold text-gray-400 mb-2 uppercase tracking-wide">
            Agent Types
          </h4>
          <%= for agent_type <- @agent_types do %>
            <div class="px-2 py-1 text-sm mb-1">👤 {agent_type}</div>
          <% end %>
        </div>
      </div>
    </div>
    """
  end

  defp render_left_panel(assigns) do
    ~H"""
    <div class="generic-browser h-full flex flex-col">
      <div class="panel-header bg-gray-800 px-4 py-3 border-b border-gray-700">
        <h3 class="text-sm font-semibold text-green-300">Browser</h3>
      </div>
      <div class="panel-content flex-1 overflow-auto p-4">
        <div class="text-sm text-gray-400">
          Select a view from the tabs above to browse system components.
        </div>
      </div>
    </div>
    """
  end

  # Main panel content based on current view
  defp render_main_panel(%{current_view: :workspace} = assigns) do
    ~H"""
    <div class="workspace-main h-full flex flex-col">
      <div class="panel-header bg-gray-800 px-4 py-3 border-b border-gray-700">
        <h3 class="text-sm font-semibold text-green-300">Interactive Workspace</h3>
      </div>

      <div class="workspace-content flex-1 flex flex-col">
        <form phx-change="update_code" class="code-editor flex-1 p-4">
          <label for="ide-code-input" class="sr-only">Elixir code</label>
          <textarea
            id="ide-code-input"
            name="code_input"
            phx-keydown="handle_keydown"
            class="w-full h-full bg-gray-900 border border-gray-700 rounded p-4 text-green-400 font-mono text-sm resize-none focus:outline-none focus:ring-2 focus:ring-green-500 focus:border-transparent"
            placeholder="Enter Elixir code here... (Ctrl+Enter to evaluate)"
          >{@code_input}</textarea>
        </form>

        <%= if @evaluation_result do %>
          <div class="evaluation-results border-t border-gray-700 p-4 bg-gray-850 max-h-48 overflow-auto">
            <div class="text-xs font-semibold text-gray-400 mb-2 uppercase tracking-wide">Result</div>
            <pre class="text-sm text-yellow-300"><%= format_evaluation_result(@evaluation_result) %></pre>
          </div>
        <% end %>

        <div class="quick-actions border-t border-gray-700 p-4 bg-gray-850">
          <div class="flex items-center space-x-4">
            <button
              type="button"
              phx-click="evaluate_code"
              class="px-4 py-2 bg-green-600 hover:bg-green-500 rounded text-sm font-medium transition-colors"
            >
              ▶️ Evaluate (Ctrl+Enter)
            </button>

            <button
              type="button"
              phx-click="clear_workspace"
              class="px-4 py-2 bg-gray-600 hover:bg-gray-500 rounded text-sm font-medium transition-colors"
            >
              🗑️ Clear
            </button>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp render_main_panel(%{current_view: :inspector} = assigns) do
    ~H"""
    <div class="inspector-main h-full flex flex-col">
      <div class="panel-header bg-gray-800 px-4 py-3 border-b border-gray-700">
        <h3 class="text-sm font-semibold text-green-300">Object Inspector</h3>
      </div>

      <div class="inspector-content flex-1 overflow-auto p-4">
        <%= if @inspector_target do %>
          {render_object_details(@inspector_target)}
        <% else %>
          <div class="text-center text-gray-400 mt-8">
            <div class="text-4xl mb-4">🔍</div>
            <div class="text-lg mb-2">No Object Selected</div>
            <div class="text-sm">Click a recent object, a module or a process to inspect it</div>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp render_main_panel(%{current_view: :transcript} = assigns) do
    ~H"""
    <div class="transcript-main h-full flex flex-col">
      <div class="panel-header bg-gray-800 px-4 py-3 border-b border-gray-700">
        <h3 class="text-sm font-semibold text-green-300">Transcript</h3>
      </div>
      <div class="flex-1 overflow-auto p-4 space-y-1 text-sm">
        <%= if @workspace.transcript_messages == [] do %>
          <div class="text-gray-500">Nothing has happened in this workspace yet.</div>
        <% end %>
        <%= for message <- @workspace.transcript_messages do %>
          <div class="text-gray-300">
            <span class="text-gray-500">{format_timestamp(message.timestamp)}</span>
            {message.content}
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp render_main_panel(%{current_view: :blackboard} = assigns) do
    ~H"""
    <div class="blackboard-main h-full flex flex-col">
      <div class="panel-header bg-gray-800 px-4 py-3 border-b border-gray-700 flex justify-between">
        <h3 class="text-sm font-semibold text-green-300">Blackboard</h3>
        <button
          type="button"
          phx-click="refresh_blackboard"
          class="px-2 py-1 bg-gray-700 hover:bg-gray-600 rounded text-xs transition-colors"
        >
          🔄 Refresh
        </button>
      </div>
      <div class="flex-1 overflow-auto p-4 space-y-2 text-xs">
        <%= if @blackboard_docs == [] do %>
          <div class="text-gray-500">The blackboard holds no documents.</div>
        <% end %>
        <%= for doc <- @blackboard_docs do %>
          <div class="blackboard-doc bg-gray-800 p-2 rounded">
            <div class="text-green-300">
              {doc.ns}/{doc.bb_id} <span class="text-gray-500">seq {doc.seq} {doc.kind}</span>
            </div>
            <code class="text-yellow-300">{inspect(doc.value, limit: 10)}</code>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp render_main_panel(assigns) do
    ~H"""
    <div class="default-main h-full flex flex-col">
      <div class="panel-content flex-1 overflow-auto p-4">
        <div class="text-center text-gray-400 mt-8">
          <div class="text-2xl mb-4 text-green-300">Welcome to Sig IDE</div>
          <div class="text-lg mb-6">A Smalltalk-inspired development environment</div>
        </div>
      </div>
    </div>
    """
  end

  defp render_right_panel(assigns) do
    ~H"""
    <div class="right-panel h-full flex flex-col">
      <div class="panel-header bg-gray-800 px-4 py-3 border-b border-gray-700">
        <h3 class="text-sm font-semibold text-green-300">Live System State</h3>
      </div>

      <div class="panel-content flex-1 overflow-auto p-4 space-y-4">
        <div class="system-metrics bg-gray-800 p-3 rounded">
          <h4 class="text-xs font-semibold text-gray-400 mb-2 uppercase tracking-wide">
            System Metrics
          </h4>
          <div class="space-y-1 text-sm">
            <div class="flex justify-between">
              <span class="text-gray-400">Uptime:</span>
              <span class="text-green-300">{format_uptime()}</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-400">Processes:</span>
              <span class="text-green-300">{length(Process.list())}</span>
            </div>
            <div class="flex justify-between">
              <span class="text-gray-400">Memory:</span>
              <span class="text-green-300">{format_memory(:erlang.memory(:total))}</span>
            </div>
          </div>
        </div>

        <div class="active-processes bg-gray-800 p-3 rounded">
          <h4 class="text-xs font-semibold text-gray-400 mb-2 uppercase tracking-wide">
            Active Processes
          </h4>
          <div class="space-y-1 text-xs max-h-32 overflow-auto">
            <%= for pid <- Enum.take(Process.list(), 10) do %>
              <div
                phx-click="inspect_process"
                phx-value-pid={inspect(pid)}
                class="cursor-pointer hover:bg-gray-700 px-2 py-1 rounded transition-colors"
              >
                <code class="text-yellow-300">{inspect(pid)}</code>
                <span class="text-gray-400 ml-2">{get_process_info(pid)}</span>
              </div>
            <% end %>
          </div>
        </div>

        <div class="recent-messages bg-gray-800 p-3 rounded">
          <h4 class="text-xs font-semibold text-gray-400 mb-2 uppercase tracking-wide">
            Recent Messages
          </h4>
          <div class="space-y-1 text-xs max-h-32 overflow-auto">
            <%= for message <- Enum.take(@workspace.transcript_messages, 5) do %>
              <div class="text-gray-300">
                <span class="text-gray-500">{format_timestamp(message.timestamp)}</span>
                {message.content}
              </div>
            <% end %>
          </div>
        </div>

        <div class="quick-tools bg-gray-800 p-3 rounded">
          <h4 class="text-xs font-semibold text-gray-400 mb-2 uppercase tracking-wide">
            Quick Tools
          </h4>
          <button
            type="button"
            phx-click="garbage_collect"
            class="px-2 py-1 bg-gray-700 hover:bg-gray-600 rounded text-xs transition-colors"
          >
            🗑️ GC
          </button>
        </div>
      </div>
    </div>
    """
  end

  defp render_object_details(target) do
    assigns = %{target: target}

    ~H"""
    <div class="object-details">
      <div class="mb-4 p-4 bg-gray-800 rounded">
        <h4 class="text-lg font-semibold text-green-300 mb-2">{@target.type}</h4>
        <div class="text-sm text-gray-400">ID: <code class="text-yellow-300">{@target.id}</code></div>
      </div>

      <div class="mb-4">
        <h5 class="text-sm font-semibold text-gray-400 mb-2 uppercase tracking-wide">Value</h5>
        <div class="bg-gray-800 p-4 rounded">
          <pre class="text-sm text-green-400"><%= inspect(@target.data, pretty: true, limit: 50) %></pre>
        </div>
      </div>

      <%= if @target.methods != [] do %>
        <div class="mb-4">
          <h5 class="text-sm font-semibold text-gray-400 mb-2 uppercase tracking-wide">
            Functions
          </h5>
          <div class="space-y-1">
            <%= for method <- @target.methods do %>
              <div class="px-3 py-2 bg-gray-800 rounded">
                <code class="text-yellow-300">{method}</code>
              </div>
            <% end %>
          </div>
        </div>
      <% end %>
    </div>
    """
  end

  # Event handlers
  @impl true
  def handle_event("switch_tab", %{"tab" => tab_id}, socket) do
    view = String.to_existing_atom(tab_id)

    socket =
      if view == :blackboard,
        do: assign(socket, :blackboard_docs, blackboard_docs()),
        else: socket

    {:noreply, socket |> assign(:current_view, view) |> update_active_tab(tab_id)}
  end

  def handle_event("update_code", %{"code_input" => code}, socket) do
    {:noreply, assign(socket, :code_input, code)}
  end

  def handle_event("evaluate_code", _params, socket), do: {:noreply, evaluate(socket)}

  def handle_event("handle_keydown", %{"key" => "Enter", "ctrlKey" => true} = params, socket) do
    socket =
      case params do
        %{"value" => code} when is_binary(code) -> assign(socket, :code_input, code)
        _no_value -> socket
      end

    {:noreply, evaluate(socket)}
  end

  def handle_event("handle_keydown", _params, socket), do: {:noreply, socket}

  def handle_event("clear_workspace", _params, socket) do
    {:noreply, socket |> assign(:code_input, "") |> assign(:evaluation_result, nil)}
  end

  def handle_event("expand_category", %{"category" => category}, socket) do
    expanded = if socket.assigns.expanded_category == category, do: nil, else: category
    {:noreply, assign(socket, :expanded_category, expanded)}
  end

  def handle_event("inspect_object", %{"object-id" => object_id}, socket) do
    case Enum.find(socket.assigns.live_objects, &(&1.id == object_id)) do
      nil ->
        {:noreply, put_flash(socket, :error, "No live object #{object_id}")}

      object ->
        {:noreply,
         inspect_target(socket, %{
           id: object.id,
           type: type_name(object.value),
           data: object.value,
           methods: methods_for(object.value)
         })}
    end
  end

  def handle_event("inspect_module", %{"module" => name}, socket) do
    case Enum.find(Application.spec(:sig, :modules) || [], &(inspect(&1) == name)) do
      nil ->
        {:noreply, put_flash(socket, :error, "No module #{name} in the application")}

      module ->
        {:noreply,
         inspect_target(socket, %{
           id: name,
           type: "Module",
           data: Keyword.take(module.module_info(:attributes), [:behaviour]),
           methods: exports(module)
         })}
    end
  end

  def handle_event("inspect_process", %{"pid" => pid_string}, socket) do
    case parse_pid(pid_string) do
      {:ok, pid} ->
        {:noreply,
         inspect_target(socket, %{
           id: pid_string,
           type: "Process",
           data: Process.info(pid) || :not_alive,
           methods: []
         })}

      :error ->
        {:noreply, put_flash(socket, :error, "Not a process: #{pid_string}")}
    end
  end

  def handle_event("refresh_blackboard", _params, socket) do
    {:noreply, assign(socket, :blackboard_docs, blackboard_docs())}
  end

  def handle_event("garbage_collect", _params, socket) do
    :erlang.garbage_collect()
    {:noreply, add_transcript(socket, "Garbage collection triggered")}
  end

  # PubSub event handlers
  @impl true
  def handle_info({:blackboard_message, message}, socket) do
    {:noreply, add_transcript(socket, "Blackboard: #{format_blackboard_message(message)}")}
  end

  def handle_info({:agent_event, event}, socket) do
    {:noreply, add_transcript(socket, "Agent: #{format_agent_event(event)}")}
  end

  def handle_info(info, socket) do
    Logger.debug("Unhandled IDE info: #{inspect(info)}")
    {:noreply, socket}
  end

  # Evaluation

  defp evaluate(socket) do
    code = socket.assigns.code_input

    if String.trim(code) == "" do
      socket
    else
      snippet = String.slice(code, 0, 50) <> if(String.length(code) > 50, do: "...", else: "")

      socket
      |> evaluate_into(code, snippet)
      |> add_transcript("Evaluated: #{snippet}")
    end
  end

  defp evaluate_into(socket, code, snippet) do
    workspace = socket.assigns.workspace

    case evaluate_elixir_code(code, workspace.evaluation_context.bindings) do
      {:ok, value, bindings} ->
        object = %{id: "obj_#{System.unique_integer([:positive])}", name: snippet, value: value}
        live_objects = Enum.take([object | socket.assigns.live_objects], @live_object_limit)

        socket
        |> assign(:evaluation_result, {:ok, value})
        |> assign(:live_objects, live_objects)
        |> assign(:workspace, %{workspace | evaluation_context: %{bindings: bindings}})

      {:error, message} ->
        assign(socket, :evaluation_result, {:error, message})
    end
  end

  defp evaluate_elixir_code(code, bindings) do
    {value, new_bindings} = Code.eval_string(code, bindings)
    {:ok, value, new_bindings}
  rescue
    error -> {:error, Exception.format(:error, error)}
  catch
    kind, value -> {:error, "#{kind}: #{inspect(value)}"}
  end

  defp format_evaluation_result({:ok, result}), do: inspect(result, pretty: true, limit: 50)
  defp format_evaluation_result({:error, error}), do: "Error: #{error}"

  # Inspection

  defp inspect_target(socket, target) do
    socket
    |> assign(:inspector_target, target)
    |> assign(:current_view, :inspector)
    |> update_active_tab("inspector")
  end

  defp type_name(%module{}), do: inspect(module)
  defp type_name(value) when is_integer(value), do: "Integer"
  defp type_name(value) when is_float(value), do: "Float"
  defp type_name(value) when is_boolean(value), do: "Boolean"
  defp type_name(value) when is_atom(value), do: "Atom"
  defp type_name(value) when is_binary(value), do: "String"
  defp type_name(value) when is_list(value), do: "List"
  defp type_name(value) when is_map(value), do: "Map"
  defp type_name(value) when is_tuple(value), do: "Tuple"
  defp type_name(value) when is_function(value), do: "Function"
  defp type_name(value) when is_pid(value), do: "PID"
  defp type_name(_value), do: "Term"

  defp methods_for(%module{}), do: exports(module)

  defp methods_for(value) when is_atom(value) and not is_boolean(value) and not is_nil(value) do
    if Code.ensure_loaded?(value), do: exports(value), else: []
  end

  defp methods_for(_value), do: []

  defp exports(module) do
    for {name, arity} <- module.module_info(:exports),
        name not in [:module_info, :__info__, :__struct__],
        do: "#{name}/#{arity}"
  end

  defp parse_pid("#PID" <> rest) do
    {:ok, :erlang.list_to_pid(String.to_charlist(rest))}
  rescue
    ArgumentError -> :error
  end

  defp parse_pid(_other), do: :error

  # Data sources

  defp module_categories do
    (Application.spec(:sig, :modules) || [])
    |> Enum.group_by(&module_category/1)
    |> Enum.map(fn {category, modules} -> {category, Enum.sort(modules)} end)
    |> Enum.sort()
  end

  defp module_category(module) do
    module |> Module.split() |> Enum.take(2) |> Enum.join(".")
  end

  defp registered_agents do
    Sig.Agents.Registry.list_agents() |> Enum.sort_by(fn {id, _info} -> inspect(id) end)
  catch
    :exit, _reason -> []
  end

  defp blackboard_docs do
    case Blackboard.find_messages([], limit: @blackboard_limit) do
      docs when is_list(docs) -> docs |> Enum.reverse() |> Enum.map(&blackboard_doc_view/1)
      _error -> []
    end
  end

  # The store is shared: a document written straight through the storage layer (a WAL
  # replay, another process) need not carry the fields post_message/3 sets.
  defp blackboard_doc_view(doc) do
    %{
      ns: Map.get(doc, :ns),
      bb_id: Map.get(doc, :bb_id) || Map.get(doc, :id),
      seq: Map.get(doc, :seq),
      kind: Map.get(doc, :kind),
      value: Map.get(doc, :value, doc)
    }
  end

  # Transcript

  defp add_transcript(socket, content) do
    workspace = socket.assigns.workspace
    message = %{timestamp: DateTime.utc_now(), content: content}
    messages = Enum.take([message | workspace.transcript_messages], @transcript_limit)
    assign(socket, :workspace, %{workspace | transcript_messages: messages})
  end

  # Formatting

  defp format_memory(memory_bytes), do: "#{Float.round(memory_bytes / 1024 / 1024, 1)} MB"

  defp format_uptime do
    {uptime_ms, _} = :erlang.statistics(:wall_clock)
    seconds = div(uptime_ms, 1000)
    "#{div(seconds, 3600)}h #{div(rem(seconds, 3600), 60)}m #{rem(seconds, 60)}s"
  end

  defp get_process_info(pid) do
    case Process.info(pid, [:current_function, :message_queue_len]) do
      [{:current_function, {mod, fun, arity}}, {:message_queue_len, mql}] ->
        "#{inspect(mod)}.#{fun}/#{arity} (#{mql})"

      _ ->
        "unknown"
    end
  end

  defp format_timestamp(timestamp), do: Calendar.strftime(timestamp, "%H:%M:%S")

  defp format_blackboard_message(message) do
    "#{message.sender} -> #{String.slice(inspect(message.payload), 0, 50)}"
  end

  defp format_agent_event(event) do
    "#{event.type}: #{String.slice(inspect(event.data), 0, 50)}"
  end

  defp update_active_tab(socket, tab_id) do
    tabs = Enum.map(socket.assigns.workspace_tabs, &%{&1 | active: &1.id == tab_id})
    assign(socket, :workspace_tabs, tabs)
  end
end
