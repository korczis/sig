defmodule Sig.License.Cache do
  @moduledoc """
  ETS-based caching system for GHL License data

  Provides high-performance caching for parsed license content with
  automatic cache warming and invalidation support.
  """

  alias Sig.License.Parser

  @cache_table :ghl_license_cache

  @doc """
  Retrieves cached license data, parsing if not cached
  """
  def get_license_data do
    ensure_cache_table()

    case :ets.lookup(@cache_table, :license_data) do
      [{:license_data, data}] ->
        data

      [] ->
        data = Parser.parse_license_file()
        :ets.insert(@cache_table, {:license_data, data})
        data
    end
  end

  @doc """
  Clears the license cache, forcing a re-parse on next access
  """
  def clear_cache do
    ensure_cache_table()
    :ets.delete(@cache_table, :license_data)
    :ok
  end

  @doc """
  Warms the cache by pre-loading license data
  """
  def warm_cache do
    get_license_data()
    :ok
  end

  @doc """
  Returns cache statistics and information
  """
  def cache_info do
    ensure_cache_table()

    case :ets.lookup(@cache_table, :license_data) do
      [{:license_data, data}] ->
        %{
          cached: true,
          sections_count: length(data.sections),
          total_words: data.total_words,
          estimated_read_time: data.estimated_read_time,
          # Convert words to bytes
          cache_size_bytes: :ets.info(@cache_table, :memory) * 8
        }

      [] ->
        %{
          cached: false,
          cache_size_bytes: 0
        }
    end
  end

  @doc """
  Finds a specific section by ID from cached data
  """
  def find_section_by_id(section_id) do
    license_data = get_license_data()
    Enum.find(license_data.sections, &(&1.id == section_id))
  end

  @doc """
  Performs full-text search across cached license content
  """
  def search(query) when byte_size(query) >= 3 do
    license_data = get_license_data()
    perform_search(license_data, query)
  end

  def search(_query), do: []

  # Private helper functions

  defp ensure_cache_table do
    case :ets.whereis(@cache_table) do
      :undefined ->
        :ets.new(@cache_table, [:named_table, :set, :public, read_concurrency: true])
        :ok

      _ ->
        :ok
    end
  end

  defp perform_search(license_data, query) do
    query_regex = ~r/#{Regex.escape(query)}/i

    license_data.sections
    |> Enum.flat_map(fn section ->
      title_matches = Regex.scan(query_regex, section.title, return: :index)
      content_matches = Regex.scan(query_regex, section.content, return: :index)
      all_matches = title_matches ++ content_matches

      if length(all_matches) > 0 do
        snippets = extract_snippets(section.content, content_matches, query)

        [
          %{
            section_id: section.id,
            section_number: section.number,
            section_title: section.title,
            section_category: section.category,
            match_count: length(all_matches),
            title_matches: length(title_matches),
            content_matches: length(content_matches),
            snippets: snippets,
            relevance_score:
              calculate_relevance_score(section, title_matches, content_matches, query)
          }
        ]
      else
        []
      end
    end)
    |> Enum.sort_by(& &1.relevance_score, :desc)
  end

  defp extract_snippets(content, matches, _query) do
    matches
    # Limit to 3 snippets per section
    |> Enum.take(3)
    |> Enum.map(fn [{start, length}] ->
      snippet_start = max(0, start - 75)
      snippet_end = min(String.length(content), start + length + 75)
      snippet = String.slice(content, snippet_start, snippet_end - snippet_start)

      # Clean up snippet for display
      snippet
      |> String.replace("\n", " ")
      |> String.replace(~r/\s+/, " ")
      |> String.trim()
    end)
    |> Enum.uniq()
  end

  defp calculate_relevance_score(section, title_matches, content_matches, query) do
    # Weight title matches higher than content matches
    title_score = length(title_matches) * 10
    content_score = length(content_matches)

    # Boost score for exact phrase matches
    query_lower = String.downcase(query)
    section_title_lower = String.downcase(section.title)
    section_content_lower = String.downcase(section.content)

    exact_title_match = if String.contains?(section_title_lower, query_lower), do: 20, else: 0
    exact_content_match = if String.contains?(section_content_lower, query_lower), do: 5, else: 0

    # Consider section importance (core sections get slight boost)
    category_boost =
      case section.category do
        "🔹 Core Framework" -> 2
        "🔹 Execution, Risk, and Termination" -> 1
        _ -> 0
      end

    title_score + content_score + exact_title_match + exact_content_match + category_boost
  end
end
