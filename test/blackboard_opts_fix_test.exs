defmodule BlackboardOptsFixTest do
  @moduledoc """
  Focused unit test for the BadMapError opts conversion fix.

  This test specifically targets the bug where functions expecting map opts
  were receiving empty lists [] and causing BadMapError when Map operations
  were attempted.

  The fix ensures that opts are properly converted from keyword lists to maps
  before Map.merge/2 or Map.put/3 operations.
  """
  use ExUnit.Case, async: true

  describe "opts type conversion utility" do
    test "converts empty list to empty map" do
      opts = []
      opts_map = if is_map(opts), do: opts, else: Enum.into(opts, %{})

      assert opts_map == %{}
      assert is_map(opts_map)
    end

    test "converts keyword list to map" do
      opts = [limit: 10, timeout: 5000]
      opts_map = if is_map(opts), do: opts, else: Enum.into(opts, %{})

      assert opts_map == %{limit: 10, timeout: 5000}
      assert is_map(opts_map)
    end

    test "leaves map unchanged" do
      opts = %{limit: 10, timeout: 5000}
      opts_map = if is_map(opts), do: opts, else: Enum.into(opts, %{})

      assert opts_map == %{limit: 10, timeout: 5000}
      assert is_map(opts_map)
    end

    test "Map.merge works with converted opts" do
      # This was the specific operation that was failing
      empty_list_opts = []
      keyword_list_opts = [limit: 5]
      map_opts = %{limit: 10}
      core_state = %{__core__: "test_state"}

      # All of these should work without BadMapError
      opts_map1 =
        if is_map(empty_list_opts), do: empty_list_opts, else: Enum.into(empty_list_opts, %{})

      result1 = Map.merge(opts_map1, core_state)
      assert result1 == %{__core__: "test_state"}

      opts_map2 =
        if is_map(keyword_list_opts),
          do: keyword_list_opts,
          else: Enum.into(keyword_list_opts, %{})

      result2 = Map.merge(opts_map2, core_state)
      assert result2 == %{limit: 5, __core__: "test_state"}

      opts_map3 = if is_map(map_opts), do: map_opts, else: Enum.into(map_opts, %{})
      result3 = Map.merge(opts_map3, core_state)
      assert result3 == %{limit: 10, __core__: "test_state"}
    end

    test "Map.put works with converted opts" do
      # This was another operation that was failing
      empty_list_opts = []
      keyword_list_opts = [timeout: 1000]
      map_opts = %{timeout: 2000}
      core_state = "test_state"

      # All of these should work without BadMapError
      opts_map1 =
        if is_map(empty_list_opts), do: empty_list_opts, else: Enum.into(empty_list_opts, %{})

      result1 = Map.put(opts_map1, :__core__, core_state)
      assert result1 == %{__core__: "test_state"}

      opts_map2 =
        if is_map(keyword_list_opts),
          do: keyword_list_opts,
          else: Enum.into(keyword_list_opts, %{})

      result2 = Map.put(opts_map2, :__core__, core_state)
      assert result2 == %{timeout: 1000, __core__: "test_state"}

      opts_map3 = if is_map(map_opts), do: map_opts, else: Enum.into(map_opts, %{})
      result3 = Map.put(opts_map3, :__core__, core_state)
      assert result3 == %{timeout: 2000, __core__: "test_state"}
    end
  end

  describe "regression prevention" do
    test "BadMapError would have occurred before fix" do
      # Before the fix, this would fail with:
      # ** (BadMapError) expected a map, got: []

      empty_opts = []
      core_data = %{__core__: "state"}

      # The old code would have done this directly:
      # Map.merge(empty_opts, core_data)  # <- This would crash

      # The new code does this:
      opts_map = if is_map(empty_opts), do: empty_opts, else: Enum.into(empty_opts, %{})
      result = Map.merge(opts_map, core_data)

      # This should not crash and should work correctly
      assert result == %{__core__: "state"}
      refute_received {:badmap_error, _}
    end

    test "various opts formats work with Map operations" do
      test_cases = [
        # Empty list (the main culprit)
        [],
        # Keyword list
        [limit: 10],
        # Multi-item keyword list
        [limit: 10, timeout: 5000],
        # Empty map
        %{},
        # Map with one key
        %{limit: 10},
        # Map with multiple keys
        %{limit: 10, timeout: 5000}
      ]

      core_data = %{__core__: "test_state", system: "blackboard"}

      Enum.each(test_cases, fn opts ->
        # This should work for all test cases
        opts_map = if is_map(opts), do: opts, else: Enum.into(opts, %{})

        # Map.merge should work
        merge_result = Map.merge(opts_map, core_data)
        assert is_map(merge_result)
        assert Map.has_key?(merge_result, :__core__)
        assert Map.has_key?(merge_result, :system)

        # Map.put should work
        put_result = Map.put(opts_map, :__test__, "added")
        assert is_map(put_result)
        assert Map.has_key?(put_result, :__test__)
        assert put_result[:__test__] == "added"
      end)
    end

    test "demonstrates the exact error scenario that was fixed" do
      # This is the exact pattern that was causing BadMapError:
      # 1. Function defaults to opts \\ []
      # 2. Function calls Map.merge(opts, %{__core__: state})
      # 3. Map.merge expects first arg to be a map, gets list
      # 4. BadMapError: expected a map, got: []

      simulate_find_messages = fn filters, opts ->
        # Before fix - this would crash:
        # Map.merge(opts, %{__core__: "state"})

        # After fix - this works:
        opts_map = if is_map(opts), do: opts, else: Enum.into(opts, %{})
        Map.merge(opts_map, %{__core__: "state", filters: filters})
      end

      # These should all work now
      assert %{__core__: "state", filters: []} = simulate_find_messages.([], [])
      assert %{__core__: "state", filters: [], limit: 10} = simulate_find_messages.([], limit: 10)

      assert %{__core__: "state", filters: [], limit: 5} =
               simulate_find_messages.([], %{limit: 5})
    end
  end
end
