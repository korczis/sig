defmodule SigWeb.RequirementsLive do
  @moduledoc """
  LiveView for browsing Requirements documentation.

  Provides interface for viewing system requirements and specifications.
  """

  use SigWeb, :live_view
  require Logger

  @impl true
  def mount(_params, _session, socket) do
    requirements = load_requirements()

    {:ok,
     socket
     |> assign(:requirements, requirements)
     |> assign(:filtered_requirements, requirements)
     |> assign(:search_query, "")
     |> assign(:current_requirement, nil)
     |> assign(:page_title, "Requirements")
     |> assign(:current_page, "requirements")
     |> assign(:breadcrumbs, [
       %{label: "Documentation", navigate: "/docs"},
       %{label: "Requirements", navigate: "/requirements"}
     ])}
  end

  @impl true
  def handle_params(%{"id" => id}, _uri, socket) do
    requirement = find_requirement_by_id(socket.assigns.requirements, id)

    case requirement do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, "Requirement not found: #{id}")
         |> push_navigate(to: "/requirements")}

      requirement ->
        {:noreply,
         socket
         |> assign(:current_requirement, requirement)
         |> assign(:page_title, "#{requirement.title}")
         |> assign(:breadcrumbs, [
           %{label: "Documentation", navigate: "/docs"},
           %{label: "Requirements", navigate: "/requirements"},
           %{label: requirement.title, current: true}
         ])}
    end
  end

  def handle_params(_params, _uri, socket) do
    {:noreply, assign(socket, :current_requirement, nil)}
  end

  @impl true
  def handle_event("search", %{"query" => query}, socket) do
    filtered_requirements = filter_requirements(socket.assigns.requirements, query)

    {:noreply,
     socket
     |> assign(:search_query, query)
     |> assign(:filtered_requirements, filtered_requirements)}
  end

  def handle_event("view_requirement", %{"id" => id}, socket) do
    {:noreply, push_navigate(socket, to: "/requirements/#{id}")}
  end

  defp load_requirements do
    case Sig.Cache.Documents.get_requirement_list() do
      {:ok, requirement_files} ->
        # Load each Requirement with caching
        requirement_files
        |> Enum.map(fn file_name ->
          req_id = Path.basename(file_name, ".md")

          case Sig.Cache.Documents.get_requirement(req_id) do
            {:ok, requirement} ->
              # Ensure required fields have defaults
              requirement
              |> Map.put_new(:category, "general")
              |> Map.put_new(:priority, "medium")

            {:error, _} ->
              nil
          end
        end)
        |> Enum.reject(&is_nil/1)
        |> Enum.sort_by(& &1.title)

      {:error, _} ->
        # Fallback to direct filesystem access
        patterns = [
          "docs/requirements/*.md",
          "requirements/*.md",
          "REQUIREMENTS.md"
        ]

        patterns
        |> Enum.flat_map(&Path.wildcard/1)
        |> Enum.map(&parse_requirement/1)
        |> Enum.reject(&is_nil/1)
        |> Enum.sort_by(& &1.title)
    end
  end

  defp parse_requirement(file_path) do
    case File.read(file_path) do
      {:ok, content} ->
        {metadata, body} = parse_frontmatter(content)

        # Extract requirement ID from filename or path
        id = Path.basename(file_path, ".md")

        %{
          id: id,
          file_path: file_path,
          title: metadata["title"] || extract_title_from_content(body),
          priority: metadata["priority"] || "medium",
          category: metadata["category"] || "general",
          status: metadata["status"] || "draft",
          author: metadata["author"] || "unknown",
          summary: extract_summary(body),
          content: body,
          raw_content: content
        }

      {:error, _} ->
        Logger.warning("Could not read requirement file: #{file_path}")
        nil
    end
  end

  defp parse_frontmatter(content) do
    case Regex.run(~r/^---\n(.*?)\n---\n(.*)$/s, content) do
      [_, yaml_content, body] ->
        metadata = parse_yaml_metadata(yaml_content)
        {metadata, String.trim(body)}

      _ ->
        {%{}, content}
    end
  end

  defp parse_yaml_metadata(yaml_content) do
    yaml_content
    |> String.split("\n")
    |> Enum.reduce(%{}, fn line, acc ->
      case String.split(line, ":", parts: 2) do
        [key, value] ->
          key = String.trim(key)
          value = String.trim(value)
          Map.put(acc, key, value)

        _ ->
          acc
      end
    end)
  end

  defp extract_title_from_content(content) do
    case Regex.run(~r/^#\s+(.+)$/m, content) do
      [_, title] -> String.trim(title)
      _ -> "Untitled Requirement"
    end
  end

  defp extract_summary(content) do
    content
    |> String.split("\n\n")
    |> List.first()
    |> case do
      nil ->
        ""

      text ->
        text
        |> String.replace(~r/^#+\s*/, "")
        |> String.slice(0, 200)
        |> String.trim()
    end
  end

  defp filter_requirements(requirements, query) do
    requirements
    |> Enum.filter(fn req ->
      query == "" or
        String.contains?(String.downcase(req.title), String.downcase(query)) or
        String.contains?(String.downcase(req.content), String.downcase(query))
    end)
  end

  defp find_requirement_by_id(requirements, id) do
    Enum.find(requirements, fn req -> req.id == id end)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8 py-8">
      <%= if @current_requirement do %>
        <!-- Requirement Detail View -->
        <div class="mb-6">
          <button
            phx-click={JS.navigate("/requirements")}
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
            Back to Requirements
          </button>
        </div>

        <div class="bg-white dark:bg-gray-800 rounded-lg shadow-lg overflow-hidden">
          <!-- Requirement Header -->
          <div class="px-6 py-4 bg-gradient-to-r from-green-50 to-teal-50 dark:from-green-900 dark:to-teal-900 border-b border-gray-200 dark:border-gray-700">
            <h1 class="text-3xl font-bold text-gray-900 dark:text-white">
              {@current_requirement.title}
            </h1>
            
    <!-- Metadata -->
            <div class="mt-4 grid grid-cols-2 md:grid-cols-4 gap-4 text-sm">
              <div>
                <span class="text-gray-500 dark:text-gray-400">Priority:</span>
                <span class={[
                  "ml-2 px-2 py-1 rounded text-xs font-medium",
                  priority_color_class(@current_requirement.priority)
                ]}>
                  {@current_requirement.priority |> String.upcase()}
                </span>
              </div>
              <div>
                <span class="text-gray-500 dark:text-gray-400">Category:</span>
                <span class="ml-2 text-gray-900 dark:text-white">
                  {@current_requirement.category}
                </span>
              </div>
              <div>
                <span class="text-gray-500 dark:text-gray-400">Status:</span>
                <span class="ml-2 px-2 py-1 rounded text-xs font-medium bg-blue-100 text-blue-800 dark:bg-blue-900 dark:text-blue-200">
                  {@current_requirement.status}
                </span>
              </div>
              <div>
                <span class="text-gray-500 dark:text-gray-400">Author:</span>
                <span class="ml-2 text-gray-900 dark:text-white">{@current_requirement.author}</span>
              </div>
            </div>
          </div>
          
    <!-- Requirement Content -->
          <div class="px-6 py-8">
            <div class="prose prose-lg max-w-none dark:prose-invert">
              {raw(@current_requirement.content |> render_markdown())}
            </div>
          </div>
        </div>
      <% else %>
        <!-- Requirements List View -->
        <div class="mb-8">
          <div class="text-center">
            <h1 class="text-3xl font-bold text-gray-900 dark:text-white">System Requirements</h1>
            <p class="mt-2 text-lg text-gray-600 dark:text-gray-400">
              Browse through system requirements and specifications.
            </p>
          </div>
        </div>
        
    <!-- Search -->
        <div class="mb-6 bg-white dark:bg-gray-800 rounded-lg shadow p-6">
          <form id="search" class="max-w-lg mx-auto" phx-change="search" phx-submit="search">
            <label
              for="search-query"
              class="block text-sm font-medium text-gray-700 dark:text-gray-300 mb-2"
            >
              Search Requirements
            </label>
            <input
              type="text"
              id="search-query"
              name="query"
              placeholder="Search by title or content..."
              value={@search_query}
              phx-debounce="300"
              class="w-full px-4 py-2 border border-gray-300 rounded-md focus:ring-2 focus:ring-green-500 focus:border-green-500 dark:bg-gray-700 dark:border-gray-600 dark:text-white"
            />
          </form>
        </div>
        
    <!-- Requirements Grid -->
        <div class="grid gap-6 md:grid-cols-2 lg:grid-cols-3">
          <%= for req <- (@filtered_requirements || @requirements) do %>
            <div
              class="bg-white dark:bg-gray-800 rounded-lg shadow hover:shadow-lg transition-shadow cursor-pointer border-l-4 border-green-500"
              phx-click="view_requirement"
              phx-value-id={req.id}
            >
              <div class="p-6">
                <!-- Priority and Category -->
                <div class="flex items-center justify-between mb-3">
                  <span class="text-sm text-gray-500 dark:text-gray-400">
                    {req.category}
                  </span>
                  <span class={[
                    "px-2 py-1 rounded text-xs font-medium",
                    priority_color_class(req.priority)
                  ]}>
                    {req.priority |> String.upcase()}
                  </span>
                </div>
                
    <!-- Title -->
                <h3 class="text-lg font-semibold text-gray-900 dark:text-white mb-2 line-clamp-2">
                  {req.title}
                </h3>
                
    <!-- Summary -->
                <p class="text-gray-600 dark:text-gray-400 text-sm line-clamp-3 mb-4">
                  {req.summary}
                </p>
                
    <!-- Status -->
                <div class="flex items-center justify-between text-xs">
                  <span class="text-gray-500 dark:text-gray-400">Status: {req.status}</span>
                  <span class="text-gray-500 dark:text-gray-400">{req.author}</span>
                </div>
              </div>
            </div>
          <% end %>
        </div>
        
    <!-- Empty State -->
        <div :if={(@filtered_requirements || @requirements) == []} class="text-center py-12">
          <div class="text-gray-400 text-6xl mb-4">📋</div>
          <h3 class="text-lg font-medium text-gray-900 dark:text-white mb-2">
            No Requirements Found
          </h3>
          <p class="text-gray-600 dark:text-gray-400">
            <%= if @search_query != "" do %>
              Try adjusting your search query.
            <% else %>
              No requirements have been documented yet.
            <% end %>
          </p>
        </div>
      <% end %>
    </div>
    """
  end

  defp priority_color_class(priority) do
    case priority do
      "high" -> "bg-red-100 text-red-800 dark:bg-red-900 dark:text-red-200"
      "medium" -> "bg-yellow-100 text-yellow-800 dark:bg-yellow-900 dark:text-yellow-200"
      "low" -> "bg-green-100 text-green-800 dark:bg-green-900 dark:text-green-200"
      _ -> "bg-gray-100 text-gray-800 dark:bg-gray-700 dark:text-gray-300"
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
