defmodule Sig.OSINT.Coordinator do
  @moduledoc """
  Coordinates searches across multiple OSINT data sources.

  This module orchestrates searches across different data providers, handling:

  - Parallel execution of searches
  - Timeout management
  - Error handling and recovery
  - Result normalization and deduplication
  - Flexible search strategies

  The Coordinator is the central component that connects the UI layer with the
  various data providers, ensuring efficient and fault-tolerant data collection.

  ## Search Strategies

  The Coordinator supports multiple search strategies:

  - `:all` - Search all sources and combine results (default)
  - `:any` - Search all sources but return as soon as any source returns results
  - `:primary_first` - Try primary sources first, fall back to secondary if needed
  - `:prioritized` - Search sources in order of priority

  ## Timeout Handling

  Searches can be configured with timeouts at both the global and per-provider level.
  If a provider times out, the Coordinator will continue with other providers and
  include partial results in the response.

  ## Bulk Searching

  The Coordinator provides efficient bulk search capabilities for processing multiple
  queries in a single operation, with built-in rate limiting and batching.
  """

  require Logger
  alias Sig.CallerBoundTask
  alias Sig.OSINT.Providers

  @typedoc "Search query string or structured query map"
  @type query :: String.t() | map()

  @typedoc "Search options"
  @type search_options :: [
          strategy: :all | :any | :primary_first | :prioritized,
          timeout: non_neg_integer() | :infinity,
          providers: [atom()],
          provider_timeouts: %{atom() => non_neg_integer()},
          max_results_per_provider: non_neg_integer() | :infinity,
          normalize_results: boolean(),
          deduplicate: boolean(),
          include_metadata: boolean(),
          search_type: :entity | :document | :relationship | :all,
          telemetry_span: reference() | nil
        ]

  @typedoc "Search result"
  @type search_result :: %{
          query: query(),
          results: [map()],
          metadata: map(),
          providers: %{atom() => provider_result()}
        }

  @typedoc "Provider-specific search result"
  @type provider_result :: %{
          status: :ok | :error | :timeout,
          results: [map()],
          count: non_neg_integer(),
          execution_time_ms: non_neg_integer(),
          error: any() | nil
        }

  @default_options [
    strategy: :all,
    timeout: 30_000,
    providers: :all,
    provider_timeouts: %{},
    max_results_per_provider: 100,
    normalize_results: true,
    deduplicate: true,
    include_metadata: true,
    search_type: :all,
    telemetry_span: nil
  ]

  @doc """
  Performs an enhanced search with semantic capabilities across multiple data sources.

  This function extends the regular search functionality with semantic search capabilities,
  including vector similarity search, hybrid search combining text and semantic results,
  and intelligent query routing based on search intent.

  ## Parameters

  - `query`: The search query (string or structured map)
  - `providers`: List of provider modules to search, or `:all` for all available providers
  - `opts`: Optional keyword list of search options

  ## Options

  All standard search options plus:
  - `:search_type`: `:traditional`, `:semantic`, or `:hybrid` (default: `:traditional`)
  - `:semantic_weight`: Weight for semantic results in hybrid search (default: `0.7`)
  - `:text_weight`: Weight for text results in hybrid search (default: `0.3`)
  - `:fusion_strategy`: Strategy for combining results (`:weighted`, `:rrf`, `:linear_combination`, default: `:weighted`)
  - `:similarity_threshold`: Minimum similarity score for semantic results (default: `0.7`)
  - `:embedding_model`: Embedding model to use (default: `"sentence-transformers/all-MiniLM-L12-v2"`)

  ## Returns

  - `{:ok, enhanced_search_result}` on success with additional semantic metadata
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Coordinator.enhanced_search("technology company", [:ares], search_type: :semantic)
      {:ok, %{
        query: "technology company",
        search_type: :semantic,
        results: [...],
        semantic_metadata: %{...},
        confidence_scores: %{...}
      }}
  """
  def enhanced_search(query, providers, opts \\ []) do
    Logger.info(
      "Performing enhanced search: #{inspect(query)} with providers: #{inspect(providers)}"
    )

    # Determine search strategy
    search_type = Keyword.get(opts, :search_type, :traditional)

    case search_type do
      :semantic ->
        semantic_search(query, providers, opts)

      :hybrid ->
        hybrid_search(query, providers, opts)

      :traditional ->
        traditional_search(query, providers, opts)

      _ ->
        Logger.warning("Unknown search type #{search_type}, falling back to traditional search")
        traditional_search(query, providers, opts)
    end
  end

  # `:search_type` here names the enhanced search mode, while `search/2` reads the same key as
  # the data type to search (`:entity`, `:document`, ...), so it is not passed on.
  defp traditional_search(query, providers, opts) do
    search(query, opts |> Keyword.delete(:search_type) |> Keyword.put(:providers, providers))
  end

  @doc """
  Performs a synchronous search across multiple data sources.

  This function searches across available data providers based on the given query
  and options, returning when all providers have completed or timed out.

  ## Parameters

  - `query`: The search query (string or structured map)
  - `opts`: Optional keyword list of search options

  ## Options

  - `:strategy`: Search strategy (`:all`, `:any`, `:primary_first`, `:prioritized`, default: `:all`)
  - `:timeout`: Overall search timeout in milliseconds (default: `30_000`)
  - `:providers`: List of provider modules to search, or `:all` for every provider with a
    live data source (default: `:all`); a provider whose metadata says `live: false` is
    searched only when named
  - `:provider_timeouts`: Map of provider-specific timeouts (default: `%{}`)
  - `:max_results_per_provider`: Maximum number of results per provider (default: `100`)
  - `:normalize_results`: Whether to normalize results across providers (default: `true`)
  - `:deduplicate`: Whether to deduplicate results (default: `true`)
  - `:include_metadata`: Whether to include metadata in results (default: `true`)
  - `:search_type`: Type of search to perform (`:entity`, `:document`, `:relationship`, `:all`, default: `:all`)

  ## Metadata

  `metadata` always carries `:timestamp`, `:execution_time_ms` and `:total_results`. With
  `include_metadata: true` it also carries `:total_execution_time_ms`, `:provider_count`,
  `:providers_contacted`, `:providers_successful`, `:providers_failed`, `:strategy`,
  `:search_type`, `:normalized` and `:deduplicated`.

  ## Returns

  - `{:ok, search_result}` on success
  - `{:error, reason}` on failure, including a query that is neither a string nor a map

  ## Examples

      iex> Sig.OSINT.Coordinator.search("12345678")
      {:ok, %{
        query: "12345678",
        results: [...],
        metadata: %{...},
        providers: %{...}
      }}

      iex> Sig.OSINT.Coordinator.search("12345678", strategy: :any, timeout: 5_000)
      {:ok, %{
        query: "12345678",
        results: [...],
        metadata: %{...},
        providers: %{...}
      }}
  """
  @spec search(query(), search_options()) :: {:ok, search_result()} | {:error, any()}
  def search(query, opts \\ [])

  def search(query, opts) when is_binary(query) or is_map(query) do
    Logger.info("Performing search: #{inspect(query)}")

    # Merge default options with provided options
    options = Keyword.merge(@default_options, opts)

    # Start telemetry span if not provided
    span_context = start_telemetry_span(options[:telemetry_span], query)

    try do
      # Get available providers based on options
      available_providers = get_available_providers(options[:providers], options[:search_type])

      # Execute search based on strategy
      start_time = System.monotonic_time(:millisecond)
      result = execute_search_strategy(query, available_providers, options)
      end_time = System.monotonic_time(:millisecond)

      execution_time = end_time - start_time

      # Build result map
      search_result = %{
        query: query,
        results: normalize_and_deduplicate_results(result, options),
        metadata: build_metadata(result, execution_time, options),
        providers: result
      }

      # Store search results if needed
      if options[:strategy] != :any do
        # Only store complete results from all providers
        Task.start(fn -> store_search_results(search_result) end)
      end

      {:ok, search_result}
    rescue
      error ->
        Logger.error("Search failed: #{inspect(error)}")
        {:error, "Search failed: #{inspect(error)}"}
    after
      # End telemetry span
      end_telemetry_span(span_context, query, options)
    end
  end

  def search(query, _opts) do
    {:error, "Invalid query: expected a string or a map, got #{inspect(query)}"}
  end

  @doc """
  Performs bulk searches across multiple data sources.

  This function efficiently processes multiple queries at once, using batching
  and parallel execution for optimal performance.

  ## Parameters

  - `queries`: List of search queries (strings or structured maps)
  - `opts`: Optional keyword list of search options (same as `search/2`, plus):
    - `:batch_size`: Number of queries to process in a single batch (default: `10`)
    - `:max_concurrency`: Maximum number of concurrent searches (default: `5`)

  ## Returns

  - `{:ok, results}` where `results` is a list of search results in the same order as the queries
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Coordinator.bulk_search(["12345678", "87654321"])
      {:ok, [
        %{query: "12345678", results: [...], metadata: %{...}, providers: %{...}},
        %{query: "87654321", results: [...], metadata: %{...}, providers: %{...}}
      ]}
  """
  @spec bulk_search([query()], Keyword.t()) :: {:ok, [search_result()]} | {:error, any()}
  def bulk_search(queries, opts \\ []) do
    Logger.info("Performing bulk search for #{length(queries)} queries")

    # Extract bulk-specific options
    batch_size = Keyword.get(opts, :batch_size, 10)
    max_concurrency = Keyword.get(opts, :max_concurrency, 5)

    # Remove bulk-specific options from the options passed to search
    search_opts = Keyword.drop(opts, [:batch_size, :max_concurrency])

    try do
      # Process queries in batches
      results =
        queries
        |> Enum.chunk_every(batch_size)
        |> Task.async_stream(
          fn batch -> process_batch(batch, search_opts) end,
          max_concurrency: max_concurrency,
          timeout: :infinity
        )
        |> Enum.flat_map(fn {:ok, batch_results} -> batch_results end)

      # Ensure results are in the same order as queries
      ordered_results =
        Enum.map(queries, fn query ->
          Enum.find(results, fn result -> result.query == query end)
        end)

      {:ok, ordered_results}
    rescue
      error ->
        Logger.error("Bulk search failed: #{inspect(error)}")
        {:error, "Bulk search failed: #{inspect(error)}"}
    end
  end

  # Private Functions

  # Process a batch of queries
  defp process_batch(queries, opts) do
    queries
    |> Task.async_stream(
      fn query ->
        case search(query, opts) do
          {:ok, result} ->
            result

          {:error, reason} ->
            %{
              query: query,
              results: [],
              metadata: %{error: reason, timestamp: DateTime.utc_now()},
              providers: %{}
            }
        end
      end,
      timeout: :infinity
    )
    |> Enum.map(fn {:ok, result} -> result end)
  end

  # Get available providers based on options
  # :all means every provider with a live data source; named providers are used as given
  defp get_available_providers(:all, search_type) do
    Providers.live_providers()
    |> filter_providers_by_search_type(search_type)
  end

  defp get_available_providers(provider_list, search_type) when is_list(provider_list) do
    provider_list
    |> Enum.filter(fn provider -> Providers.provider_exists?(provider) end)
    |> filter_providers_by_search_type(search_type)
  end

  # Filter providers by search type
  defp filter_providers_by_search_type(providers, :all), do: providers

  defp filter_providers_by_search_type(providers, search_type) do
    Enum.filter(providers, fn provider ->
      Providers.supports_search_type?(provider, search_type)
    end)
  end

  # Execute search based on strategy
  defp execute_search_strategy(query, providers, options) do
    case options[:strategy] do
      :all -> search_all_strategy(query, providers, options)
      :any -> search_any_strategy(query, providers, options)
      :primary_first -> search_primary_first_strategy(query, providers, options)
      :prioritized -> search_prioritized_strategy(query, providers, options)
      # Default to all
      _ -> search_all_strategy(query, providers, options)
    end
  end

  # All strategy: search all providers and combine results
  defp search_all_strategy(query, providers, options) do
    query
    |> provider_stream(providers, options, timeout: options[:timeout])
    |> Map.new(&provider_outcome/1)
  end

  # Any strategy: search all providers but return as soon as any source returns results.
  # Providers still running at that point are stopped and reported as timed out.
  defp search_any_strategy(query, providers, options) do
    global_timeout = options[:timeout]

    results =
      query
      |> provider_stream(providers, options, timeout: global_timeout)
      |> Enum.reduce_while(%{}, fn
        {:ok, {provider, provider_result}}, acc ->
          acc = Map.put(acc, provider, provider_result)

          if provider_result.status == :ok and provider_result.count > 0,
            do: {:halt, acc},
            else: {:cont, acc}

        {:exit, _} = exit, acc ->
          {provider, provider_result} = provider_outcome(exit)
          {:cont, Map.put(acc, provider, provider_result)}
      end)

    Enum.reduce(providers, results, fn provider, acc ->
      Map.put_new(acc, provider, timeout_result())
    end)
  end

  # Primary first strategy: try primary sources first, fall back to secondary if needed
  defp search_primary_first_strategy(query, providers, options) do
    global_timeout = options[:timeout]

    # Split providers into primary and secondary
    {primary, secondary} = split_providers_by_priority(providers)

    # Search primary providers first
    primary_results = search_all_strategy(query, primary, options)

    # Check if we got any results
    total_results = count_total_results(primary_results)

    if total_results > 0 do
      # If we have results, return them
      primary_results
    else
      # Otherwise, search secondary providers
      secondary_timeout = max(0, global_timeout - elapsed_time(options))
      secondary_options = Keyword.put(options, :timeout, secondary_timeout)

      # Get secondary results
      secondary_results = search_all_strategy(query, secondary, secondary_options)

      # Combine primary and secondary results
      Map.merge(primary_results, secondary_results)
    end
  end

  # Prioritized strategy: search sources in order of priority
  defp search_prioritized_strategy(query, providers, options) do
    global_timeout = options[:timeout]
    start_time = System.monotonic_time(:millisecond)

    # Sort providers by priority
    sorted_providers = sort_providers_by_priority(providers)

    # Search providers sequentially
    Enum.reduce_while(sorted_providers, %{}, fn provider, results ->
      # Check if we've exceeded the global timeout
      if System.monotonic_time(:millisecond) - start_time > global_timeout do
        {:halt, results}
      else
        # Calculate remaining timeout
        remaining_timeout = global_timeout - (System.monotonic_time(:millisecond) - start_time)

        # Get provider-specific timeout or remaining timeout
        timeout =
          min(
            Map.get(options[:provider_timeouts], provider, remaining_timeout),
            remaining_timeout
          )

        # Execute search for this provider, isolated from the caller
        [outcome] = Enum.to_list(provider_stream(query, [provider], options, timeout: timeout))
        {provider, provider_result} = provider_outcome(outcome)

        # Add result to map
        {:cont, Map.put(results, provider, provider_result)}
      end
    end)
  end

  # Run `execute_provider_search/4` for every provider in its own task. The tasks are not
  # linked to the caller, which is often a LiveView, a controller or the
  # `Sig.OSINT.AgentIntegration` GenServer: a provider that raises or exits becomes
  # `{:exit, {provider, reason}}` instead of taking the caller down. A task is killed when
  # the stream halts, when it outlives `:timeout` and when the caller dies
  # (`Sig.CallerBoundTask`), so no provider search outlives the search that started it.
  defp provider_stream(query, providers, options, stream_opts) do
    CallerBoundTask.async_stream(
      providers,
      fn provider ->
        timeout = Map.get(options[:provider_timeouts], provider, stream_opts[:timeout])
        execute_provider_search(provider, query, min(timeout, stream_opts[:timeout]), options)
      end,
      ordered: false,
      max_concurrency: max(length(providers), 1),
      timeout: stream_opts[:timeout],
      on_timeout: :kill_task,
      zip_input_on_exit: true
    )
  end

  # Turn one element of `provider_stream/4` into `{provider, provider_result}`
  defp provider_outcome({:ok, {provider, provider_result}}), do: {provider, provider_result}
  defp provider_outcome({:exit, {provider, :timeout}}), do: {provider, timeout_result()}

  defp provider_outcome({:exit, {provider, reason}}),
    do: {provider, error_result("Provider crashed: #{crash_reason(reason)}")}

  defp crash_reason({exception, stacktrace}) when is_exception(exception) and is_list(stacktrace),
    do: Exception.format_banner(:error, exception)

  defp crash_reason(reason), do: inspect(reason)

  # Execute search for a specific provider. It runs inside a `provider_stream/4` task; the
  # provider call gets a task of its own, linked to that one, so that the per-provider
  # timeout can stop it. A provider that crashes takes only that stream task with it, and a
  # stream task that is killed takes its provider call with it.
  defp execute_provider_search(provider, query, timeout, options) do
    Logger.debug("Searching provider #{inspect(provider)} with timeout #{timeout}ms")

    start_time = System.monotonic_time(:millisecond)

    # Start the provider search
    task =
      Task.async(fn ->
        Providers.search(provider, query,
          max_results: options[:max_results_per_provider],
          search_type: options[:search_type]
        )
      end)

    # Wait for result with timeout
    result =
      case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
        {:ok, {:ok, results}} ->
          results = limit_results(results, options[:max_results_per_provider])

          %{
            status: :ok,
            results: results,
            count: length(results),
            execution_time_ms: System.monotonic_time(:millisecond) - start_time,
            error: nil
          }

        {:ok, {:error, reason}} ->
          %{
            status: :error,
            results: [],
            count: 0,
            execution_time_ms: System.monotonic_time(:millisecond) - start_time,
            error: reason
          }

        nil ->
          # Timeout
          %{
            status: :timeout,
            results: [],
            count: 0,
            execution_time_ms: timeout,
            error: "Provider search timed out after #{timeout}ms"
          }
      end

    {provider, result}
  end

  # Keep at most `max` results from one provider (`:infinity` keeps them all)
  defp limit_results(results, max) when is_integer(max), do: Enum.take(results, max)
  defp limit_results(results, _max), do: results

  # Build the search metadata; `include_metadata: false` keeps only the basic fields
  defp build_metadata(provider_results, execution_time, options) do
    total_results =
      Enum.reduce(provider_results, 0, fn {_, provider_result}, acc ->
        acc + provider_result.count
      end)

    basic = %{
      timestamp: DateTime.utc_now(),
      execution_time_ms: execution_time,
      total_results: total_results
    }

    if options[:include_metadata] do
      successful =
        Enum.count(provider_results, fn {_, provider_result} -> provider_result.status == :ok end)

      Map.merge(basic, %{
        total_execution_time_ms: execution_time,
        provider_count: map_size(provider_results),
        providers_contacted: map_size(provider_results),
        providers_successful: successful,
        providers_failed: map_size(provider_results) - successful,
        strategy: options[:strategy],
        search_type: options[:search_type],
        normalized: options[:normalize_results] == true,
        deduplicated: options[:deduplicate] == true
      })
    else
      basic
    end
  end

  # Create an error result
  defp error_result(reason) do
    %{
      status: :error,
      results: [],
      count: 0,
      execution_time_ms: 0,
      error: reason
    }
  end

  # Create a timeout result
  defp timeout_result do
    %{
      status: :timeout,
      results: [],
      count: 0,
      execution_time_ms: 0,
      error: "Search timed out"
    }
  end

  # Split providers into primary and secondary based on priority
  defp split_providers_by_priority(providers) do
    Enum.split_with(providers, &Providers.is_primary?/1)
  end

  # Sort providers by priority
  defp sort_providers_by_priority(providers) do
    Enum.sort_by(providers, &Providers.get_priority/1, :desc)
  end

  # Count total results across all providers
  defp count_total_results(results) do
    Enum.reduce(results, 0, fn {_provider, result}, acc ->
      acc + result.count
    end)
  end

  # Calculate elapsed time since search start
  defp elapsed_time(options) do
    if options[:start_time] do
      System.monotonic_time(:millisecond) - options[:start_time]
    else
      0
    end
  end

  # Normalize and deduplicate results
  defp normalize_and_deduplicate_results(provider_results, options) do
    # Collect all results
    all_results =
      provider_results
      |> Enum.flat_map(fn {provider, result} ->
        # Add provider info to each result
        Enum.map(result.results, fn item ->
          Map.put(item, :__provider__, provider)
        end)
      end)

    # Normalize results if requested
    normalized_results =
      if options[:normalize_results] do
        Enum.map(all_results, &normalize_result/1)
      else
        all_results
      end

    # Deduplicate results if requested
    if options[:deduplicate] do
      deduplicate_results(normalized_results)
    else
      normalized_results
    end
  end

  # Normalize a single result
  defp normalize_result(result) do
    # In a real implementation, this would apply standardized field names
    # and formats across different provider result structures
    result
  end

  # Deduplicate results
  defp deduplicate_results(results) do
    # In a real implementation, this would use more sophisticated
    # deduplication based on entity IDs, similarity, etc.
    Enum.uniq_by(results, fn result ->
      Map.get(result, :id) || Map.get(result, :ico) || result
    end)
  end

  # Start telemetry span: emits [:sig, :osint, :search, :start] and returns the span context
  defp start_telemetry_span(nil, query) do
    start_time = System.monotonic_time()

    :telemetry.execute(
      [:sig, :osint, :search, :start],
      %{system_time: System.system_time(), monotonic_time: start_time},
      %{query: query}
    )

    %{start_time: start_time}
  end

  defp start_telemetry_span(span_ctx, _query) do
    # Use provided span
    span_ctx
  end

  # End telemetry span: emits [:sig, :osint, :search, :stop]
  defp end_telemetry_span(%{start_time: start_time}, query, options) do
    :telemetry.execute(
      [:sig, :osint, :search, :stop],
      %{duration: System.monotonic_time() - start_time},
      %{query: query, options: options}
    )
  end

  defp end_telemetry_span(span_ctx, query, options) do
    :telemetry.execute(
      [:sig, :osint, :search, :stop],
      %{monotonic_time: System.monotonic_time()},
      %{query: query, options: options, telemetry_span: span_ctx}
    )
  end

  # Store search results for later retrieval
  defp store_search_results(search_result) do
    # In a real implementation, this would store results in a database
    # for historical reference and analytics
    Logger.debug("Storing search results for query: #{inspect(search_result.query)}")

    # Here we would call the storage module
    # Storage.store_search_results(search_result)
    :ok
  end

  # Performs semantic search using vector similarity
  defp semantic_search(query, providers, opts) do
    Logger.info("Performing semantic search for: #{inspect(query)}")

    # Generate embedding for query (the local generator cannot fail)
    {:ok, embedding} = generate_query_embedding(query, opts)
    perform_semantic_search_with_embedding(query, embedding, providers, opts)
  end

  # Performs hybrid search combining text and semantic similarity
  defp hybrid_search(query, providers, opts) do
    Logger.info("Performing hybrid search for: #{inspect(query)}")

    # Generate embedding for query (the local generator cannot fail)
    {:ok, embedding} = generate_query_embedding(query, opts)
    perform_hybrid_search_with_embedding(query, embedding, providers, opts)
  end

  # Perform semantic search with generated embedding
  defp perform_semantic_search_with_embedding(query, embedding, providers, opts) do
    semantic_opts =
      opts
      |> Keyword.put(:limit, Keyword.get(opts, :limit, 20))
      |> Keyword.put(:similarity_threshold, Keyword.get(opts, :similarity_threshold, 0.7))

    # Use MeiliSearch for semantic search
    case Sig.OSINT.Storage.MeiliSearch.semantic_search(embedding, semantic_opts) do
      {:ok, results} ->
        # Enrich with provider data
        enriched_results = enrich_with_provider_data(results, providers, opts)

        # Build semantic search result
        search_result = %{
          query: query,
          search_type: :semantic,
          results: enriched_results,
          semantic_metadata: %{
            embedding_model:
              Keyword.get(opts, :embedding_model, "sentence-transformers/all-MiniLM-L12-v2"),
            similarity_threshold: Keyword.get(opts, :similarity_threshold, 0.7),
            embedding_dimensions: length(embedding),
            total_results: length(enriched_results)
          },
          metadata: %{
            # Will be calculated by caller
            execution_time_ms: 0,
            provider_count: length(List.wrap(providers)),
            timestamp: DateTime.utc_now()
          },
          # Will be populated by enrich_with_provider_data
          providers: %{}
        }

        {:ok, search_result}

      {:error, reason} ->
        Logger.error("Semantic search failed: #{inspect(reason)}")
        {:error, "Semantic search failed: #{inspect(reason)}"}
    end
  end

  # Perform hybrid search with generated embedding
  defp perform_hybrid_search_with_embedding(query, embedding, providers, opts) do
    hybrid_opts =
      opts
      |> Keyword.put(:limit, Keyword.get(opts, :limit, 20))
      |> Keyword.put(:semantic_weight, Keyword.get(opts, :semantic_weight, 0.7))
      |> Keyword.put(:text_weight, Keyword.get(opts, :text_weight, 0.3))
      |> Keyword.put(:fusion_strategy, Keyword.get(opts, :fusion_strategy, :weighted))

    # Use MeiliSearch for hybrid search
    case Sig.OSINT.Storage.MeiliSearch.hybrid_search(query, embedding, hybrid_opts) do
      {:ok, results} ->
        # Enrich with provider data
        enriched_results = enrich_with_provider_data(results, providers, opts)

        # Build hybrid search result
        search_result = %{
          query: query,
          search_type: :hybrid,
          results: enriched_results,
          semantic_metadata: %{
            embedding_model:
              Keyword.get(opts, :embedding_model, "sentence-transformers/all-MiniLM-L12-v2"),
            semantic_weight: Keyword.get(opts, :semantic_weight, 0.7),
            text_weight: Keyword.get(opts, :text_weight, 0.3),
            fusion_strategy: Keyword.get(opts, :fusion_strategy, :weighted),
            embedding_dimensions: length(embedding),
            total_results: length(enriched_results)
          },
          metadata: %{
            # Will be calculated by caller
            execution_time_ms: 0,
            provider_count: length(List.wrap(providers)),
            timestamp: DateTime.utc_now()
          },
          # Will be populated by enrich_with_provider_data
          providers: %{}
        }

        {:ok, search_result}

      {:error, reason} ->
        Logger.error("Hybrid search failed: #{inspect(reason)}")
        {:error, "Hybrid search failed: #{inspect(reason)}"}
    end
  end

  # Generate embedding for query (placeholder for future embedding service)
  defp generate_query_embedding(query, opts) do
    # For now, generate a mock embedding vector
    # In a real implementation, this would use Rust NIFs or an external embedding service
    embedding_model =
      Keyword.get(opts, :embedding_model, "sentence-transformers/all-MiniLM-L12-v2")

    Logger.debug("Generating embedding for query using model: #{embedding_model}")

    # Mock embedding generation based on query content
    # In real implementation, this would call the embedding service
    embedding =
      query
      |> String.codepoints()
      |> Enum.take(768)
      |> Enum.with_index()
      |> Enum.map(fn {char, index} ->
        # Generate deterministic but query-specific embedding
        base_value = :crypto.hash(:md5, char) |> :binary.decode_unsigned()
        normalized_value = (base_value + index) / 1_000_000_000_000
        min(1.0, normalized_value)
      end)
      # At most 768 values were taken above: pad to exactly 768 dimensions
      |> then(fn partial -> partial ++ List.duplicate(0.0, 768 - length(partial)) end)

    {:ok, embedding}
  end

  # Enrich semantic search results with provider data
  defp enrich_with_provider_data(results, providers, _opts) do
    # In a real implementation, this would cross-reference semantic search results
    # with specific provider data to add context and additional metadata

    Logger.debug("Enriching #{length(results)} semantic results with provider data")

    # Keep the results of the requested providers. Providers match by name: a stored entity
    # names its provider as a string ("ares"), a caller as an atom (:ares). `:all` keeps
    # every result, and so does an entity that names no provider.
    requested = providers |> List.wrap() |> MapSet.new(&to_string/1)

    results
    |> Enum.filter(fn result ->
      case Map.get(result.entity, :provider) do
        nil ->
          true

        provider ->
          MapSet.member?(requested, "all") or MapSet.member?(requested, to_string(provider))
      end
    end)
    |> Enum.map(fn result ->
      # Add enrichment metadata
      result
      |> Map.put(:enriched_at, DateTime.utc_now())
      |> Map.put(:enrichment_version, "1.0")
      |> Map.update(:entity, %{}, fn entity ->
        entity
        |> Map.put(:semantic_match, true)
        |> Map.put(:search_context, "enhanced_coordinator")
      end)
    end)
  end
end
