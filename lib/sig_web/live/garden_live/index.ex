defmodule SigWeb.GardenLive.Index do
  use SigWeb, :live_view

  alias Sig.Blackboard

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Sig.PubSub, "garden")
    end

    socket =
      socket
      |> assign(:page_title, "Knowledge Garden")
      |> assign(:plants, load_plants())
      |> assign(:selected_type, "all")
      |> assign(:search_query, "")
      |> assign(:new_plant, %{name: "", type: "", description: ""})
      |> assign(:plant_types, [
        "concept",
        "project",
        "insight",
        "resource",
        "connection",
        "experiment"
      ])

    {:ok, socket}
  end

  @impl true
  def handle_event("plant_seed", %{"plant" => plant_params}, socket) do
    plant = %{
      id: generate_id(),
      name: plant_params["name"],
      type: plant_params["type"],
      description: plant_params["description"],
      planted_at: DateTime.utc_now(),
      growth_stage: "seed",
      connections: [],
      insights: 0,
      gardener: "user",
      tags: extract_tags(plant_params["description"])
    }

    case Blackboard.post("garden:#{plant.id}", plant) do
      :ok ->
        Phoenix.PubSub.broadcast(Sig.PubSub, "garden", {:new_plant, plant})

        socket =
          socket
          |> assign(:new_plant, %{name: "", type: "", description: ""})
          |> assign(:plants, [plant | socket.assigns.plants])
          |> put_flash(:info, "Knowledge seed planted successfully!")

        {:noreply, socket}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Failed to plant seed: #{reason}")}
    end
  end

  @impl true
  def handle_event("water_plant", %{"id" => plant_id}, socket) do
    plants =
      Enum.map(socket.assigns.plants, fn plant ->
        if plant.id == plant_id do
          updated_plant = %{
            plant
            | insights: plant.insights + 1,
              growth_stage: next_growth_stage(plant.growth_stage)
          }

          Blackboard.post("garden:#{plant.id}", updated_plant)
          updated_plant
        else
          plant
        end
      end)

    {:noreply, assign(socket, :plants, plants)}
  end

  @impl true
  def handle_event("filter_type", %{"type" => type}, socket) do
    {:noreply, assign(socket, :selected_type, type)}
  end

  @impl true
  def handle_event("search", %{"query" => query}, socket) do
    {:noreply, assign(socket, :search_query, query)}
  end

  @impl true
  def handle_event(
        "connect_plants",
        %{"source_id" => source_id, "target_id" => target_id},
        socket
      ) do
    plants =
      Enum.map(socket.assigns.plants, fn plant ->
        cond do
          plant.id == source_id ->
            connections = [target_id | plant.connections] |> Enum.uniq()
            updated_plant = %{plant | connections: connections}
            Blackboard.post("garden:#{plant.id}", updated_plant)
            updated_plant

          plant.id == target_id ->
            connections = [source_id | plant.connections] |> Enum.uniq()
            updated_plant = %{plant | connections: connections}
            Blackboard.post("garden:#{plant.id}", updated_plant)
            updated_plant

          true ->
            plant
        end
      end)

    {:noreply, assign(socket, :plants, plants)}
  end

  @impl true
  def handle_info({:new_plant, plant}, socket) do
    {:noreply, assign(socket, :plants, [plant | socket.assigns.plants])}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-6">
      <div class="bg-gradient-to-r from-green-600 to-emerald-600 text-white rounded-lg p-6">
        <h1 class="text-3xl font-bold mb-2">🌱 Knowledge Garden</h1>
        <p class="text-green-100">
          Cultivate and connect ideas, insights, and knowledge through organic growth
        </p>
      </div>
      
    <!-- Plant New Seed -->
      <div class="bg-white shadow rounded-lg">
        <div class="px-6 py-4">
          <h2 class="text-lg font-semibold text-gray-900 mb-4">Plant New Knowledge Seed</h2>

          <.form for={%{}} phx-submit="plant_seed" class="space-y-4">
            <div class="grid grid-cols-1 md:grid-cols-2 gap-4">
              <div>
                <label class="block text-sm font-medium text-gray-700 mb-2">Seed Name</label>
                <input
                  type="text"
                  name="plant[name]"
                  required
                  placeholder="Name your knowledge seed..."
                  class="block w-full rounded-md border-gray-300 shadow-sm focus:border-green-500 focus:ring-green-500"
                />
              </div>

              <div>
                <label class="block text-sm font-medium text-gray-700 mb-2">Knowledge Type</label>
                <select
                  name="plant[type]"
                  class="block w-full rounded-md border-gray-300 shadow-sm focus:border-green-500 focus:ring-green-500"
                >
                  <%= for type <- @plant_types do %>
                    <option value={type}>{String.capitalize(type)}</option>
                  <% end %>
                </select>
              </div>
            </div>

            <div>
              <label class="block text-sm font-medium text-gray-700 mb-2">
                Description & Context
              </label>
              <textarea
                name="plant[description]"
                rows="3"
                required
                placeholder="Describe this knowledge seed and its potential..."
                class="block w-full rounded-md border-gray-300 shadow-sm focus:border-green-500 focus:ring-green-500"
              ></textarea>
            </div>

            <button
              type="submit"
              class="inline-flex items-center px-4 py-2 border border-transparent text-sm font-medium rounded-md shadow-sm text-white bg-green-600 hover:bg-green-700"
            >
              🌱 Plant Seed
            </button>
          </.form>
        </div>
      </div>
      
    <!-- Search & Filters -->
      <div class="bg-white shadow rounded-lg">
        <div class="px-6 py-4">
          <div class="flex flex-col md:flex-row gap-4">
            <div class="flex-1">
              <.form for={%{}} phx-change="search" class="w-full">
                <input
                  type="text"
                  name="query"
                  value={@search_query}
                  placeholder="Search knowledge garden..."
                  class="block w-full rounded-md border-gray-300 shadow-sm focus:border-green-500 focus:ring-green-500"
                />
              </.form>
            </div>

            <div class="flex flex-wrap gap-2">
              <button
                phx-click="filter_type"
                phx-value-type="all"
                class={[
                  "px-3 py-1 rounded-full text-sm font-medium transition-colors",
                  if(@selected_type == "all",
                    do: "bg-green-100 text-green-800",
                    else: "bg-gray-100 text-gray-700 hover:bg-gray-200"
                  )
                ]}
              >
                All Plants
              </button>
              <%= for type <- @plant_types do %>
                <button
                  phx-click="filter_type"
                  phx-value-type={type}
                  class={[
                    "px-3 py-1 rounded-full text-sm font-medium transition-colors",
                    if(@selected_type == type,
                      do: "bg-green-100 text-green-800",
                      else: "bg-gray-100 text-gray-700 hover:bg-gray-200"
                    )
                  ]}
                >
                  {String.capitalize(type)}
                </button>
              <% end %>
            </div>
          </div>
        </div>
      </div>
      
    <!-- Garden Grid -->
      <div class="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-6">
        <%= for plant <- filter_plants(@plants, @selected_type, @search_query) do %>
          <div class="bg-white shadow rounded-lg p-6 hover:shadow-lg transition-shadow border-l-4 border-green-500">
            <div class="flex items-start justify-between mb-3">
              <div class="flex items-center space-x-2">
                <span class="text-2xl">{growth_icon(plant.growth_stage)}</span>
                <div>
                  <h3 class="text-lg font-semibold text-gray-900">{plant.name}</h3>
                  <div class="flex items-center space-x-2 text-sm">
                    <span class="inline-flex items-center px-2 py-0.5 rounded-full text-xs font-medium bg-green-100 text-green-800">
                      {String.capitalize(plant.type)}
                    </span>
                    <span class={[
                      "inline-flex items-center px-2 py-0.5 rounded-full text-xs font-medium",
                      growth_stage_class(plant.growth_stage)
                    ]}>
                      {String.capitalize(plant.growth_stage)}
                    </span>
                  </div>
                </div>
              </div>
            </div>

            <p class="text-gray-600 text-sm mb-4">{plant.description}</p>

            <div class="flex items-center justify-between text-sm text-gray-500 mb-4">
              <span>By {plant.gardener}</span>
              <span>{format_datetime(plant.planted_at)}</span>
            </div>

            <div class="flex items-center justify-between">
              <div class="flex items-center space-x-2 text-sm">
                <span>💡 {plant.insights} insights</span>
                <span>🔗 {length(plant.connections)} connections</span>
              </div>

              <button
                phx-click="water_plant"
                phx-value-id={plant.id}
                class="inline-flex items-center px-3 py-1 rounded-md text-sm font-medium text-green-700 bg-green-50 hover:bg-green-100 transition-colors"
              >
                💧 Water
              </button>
            </div>

            <%= if length(plant.tags) > 0 do %>
              <div class="mt-3 pt-3 border-t border-gray-100">
                <div class="flex flex-wrap gap-1">
                  <%= for tag <- plant.tags do %>
                    <span class="inline-flex items-center px-2 py-0.5 rounded text-xs font-medium bg-gray-100 text-gray-600">
                      #{tag}
                    </span>
                  <% end %>
                </div>
              </div>
            <% end %>
          </div>
        <% end %>

        <%= if Enum.empty?(filter_plants(@plants, @selected_type, @search_query)) do %>
          <div class="col-span-full text-center py-12 bg-white rounded-lg shadow">
            <div class="text-gray-400">
              <svg class="mx-auto h-12 w-12" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                <path
                  stroke-linecap="round"
                  stroke-linejoin="round"
                  stroke-width="2"
                  d="M12 6.253v13m0-13C10.832 5.477 9.246 5 7.5 5S4.168 5.477 3 6.253v13C4.168 18.477 5.754 18 7.5 18s3.332.477 4.5 1.253m0-13C13.168 5.477 14.754 5 16.5 5c1.746 0 3.332.477 4.5 1.253v13C19.832 18.477 18.246 18 16.5 18c-1.746 0-3.332.477-4.5 1.253"
                />
              </svg>
            </div>
            <h3 class="mt-2 text-sm font-medium text-gray-900">No plants yet</h3>
            <p class="mt-1 text-sm text-gray-500">
              <%= if @selected_type == "all" and @search_query == "" do %>
                Plant your first knowledge seed to start growing your garden!
              <% else %>
                No plants match your current filters.
              <% end %>
            </p>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp load_plants do
    [
      %{
        id: "plant_001",
        name: "Multi-Agent Coordination Patterns",
        type: "concept",
        description:
          "Exploring patterns for coordinating multiple AI agents in complex problem-solving scenarios, including consensus mechanisms and task distribution strategies.",
        planted_at: DateTime.add(DateTime.utc_now(), -86400, :second),
        growth_stage: "sprout",
        connections: ["plant_002"],
        insights: 7,
        gardener: "system",
        tags: ["ai", "coordination", "patterns"]
      },
      %{
        id: "plant_002",
        name: "LLM Integration Architecture",
        type: "project",
        description:
          "Design and implementation of a flexible architecture for integrating multiple LLM providers (Claude, OpenAI, Ollama) with intelligent agent systems.",
        planted_at: DateTime.add(DateTime.utc_now(), -172_800, :second),
        growth_stage: "flowering",
        connections: ["plant_001", "plant_003"],
        insights: 12,
        gardener: "system",
        tags: ["llm", "architecture", "integration"]
      },
      %{
        id: "plant_003",
        name: "Real-time Knowledge Streaming",
        type: "insight",
        description:
          "The realization that knowledge graphs grow most effectively when updates are streamed in real-time rather than batch processed, enabling immediate cross-agent learning.",
        planted_at: DateTime.add(DateTime.utc_now(), -259_200, :second),
        growth_stage: "mature",
        connections: ["plant_002"],
        insights: 15,
        gardener: "system",
        tags: ["real-time", "streaming", "knowledge"]
      }
    ]
  end

  defp filter_plants(plants, "all", ""), do: plants

  defp filter_plants(plants, type, "") when type != "all" do
    Enum.filter(plants, fn plant -> plant.type == type end)
  end

  defp filter_plants(plants, "all", query) when query != "" do
    query_lower = String.downcase(query)

    Enum.filter(plants, fn plant ->
      String.contains?(String.downcase(plant.name), query_lower) or
        String.contains?(String.downcase(plant.description), query_lower) or
        Enum.any?(plant.tags, &String.contains?(String.downcase(&1), query_lower))
    end)
  end

  defp filter_plants(plants, type, query) when type != "all" and query != "" do
    query_lower = String.downcase(query)

    Enum.filter(plants, fn plant ->
      plant.type == type and
        (String.contains?(String.downcase(plant.name), query_lower) or
           String.contains?(String.downcase(plant.description), query_lower) or
           Enum.any?(plant.tags, &String.contains?(String.downcase(&1), query_lower)))
    end)
  end

  defp generate_id do
    "plant_" <> (:crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower))
  end

  defp format_datetime(datetime) do
    Calendar.strftime(datetime, "%Y-%m-%d %H:%M")
  end

  defp extract_tags(description) do
    ~r/#\w+/
    |> Regex.scan(description)
    |> List.flatten()
    |> Enum.map(&String.replace(&1, "#", ""))
    |> Enum.uniq()
  end

  defp next_growth_stage("seed"), do: "sprout"
  defp next_growth_stage("sprout"), do: "growing"
  defp next_growth_stage("growing"), do: "flowering"
  defp next_growth_stage("flowering"), do: "mature"
  defp next_growth_stage("mature"), do: "wisdom"
  defp next_growth_stage(_), do: "wisdom"

  defp growth_icon("seed"), do: "🌱"
  defp growth_icon("sprout"), do: "🌿"
  defp growth_icon("growing"), do: "🌾"
  defp growth_icon("flowering"), do: "🌸"
  defp growth_icon("mature"), do: "🌳"
  defp growth_icon("wisdom"), do: "🧘"
  defp growth_icon(_), do: "🌱"

  defp growth_stage_class("seed"), do: "bg-yellow-100 text-yellow-800"
  defp growth_stage_class("sprout"), do: "bg-green-100 text-green-800"
  defp growth_stage_class("growing"), do: "bg-blue-100 text-blue-800"
  defp growth_stage_class("flowering"), do: "bg-purple-100 text-purple-800"
  defp growth_stage_class("mature"), do: "bg-indigo-100 text-indigo-800"
  defp growth_stage_class("wisdom"), do: "bg-gray-100 text-gray-800"
  defp growth_stage_class(_), do: "bg-gray-100 text-gray-800"
end
