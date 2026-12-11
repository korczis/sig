defmodule Sig.CacheTest do
  @moduledoc """
  Comprehensive tests for Sig.Cache module.

  Tests the core Nebulex caching functionality including:
  - Basic cache operations (get, put, delete)
  - TTL management and expiration
  - Versioned key generation
  - Pattern-based invalidation
  - Telemetry event emission
  - Performance characteristics
  """

  use ExUnit.Case, async: true

  alias Sig.Cache

  setup do
    # Clear cache before each test
    Cache.flush()
    :ok
  end

  describe "basic cache operations" do
    test "stores and retrieves values" do
      Cache.put_cached("test_key", "test_value")
      assert Cache.get_cached("test_key") == "test_value"
    end

    test "returns nil for non-existent keys" do
      assert Cache.get_cached("nonexistent") == nil
    end

    test "overwrites existing values" do
      Cache.put_cached("key", "value1")
      Cache.put_cached("key", "value2")
      assert Cache.get_cached("key") == "value2"
    end

    test "deletes values" do
      Cache.put_cached("key", "value")
      assert Cache.get_cached("key") == "value"

      Cache.delete("key")
      assert Cache.get_cached("key") == nil
    end

    test "handles complex data structures" do
      complex_data = %{
        id: 123,
        list: [1, 2, 3],
        nested: %{key: "value"},
        binary: <<1, 2, 3>>
      }

      Cache.put_cached("complex", complex_data)
      assert Cache.get_cached("complex") == complex_data
    end
  end

  describe "TTL management" do
    test "respects custom TTL values" do
      # Set very short TTL for testing
      # 50ms
      Cache.put_cached("ttl_key", "ttl_value", ttl: 50)
      assert Cache.get_cached("ttl_key") == "ttl_value"

      # Wait for expiration
      Process.sleep(100)
      assert Cache.get_cached("ttl_key") == nil
    end

    test "uses default TTL when not specified" do
      Cache.put_cached("default_ttl", "value")
      # Since default TTL is 1 hour, value should still be there
      assert Cache.get_cached("default_ttl") == "value"
    end
  end

  describe "versioned keys" do
    test "generates consistent versioned keys" do
      key1 = Cache.versioned_key("adr", "0001", "abcdef123456")
      key2 = Cache.versioned_key("adr", "0001", "abcdef123456")

      assert key1 == key2
      assert key1 == "adr:0001:abcdef12"
    end

    test "generates different keys for different versions" do
      key1 = Cache.versioned_key("adr", "0001", "version1")
      key2 = Cache.versioned_key("adr", "0001", "version2")

      assert key1 != key2
    end

    test "truncates long hashes to 8 characters" do
      key = Cache.versioned_key("type", "id", "verylonghashvalue123456789")
      [_, _, hash_part] = String.split(key, ":")

      assert String.length(hash_part) == 8
    end
  end

  describe "get_or_store functionality" do
    test "executes function on cache miss" do
      result = Cache.get_or_store("miss_key", fn -> "computed_value" end)
      assert result == "computed_value"
      assert Cache.get_cached("miss_key") == "computed_value"
    end

    test "returns cached value on cache hit" do
      Cache.put_cached("hit_key", "cached_value")

      result =
        Cache.get_or_store("hit_key", fn ->
          raise "This should not be called on cache hit"
        end)

      assert result == "cached_value"
    end

    test "caches function result for future access" do
      call_count = Agent.start_link(fn -> 0 end)
      {:ok, counter} = call_count

      value_fn = fn ->
        Agent.update(counter, &(&1 + 1))
        "computed_value"
      end

      # First call should execute function
      result1 = Cache.get_or_store("store_key", value_fn)
      assert result1 == "computed_value"
      assert Agent.get(counter, & &1) == 1

      # Second call should use cached value
      result2 = Cache.get_or_store("store_key", value_fn)
      assert result2 == "computed_value"
      # No additional function calls
      assert Agent.get(counter, & &1) == 1

      Agent.stop(counter)
    end
  end

  describe "pattern-based invalidation" do
    test "invalidates single key patterns" do
      Cache.put_cached("adr:0001:v1", "content1")
      Cache.put_cached("adr:0001:v2", "content2")
      Cache.put_cached("adr:0002:v1", "content3")

      Cache.invalidate_pattern("adr:0001:*")

      assert Cache.get_cached("adr:0001:v1") == nil
      assert Cache.get_cached("adr:0001:v2") == nil
      assert Cache.get_cached("adr:0002:v1") == "content3"
    end

    test "invalidates type-based patterns" do
      Cache.put_cached("adr:0001:v1", "adr1")
      Cache.put_cached("adr:0002:v1", "adr2")
      Cache.put_cached("idea:0001:v1", "idea1")

      Cache.invalidate_pattern("adr:*")

      assert Cache.get_cached("adr:0001:v1") == nil
      assert Cache.get_cached("adr:0002:v1") == nil
      assert Cache.get_cached("idea:0001:v1") == "idea1"
    end

    test "handles complex patterns" do
      Cache.put_cached("prefix:middle:suffix", "value1")
      Cache.put_cached("prefix:other:suffix", "value2")
      Cache.put_cached("other:middle:suffix", "value3")

      Cache.invalidate_pattern("prefix:*:suffix")

      assert Cache.get_cached("prefix:middle:suffix") == nil
      assert Cache.get_cached("prefix:other:suffix") == nil
      assert Cache.get_cached("other:middle:suffix") == "value3"
    end
  end

  describe "cache statistics" do
    test "returns basic cache statistics" do
      Cache.put_cached("stat_key1", "value1")
      Cache.put_cached("stat_key2", "value2")

      stats = Cache.cache_stats()

      assert is_map(stats)
      assert Map.has_key?(stats, :size)
      assert Map.has_key?(stats, :memory)
      assert stats.size >= 2
    end

    test "size reflects current cache contents" do
      initial_stats = Cache.cache_stats()
      initial_size = initial_stats.size

      Cache.put_cached("size_test", "value")
      stats_after_put = Cache.cache_stats()
      assert stats_after_put.size == initial_size + 1

      Cache.delete("size_test")
      stats_after_delete = Cache.cache_stats()
      assert stats_after_delete.size == initial_size
    end
  end

  describe "performance characteristics" do
    test "cache operations complete within performance targets" do
      # Warm up
      Cache.put_cached("perf_key", "perf_value")
      Cache.get_cached("perf_key")

      # Test cache hit performance (< 10ms target)
      start_time = System.monotonic_time()
      Cache.get_cached("perf_key")
      hit_duration = System.monotonic_time() - start_time

      # Convert to milliseconds for comparison
      hit_ms = System.convert_time_unit(hit_duration, :native, :millisecond)
      assert hit_ms < 10, "Cache hit took #{hit_ms}ms, should be < 10ms"
    end

    test "handles bulk operations efficiently" do
      # Test bulk put operations
      start_time = System.monotonic_time()

      for i <- 1..100 do
        Cache.put_cached("bulk_#{i}", "value_#{i}")
      end

      bulk_put_duration = System.monotonic_time() - start_time
      bulk_put_ms = System.convert_time_unit(bulk_put_duration, :native, :millisecond)

      assert bulk_put_ms < 1000, "Bulk put (100 items) took #{bulk_put_ms}ms, should be < 1000ms"

      # Test bulk get operations
      start_time = System.monotonic_time()

      for i <- 1..100 do
        Cache.get_cached("bulk_#{i}")
      end

      bulk_get_duration = System.monotonic_time() - start_time
      bulk_get_ms = System.convert_time_unit(bulk_get_duration, :native, :millisecond)

      assert bulk_get_ms < 500, "Bulk get (100 items) took #{bulk_get_ms}ms, should be < 500ms"
    end
  end

  describe "error handling" do
    test "handles invalid cache operations gracefully" do
      # These shouldn't crash
      assert Cache.get_cached(nil) == nil
      assert Cache.get_cached("") == nil

      # Delete non-existent key should not error
      assert Cache.delete("nonexistent") == :ok
    end

    test "handles cache failures gracefully" do
      # Test with various data types
      test_values = [
        nil,
        true,
        false,
        123,
        "string",
        :atom,
        [],
        %{},
        {1, 2, 3}
      ]

      Enum.each(test_values, fn value ->
        key = "type_test_#{inspect(value)}"
        Cache.put_cached(key, value)
        assert Cache.get_cached(key) == value
      end)
    end
  end

  describe "telemetry integration" do
    test "emits telemetry events for cache operations" do
      # Set up telemetry event capture
      test_pid = self()

      :telemetry.attach(
        "cache-test",
        [:sig, :cache, :hit],
        fn event, measurements, metadata, _ ->
          send(test_pid, {:telemetry, event, measurements, metadata})
        end,
        nil
      )

      Cache.put_cached("telemetry_test", "value")
      Cache.get_cached("telemetry_test")

      # Should receive telemetry event
      receive do
        {:telemetry, [:sig, :cache, :hit], measurements, metadata} ->
          assert Map.has_key?(measurements, :duration)
          assert Map.has_key?(metadata, :key)
          assert metadata.key == "telemetry_test"
      after
        1000 -> flunk("Did not receive telemetry event")
      end

      :telemetry.detach("cache-test")
    end
  end
end
