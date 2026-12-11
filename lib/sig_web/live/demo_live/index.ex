defmodule SigWeb.DemoLive.Index do
  use SigWeb, :live_view
  alias Sig.Blackboard

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Sig.PubSub, "demo_messages")
    end

    socket =
      socket
      |> assign(:page_title, "E2E Demo - Persistent Blackboard")
      |> assign(:messages, load_demo_messages())
      |> assign(:new_message, "")
      |> assign(:system_status, get_system_status())

    {:ok, socket}
  end

  @impl true
  def handle_event("send_message", %{"message" => %{"text" => text}}, socket) when text != "" do
    message = %{
      id: generate_id(),
      text: text,
      timestamp: DateTime.utc_now(),
      sender: "demo_user",
      type: "user_message"
    }

    case Blackboard.post("demo:messages:#{message.id}", message) do
      :ok ->
        Phoenix.PubSub.broadcast(Sig.PubSub, "demo_messages", {:new_message, message})

        socket =
          socket
          |> assign(:new_message, "")
          |> assign(:messages, [message | socket.assigns.messages])
          |> put_flash(:info, "✅ Message persisted to blackboard!")

        {:noreply, socket}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "❌ Persistence failed: #{reason}")}
    end
  end

  @impl true
  def handle_event("send_message", %{"message" => %{"text" => ""}}, socket) do
    {:noreply, put_flash(socket, :error, "Message cannot be empty")}
  end

  @impl true
  def handle_event("reload_from_blackboard", _params, socket) do
    messages = load_demo_messages()

    socket =
      socket
      |> assign(:messages, messages)
      |> assign(:system_status, get_system_status())
      |> put_flash(:info, "🔄 Reloaded #{length(messages)} messages from persistent blackboard")

    {:noreply, socket}
  end

  @impl true
  def handle_event("clear_demo_data", _params, socket) do
    # Clear demo messages from blackboard
    case Blackboard.clear_namespace("demo:messages") do
      :ok ->
        socket =
          socket
          |> assign(:messages, [])
          |> put_flash(:info, "🧹 Demo data cleared from blackboard")

        {:noreply, socket}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "❌ Clear failed: #{reason}")}
    end
  end

  @impl true
  def handle_event("test_system_persistence", _params, socket) do
    test_data = %{
      test_id: generate_id(),
      timestamp: DateTime.utc_now(),
      system_info: %{
        node: Node.self(),
        uptime: :erlang.system_info(:uptime),
        memory: :erlang.memory(:total)
      }
    }

    case Blackboard.post("demo:system_test:#{test_data.test_id}", test_data) do
      :ok ->
        socket =
          socket
          |> assign(:system_status, get_system_status())
          |> put_flash(:info, "🧪 System persistence test successful! Data: #{test_data.test_id}")

        {:noreply, socket}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "❌ System test failed: #{reason}")}
    end
  end

  @impl true
  def handle_info({:new_message, message}, socket) do
    {:noreply, assign(socket, :messages, [message | socket.assigns.messages])}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-6">
      <!-- Header -->
      <div class="bg-gradient-to-r from-blue-600 to-purple-600 text-white rounded-lg p-6">
        <h1 class="text-3xl font-bold mb-2">🚀 E2E Demo - Persistent Blackboard</h1>
        <p class="text-blue-100 mb-4">
          Complete end-to-end demonstration: UI → Blackboard → Persistence → Restart → Recovery
        </p>
        
    <!-- System Status -->
        <div class="bg-black/20 rounded p-3 text-sm">
          <strong>System Status:</strong>
          <span class="ml-2">Blackboard: {@system_status.blackboard_status}</span>
          <span class="ml-4">Messages: {@system_status.message_count}</span>
          <span class="ml-4">Uptime: {@system_status.uptime}ms</span>
        </div>
      </div>
      
    <!-- E2E Test Instructions -->
      <div class="bg-amber-50 border border-amber-200 rounded-lg p-4">
        <h2 class="font-semibold text-amber-800 mb-2">🎯 E2E Test Scenario</h2>
        <ol class="list-decimal list-inside text-sm text-amber-700 space-y-1">
          <li><strong>Write:</strong> Submit messages below - they persist to blackboard</li>
          <li><strong>Verify:</strong> Check that messages show in the list</li>
          <li>
            <strong>Restart:</strong>
            Stop server (<code>Ctrl+C</code>) and restart (<code>mix phx.server</code>)
          </li>
          <li><strong>Recover:</strong> Click "Reload from Blackboard" - messages return</li>
          <li><strong>Success:</strong> Data survives system restart ✅</li>
        </ol>
      </div>
      
    <!-- Control Panel -->
      <div class="bg-white shadow rounded-lg">
        <div class="px-6 py-4 border-b">
          <h2 class="text-lg font-semibold text-gray-900">Control Panel</h2>
        </div>
        <div class="p-6">
          <div class="grid grid-cols-1 md:grid-cols-4 gap-4">
            <button
              phx-click="reload_from_blackboard"
              class="inline-flex items-center justify-center px-4 py-2 border border-gray-300 rounded-md shadow-sm text-sm font-medium text-gray-700 bg-white hover:bg-gray-50"
            >
              🔄 Reload from Blackboard
            </button>

            <button
              phx-click="test_system_persistence"
              class="inline-flex items-center justify-center px-4 py-2 border border-green-300 rounded-md shadow-sm text-sm font-medium text-green-700 bg-green-50 hover:bg-green-100"
            >
              🧪 Test System Persistence
            </button>

            <button
              phx-click="clear_demo_data"
              class="inline-flex items-center justify-center px-4 py-2 border border-red-300 rounded-md shadow-sm text-sm font-medium text-red-700 bg-red-50 hover:bg-red-100"
              data-confirm="This will clear all demo messages. Continue?"
            >
              🧹 Clear Demo Data
            </button>

            <a
              href="/blackboard"
              class="inline-flex items-center justify-center px-4 py-2 border border-blue-300 rounded-md shadow-sm text-sm font-medium text-blue-700 bg-blue-50 hover:bg-blue-100"
            >
              👁️ View Raw Blackboard
            </a>
          </div>
        </div>
      </div>
      
    <!-- Message Input -->
      <div class="bg-white shadow rounded-lg">
        <div class="px-6 py-4 border-b">
          <h2 class="text-lg font-semibold text-gray-900">Submit Persistent Message</h2>
        </div>
        <div class="p-6">
          <.form for={%{}} phx-submit="send_message" class="space-y-4">
            <div>
              <label class="block text-sm font-medium text-gray-700 mb-2">
                Message Text
              </label>
              <textarea
                name="message[text]"
                rows="3"
                required
                placeholder="Enter a message to persist in the blackboard..."
                class="block w-full rounded-md border-gray-300 shadow-sm focus:border-blue-500 focus:ring-blue-500"
              ><%= @new_message %></textarea>
            </div>

            <button
              type="submit"
              class="inline-flex items-center px-4 py-2 border border-transparent text-sm font-medium rounded-md shadow-sm text-white bg-blue-600 hover:bg-blue-700"
            >
              💾 Submit & Persist to Blackboard
            </button>
          </.form>
        </div>
      </div>
      
    <!-- Message List -->
      <div class="bg-white shadow rounded-lg">
        <div class="px-6 py-4 border-b">
          <h2 class="text-lg font-semibold text-gray-900">
            Persistent Messages ({length(@messages)})
          </h2>
        </div>

        <div class="divide-y divide-gray-200">
          <%= if Enum.empty?(@messages) do %>
            <div class="px-6 py-8 text-center text-gray-500">
              <div class="text-4xl mb-2">📭</div>
              <p>No messages yet. Submit one above to test persistence!</p>
            </div>
          <% else %>
            <%= for message <- @messages do %>
              <div class="px-6 py-4">
                <div class="flex items-start justify-between">
                  <div class="flex-1">
                    <p class="text-gray-900">{message.text}</p>
                    <div class="mt-2 text-sm text-gray-500">
                      <span class="inline-flex items-center px-2 py-0.5 rounded text-xs font-medium bg-blue-100 text-blue-800">
                        ID: {String.slice(message.id, 0..7)}...
                      </span>
                      <span class="ml-2">by {message.sender}</span>
                      <span class="ml-2">{format_datetime(message.timestamp)}</span>
                    </div>
                  </div>

                  <div class="ml-4 text-green-500">
                    <svg class="h-5 w-5" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                      <path
                        stroke-linecap="round"
                        stroke-linejoin="round"
                        stroke-width="2"
                        d="M5 13l4 4L19 7"
                      />
                    </svg>
                  </div>
                </div>
              </div>
            <% end %>
          <% end %>
        </div>
      </div>
      
    <!-- Technical Details -->
      <div class="bg-gray-50 rounded-lg p-6">
        <h3 class="text-lg font-medium text-gray-900 mb-4">🔧 Technical Implementation</h3>
        <div class="grid grid-cols-1 md:grid-cols-3 gap-4 text-sm">
          <div>
            <h4 class="font-semibold text-gray-700">Persistence Layer</h4>
            <ul class="mt-2 space-y-1 text-gray-600">
              <li>• Blackboard.post/2 API</li>
              <li>• Namespaced storage</li>
              <li>• Phoenix PubSub</li>
            </ul>
          </div>

          <div>
            <h4 class="font-semibold text-gray-700">LiveView Integration</h4>
            <ul class="mt-2 space-y-1 text-gray-600">
              <li>• Real-time updates</li>
              <li>• Form handling</li>
              <li>• Flash messaging</li>
            </ul>
          </div>

          <div>
            <h4 class="font-semibold text-gray-700">E2E Test Flow</h4>
            <ul class="mt-2 space-y-1 text-gray-600">
              <li>• UI → Blackboard</li>
              <li>• System restart</li>
              <li>• Recovery verification</li>
            </ul>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # Private functions

  defp load_demo_messages do
    case Blackboard.list_by_namespace("demo:messages") do
      {:ok, {messages, _next_seq}} when is_list(messages) ->
        messages
        |> Enum.map(fn {_key, value} -> value end)
        |> Enum.sort_by(& &1.timestamp, {:desc, DateTime})

      {:ok, messages} when is_list(messages) ->
        messages
        |> Enum.map(fn {_key, value} -> value end)
        |> Enum.sort_by(& &1.timestamp, {:desc, DateTime})

      {:ok, {[], _next_seq}} ->
        []

      _other ->
        []
    end
  end

  defp get_system_status do
    message_count =
      case Blackboard.list_by_namespace("demo:messages") do
        {:ok, {messages, _next_seq}} when is_list(messages) -> length(messages)
        {:ok, messages} when is_list(messages) -> length(messages)
        {:ok, {[], _next_seq}} -> 0
        _other -> 0
      end

    %{
      blackboard_status: if(Process.whereis(Sig.Blackboard), do: "✅ Online", else: "❌ Offline"),
      message_count: message_count,
      uptime: :erlang.statistics(:wall_clock) |> elem(0) |> div(1000)
    }
  end

  defp generate_id do
    "demo_" <> (:crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower))
  end

  defp format_datetime(datetime) do
    Calendar.strftime(datetime, "%H:%M:%S")
  end
end
