defmodule SigWeb.LicenseLive.Index do
  @moduledoc """
  Interactive GHL License Reader

  Provides a comprehensive interface for navigating the GHL (General Honest License) v2.0
  with caching, search functionality, section navigation, and reading progress tracking.

  Features:
  - Structured navigation through license sections
  - Full-text search across the entire license
  - Reading progress tracking
  - Section bookmarking
  - Mobile-responsive design
  - Performance-optimized with ETS caching
  """

  use SigWeb, :live_view

  @license_file "LICENSE.md"
  @cache_table :ghl_license_cache

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "GHL License - General Honest License v2.0")
      |> assign(:current_section, nil)
      |> assign(:search_query, "")
      |> assign(:search_results, [])
      |> assign(:reading_progress, %{})
      |> assign(:bookmarks, [])
      |> assign(:show_toc, true)

    if connected?(socket) do
      ensure_cache_table()
      license_data = get_cached_license_data()

      socket =
        socket
        |> assign(:license_data, license_data)
        |> assign(:loading, false)

      {:ok, socket}
    else
      socket =
        socket
        |> assign(:license_data, %{})
        |> assign(:loading, true)

      {:ok, socket}
    end
  end

  @impl true
  def handle_params(%{"section" => section_id}, _uri, socket) do
    license_data = socket.assigns.license_data
    section = find_section_by_id(license_data.sections, section_id)

    socket =
      socket
      |> assign(:current_section, section)
      |> assign(:show_toc, false)

    {:noreply, socket}
  end

  def handle_params(_params, _uri, socket) do
    {:noreply, assign(socket, :current_section, nil)}
  end

  @impl true
  def handle_event("search", %{"query" => query}, socket) do
    search_results =
      if String.length(query) >= 3 do
        perform_search(socket.assigns.license_data, query)
      else
        []
      end

    socket =
      socket
      |> assign(:search_query, query)
      |> assign(:search_results, search_results)

    {:noreply, socket}
  end

  def handle_event("clear_search", _params, socket) do
    socket =
      socket
      |> assign(:search_query, "")
      |> assign(:search_results, [])

    {:noreply, socket}
  end

  def handle_event("toggle_toc", _params, socket) do
    {:noreply, assign(socket, :show_toc, !socket.assigns.show_toc)}
  end

  def handle_event("bookmark_section", %{"section_id" => section_id}, socket) do
    current_bookmarks = socket.assigns.bookmarks

    bookmarks =
      if section_id in current_bookmarks do
        List.delete(current_bookmarks, section_id)
      else
        [section_id | current_bookmarks]
      end

    {:noreply, assign(socket, :bookmarks, bookmarks)}
  end

  def handle_event("mark_section_read", %{"section_id" => section_id}, socket) do
    progress = socket.assigns.reading_progress
    updated_progress = Map.put(progress, section_id, DateTime.utc_now())

    {:noreply, assign(socket, :reading_progress, updated_progress)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="license-reader min-h-screen bg-gradient-to-br from-slate-50 to-blue-50">
      <!-- Header -->
      <div class="bg-white border-b border-gray-200 sticky top-0 z-50 shadow-sm">
        <div class="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8">
          <div class="flex justify-between items-center py-4">
            <div class="flex items-center space-x-4">
              <.link navigate="/" class="text-blue-600 hover:text-blue-800">
                ← Back to Sig
              </.link>
              <h1 class="text-2xl font-bold text-gray-900">GHL License v2.0</h1>
            </div>

            <div class="flex items-center space-x-4">
              <!-- Search -->
              <div class="relative">
                <input
                  type="text"
                  placeholder="Search license..."
                  value={@search_query}
                  phx-change="search"
                  phx-debounce="300"
                  class="w-64 pl-10 pr-4 py-2 border border-gray-300 rounded-lg focus:ring-2 focus:ring-blue-500 focus:border-transparent"
                />
                <div class="absolute inset-y-0 left-0 pl-3 flex items-center pointer-events-none">
                  <svg
                    class="h-5 w-5 text-gray-400"
                    fill="none"
                    stroke="currentColor"
                    viewBox="0 0 24 24"
                  >
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      stroke-width="2"
                      d="M21 21l-6-6m2-5a7 7 0 11-14 0 7 7 0 0114 0z"
                    />
                  </svg>
                </div>
                <%= if @search_query != "" do %>
                  <button
                    phx-click="clear_search"
                    class="absolute inset-y-0 right-0 pr-3 flex items-center"
                  >
                    <svg
                      class="h-5 w-5 text-gray-400 hover:text-gray-600"
                      fill="none"
                      stroke="currentColor"
                      viewBox="0 0 24 24"
                    >
                      <path
                        stroke-linecap="round"
                        stroke-linejoin="round"
                        stroke-width="2"
                        d="M6 18L18 6M6 6l12 12"
                      />
                    </svg>
                  </button>
                <% end %>
              </div>
              
    <!-- TOC Toggle -->
              <button
                phx-click="toggle_toc"
                class="px-4 py-2 text-sm font-medium text-gray-700 bg-gray-100 rounded-md hover:bg-gray-200 transition-colors"
              >
                {if @show_toc, do: "Hide TOC", else: "Show TOC"}
              </button>
            </div>
          </div>
        </div>
      </div>

      <div class="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8 py-8">
        <div class="flex gap-8">
          <!-- Table of Contents Sidebar -->
          <%= if @show_toc do %>
            <div class="w-80 flex-shrink-0">
              <div class="bg-white rounded-lg shadow-sm border border-gray-200 sticky top-24">
                <div class="p-6">
                  <h2 class="text-lg font-semibold text-gray-900 mb-4">Table of Contents</h2>
                  
    <!-- Progress Summary -->
                  <div class="mb-6 p-4 bg-blue-50 rounded-lg">
                    <div class="text-sm font-medium text-blue-900 mb-2">Reading Progress</div>
                    <div class="w-full bg-blue-200 rounded-full h-2">
                      <div
                        class="bg-blue-600 h-2 rounded-full"
                        style={"width: #{calculate_progress_percentage(@reading_progress, @license_data)}%"}
                      >
                      </div>
                    </div>
                    <div class="text-xs text-blue-700 mt-1">
                      {map_size(@reading_progress)} of {length(@license_data.sections)} sections read
                    </div>
                  </div>
                  
    <!-- Bookmarks -->
                  <%= if length(@bookmarks) > 0 do %>
                    <div class="mb-6">
                      <h3 class="text-sm font-semibold text-gray-700 mb-2">📚 Bookmarks</h3>
                      <div class="space-y-1">
                        <%= for bookmark_id <- @bookmarks do %>
                          <% section = find_section_by_id(@license_data.sections, bookmark_id) %>
                          <%= if section do %>
                            <.link
                              navigate={"/license/#{section.id}"}
                              class="block text-sm text-blue-600 hover:text-blue-800 hover:bg-blue-50 px-2 py-1 rounded"
                            >
                              {String.slice(section.title, 0, 40)}{if String.length(section.title) >
                                                                        40,
                                                                      do: "..."}
                            </.link>
                          <% end %>
                        <% end %>
                      </div>
                    </div>
                  <% end %>
                  
    <!-- Section Navigation -->
                  <div class="space-y-1 max-h-96 overflow-y-auto">
                    <%= for {category, sections} <- @license_data.categories do %>
                      <div class="mb-4">
                        <h3 class="text-sm font-semibold text-gray-700 mb-2">{category}</h3>
                        <%= for section <- sections do %>
                          <.link
                            navigate={"/license/#{section.id}"}
                            class={[
                              "block text-sm px-3 py-2 rounded-md transition-colors",
                              if @current_section && @current_section.id == section.id do
                                "bg-blue-100 text-blue-900 border-l-4 border-blue-500"
                              else
                                "text-gray-600 hover:text-gray-900 hover:bg-gray-50"
                              end
                            ]}
                          >
                            <div class="flex items-center justify-between">
                              <span>
                                {section.number}. {String.slice(section.title, 0, 35)}{if String.length(
                                                                                            section.title
                                                                                          ) > 35,
                                                                                          do: "..."}
                              </span>
                              <div class="flex items-center space-x-1">
                                <%= if section.id in @bookmarks do %>
                                  <span class="text-yellow-500">⭐</span>
                                <% end %>
                                <%= if Map.has_key?(@reading_progress, section.id) do %>
                                  <span class="text-green-500">✓</span>
                                <% end %>
                              </div>
                            </div>
                          </.link>
                        <% end %>
                      </div>
                    <% end %>
                  </div>
                </div>
              </div>
            </div>
          <% end %>
          
    <!-- Main Content Area -->
          <div class="flex-1 min-w-0">
            <%= cond do %>
              <% @search_query != "" and length(@search_results) > 0 -> %>
                <!-- Search Results -->
                <div class="bg-white rounded-lg shadow-sm border border-gray-200">
                  <div class="p-6">
                    <h2 class="text-xl font-semibold text-gray-900 mb-4">
                      Search Results for "{@search_query}"
                      <span class="text-sm font-normal text-gray-500">
                        ({length(@search_results)} found)
                      </span>
                    </h2>

                    <div class="space-y-4">
                      <%= for result <- @search_results do %>
                        <div class="border border-gray-200 rounded-lg p-4 hover:bg-gray-50">
                          <div class="flex justify-between items-start mb-2">
                            <.link
                              navigate={"/license/#{result.section_id}"}
                              class="text-lg font-medium text-blue-600 hover:text-blue-800"
                            >
                              Section {result.section_number}: {result.section_title}
                            </.link>
                            <span class="text-sm text-gray-500">{result.match_count} matches</span>
                          </div>
                          <div class="text-sm text-gray-700">
                            <%= for snippet <- Enum.take(result.snippets, 3) do %>
                              <p class="mb-2">
                                ...{raw(highlight_search_term(snippet, @search_query))}...
                              </p>
                            <% end %>
                          </div>
                        </div>
                      <% end %>
                    </div>
                  </div>
                </div>
              <% @search_query != "" and length(@search_results) == 0 -> %>
                <!-- No Search Results -->
                <div class="bg-white rounded-lg shadow-sm border border-gray-200">
                  <div class="p-6 text-center">
                    <div class="text-gray-400 mb-4">
                      <svg
                        class="mx-auto h-12 w-12"
                        fill="none"
                        stroke="currentColor"
                        viewBox="0 0 24 24"
                      >
                        <path
                          stroke-linecap="round"
                          stroke-linejoin="round"
                          stroke-width="2"
                          d="M9 12h6m-6 4h6m2 5H7a2 2 0 01-2-2V5a2 2 0 012-2h5.586a1 1 0 01.707.293l5.414 5.414a1 1 0 01.293.707V19a2 2 0 01-2 2z"
                        />
                      </svg>
                    </div>
                    <h3 class="text-lg font-medium text-gray-900 mb-2">No results found</h3>
                    <p class="text-gray-600">
                      No sections found for "{@search_query}". Try different keywords or browse the table of contents.
                    </p>
                  </div>
                </div>
              <% @current_section -> %>
                <!-- Section Content -->
                <div class="bg-white rounded-lg shadow-sm border border-gray-200">
                  <div class="p-6">
                    <!-- Section Header -->
                    <div class="flex justify-between items-start mb-6">
                      <div>
                        <h1 class="text-3xl font-bold text-gray-900 mb-2">
                          Section {@current_section.number}: {@current_section.title}
                        </h1>
                        <div class="flex items-center space-x-4 text-sm text-gray-500">
                          <span>Category: {@current_section.category}</span>
                          <span>•</span>
                          <span>{@current_section.word_count} words</span>
                          <span>•</span>
                          <span>~{@current_section.read_time} min read</span>
                        </div>
                      </div>

                      <div class="flex items-center space-x-2">
                        <!-- Bookmark Button -->
                        <button
                          phx-click="bookmark_section"
                          phx-value-section_id={@current_section.id}
                          class={[
                            "px-3 py-2 text-sm font-medium rounded-md transition-colors",
                            if @current_section.id in @bookmarks do
                              "bg-yellow-100 text-yellow-800 hover:bg-yellow-200"
                            else
                              "bg-gray-100 text-gray-700 hover:bg-gray-200"
                            end
                          ]}
                        >
                          {if @current_section.id in @bookmarks,
                            do: "⭐ Bookmarked",
                            else: "⭐ Bookmark"}
                        </button>
                        
    <!-- Mark as Read Button -->
                        <%= unless Map.has_key?(@reading_progress, @current_section.id) do %>
                          <button
                            phx-click="mark_section_read"
                            phx-value-section_id={@current_section.id}
                            class="px-3 py-2 text-sm font-medium bg-green-100 text-green-800 rounded-md hover:bg-green-200 transition-colors"
                          >
                            ✓ Mark as Read
                          </button>
                        <% else %>
                          <span class="px-3 py-2 text-sm font-medium bg-green-100 text-green-800 rounded-md">
                            ✅ Read on {format_date(Map.get(@reading_progress, @current_section.id))}
                          </span>
                        <% end %>
                      </div>
                    </div>
                    
    <!-- Section Content -->
                    <div class="prose prose-lg max-w-none">
                      {raw(@current_section.content_html)}
                    </div>
                    
    <!-- Navigation -->
                    <div class="flex justify-between items-center mt-8 pt-6 border-t border-gray-200">
                      <%= if @current_section.prev_section do %>
                        <.link
                          navigate={"/license/#{@current_section.prev_section.id}"}
                          class="flex items-center px-4 py-2 text-sm font-medium text-blue-600 bg-blue-50 rounded-md hover:bg-blue-100 transition-colors"
                        >
                          ← Previous: {String.slice(@current_section.prev_section.title, 0, 30)}{if String.length(
                                                                                                      @current_section.prev_section.title
                                                                                                    ) >
                                                                                                      30,
                                                                                                    do:
                                                                                                      "..."}
                        </.link>
                      <% else %>
                        <div></div>
                      <% end %>

                      <%= if @current_section.next_section do %>
                        <.link
                          navigate={"/license/#{@current_section.next_section.id}"}
                          class="flex items-center px-4 py-2 text-sm font-medium text-blue-600 bg-blue-50 rounded-md hover:bg-blue-100 transition-colors"
                        >
                          Next: {String.slice(@current_section.next_section.title, 0, 30)}{if String.length(
                                                                                                @current_section.next_section.title
                                                                                              ) > 30,
                                                                                              do:
                                                                                                "..."} →
                        </.link>
                      <% else %>
                        <div></div>
                      <% end %>
                    </div>
                  </div>
                </div>
              <% true -> %>
                <!-- License Overview -->
                <div class="space-y-8">
                  <!-- Welcome Section -->
                  <div class="bg-white rounded-lg shadow-sm border border-gray-200">
                    <div class="p-8 text-center">
                      <h1 class="text-4xl font-bold text-gray-900 mb-4">
                        GHL - General Honest License v2.0
                      </h1>
                      <p class="text-xl text-gray-600 mb-6">
                        Copyright © 2024–2025 Tomas Korcak. ALL RIGHTS RESERVED.
                      </p>

                      <div class="grid grid-cols-1 md:grid-cols-3 gap-6 mt-8">
                        <div class="bg-blue-50 rounded-lg p-6">
                          <div class="text-3xl font-bold text-blue-600 mb-2">
                            {length(@license_data.sections)}
                          </div>
                          <div class="text-sm font-medium text-blue-900">License Sections</div>
                        </div>
                        <div class="bg-green-50 rounded-lg p-6">
                          <div class="text-3xl font-bold text-green-600 mb-2">
                            {@license_data.total_words}
                          </div>
                          <div class="text-sm font-medium text-green-900">Total Words</div>
                        </div>
                        <div class="bg-purple-50 rounded-lg p-6">
                          <div class="text-3xl font-bold text-purple-600 mb-2">
                            {@license_data.estimated_read_time}
                          </div>
                          <div class="text-sm font-medium text-purple-900">Minutes to Read</div>
                        </div>
                      </div>
                    </div>
                  </div>
                  
    <!-- Quick Navigation -->
                  <div class="bg-white rounded-lg shadow-sm border border-gray-200">
                    <div class="p-6">
                      <h2 class="text-2xl font-semibold text-gray-900 mb-6">License Categories</h2>
                      <div class="grid grid-cols-1 md:grid-cols-2 gap-6">
                        <%= for {category, sections} <- @license_data.categories do %>
                          <div class="border border-gray-200 rounded-lg p-6 hover:bg-gray-50 transition-colors">
                            <h3 class="text-lg font-semibold text-gray-900 mb-3">{category}</h3>
                            <p class="text-sm text-gray-600 mb-4">
                              {length(sections)} sections covering essential license terms.
                            </p>
                            <div class="space-y-2">
                              <%= for section <- Enum.take(sections, 3) do %>
                                <.link
                                  navigate={"/license/#{section.id}"}
                                  class="block text-sm text-blue-600 hover:text-blue-800 hover:underline"
                                >
                                  {section.number}. {section.title}
                                </.link>
                              <% end %>
                              <%= if length(sections) > 3 do %>
                                <div class="text-sm text-gray-500">
                                  ... and {length(sections) - 3} more sections
                                </div>
                              <% end %>
                            </div>
                          </div>
                        <% end %>
                      </div>
                    </div>
                  </div>
                </div>
            <% end %>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # Private helper functions

  defp ensure_cache_table do
    case :ets.whereis(@cache_table) do
      :undefined ->
        :ets.new(@cache_table, [:named_table, :set, :public, read_concurrency: true])

      _ ->
        :ok
    end
  end

  defp get_cached_license_data do
    case :ets.lookup(@cache_table, :license_data) do
      [{:license_data, data}] ->
        data

      [] ->
        data = parse_license_file()
        :ets.insert(@cache_table, {:license_data, data})
        data
    end
  end

  defp parse_license_file do
    content = File.read!(@license_file)

    # Parse the markdown content into structured data
    sections = extract_sections(content)
    categories = group_sections_by_category(sections)

    %{
      sections: sections,
      categories: categories,
      total_words: calculate_total_words(sections),
      estimated_read_time: calculate_read_time(sections)
    }
  end

  defp extract_sections(content) do
    # Split content by sections (## headers)
    sections = Regex.split(~r/^## /m, content, include_captures: true)

    sections
    # Remove content before first section
    |> Enum.drop(1)
    |> Enum.chunk_every(2)
    |> Enum.with_index(1)
    |> Enum.map(fn {[header, body], index} ->
      %{
        id: generate_section_id(header),
        number: index,
        title: clean_header(header),
        category: determine_category(header),
        content: String.trim(body),
        content_html: markdown_to_html(String.trim(body)),
        word_count: count_words(body),
        read_time: estimate_read_time(body)
      }
    end)
    |> link_sections()
  end

  defp generate_section_id(header) do
    header
    |> clean_header()
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9\s]/, "")
    |> String.replace(~r/\s+/, "-")
    |> String.slice(0, 50)
  end

  defp clean_header(header) do
    header
    |> String.replace("## ", "")
    |> String.replace(~r/\n.*/, "")
    |> String.trim()
  end

  defp determine_category(header) do
    cond do
      String.contains?(header, [
        "Introduction",
        "Definitions",
        "Ownership",
        "License Grant",
        "Restrictions",
        "Honest Engagement",
        "Absurdity"
      ]) ->
        "🔹 Core Framework"

      String.contains?(header, [
        "Revocation",
        "Termination",
        "Governing Law",
        "Entire Agreement",
        "Limitation",
        "Indemnification",
        "Export",
        "Cryptographic"
      ]) ->
        "🔹 Execution, Risk, and Termination"

      String.contains?(header, [
        "Computational",
        "Integration",
        "Mutation",
        "Dependency",
        "Simulation"
      ]) ->
        "🔹 Technical and Environmental Boundaries"

      String.contains?(header, [
        "Archival",
        "Jurisdictional",
        "Organizational",
        "Network",
        "Security"
      ]) ->
        "🔹 Temporal, Spatial, and Jurisdictional Frameworks"

      String.contains?(header, ["Ethical", "Attribution", "Execution Boundaries"]) ->
        "🔹 Ethical and Philosophical Boundaries"

      true ->
        "🔹 Additional Terms"
    end
  end

  defp group_sections_by_category(sections) do
    sections
    |> Enum.group_by(& &1.category)
    |> Enum.sort_by(fn {category, _} -> category_order(category) end)
  end

  defp category_order("🔹 Core Framework"), do: 1
  defp category_order("🔹 Execution, Risk, and Termination"), do: 2
  defp category_order("🔹 Technical and Environmental Boundaries"), do: 3
  defp category_order("🔹 Temporal, Spatial, and Jurisdictional Frameworks"), do: 4
  defp category_order("🔹 Ethical and Philosophical Boundaries"), do: 5
  defp category_order(_), do: 6

  defp link_sections(sections) do
    sections
    |> Enum.with_index()
    |> Enum.map(fn {section, index} ->
      prev_section = if index > 0, do: Enum.at(sections, index - 1), else: nil
      next_section = if index < length(sections) - 1, do: Enum.at(sections, index + 1), else: nil

      section
      |> Map.put(:prev_section, prev_section)
      |> Map.put(:next_section, next_section)
    end)
  end

  defp markdown_to_html(markdown) do
    # Simple markdown to HTML conversion for basic formatting
    markdown
    |> String.replace(~r/\*\*(.*?)\*\*/, "<strong>\\1</strong>")
    |> String.replace(~r/\*(.*?)\*/, "<em>\\1</em>")
    |> String.replace(~r/`(.*?)`/, "<code>\\1</code>")
    |> String.replace("\n\n", "</p><p>")
    |> (&("<p>" <> &1 <> "</p>")).()
    |> String.replace("<p></p>", "")
  end

  defp count_words(text) do
    text
    |> String.split(~r/\s+/)
    |> length()
  end

  defp estimate_read_time(text) do
    words = count_words(text)
    # 250 words per minute average reading speed
    max(1, round(words / 250))
  end

  defp calculate_total_words(sections) do
    sections
    |> Enum.map(& &1.word_count)
    |> Enum.sum()
  end

  defp calculate_read_time(sections) do
    sections
    |> Enum.map(& &1.read_time)
    |> Enum.sum()
  end

  defp find_section_by_id(sections, section_id) do
    Enum.find(sections, &(&1.id == section_id))
  end

  defp perform_search(license_data, query) do
    query_regex = ~r/#{Regex.escape(query)}/i

    license_data.sections
    |> Enum.flat_map(fn section ->
      matches = Regex.scan(query_regex, section.content, return: :index)

      if length(matches) > 0 do
        snippets = extract_snippets(section.content, matches, query)

        [
          %{
            section_id: section.id,
            section_number: section.number,
            section_title: section.title,
            match_count: length(matches),
            snippets: snippets
          }
        ]
      else
        []
      end
    end)
    |> Enum.sort_by(& &1.match_count, :desc)
  end

  defp extract_snippets(content, matches, _query) do
    matches
    # Limit to 5 snippets per section
    |> Enum.take(5)
    |> Enum.map(fn [{start, length}] ->
      snippet_start = max(0, start - 50)
      snippet_end = min(String.length(content), start + length + 50)
      String.slice(content, snippet_start, snippet_end - snippet_start)
    end)
  end

  defp highlight_search_term(text, query) do
    String.replace(text, ~r/#{Regex.escape(query)}/i, "<mark class=\"bg-yellow-200\">\\0</mark>")
  end

  defp calculate_progress_percentage(progress, license_data) do
    total_sections =
      case license_data do
        %{sections: sections} when is_list(sections) -> length(sections)
        _ -> 0
      end

    read_sections = map_size(progress)

    if total_sections > 0 do
      round(read_sections / total_sections * 100)
    else
      0
    end
  end

  defp format_date(datetime) do
    Calendar.strftime(datetime, "%b %d")
  end
end
