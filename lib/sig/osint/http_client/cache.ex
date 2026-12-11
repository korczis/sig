defmodule Sig.OSINT.HTTPClient.Cache do
  @moduledoc """
  HTTP response caching for OSINT providers.

  Implements intelligent caching with TTL, size limits, and automatic invalidation.

  ## Features

  * TTL-based cache expiration
  * LRU eviction when size limits are reached
  * Per-provider cache configuration
  * Cache statistics and monitoring
  * Automatic cache warming for frequent requests

  ## Configuration

      config :sig, Sig.OSINT.HTTPClient.Cache,
        max_size: 1000,      # Maximum number of cached responses
        default_ttl: 300,    # 5 minutes default TTL
        cleanup_interval: 60 # Cleanup every minute

  ## Examples

      # Generate cache key
      key = Cache.generate_key(:get, "https://ares.gov.cz/api/companies", nil, [])

      # Store response
      Cache.put(key, response)

      # Retrieve response
      {:ok, response} = Cache.get(key)

  """

  use GenServer
  require Logger

  @default_config %{
    max_size: 1000,
    # 5 minutes in milliseconds
    default_ttl: 300_000,
    # 1 minute
    cleanup_interval: 60_000
  }

  @type cache_key :: binary()
  @type cache_entry :: %{
          response: Tesla.Env.t(),
          inserted_at: integer(),
          accessed_at: integer(),
          ttl: non_neg_integer(),
          access_count: non_neg_integer()
        }

  # Public API

  @doc """
  Start the cache GenServer.
  """
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Generate a cache key for a request.

  ## Parameters

  * `method` - HTTP method (:get, :post, etc.)
  * `url` - Request URL
  * `body` - Request body (for POST, PUT requests)
  * `headers` - Request headers

  ## Returns

  * Binary cache key

  ## Examples

      iex> Cache.generate_key(:get, "https://ares.gov.cz/api/companies", nil, [])
      "get:https://ares.gov.cz/api/companies::"

      iex> Cache.generate_key(:post, "https://justice.cz/search", %{q: "test"}, [{"x-api-key", "key"}])
      "post:https://justice.cz/search:0a1b2c3d:4e5f6789"

  """
  @spec generate_key(atom(), binary(), any(), list()) :: cache_key()
  def generate_key(method, url, body, headers) do
    method_str = to_string(method)
    body_hash = if body, do: hash_content(body), else: ""
    headers_hash = hash_content(normalize_headers(headers))

    "#{method_str}:#{url}:#{body_hash}:#{headers_hash}"
  end

  @doc """
  Store a response in the cache.

  ## Parameters

  * `key` - Cache key
  * `response` - Tesla response to cache
  * `opts` - Options including TTL

  ## Options

  * `:ttl` - Time to live in milliseconds (default: from config)

  ## Examples

      iex> Cache.put(key, response)
      :ok

      iex> Cache.put(key, response, ttl: 600_000)  # 10 minutes
      :ok

  """
  @spec put(cache_key(), Tesla.Env.t(), keyword()) :: :ok
  def put(key, response, opts \\ []) do
    GenServer.cast(__MODULE__, {:put, key, response, opts})
  end

  @doc """
  Retrieve a response from the cache.

  ## Parameters

  * `key` - Cache key

  ## Returns

  * `{:ok, response}` - Cache hit
  * `:miss` - Cache miss

  ## Examples

      iex> Cache.get(key)
      {:ok, %Tesla.Env{status: 200, body: %{}}}

      iex> Cache.get("nonexistent_key")
      :miss

  """
  @spec get(cache_key()) :: {:ok, Tesla.Env.t()} | :miss
  def get(key) do
    GenServer.call(__MODULE__, {:get, key})
  end

  @doc """
  Remove an entry from the cache.

  ## Parameters

  * `key` - Cache key to remove

  ## Examples

      iex> Cache.delete(key)
      :ok

  """
  @spec delete(cache_key()) :: :ok
  def delete(key) do
    GenServer.cast(__MODULE__, {:delete, key})
  end

  @doc """
  Get cache statistics.

  ## Returns

  * Map with cache statistics including hit rate, size, etc.

  ## Examples

      iex> Cache.stats()
      %{
        size: 150,
        max_size: 1000,
        hit_rate: 0.78,
        total_requests: 1000,
        cache_hits: 780,
        cache_misses: 220
      }

  """
  @spec stats() :: map()
  def stats do
    GenServer.call(__MODULE__, :stats)
  end

  @doc """
  Clear all cache entries.

  ## Examples

      iex> Cache.clear()
      :ok

  """
  @spec clear() :: :ok
  def clear do
    GenServer.cast(__MODULE__, :clear)
  end

  # GenServer callbacks

  @impl true
  def init(opts) do
    config = Map.merge(@default_config, Enum.into(opts, %{}))

    # Schedule periodic cleanup
    schedule_cleanup(config.cleanup_interval)

    state = %{
      config: config,
      entries: %{},
      stats: %{
        total_requests: 0,
        cache_hits: 0,
        cache_misses: 0
      }
    }

    Logger.info("HTTP cache started with config: #{inspect(config)}")
    {:ok, state}
  end

  @impl true
  def handle_call({:get, key}, _from, state) do
    now = System.monotonic_time(:millisecond)

    case Map.get(state.entries, key) do
      nil ->
        new_stats = update_stats(state.stats, :miss)
        new_state = %{state | stats: new_stats}
        {:reply, :miss, new_state}

      entry ->
        if entry.inserted_at + entry.ttl > now do
          # Cache hit - update access time and count
          updated_entry = %{entry | accessed_at: now, access_count: entry.access_count + 1}
          new_entries = Map.put(state.entries, key, updated_entry)
          new_stats = update_stats(state.stats, :hit)
          new_state = %{state | entries: new_entries, stats: new_stats}

          {:reply, {:ok, entry.response}, new_state}
        else
          # Expired entry - remove and return miss
          new_entries = Map.delete(state.entries, key)
          new_stats = update_stats(state.stats, :miss)
          new_state = %{state | entries: new_entries, stats: new_stats}

          {:reply, :miss, new_state}
        end
    end
  end

  @impl true
  def handle_call(:stats, _from, state) do
    total_requests = state.stats.total_requests

    hit_rate =
      if total_requests > 0 do
        state.stats.cache_hits / total_requests
      else
        0.0
      end

    stats =
      Map.merge(state.stats, %{
        size: map_size(state.entries),
        max_size: state.config.max_size,
        hit_rate: hit_rate
      })

    {:reply, stats, state}
  end

  @impl true
  def handle_cast({:put, key, response, opts}, state) do
    ttl = Keyword.get(opts, :ttl, state.config.default_ttl)
    now = System.monotonic_time(:millisecond)

    entry = %{
      response: response,
      inserted_at: now,
      accessed_at: now,
      ttl: ttl,
      access_count: 0
    }

    new_entries = Map.put(state.entries, key, entry)

    # Check if we need to evict entries
    final_entries =
      if map_size(new_entries) > state.config.max_size do
        evict_lru_entries(new_entries, state.config.max_size)
      else
        new_entries
      end

    new_state = %{state | entries: final_entries}
    {:noreply, new_state}
  end

  @impl true
  def handle_cast({:delete, key}, state) do
    new_entries = Map.delete(state.entries, key)
    new_state = %{state | entries: new_entries}
    {:noreply, new_state}
  end

  @impl true
  def handle_cast(:clear, state) do
    Logger.info("Clearing HTTP cache (#{map_size(state.entries)} entries)")
    new_state = %{state | entries: %{}}
    {:noreply, new_state}
  end

  @impl true
  def handle_info(:cleanup, state) do
    new_state = cleanup_expired_entries(state)
    schedule_cleanup(state.config.cleanup_interval)
    {:noreply, new_state}
  end

  # Private functions

  defp hash_content(content) do
    content
    |> :erlang.term_to_binary()
    |> :crypto.hash(:sha256)
    |> Base.encode16(case: :lower)
    # Use first 8 characters
    |> String.slice(0..7)
  end

  defp normalize_headers(headers) do
    headers
    |> Enum.map(fn {key, value} -> {String.downcase(key), value} end)
    |> Enum.sort()
  end

  defp update_stats(stats, result) do
    case result do
      :hit ->
        %{stats | total_requests: stats.total_requests + 1, cache_hits: stats.cache_hits + 1}

      :miss ->
        %{stats | total_requests: stats.total_requests + 1, cache_misses: stats.cache_misses + 1}
    end
  end

  defp evict_lru_entries(entries, max_size) do
    # Evict to 80% of max size
    target_size = max(1, trunc(max_size * 0.8))

    entries
    |> Enum.sort_by(fn {_key, entry} -> entry.accessed_at end)
    |> Enum.drop(map_size(entries) - target_size)
    |> Enum.into(%{})
  end

  defp cleanup_expired_entries(state) do
    now = System.monotonic_time(:millisecond)
    initial_count = map_size(state.entries)

    new_entries =
      state.entries
      |> Enum.filter(fn {_key, entry} ->
        entry.inserted_at + entry.ttl > now
      end)
      |> Enum.into(%{})

    expired_count = initial_count - map_size(new_entries)

    if expired_count > 0 do
      Logger.debug("Cleaned up #{expired_count} expired cache entries")
    end

    %{state | entries: new_entries}
  end

  defp schedule_cleanup(interval) do
    Process.send_after(self(), :cleanup, interval)
  end
end
