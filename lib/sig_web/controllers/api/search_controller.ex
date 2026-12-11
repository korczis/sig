defmodule SigWeb.Api.SearchController do
  @moduledoc """
  Comprehensive search API controller for the Sig multi-agent system.

  Provides HTTP endpoints for:
  - Full-text search across all indexed content
  - Agent-specific searches
  - Society coordination searches
  - LLM content searches
  - Real-time search suggestions
  - Advanced filtering and faceted search

  All searches are powered by MeiliSearch for fast, typo-tolerant results.
  """

  use SigWeb, :controller
  require Logger

  alias Sig.MeiliSearch.IndexManager

  @doc """
  Multi-index search across all content types.

  ## Parameters
  - q: search query
  - indexes: comma-separated list of indexes to search (optional, defaults to all)
  - limit: number of results per index (default: 20)
  - offset: pagination offset (default: 0)
  - filters: JSON object with filter criteria
  - facets: comma-separated list of facets to include

  ## Example
  GET /api/search?q=fibonacci&indexes=agents,llm_content&limit=10&facets=type,agent_id
  """
  def search(conn, params) do
    query = Map.get(params, "q", "")
    indexes = parse_indexes(Map.get(params, "indexes"))
    search_opts = build_search_options(params)

    case perform_multi_search(query, indexes, search_opts) do
      {:ok, results} ->
        response = %{
          query: query,
          indexes: indexes,
          results: results,
          meta: %{
            total_processing_time_ms: calculate_total_time(results),
            searched_indexes: length(indexes)
          }
        }

        conn
        |> put_status(:ok)
        |> json(response)

      {:error, reason} ->
        Logger.error("[SearchController] Multi-search failed: #{inspect(reason)}")

        conn
        |> put_status(:service_unavailable)
        |> json(%{
          error: "search_failed",
          message: "Search service temporarily unavailable",
          query: query
        })
    end
  end

  @doc """
  Search within a specific index.

  ## Parameters
  - index: target index name
  - q: search query
  - limit, offset, filters, facets: same as multi-search

  ## Example
  GET /api/search/agents?q=demo&limit=5&filters={"type":"agent_event"}
  """
  def search_index(conn, %{"index" => index} = params) do
    query = Map.get(params, "q", "")
    search_opts = build_search_options(params)

    case IndexManager.search(index, query, search_opts) do
      {:ok, results} ->
        response = %{
          query: query,
          index: index,
          hits: results.hits,
          meta: %{
            estimated_total_hits: results.estimated_total_hits,
            processing_time_ms: results.processing_time_ms,
            limit: results.limit,
            offset: results.offset
          },
          facet_distribution: results.facet_distribution || %{}
        }

        conn
        |> put_status(:ok)
        |> json(response)

      {:error, reason} ->
        Logger.error("[SearchController] Index search failed for #{index}: #{inspect(reason)}")

        conn
        |> put_status(:bad_request)
        |> json(%{
          error: "index_search_failed",
          message: "Failed to search index: #{index}",
          reason: inspect(reason)
        })
    end
  end

  @doc """
  Get search suggestions/autocomplete.

  ## Parameters
  - q: partial query for suggestions
  - index: specific index to get suggestions from (optional)
  - limit: number of suggestions (default: 10)

  ## Example
  GET /api/search/suggestions?q=fib&index=llm_content&limit=5
  """
  def suggestions(conn, params) do
    query = Map.get(params, "q", "")
    index = Map.get(params, "index")
    limit = String.to_integer(Map.get(params, "limit", "10"))

    suggestions =
      case index do
        nil -> get_multi_index_suggestions(query, limit)
        index_name -> get_index_suggestions(index_name, query, limit)
      end

    response = %{
      query: query,
      suggestions: suggestions,
      meta: %{
        count: length(suggestions),
        index: index
      }
    }

    conn
    |> put_status(:ok)
    |> json(response)
  end

  @doc """
  Search for agent-specific content.

  ## Parameters
  - agent_id: specific agent to search for
  - q: search query within agent content
  - type: filter by event type (optional)
  - since: timestamp filter for recent content

  ## Example
  GET /api/search/agents/demo_agent?q=fibonacci&type=task_completion&since=2024-01-15T10:00:00Z
  """
  def search_agent(conn, %{"agent_id" => agent_id} = params) do
    query = Map.get(params, "q", "")

    filters =
      %{
        "agent_id" => agent_id
      }
      |> add_optional_filter("type", params)
      |> add_timestamp_filter("since", params)

    search_opts = %{
      filters: filters,
      limit: String.to_integer(Map.get(params, "limit", "20")),
      offset: String.to_integer(Map.get(params, "offset", "0"))
    }

    case IndexManager.search("agents", query, search_opts) do
      {:ok, results} ->
        response = %{
          query: query,
          agent_id: agent_id,
          hits: results.hits,
          meta: results |> Map.take([:estimated_total_hits, :processing_time_ms, :limit, :offset])
        }

        conn
        |> put_status(:ok)
        |> json(response)

      {:error, reason} ->
        conn
        |> put_status(:bad_request)
        |> json(%{
          error: "agent_search_failed",
          agent_id: agent_id,
          reason: inspect(reason)
        })
    end
  end

  @doc """
  Search for LLM content and responses.

  ## Parameters
  - q: search query in LLM content
  - model: filter by specific LLM model
  - type: filter by content type (prompt, response, completion)
  - min_tokens, max_tokens: token count filters

  ## Example
  GET /api/search/llm?q=calculation&model=claude-3&type=response&min_tokens=100
  """
  def search_llm(conn, params) do
    query = Map.get(params, "q", "")

    filters =
      %{}
      |> add_optional_filter("model", params)
      |> add_optional_filter("type", params)
      |> add_range_filter("tokens", params, "min_tokens", "max_tokens")

    search_opts = %{
      filters: filters,
      limit: String.to_integer(Map.get(params, "limit", "20")),
      offset: String.to_integer(Map.get(params, "offset", "0")),
      facets: ["model", "type", "source"]
    }

    case IndexManager.search("llm_content", query, search_opts) do
      {:ok, results} ->
        response = %{
          query: query,
          hits: results.hits,
          meta:
            results |> Map.take([:estimated_total_hits, :processing_time_ms, :limit, :offset]),
          facets: results.facet_distribution || %{}
        }

        conn
        |> put_status(:ok)
        |> json(response)

      {:error, reason} ->
        conn
        |> put_status(:bad_request)
        |> json(%{
          error: "llm_search_failed",
          reason: inspect(reason)
        })
    end
  end

  @doc """
  Get search statistics and index health.

  ## Example
  GET /api/search/stats
  """
  def stats(conn, _params) do
    indexes = ["agents", "societies", "llm_content", "messages", "system_logs"]

    stats =
      Enum.map(indexes, fn index ->
        case IndexManager.index_stats(index) do
          {:ok, index_stats} ->
            %{
              index: index,
              documents: index_stats.number_of_documents,
              is_indexing: index_stats.is_indexing,
              field_distribution: index_stats.field_distribution,
              last_updated: index_stats.updated_at
            }

          {:error, _reason} ->
            %{
              index: index,
              status: "unavailable"
            }
        end
      end)

    response = %{
      search_service: %{
        status: "operational",
        indexes: stats,
        total_documents: Enum.sum(Enum.map(stats, &Map.get(&1, :documents, 0))),
        last_checked: DateTime.utc_now()
      }
    }

    conn
    |> put_status(:ok)
    |> json(response)
  end

  # Private helper functions

  defp parse_indexes(nil), do: ["agents", "societies", "llm_content", "messages"]

  defp parse_indexes(indexes_param) do
    indexes_param
    |> String.split(",")
    |> Enum.map(&String.trim/1)
    |> Enum.filter(&(&1 != ""))
  end

  defp build_search_options(params) do
    %{}
    |> add_limit_offset(params)
    |> add_filters(params)
    |> add_facets(params)
  end

  defp add_limit_offset(opts, params) do
    opts
    |> Map.put(:limit, String.to_integer(Map.get(params, "limit", "20")))
    |> Map.put(:offset, String.to_integer(Map.get(params, "offset", "0")))
  end

  defp add_filters(opts, params) do
    case Map.get(params, "filters") do
      nil ->
        opts

      filters_json ->
        case Jason.decode(filters_json) do
          {:ok, filters} -> Map.put(opts, :filters, filters)
          {:error, _} -> opts
        end
    end
  end

  defp add_facets(opts, params) do
    case Map.get(params, "facets") do
      nil ->
        opts

      facets_param ->
        facets = String.split(facets_param, ",") |> Enum.map(&String.trim/1)
        Map.put(opts, :facets, facets)
    end
  end

  defp perform_multi_search(query, indexes, opts) do
    queries =
      Enum.map(indexes, fn index ->
        %{
          index: index,
          query: query,
          opts: opts
        }
      end)

    IndexManager.multi_search(queries)
  end

  defp calculate_total_time(results) when is_list(results) do
    results
    |> Enum.map(&Map.get(&1, :processing_time_ms, 0))
    |> Enum.sum()
  end

  defp calculate_total_time(_), do: 0

  defp get_multi_index_suggestions(query, limit) do
    # Mock suggestions across all indexes
    [
      %{text: "#{query} in agents", type: "agent_content", score: 0.95},
      %{text: "#{query} calculation", type: "llm_content", score: 0.90},
      %{text: "#{query} results", type: "general", score: 0.85}
    ]
    |> Enum.take(limit)
  end

  defp get_index_suggestions(index, query, limit) do
    # Mock index-specific suggestions
    suggestions =
      case index do
        "agents" ->
          ["#{query} agent", "#{query} task", "#{query} event"]

        "llm_content" ->
          ["#{query} response", "#{query} prompt", "#{query} completion"]

        _ ->
          ["#{query} search", "#{query} content"]
      end

    suggestions
    |> Enum.with_index()
    |> Enum.map(fn {text, idx} ->
      %{text: text, score: 1.0 - idx * 0.1}
    end)
    |> Enum.take(limit)
  end

  defp add_optional_filter(filters, key, params) do
    case Map.get(params, key) do
      nil -> filters
      value -> Map.put(filters, key, value)
    end
  end

  defp add_timestamp_filter(filters, key, params) do
    case Map.get(params, key) do
      nil ->
        filters

      timestamp_str ->
        case DateTime.from_iso8601(timestamp_str) do
          {:ok, datetime, _} ->
            Map.put(filters, "timestamp >= ", DateTime.to_unix(datetime))

          {:error, _} ->
            filters
        end
    end
  end

  defp add_range_filter(filters, key, params, min_key, max_key) do
    min_val = Map.get(params, min_key)
    max_val = Map.get(params, max_key)

    filters =
      if min_val do
        Map.put(filters, "#{key} >= ", String.to_integer(min_val))
      else
        filters
      end

    if max_val do
      Map.put(filters, "#{key} <= ", String.to_integer(max_val))
    else
      filters
    end
  end
end
