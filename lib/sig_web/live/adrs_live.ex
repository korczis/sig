defmodule SigWeb.AdrsLive do
  @moduledoc """
  LiveView for browsing Architecture Decision Records (ADRs).

  Provides a comprehensive interface for viewing, searching, and navigating
  through the system's ADRs with metadata display and cross-references.
  """

  use SigWeb, :live_view
  require Logger

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      # Subscribe to documentation updates if needed
      Phoenix.PubSub.subscribe(Sig.PubSub, "docs:adrs")
    end

    adrs = load_adrs()

    {:ok,
     socket
     |> assign(:adrs, adrs)
     |> assign(:filtered_adrs, adrs)
     |> assign(:search_query, "")
     |> assign(:selected_status, "all")
     |> assign(:current_adr, nil)
     |> assign(:page_title, "Architecture Decision Records")
     |> assign(:current_page, "adrs")
     |> assign(:breadcrumbs, [
       %{label: "Documentation", navigate: "/docs"},
       %{label: "ADRs", navigate: "/adrs"}
     ])}
  end

  @impl true
  def handle_params(%{"id" => id}, _uri, socket) do
    adr = find_adr_by_id(socket.assigns.adrs, id)

    case adr do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, "ADR not found: #{id}")
         |> push_navigate(to: "/adrs")}

      adr ->
        {:noreply,
         socket
         |> assign(:current_adr, adr)
         |> assign(:page_title, "ADR #{adr.id}: #{adr.title}")
         |> assign(:breadcrumbs, [
           %{label: "Documentation", navigate: "/docs"},
           %{label: "ADRs", navigate: "/adrs"},
           %{label: "ADR #{adr.id}", current: true}
         ])}
    end
  end

  def handle_params(_params, _uri, socket) do
    {:noreply, assign(socket, :current_adr, nil)}
  end

  @impl true
  def handle_event("search", %{"query" => query}, socket) do
    filtered_adrs = filter_adrs(socket.assigns.adrs, query, socket.assigns.selected_status)

    {:noreply,
     socket
     |> assign(:search_query, query)
     |> assign(:filtered_adrs, filtered_adrs)}
  end

  def handle_event("filter_status", %{"status" => status}, socket) do
    filtered_adrs = filter_adrs(socket.assigns.adrs, socket.assigns.search_query, status)

    {:noreply,
     socket
     |> assign(:selected_status, status)
     |> assign(:filtered_adrs, filtered_adrs)}
  end

  def handle_event("view_adr", %{"id" => id}, socket) do
    {:noreply, push_navigate(socket, to: "/adrs/#{id}")}
  end

  defp load_adrs do
    case Sig.Cache.Documents.get_adr_list() do
      {:ok, adr_files} ->
        # Load each ADR with caching
        adr_files
        |> Enum.map(fn file_name ->
          adr_id = Path.basename(file_name, ".md")

          case Sig.Cache.Documents.get_adr(adr_id) do
            {:ok, adr} -> adr
            {:error, _} -> nil
          end
        end)
        |> Enum.reject(&is_nil/1)
        |> Enum.sort_by(
          fn doc ->
            case Date.from_iso8601(doc.date || "1900-01-01") do
              {:ok, date} -> date
              {:error, _} -> ~D[1900-01-01]
            end
          end,
          {:desc, Date}
        )

      {:error, _} ->
        # Fallback to direct filesystem access
        Sig.Documentation.Processor.load_documents("docs/adrs/adr-*.md")
    end
  end

  defp filter_adrs(adrs, query, status) do
    adrs
    |> Enum.filter(fn adr ->
      status_match = status == "all" or adr.status == status

      query_match =
        query == "" or
          String.contains?(String.downcase(adr.title), String.downcase(query)) or
          String.contains?(String.downcase(adr.content), String.downcase(query)) or
          Enum.any?(adr.tags, &String.contains?(String.downcase(&1), String.downcase(query)))

      status_match and query_match
    end)
  end

  defp find_adr_by_id(adrs, id) do
    Enum.find(adrs, fn adr ->
      # The full file name, its adr-NNNN prefix or the bare number NNNN
      adr.id == id || adr.id == "adr-#{id}" || String.starts_with?(adr.id, id <> "-") ||
        String.starts_with?(adr.id, "adr-#{id}-") || String.ends_with?(adr.id, "-#{id}")
    end)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8 py-8">
      <%= if @current_adr do %>
        <!-- ADR Detail View -->
        <div class="mb-6">
          <button
            phx-click={JS.navigate("/adrs")}
            class="inline-flex items-center text-sm text-gray-600 hover:text-gray-900 dark:text-gray-400 dark:hover:text-gray-100 transition-colors"
          >
            <svg class="w-4 h-4 mr-2" fill="none" stroke="currentColor" viewBox="0 0 24 24">
              <path
                stroke-linecap="round"
                stroke-linejoin="round"
                stroke-width="2"
                d="M15 19l-7-7 7-7"
              >
              </path>
            </svg>
            Back to ADRs
          </button>
        </div>

        <div class="bg-white dark:bg-gray-800 rounded-lg shadow-lg overflow-hidden">
          <!-- ADR Header -->
          <div class="px-6 py-4 bg-gradient-to-r from-blue-50 to-indigo-50 dark:from-blue-900 dark:to-indigo-900 border-b border-gray-200 dark:border-gray-700">
            <div class="flex items-center justify-between">
              <div>
                <h1 class="text-2xl font-bold text-gray-900 dark:text-white">
                  ADR {@current_adr.id |> String.replace("adr-", "")}
                </h1>
                <h2 class="text-lg text-gray-700 dark:text-gray-300 mt-1">
                  {@current_adr.title}
                </h2>
              </div>
              <div class="flex items-center space-x-3">
                <span class={[
                  "px-3 py-1 rounded-full text-xs font-medium",
                  status_color_class(@current_adr.status)
                ]}>
                  {@current_adr.status |> String.upcase()}
                </span>
              </div>
            </div>
            
    <!-- Metadata -->
            <div class="mt-4 grid grid-cols-2 md:grid-cols-4 gap-4 text-sm">
              <div>
                <span class="text-gray-500 dark:text-gray-400">Date:</span>
                <span class="ml-2 text-gray-900 dark:text-white">{@current_adr.date || "N/A"}</span>
              </div>
              <div>
                <span class="text-gray-500 dark:text-gray-400">Author:</span>
                <span class="ml-2 text-gray-900 dark:text-white">{@current_adr.author}</span>
              </div>
              <div>
                <span class="text-gray-500 dark:text-gray-400">Context:</span>
                <span class="ml-2 text-gray-900 dark:text-white">
                  {@current_adr.context || "General"}
                </span>
              </div>
              <div :if={@current_adr.tags != []}>
                <span class="text-gray-500 dark:text-gray-400">Tags:</span>
                <div class="mt-1 flex flex-wrap gap-1">
                  <span
                    :for={tag <- @current_adr.tags}
                    class="px-2 py-0.5 bg-blue-100 text-blue-800 dark:bg-blue-900 dark:text-blue-200 rounded text-xs"
                  >
                    {tag}
                  </span>
                </div>
              </div>
            </div>
          </div>
          
    <!-- ADR Content -->
          <div class="px-6 py-8">
            <div class="prose prose-lg max-w-none dark:prose-invert">
              {raw(@current_adr.content |> render_markdown())}
            </div>
          </div>
          
    <!-- Related ADRs -->
          <div
            :if={@current_adr.related != []}
            class="px-6 py-4 bg-gray-50 dark:bg-gray-900 border-t border-gray-200 dark:border-gray-700"
          >
            <h3 class="text-sm font-medium text-gray-900 dark:text-white mb-3">Related ADRs</h3>
            <div class="flex flex-wrap gap-2">
              <span
                :for={related_id <- @current_adr.related}
                class="inline-flex items-center px-3 py-1 rounded-md text-sm bg-gray-200 text-gray-800 hover:bg-gray-300 dark:bg-gray-700 dark:text-gray-200 dark:hover:bg-gray-600 cursor-pointer transition-colors"
                phx-click="view_adr"
                phx-value-id={related_id}
              >
                {related_id}
              </span>
            </div>
          </div>
        </div>
      <% else %>
        <!-- ADR List View -->
        <div class="mb-8">
          <div class="text-center">
            <h1 class="text-3xl font-bold text-gray-900 dark:text-white">
              Architecture Decision Records
            </h1>
            <p class="mt-2 text-lg text-gray-600 dark:text-gray-400">
              Browse and search through system architecture decisions and their evolution.
            </p>
          </div>
        </div>
        
    <!-- Search and Filters -->
        <div class="mb-6 bg-white dark:bg-gray-800 rounded-lg shadow p-6">
          <div class="flex flex-col md:flex-row gap-4">
            <!-- Search Input -->
            <form id="search" class="flex-1" phx-change="search" phx-submit="search">
              <label
                for="search-query"
                class="block text-sm font-medium text-gray-700 dark:text-gray-300 mb-2"
              >
                Search ADRs
              </label>
              <input
                type="text"
                id="search-query"
                name="query"
                placeholder="Search by title, content, or tags..."
                value={@search_query}
                phx-debounce="300"
                class="w-full px-4 py-2 border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500 focus:border-blue-500 dark:bg-gray-700 dark:border-gray-600 dark:text-white"
              />
            </form>
            
    <!-- Status Filter -->
            <form id="status" class="md:w-48" phx-change="filter_status">
              <label
                for="status-filter"
                class="block text-sm font-medium text-gray-700 dark:text-gray-300 mb-2"
              >
                Status Filter
              </label>
              <select
                id="status-filter"
                name="status"
                class="w-full px-4 py-2 border border-gray-300 rounded-md focus:ring-2 focus:ring-blue-500 focus:border-blue-500 dark:bg-gray-700 dark:border-gray-600 dark:text-white"
              >
                <option value="all" selected={@selected_status == "all"}>All Status</option>
                <option value="proposed" selected={@selected_status == "proposed"}>Proposed</option>
                <option value="accepted" selected={@selected_status == "accepted"}>Accepted</option>
                <option value="deprecated" selected={@selected_status == "deprecated"}>
                  Deprecated
                </option>
                <option value="superseded" selected={@selected_status == "superseded"}>
                  Superseded
                </option>
              </select>
            </form>
          </div>
        </div>
        
    <!-- ADR Grid -->
        <div class="grid gap-6 md:grid-cols-2 lg:grid-cols-3">
          <%= for adr <- (@filtered_adrs || @adrs) do %>
            <div
              class="bg-white dark:bg-gray-800 rounded-lg shadow hover:shadow-lg transition-shadow cursor-pointer"
              phx-click="view_adr"
              phx-value-id={adr.id}
            >
              <div class="p-6">
                <!-- Status and ID -->
                <div class="flex items-center justify-between mb-3">
                  <span class="text-sm font-mono text-gray-500 dark:text-gray-400">
                    {adr.id |> String.replace("adr-", "ADR-")}
                  </span>
                  <span class={[
                    "px-2 py-1 rounded text-xs font-medium",
                    status_color_class(adr.status)
                  ]}>
                    {adr.status |> String.upcase()}
                  </span>
                </div>
                
    <!-- Title -->
                <h3 class="text-lg font-semibold text-gray-900 dark:text-white mb-2 line-clamp-2">
                  {adr.title}
                </h3>
                
    <!-- Summary -->
                <p class="text-gray-600 dark:text-gray-400 text-sm line-clamp-3 mb-4">
                  {String.slice(adr.summary || "", 0, 150)}{if String.length(adr.summary || "") > 150,
                    do: "...",
                    else: ""}
                </p>
                
    <!-- Metadata -->
                <div class="flex items-center justify-between text-xs text-gray-500 dark:text-gray-400">
                  <span>{adr.date || "No date"}</span>
                  <span>{adr.author}</span>
                </div>
                
    <!-- Tags -->
                <div :if={adr.tags != []} class="mt-3 flex flex-wrap gap-1">
                  <span
                    :for={tag <- Enum.take(adr.tags, 3)}
                    class="px-2 py-0.5 bg-blue-100 text-blue-800 dark:bg-blue-900 dark:text-blue-200 rounded text-xs"
                  >
                    {tag}
                  </span>
                  <span
                    :if={length(adr.tags) > 3}
                    class="px-2 py-0.5 bg-gray-100 text-gray-600 dark:bg-gray-700 dark:text-gray-400 rounded text-xs"
                  >
                    +{length(adr.tags) - 3}
                  </span>
                </div>
              </div>
            </div>
          <% end %>
        </div>
        
    <!-- Empty State -->
        <div :if={(@filtered_adrs || @adrs) == []} class="text-center py-12">
          <div class="text-gray-400 text-6xl mb-4">📋</div>
          <h3 class="text-lg font-medium text-gray-900 dark:text-white mb-2">No ADRs Found</h3>
          <p class="text-gray-600 dark:text-gray-400">
            <%= if @search_query != "" or @selected_status != "all" do %>
              Try adjusting your search criteria or filters.
            <% else %>
              No Architecture Decision Records have been created yet.
            <% end %>
          </p>
        </div>
      <% end %>
    </div>
    """
  end

  defp status_color_class(status) do
    case status do
      "accepted" -> "bg-green-100 text-green-800 dark:bg-green-900 dark:text-green-200"
      "proposed" -> "bg-yellow-100 text-yellow-800 dark:bg-yellow-900 dark:text-yellow-200"
      "deprecated" -> "bg-red-100 text-red-800 dark:bg-red-900 dark:text-red-200"
      "superseded" -> "bg-gray-100 text-gray-800 dark:bg-gray-700 dark:text-gray-300"
      _ -> "bg-blue-100 text-blue-800 dark:bg-blue-900 dark:text-blue-200"
    end
  end

  defp render_markdown(content) do
    # Simple markdown rendering - in a real app you might use Earmark
    content
    |> String.replace(~r/^### (.+)$/m, "<h3>\\1</h3>")
    |> String.replace(~r/^## (.+)$/m, "<h2>\\1</h2>")
    |> String.replace(~r/^# (.+)$/m, "<h1>\\1</h1>")
    |> String.replace(~r/\*\*(.+?)\*\*/m, "<strong>\\1</strong>")
    |> String.replace(~r/\*(.+?)\*/m, "<em>\\1</em>")
    |> String.replace(~r/`(.+?)`/m, "<code>\\1</code>")
    |> String.replace(~r/\n\n/, "</p><p>")
    |> (fn content -> "<p>" <> content <> "</p>" end).()
  end
end
