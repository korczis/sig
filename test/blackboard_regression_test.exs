defmodule BlackboardRegressionTest do
  @moduledoc """
  Regression tests for Blackboard BadMapError fixes.

  This test module prevents regression of the BadMapError that occurred when
  functions like find_messages/2, get_message/2, and subscribe/2 were called
  with default empty list opts [] but tried to use Map operations on them.

  See GitHub issue: BadMapError at GET /blackboard - expected a map, got: []
  """
  use ExUnit.Case, async: false

  # We need to start the Blackboard system for these tests
  setup_all do
    # The Blackboard system should be started by the application,
    # but let's ensure it's available
    :ok
  end

  setup do
    # Clean up any test data and ensure fresh state for each test
    # Subscribe to events for testing subscription functionality
    :ok
  end

  describe "find_messages/2 opts handling" do
    test "works with default empty list opts (regression test)" do
      # This should not crash with BadMapError
      result = Blackboard.find_messages([])
      assert is_list(result) or match?({:error, _, _}, result)
    end

    test "works with explicit empty list opts" do
      # This should not crash with BadMapError
      result = Blackboard.find_messages([], [])
      assert is_list(result) or match?({:error, _, _}, result)
    end

    test "works with keyword list opts" do
      # This should convert keyword list to map internally
      result = Blackboard.find_messages([], limit: 10)
      assert is_list(result) or match?({:error, _, _}, result)
    end

    test "works with map opts" do
      # This should work directly as map
      result = Blackboard.find_messages([], %{limit: 10})
      assert is_list(result) or match?({:error, _, _}, result)
    end

    test "filters work with various opts formats" do
      # Test with specific filters and different opts formats
      filters = [
        {:ns, "test"},
        {:kind, "message"}
      ]

      # All of these should work without BadMapError
      result1 = Blackboard.find_messages(filters)
      result2 = Blackboard.find_messages(filters, [])
      result3 = Blackboard.find_messages(filters, limit: 5)
      result4 = Blackboard.find_messages(filters, %{limit: 5})

      assert is_list(result1) or match?({:error, _, _}, result1)
      assert is_list(result2) or match?({:error, _, _}, result2)
      assert is_list(result3) or match?({:error, _, _}, result3)
      assert is_list(result4) or match?({:error, _, _}, result4)
    end
  end

  describe "get_message/2 opts handling" do
    test "works with default empty list opts (regression test)" do
      # This should not crash with BadMapError even if message doesn't exist
      result = Blackboard.get_message("nonexistent_message")
      assert result == :not_found or match?({:ok, _}, result) or match?({:error, _, _}, result)
    end

    test "works with explicit empty list opts" do
      result = Blackboard.get_message("nonexistent_message", [])
      assert result == :not_found or match?({:ok, _}, result) or match?({:error, _, _}, result)
    end

    test "works with keyword list opts" do
      result = Blackboard.get_message("nonexistent_message", timeout: 5000)
      assert result == :not_found or match?({:ok, _}, result) or match?({:error, _, _}, result)
    end

    test "works with map opts" do
      result = Blackboard.get_message("nonexistent_message", %{timeout: 5000})
      assert result == :not_found or match?({:ok, _}, result) or match?({:error, _, _}, result)
    end
  end

  describe "subscribe/2 opts handling" do
    test "works with default empty list opts (regression test)" do
      # This should not crash with BadMapError
      result = Blackboard.subscribe("test_blackboard")
      assert result == :ok or match?({:error, _, _}, result)
    end

    test "works with explicit empty list opts" do
      result = Blackboard.subscribe("test_blackboard", [])
      assert result == :ok or match?({:error, _, _}, result)
    end

    test "works with keyword list opts" do
      result = Blackboard.subscribe("test_blackboard", timeout: 5000)
      assert result == :ok or match?({:error, _, _}, result)
    end

    test "works with map opts" do
      result = Blackboard.subscribe("test_blackboard", %{timeout: 5000})
      assert result == :ok or match?({:error, _, _}, result)
    end
  end

  describe "get_active_agents/1 opts handling" do
    test "works with default empty list opts (regression test)" do
      # This calls find_messages internally, so it should not crash
      result = Blackboard.get_active_agents()
      assert is_list(result)
    end

    test "works with explicit empty list opts" do
      result = Blackboard.get_active_agents([])
      assert is_list(result)
    end

    test "works with keyword list opts" do
      result = Blackboard.get_active_agents(limit: 10)
      assert is_list(result)
    end

    test "works with map opts" do
      result = Blackboard.get_active_agents(%{limit: 10})
      assert is_list(result)
    end
  end

  describe "integration test with real message operations" do
    test "post and find message with various opts formats" do
      ns = "regression_test_#{System.unique_integer([:positive])}"
      test_content = %{text: "Test message for regression"}

      assert {:ok, posted} =
               Blackboard.post_message("test", test_content, namespace: ns, kind: "test_message")

      # Every opts format finds it
      for opts <- [nil, [], [limit: 10], %{limit: 10}] do
        found =
          if opts,
            do: Blackboard.find_messages([{:ns, ns}], opts),
            else: Blackboard.find_messages([{:ns, ns}])

        assert [%{id: id, kind: "test_message", value: ^test_content}] = found
        assert id == posted.id
      end

      # Every opts format reads it back
      for opts <- [nil, [], [timeout: 1000], %{timeout: 1000}] do
        got =
          if opts,
            do: Blackboard.get_message(posted.id, opts),
            else: Blackboard.get_message(posted.id)

        assert {:ok, %{id: id, value: ^test_content}} = got
        assert id == posted.id
      end
    end
  end

  describe "opts type conversion helper" do
    test "internal opts handling converts lists to maps properly" do
      # While we can't directly test the internal helper, we can verify
      # the behavior by ensuring these calls work

      # These should all work the same way internally
      filters = [{:kind, "test"}]

      result1 = Blackboard.find_messages(filters, [])
      result2 = Blackboard.find_messages(filters, %{})
      result3 = Blackboard.find_messages(filters, limit: 5)
      result4 = Blackboard.find_messages(filters, %{limit: 5})

      # All should return the same type (list or error tuple)
      assert (is_list(result1) and is_list(result2) and is_list(result3) and is_list(result4)) or
               (match?({:error, _, _}, result1) and match?({:error, _, _}, result2) and
                  match?({:error, _, _}, result3) and match?({:error, _, _}, result4))
    end
  end
end
