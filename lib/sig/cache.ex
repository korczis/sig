defmodule Sig.Cache do
  @moduledoc """
  High-performance caching layer for the Sig application.

  This module implements Nebulex-based caching with intelligent TTL management,
  LRU eviction, and automatic garbage collection. It serves as the foundation
  for optimizing markdown document loading performance as specified in ADR-0039.

  ## Architecture

  - **L1 Cache**: In-memory ETS-based cache for hot documents
  - **TTL Management**: Automatic expiration with configurable policies
  - **Memory Limits**: Prevents unbounded memory growth
  - **GC Integration**: Periodic cleanup of expired entries

  ## Usage

      # Cache a document with default TTL
      Sig.Cache.put("adr:0001:v1", parsed_content)

      # Retrieve with fallback
      case Sig.Cache.get("adr:0001:v1") do
        nil -> load_from_filesystem()
        cached -> cached
      end

      # Cache with custom TTL
      Sig.Cache.put("temp:data", value, ttl: :timer.minutes(5))

  ## Configuration

  The cache is configured through application config:

      config :sig, Sig.Cache,
        gc_interval: :timer.hours(1),
        max_size: 1000,
        allocated_memory: 100_000_000

  ## Performance Considerations

  - Cache keys should be deterministic and include version information
  - Large objects should use content hashing for cache invalidation
  - Monitor memory usage in production environments
  - Use appropriate TTL values for different content types

  ## ADR Compliance

  This module implements ADR-0039 (Nebulex Caching Optimization) requirements:
  - Sub-100ms retrieval times for cached documents
  - Intelligent cache invalidation
  - Memory-efficient storage with configurable limits
  - Performance monitoring and telemetry integration
  """

  use Nebulex.Cache,
    otp_app: :sig,
    adapter: Nebulex.Adapters.Local

  @doc """
  Cache a value with optional TTL.

  ## Examples

      # Cache with default TTL
      Sig.Cache.put_cached("key", "value")

      # Cache with custom TTL  
      Sig.Cache.put_cached("key", "value", ttl: :timer.minutes(30))

  """
  def put_cached(key, value, opts \\ []) do
    ttl = Keyword.get(opts, :ttl, default_ttl())
    put(key, value, ttl: ttl)
  end

  @doc """
  Retrieve a cached value with telemetry.

  Emits telemetry events for cache hits and misses:
  - `[:sig, :cache, :hit]` - Cache hit with timing  
  - `[:sig, :cache, :miss]` - Cache miss event

  ## Examples

      case Sig.Cache.get_cached("key") do
        nil -> handle_cache_miss()
        value -> handle_cache_hit(value)
      end

  """
  def get_cached(key) do
    start_time = System.monotonic_time()

    case get(key) do
      nil ->
        :telemetry.execute([:sig, :cache, :miss], %{}, %{key: key})
        nil

      value ->
        duration = System.monotonic_time() - start_time
        :telemetry.execute([:sig, :cache, :hit], %{duration: duration}, %{key: key})
        value
    end
  end

  @doc """
  Get cached value or execute function and cache result.

  This is the primary method for cache-through pattern implementation.

  ## Examples

      content = Sig.Cache.get_or_store("adr:0001", fn ->
        load_and_parse_adr("0001")
      end)

  """
  def get_or_store(key, fun, opts \\ []) when is_function(fun, 0) do
    case get_cached(key) do
      nil ->
        value = fun.()
        put_cached(key, value, opts)
        value

      cached_value ->
        cached_value
    end
  end

  @doc """
  Generate cache key with version hash for content invalidation.

  ## Examples

      key = Sig.Cache.versioned_key("adr", "0001", file_hash)
      # Returns: "adr:0001:a1b2c3d4"

  """
  def versioned_key(type, id, version_hash) do
    short_hash = String.slice(version_hash, 0, 8)
    "#{type}:#{id}:#{short_hash}"
  end

  @doc """
  Invalidate all cache entries matching a pattern.

  ## Examples

      # Invalidate all ADR entries
      Sig.Cache.invalidate_pattern("adr:*")

      # Invalidate specific document
      Sig.Cache.invalidate_pattern("adr:0001:*")

  """
  def invalidate_pattern(pattern) do
    # Convert glob pattern to regex for key matching
    regex_pattern =
      pattern
      |> String.replace("*", ".*")
      |> Regex.compile!()

    # Get all keys and filter by pattern
    stream()
    |> Enum.filter(fn key -> Regex.match?(regex_pattern, to_string(key)) end)
    |> Enum.each(fn key -> delete(key) end)
  end

  @doc """
  Get cache statistics for monitoring.

  Returns a map with cache performance metrics:
  - `:size` - Current number of cached items
  - `:memory` - Approximate memory usage in bytes
  - `:hit_rate` - Cache hit rate percentage (if available)

  ## Examples

      stats = Sig.Cache.cache_stats()
      # %{size: 150, memory: 15_000_000, hit_rate: 85.5}

  """
  def cache_stats do
    %{
      size: count_all(),
      # Nebulex local adapter doesn't expose memory stats
      memory: nil,
      # Hit rate calculation would require custom telemetry aggregation
      hit_rate: nil
    }
  end

  # Private functions

  defp default_ttl do
    Application.get_env(:sig, Sig.Cache.Documents, [])
    |> Keyword.get(:default_ttl, :timer.hours(1))
  end
end
