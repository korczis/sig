defmodule SigWeb.IdeasLive.Index do
  use SigWeb, :live_view

  alias Sig.Blackboard

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      Phoenix.PubSub.subscribe(Sig.PubSub, "ideas")
    end

    socket =
      socket
      |> assign(:page_title, "Ideas & Innovation Lab")
      |> assign(:ideas, load_ideas())
      |> assign(:new_idea, "")
      |> assign(:selected_category, "all")
      |> assign(:categories, [
        "innovation",
        "product",
        "research",
        "agent-ai",
        "monetization",
        "technical"
      ])

    {:ok, socket}
  end

  @impl true
  def handle_event("add_idea", %{"idea" => %{"text" => text, "category" => category}}, socket) do
    idea = %{
      id: generate_id(),
      text: text,
      category: category,
      created_at: DateTime.utc_now(),
      votes: 0,
      status: "new",
      author: "user"
    }

    case Blackboard.post("ideas:#{idea.id}", idea) do
      :ok ->
        Phoenix.PubSub.broadcast(Sig.PubSub, "ideas", {:new_idea, idea})

        socket =
          socket
          |> assign(:new_idea, "")
          |> assign(:ideas, [idea | socket.assigns.ideas])
          |> put_flash(:info, "Idea added successfully!")

        {:noreply, socket}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Failed to add idea: #{reason}")}
    end
  end

  @impl true
  def handle_event("vote_idea", %{"id" => idea_id}, socket) do
    ideas =
      Enum.map(socket.assigns.ideas, fn idea ->
        if idea.id == idea_id do
          updated_idea = %{idea | votes: idea.votes + 1}
          Blackboard.post("ideas:#{idea.id}", updated_idea)
          updated_idea
        else
          idea
        end
      end)

    {:noreply, assign(socket, :ideas, ideas)}
  end

  @impl true
  def handle_event("filter_category", %{"category" => category}, socket) do
    {:noreply, assign(socket, :selected_category, category)}
  end

  @impl true
  def handle_info({:new_idea, idea}, socket) do
    {:noreply, assign(socket, :ideas, [idea | socket.assigns.ideas])}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-6">
      <div class="bg-gradient-to-r from-purple-600 to-blue-600 text-white rounded-lg p-6">
        <h1 class="text-3xl font-bold mb-2">💡 Ideas & Innovation Lab</h1>
        <p class="text-purple-100">
          Capture, develop, and vote on innovative ideas for the Sig platform
        </p>
      </div>
      
    <!-- Add New Idea -->
      <div class="bg-white shadow rounded-lg">
        <div class="px-6 py-4">
          <h2 class="text-lg font-semibold text-gray-900 mb-4">Submit New Idea</h2>

          <.form for={%{}} phx-submit="add_idea" class="space-y-4">
            <div>
              <label class="block text-sm font-medium text-gray-700 mb-2">Category</label>
              <select
                name="idea[category]"
                class="block w-full rounded-md border-gray-300 shadow-sm focus:border-purple-500 focus:ring-purple-500"
              >
                <%= for category <- @categories do %>
                  <option value={category}>{String.capitalize(category)}</option>
                <% end %>
              </select>
            </div>

            <div>
              <label class="block text-sm font-medium text-gray-700 mb-2">Idea Description</label>
              <textarea
                name="idea[text]"
                rows="3"
                required
                placeholder="Describe your innovative idea..."
                class="block w-full rounded-md border-gray-300 shadow-sm focus:border-purple-500 focus:ring-purple-500"
              ></textarea>
            </div>

            <button
              type="submit"
              class="inline-flex items-center px-4 py-2 border border-transparent text-sm font-medium rounded-md shadow-sm text-white bg-purple-600 hover:bg-purple-700"
            >
              💡 Submit Idea
            </button>
          </.form>
        </div>
      </div>
      
    <!-- Category Filter -->
      <div class="bg-white shadow rounded-lg">
        <div class="px-6 py-4">
          <div class="flex flex-wrap gap-2">
            <button
              phx-click="filter_category"
              phx-value-category="all"
              class={[
                "px-3 py-1 rounded-full text-sm font-medium transition-colors",
                if(@selected_category == "all",
                  do: "bg-purple-100 text-purple-800",
                  else: "bg-gray-100 text-gray-700 hover:bg-gray-200"
                )
              ]}
            >
              All Ideas
            </button>
            <%= for category <- @categories do %>
              <button
                phx-click="filter_category"
                phx-value-category={category}
                class={[
                  "px-3 py-1 rounded-full text-sm font-medium transition-colors",
                  if(@selected_category == category,
                    do: "bg-purple-100 text-purple-800",
                    else: "bg-gray-100 text-gray-700 hover:bg-gray-200"
                  )
                ]}
              >
                {String.capitalize(category)}
              </button>
            <% end %>
          </div>
        </div>
      </div>
      
    <!-- Ideas List -->
      <div class="space-y-4">
        <%= for idea <- filter_ideas(@ideas, @selected_category) do %>
          <div class="bg-white shadow rounded-lg p-6 hover:shadow-md transition-shadow">
            <div class="flex items-start justify-between">
              <div class="flex-1">
                <div class="flex items-center space-x-2 mb-2">
                  <span class="inline-flex items-center px-2.5 py-0.5 rounded-full text-xs font-medium bg-purple-100 text-purple-800">
                    {String.capitalize(idea.category)}
                  </span>
                  <span class={[
                    "inline-flex items-center px-2.5 py-0.5 rounded-full text-xs font-medium",
                    case idea.status do
                      "new" -> "bg-green-100 text-green-800"
                      "in-progress" -> "bg-yellow-100 text-yellow-800"
                      "implemented" -> "bg-blue-100 text-blue-800"
                      _ -> "bg-gray-100 text-gray-800"
                    end
                  ]}>
                    {String.capitalize(idea.status)}
                  </span>
                </div>

                <p class="text-gray-900 text-base">{idea.text}</p>

                <div class="flex items-center space-x-4 mt-3 text-sm text-gray-500">
                  <span>By {idea.author}</span>
                  <span>{format_datetime(idea.created_at)}</span>
                </div>
              </div>

              <div class="flex items-center space-x-3 ml-6">
                <button
                  phx-click="vote_idea"
                  phx-value-id={idea.id}
                  class="inline-flex items-center px-3 py-1 rounded-md text-sm font-medium text-purple-700 bg-purple-50 hover:bg-purple-100 transition-colors"
                >
                  👍 {idea.votes}
                </button>
              </div>
            </div>
          </div>
        <% end %>

        <%= if Enum.empty?(filter_ideas(@ideas, @selected_category)) do %>
          <div class="text-center py-12 bg-white rounded-lg shadow">
            <div class="text-gray-400">
              <svg class="mx-auto h-12 w-12" fill="none" viewBox="0 0 24 24" stroke="currentColor">
                <path
                  stroke-linecap="round"
                  stroke-linejoin="round"
                  stroke-width="2"
                  d="M9.663 17h4.673M12 3v1m6.364 1.636l-.707.707M21 12h-1M4 12H3m3.343-5.657l-.707-.707m2.828 9.9a5 5 0 117.072 0l-.548.547A3.374 3.374 0 0014 18.469V19a2 2 0 11-4 0v-.531c0-.895-.356-1.754-.988-2.386l-.548-.547z"
                />
              </svg>
            </div>
            <h3 class="mt-2 text-sm font-medium text-gray-900">No ideas yet</h3>
            <p class="mt-1 text-sm text-gray-500">
              <%= if @selected_category == "all" do %>
                Be the first to submit an innovative idea!
              <% else %>
                No ideas in the {@selected_category} category yet.
              <% end %>
            </p>
          </div>
        <% end %>
      </div>
    </div>
    """
  end

  defp load_ideas do
    # In a real implementation, this would load from the blackboard or database
    [
      %{
        id: "idea_001",
        text:
          "Implement semantic search across agent conversations to find patterns and insights",
        category: "agent-ai",
        created_at: DateTime.add(DateTime.utc_now(), -3600, :second),
        votes: 12,
        status: "new",
        author: "system"
      },
      %{
        id: "idea_002",
        text:
          "Create a marketplace for trained agent personalities that can be shared between users",
        category: "monetization",
        created_at: DateTime.add(DateTime.utc_now(), -7200, :second),
        votes: 8,
        status: "in-progress",
        author: "system"
      },
      %{
        id: "idea_003",
        text: "Add voice interface support for natural conversation with intelligent agents",
        category: "product",
        created_at: DateTime.add(DateTime.utc_now(), -10800, :second),
        votes: 15,
        status: "new",
        author: "system"
      }
    ]
  end

  defp filter_ideas(ideas, "all"), do: ideas

  defp filter_ideas(ideas, category) do
    Enum.filter(ideas, fn idea -> idea.category == category end)
  end

  defp generate_id do
    "idea_" <> (:crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower))
  end

  defp format_datetime(datetime) do
    Calendar.strftime(datetime, "%Y-%m-%d %H:%M")
  end
end
