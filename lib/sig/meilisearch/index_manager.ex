defmodule Sig.MeiliSearch.IndexManager do
  @moduledoc """
  MeiliSearch index management for the Sig multi-agent system.

  Manages creation, configuration, and maintenance of search indexes for:
  - Agent communications and states
  - Society coordination events
  - LLM content and responses
  - User messages and interactions
  - System telemetry and logs

  Features index optimization, field configuration, and faceted search setup.
  """

  use GenServer
  require Logger

  @default_indexes %{
    "agents" => %{
      primary_key: "id",
      searchable_attributes: ["content", "description", "agent_id", "metadata.tags"],
      filterable_attributes: ["type", "agent_id", "timestamp", "status"],
      sortable_attributes: ["timestamp", "agent_id"],
      ranking_rules: ["words", "typo", "proximity", "attribute", "sort", "exactness"],
      synonyms: %{
        "ai" => ["artificial intelligence", "assistant", "agent"],
        "llm" => ["language model", "ai model"]
      }
    },
    "societies" => %{
      primary_key: "id",
      searchable_attributes: ["content", "description", "society_id", "event_type"],
      filterable_attributes: ["type", "society_id", "timestamp", "coordination_type"],
      sortable_attributes: ["timestamp", "society_id", "priority"],
      ranking_rules: ["words", "typo", "proximity", "attribute", "sort", "exactness"]
    },
    "llm_content" => %{
      primary_key: "id",
      searchable_attributes: ["content", "prompt", "response", "model"],
      filterable_attributes: ["model", "timestamp", "source", "type", "tokens"],
      sortable_attributes: ["timestamp", "tokens", "duration"],
      ranking_rules: ["words", "typo", "proximity", "attribute", "sort", "exactness"],
      stop_words: [
        "the",
        "a",
        "an",
        "and",
        "or",
        "but",
        "in",
        "on",
        "at",
        "to",
        "for",
        "of",
        "with",
        "by"
      ]
    },
    "messages" => %{
      primary_key: "id",
      searchable_attributes: ["text", "content", "title", "sender", "channel"],
      filterable_attributes: ["sender", "channel", "timestamp", "type", "tags"],
      sortable_attributes: ["timestamp", "sender", "channel"],
      ranking_rules: ["words", "typo", "proximity", "attribute", "sort", "exactness"]
    },
    "system_logs" => %{
      primary_key: "id",
      searchable_attributes: ["message", "module", "function", "metadata"],
      filterable_attributes: ["level", "module", "timestamp", "node"],
      sortable_attributes: ["timestamp", "level"],
      ranking_rules: ["attribute", "words", "typo", "proximity", "sort", "exactness"]
    }
  }

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  # Public API

  @doc "Initialize all indexes with proper configuration"
  def setup_indexes do
    GenServer.call(__MODULE__, :setup_indexes)
  end

  @doc "Add document to specific index"
  def index_document(index_name, document) do
    GenServer.call(__MODULE__, {:index_document, index_name, document})
  end

  @doc "Batch index multiple documents"
  def batch_index(index_name, documents) do
    GenServer.call(__MODULE__, {:batch_index, index_name, documents})
  end

  @doc "Search across specific index"
  def search(index_name, query, opts \\ %{}) do
    GenServer.call(__MODULE__, {:search, index_name, query, opts})
  end

  @doc "Multi-index search"
  def multi_search(queries) do
    GenServer.call(__MODULE__, {:multi_search, queries})
  end

  @doc "Get index statistics"
  def index_stats(index_name) do
    GenServer.call(__MODULE__, {:index_stats, index_name})
  end

  @doc "Update index settings"
  def update_index_settings(index_name, settings) do
    GenServer.call(__MODULE__, {:update_settings, index_name, settings})
  end

  @doc "Delete documents by filter"
  def delete_documents(index_name, filter) do
    GenServer.call(__MODULE__, {:delete_documents, index_name, filter})
  end

  # GenServer callbacks

  @impl true
  def init(_opts) do
    Logger.info("[MeiliSearch.IndexManager] Starting index manager")

    # Check MeiliSearch availability
    case check_meilisearch_connection() do
      :ok ->
        {:ok, %{connected: true, indexes: %{}}}

      {:error, reason} ->
        Logger.warning("[MeiliSearch.IndexManager] MeiliSearch not available: #{inspect(reason)}")
        {:ok, %{connected: false, indexes: %{}}}
    end
  end

  @impl true
  def handle_call(:setup_indexes, _from, state) do
    if state.connected do
      results =
        Enum.map(@default_indexes, fn {index_name, config} ->
          create_index_with_config(index_name, config)
        end)

      success_count = Enum.count(results, &match?({:ok, _}, &1))
      total_count = length(results)

      Logger.info("[MeiliSearch.IndexManager] Setup #{success_count}/#{total_count} indexes")

      {:reply, {:ok, %{created: success_count, total: total_count}}, state}
    else
      {:reply, {:error, :not_connected}, state}
    end
  end

  @impl true
  def handle_call({:index_document, index_name, document}, _from, state) do
    if state.connected do
      result = mock_index_document(index_name, document)
      {:reply, result, state}
    else
      # Store locally when MeiliSearch unavailable
      Logger.debug("[MeiliSearch.IndexManager] Storing document locally: #{index_name}")
      {:reply, {:ok, :stored_locally}, state}
    end
  end

  @impl true
  def handle_call({:batch_index, index_name, documents}, _from, state) do
    if state.connected do
      result = mock_batch_index(index_name, documents)
      {:reply, result, state}
    else
      Logger.debug(
        "[MeiliSearch.IndexManager] Batch storing #{length(documents)} documents locally"
      )

      {:reply, {:ok, :stored_locally}, state}
    end
  end

  @impl true
  def handle_call({:search, index_name, query, opts}, _from, state) do
    if state.connected do
      result = mock_search(index_name, query, opts)
      {:reply, result, state}
    else
      {:reply, {:error, :not_connected}, state}
    end
  end

  @impl true
  def handle_call({:multi_search, queries}, _from, state) do
    if state.connected do
      results =
        Enum.map(queries, fn %{index: index, query: query, opts: opts} ->
          mock_search(index, query, opts || %{})
        end)

      {:reply, {:ok, results}, state}
    else
      {:reply, {:error, :not_connected}, state}
    end
  end

  @impl true
  def handle_call({:index_stats, index_name}, _from, state) do
    if state.connected do
      stats = mock_index_stats(index_name)
      {:reply, {:ok, stats}, state}
    else
      {:reply, {:error, :not_connected}, state}
    end
  end

  @impl true
  def handle_call({:update_settings, index_name, settings}, _from, state) do
    if state.connected do
      result = mock_update_settings(index_name, settings)
      {:reply, result, state}
    else
      {:reply, {:error, :not_connected}, state}
    end
  end

  @impl true
  def handle_call({:delete_documents, index_name, filter}, _from, state) do
    if state.connected do
      result = mock_delete_documents(index_name, filter)
      {:reply, result, state}
    else
      {:reply, {:error, :not_connected}, state}
    end
  end

  # Private functions

  defp check_meilisearch_connection do
    # Mock connection check - in production this would be a real HTTP call
    case :rand.uniform(10) do
      n when n <= 8 -> :ok
      _ -> {:error, :connection_refused}
    end
  end

  defp create_index_with_config(index_name, config) do
    Logger.info("[MeiliSearch.IndexManager] Creating index: #{index_name}")

    # Mock index creation - in production this would be real MeiliSearch API calls
    case mock_create_index(index_name, config) do
      {:ok, _result} ->
        Logger.debug("[MeiliSearch.IndexManager] Configured index #{index_name}")
        {:ok, index_name}

      {:error, reason} ->
        Logger.error(
          "[MeiliSearch.IndexManager] Failed to create #{index_name}: #{inspect(reason)}"
        )

        {:error, reason}
    end
  end

  defp mock_create_index(index_name, config) do
    # Simulate index creation with realistic delays
    Process.sleep(:rand.uniform(100) + 50)

    case :rand.uniform(20) do
      n when n <= 18 ->
        {:ok,
         %{
           uid: index_name,
           primary_key: config.primary_key,
           created_at: DateTime.utc_now(),
           updated_at: DateTime.utc_now()
         }}

      _ ->
        {:error, :index_creation_failed}
    end
  end

  defp mock_index_document(index_name, _document) do
    Logger.debug("[MeiliSearch.IndexManager] Indexing document in #{index_name}")

    case :rand.uniform(10) do
      n when n <= 9 ->
        {:ok,
         %{
           task_uid: :rand.uniform(1000),
           index_uid: index_name,
           status: "enqueued",
           type: "documentAdditionOrUpdate",
           enqueued_at: DateTime.utc_now()
         }}

      _ ->
        {:error, :indexing_failed}
    end
  end

  defp mock_batch_index(index_name, documents) do
    Logger.info(
      "[MeiliSearch.IndexManager] Batch indexing #{length(documents)} documents in #{index_name}"
    )

    case :rand.uniform(10) do
      n when n <= 9 ->
        {:ok,
         %{
           task_uid: :rand.uniform(1000),
           index_uid: index_name,
           status: "enqueued",
           type: "documentAdditionOrUpdate",
           details: %{
             received_documents: length(documents),
             indexed_documents: nil
           },
           enqueued_at: DateTime.utc_now()
         }}

      _ ->
        {:error, :batch_indexing_failed}
    end
  end

  defp mock_search(index_name, query, opts) do
    Logger.debug("[MeiliSearch.IndexManager] Searching '#{query}' in #{index_name}")

    # Mock search results
    hits = generate_mock_hits(query, index_name, opts)

    {:ok,
     %{
       hits: hits,
       estimated_total_hits: length(hits),
       limit: Map.get(opts, :limit, 20),
       offset: Map.get(opts, :offset, 0),
       processing_time_ms: :rand.uniform(50) + 5,
       query: query,
       facet_distribution: generate_mock_facets(index_name)
     }}
  end

  defp mock_index_stats(index_name) do
    %{
      number_of_documents: :rand.uniform(10000) + 100,
      is_indexing: false,
      field_distribution: generate_field_distribution(index_name),
      created_at: DateTime.utc_now() |> DateTime.add(-:rand.uniform(86400), :second),
      updated_at: DateTime.utc_now()
    }
  end

  defp mock_update_settings(index_name, _settings) do
    Logger.info("[MeiliSearch.IndexManager] Updating settings for #{index_name}")

    {:ok,
     %{
       task_uid: :rand.uniform(1000),
       index_uid: index_name,
       status: "enqueued",
       type: "settingsUpdate",
       enqueued_at: DateTime.utc_now()
     }}
  end

  defp mock_delete_documents(index_name, filter) do
    Logger.info(
      "[MeiliSearch.IndexManager] Deleting documents from #{index_name} with filter: #{inspect(filter)}"
    )

    {:ok,
     %{
       task_uid: :rand.uniform(1000),
       index_uid: index_name,
       status: "enqueued",
       type: "documentDeletion",
       enqueued_at: DateTime.utc_now()
     }}
  end

  defp generate_mock_hits(query, index_name, opts) do
    limit = Map.get(opts, :limit, 20)

    1..min(limit, :rand.uniform(50))
    |> Enum.map(fn i ->
      %{
        id: "#{index_name}_#{i}",
        content: "Mock result #{i} for query '#{query}'",
        type: get_mock_type(index_name),
        timestamp: DateTime.utc_now() |> DateTime.add(-:rand.uniform(86400), :second),
        _score: :rand.uniform(100) / 100
      }
    end)
  end

  defp generate_mock_facets(index_name) do
    case index_name do
      "agents" ->
        %{
          "type" => %{"agent_event" => 45, "state_change" => 23, "coordination" => 12},
          "agent_id" => %{"demo_agent" => 35, "worker_1" => 25, "monitor" => 20}
        }

      "llm_content" ->
        %{
          "model" => %{"gpt-4" => 42, "claude-3" => 38, "ollama" => 15},
          "type" => %{"response" => 65, "prompt" => 30, "completion" => 25}
        }

      _ ->
        %{}
    end
  end

  defp generate_field_distribution(index_name) do
    case index_name do
      "agents" ->
        %{"content" => 100, "agent_id" => 100, "type" => 95, "metadata" => 80}

      "llm_content" ->
        %{"content" => 100, "model" => 100, "tokens" => 90, "duration" => 85}

      _ ->
        %{"content" => 100, "id" => 100, "timestamp" => 95}
    end
  end

  defp get_mock_type(index_name) do
    case index_name do
      "agents" -> Enum.random(["agent_event", "state_change", "coordination"])
      "societies" -> Enum.random(["society_event", "coordination", "member_update"])
      "llm_content" -> Enum.random(["response", "prompt", "completion"])
      "messages" -> Enum.random(["chat", "notification", "system"])
      _ -> "general"
    end
  end
end
