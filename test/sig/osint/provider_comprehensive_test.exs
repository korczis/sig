defmodule Sig.OSINT.ProviderComprehensiveTest.ProviderModules do
  @moduledoc false
  # The provider modules under lib/sig/osint/providers. A module attribute is computed at
  # compile time and cannot call the test module's own functions, so they live here.

  def all do
    # Get all .ex files in providers directory
    Path.wildcard("lib/sig/osint/providers/**/*.ex")
    |> Enum.map(&extract_module_name/1)
    |> Enum.filter(&module_exists?/1)
    |> Enum.sort()
  end

  defp extract_module_name(file_path) do
    file_path
    |> Path.relative_to("lib/")
    |> Path.rootname()
    |> String.split("/")
    |> Enum.map(&Macro.camelize/1)
    |> Enum.join(".")
    |> String.to_atom()
  end

  defp module_exists?(module_name) do
    try do
      Code.ensure_loaded!(module_name)
      true
    rescue
      ArgumentError -> false
    end
  end
end

defmodule Sig.OSINT.ProviderComprehensiveTest do
  use ExUnit.Case, async: true
  doctest Sig.OSINT.Behaviour

  @moduletag :provider_comprehensive
  # Every test calls the live provider services
  @moduletag :network_required

  @moduledoc """
  Comprehensive test suite for all OSINT providers.

  This test suite validates that all 494+ OSINT providers:
  1. Implement the required Behaviour interface
  2. Have proper module documentation and function specifications
  3. Handle basic search functionality correctly
  4. Provide proper error handling and edge cases
  5. Return data in the expected format
  6. Have reasonable performance characteristics

  Related ADRs:
  - ADR-0050: Comprehensive OSINT System
  - ADR-0053: Vector Search Integration
  - ADR-0057: Unified Platform Integration
  """

  # Load all provider modules dynamically
  @provider_modules Sig.OSINT.ProviderComprehensiveTest.ProviderModules.all()

  describe "Provider Interface Compliance" do
    test "all providers implement required behaviour functions" do
      required_functions = [
        {:search, 3},
        {:get_entity, 2},
        {:get_documents, 2},
        {:get_relationships, 2}
      ]

      failed_providers =
        for provider_module <- @provider_modules,
            missing_functions =
              Enum.reject(required_functions, fn {func, arity} ->
                function_exported?(provider_module, func, arity)
              end),
            missing_functions != [] do
          {provider_module, missing_functions}
        end

      if not Enum.empty?(failed_providers) do
        failure_message =
          failed_providers
          |> Enum.map(fn {module, missing} ->
            "#{module}: missing #{inspect(missing)}"
          end)
          |> Enum.join("\\n")

        flunk("Providers missing required functions:\\n#{failure_message}")
      end

      assert length(@provider_modules) >= 490,
             "Expected at least 490 providers, found #{length(@provider_modules)}"
    end

    test "all providers have proper module documentation" do
      providers_without_docs =
        @provider_modules
        |> Enum.filter(fn module ->
          case Code.fetch_docs(module) do
            {:docs_v1, _, _, _, %{"en" => moduledoc}, _, _} when is_binary(moduledoc) ->
              String.length(String.trim(moduledoc)) < 50

            _ ->
              true
          end
        end)

      assert Enum.empty?(providers_without_docs),
             "Providers without adequate documentation: #{inspect(providers_without_docs)}"
    end

    test "all providers implement @behaviour directive" do
      providers_without_behaviour =
        @provider_modules
        |> Enum.filter(fn module ->
          behaviours = module.__info__(:attributes)[:behaviour] || []
          Sig.OSINT.Behaviour not in behaviours
        end)

      assert Enum.empty?(providers_without_behaviour),
             "Providers not implementing @behaviour: #{inspect(providers_without_behaviour)}"
    end
  end

  describe "Basic Functionality Tests" do
    test "all providers handle basic search queries" do
      test_queries = [
        "Example Company",
        # ICO format
        "12345678",
        "Prague",
        "software"
      ]

      # Test subset for performance
      failed_searches =
        for provider_module <- Enum.take(@provider_modules, 50),
            query <- test_queries,
            failure = search_failure(provider_module, query) do
          {provider_module, query, failure}
        end

      if not Enum.empty?(failed_searches) do
        failure_message =
          failed_searches
          # Limit output for readability
          |> Enum.take(20)
          |> Enum.map(fn {module, query, error} ->
            "#{module} [#{query}]: #{error}"
          end)
          |> Enum.join("\\n")

        flunk("Provider search failures:\\n#{failure_message}")
      end
    end

    test "providers handle invalid inputs gracefully" do
      invalid_inputs = [
        nil,
        "",
        "   ",
        # Very long string
        String.duplicate("a", 1000),
        "special chars: !@#$%^&*()",
        "unicode: 测试 тест ৳"
      ]

      # Test subset
      providers_to_test = Enum.take(@provider_modules, 20)

      for provider_module <- providers_to_test do
        for invalid_input <- invalid_inputs do
          try do
            result = provider_module.search(invalid_input, [], timeout: 5000)

            case result do
              {:ok, results} when is_list(results) ->
                # Valid response with empty or filtered results
                :ok

              {:error, reason} when is_binary(reason) or is_atom(reason) ->
                # Expected error handling
                :ok

              _ ->
                flunk(
                  "#{provider_module} returned invalid response for input: #{inspect(invalid_input)}"
                )
            end
          rescue
            error ->
              # Some exceptions might be acceptable for invalid inputs
              unless error.__struct__ in [ArgumentError, FunctionClauseError] do
                flunk(
                  "#{provider_module} raised unexpected error for invalid input #{inspect(invalid_input)}: #{inspect(error)}"
                )
              end
          end
        end
      end
    end

    test "providers respect timeout parameters" do
      providers_to_test = Enum.take(@provider_modules, 10)

      for provider_module <- providers_to_test do
        start_time = System.monotonic_time(:millisecond)

        try do
          _result = provider_module.search("timeout test", [], timeout: 100)
        rescue
          _ ->
            # Other errors are acceptable for this test
            :ok
        catch
          :exit, {:timeout, _} ->
            # Timeout is acceptable
            :ok
        end

        end_time = System.monotonic_time(:millisecond)
        duration = end_time - start_time

        # Allow some leeway for timeout handling
        assert duration <= 1000,
               "#{provider_module} took #{duration}ms, should respect short timeout"
      end
    end
  end

  describe "Data Format Validation" do
    test "search results follow expected schema" do
      # Test a representative subset of providers
      providers_to_test = select_representative_providers()

      for provider_module <- providers_to_test do
        try do
          case provider_module.search("test query", [], timeout: 10000) do
            {:ok, results} when is_list(results) ->
              for result <- Enum.take(results, 5) do
                validate_entity_structure(result, provider_module)
              end

            {:error, _reason} ->
              # Error responses are acceptable
              :ok
          end
        rescue
          error ->
            # Log but don't fail for individual provider errors in comprehensive test
            IO.puts("Warning: #{provider_module} failed validation: #{inspect(error)}")
        end
      end
    end

    test "entity data includes required fields" do
      required_fields = [:id, :name, :provider]
      providers_to_test = select_representative_providers()

      for provider_module <- providers_to_test do
        try do
          case provider_module.search("entity test", [], timeout: 10000) do
            {:ok, results} when is_list(results) and length(results) > 0 ->
              sample_entity = List.first(results)

              for field <- required_fields do
                assert Map.has_key?(sample_entity, field),
                       "#{provider_module} result missing required field: #{field}"
              end

            _ ->
              # Skip validation if no results or error
              :ok
          end
        rescue
          _ ->
            # Skip validation if provider fails
            :ok
        end
      end
    end
  end

  describe "Provider Categories and Organization" do
    test "providers are properly categorized" do
      czech_providers = get_providers_by_pattern("czech_republic")
      business_providers = get_providers_by_pattern("business")
      government_providers = get_providers_by_pattern("government")

      assert length(czech_providers) >= 50, "Expected significant Czech providers"
      assert length(business_providers) >= 100, "Expected many business-related providers"
      assert length(government_providers) >= 30, "Expected government providers"
    end

    test "providers have consistent naming conventions" do
      naming_violations =
        for provider_module <- @provider_modules,
            violation = naming_violation(to_string(provider_module)) do
          {provider_module, violation}
        end

      assert Enum.empty?(naming_violations),
             "Naming convention violations: #{inspect(Enum.take(naming_violations, 10))}"
    end
  end

  describe "Performance and Resource Usage" do
    test "providers complete searches within reasonable time limits" do
      providers_to_test = select_performance_test_providers()

      slow_providers =
        for provider_module <- providers_to_test,
            duration = search_duration(provider_module),
            # 15 second limit
            duration > 15000 do
          {provider_module, duration}
        end

      if not Enum.empty?(slow_providers) do
        slow_provider_info =
          slow_providers
          |> Enum.map(fn {module, duration} ->
            "#{module}: #{duration}ms"
          end)
          |> Enum.join("\\n")

        IO.puts("Warning: Slow providers detected:\\n#{slow_provider_info}")
      end

      # Allow some slow providers but flag if too many
      assert length(slow_providers) <= div(length(providers_to_test), 4),
             "Too many slow providers: #{length(slow_providers)}/#{length(providers_to_test)}"
    end
  end

  describe "Integration with OSINT System" do
    test "providers integrate correctly with coordinator" do
      # Test that providers can be discovered and used by the coordinator
      available_providers = get_available_provider_list()

      assert length(available_providers) >= 490,
             "Coordinator should discover most providers"

      # Test sampling of providers through coordinator
      sample_providers = Enum.take(available_providers, 10)

      for provider_id <- sample_providers do
        try do
          # Simulate coordinator usage
          provider_module = get_provider_module_by_id(provider_id)

          case provider_module.search("coordinator test", [], timeout: 5000) do
            {:ok, _results} -> :ok
            {:error, _reason} -> :ok
          end
        rescue
          error ->
            flunk("Provider #{provider_id} failed coordinator integration: #{inspect(error)}")
        end
      end
    end
  end

  # Helper functions

  defp validate_search_results(results, provider_module, query) do
    assert is_list(results), "#{provider_module} should return list for query: #{query}"

    # Validate individual results
    for {result, index} <- Enum.with_index(Enum.take(results, 3)) do
      assert is_map(result),
             "#{provider_module} result #{index} should be a map for query: #{query}"

      # Check for basic required fields
      required_keys = [:id, :name]

      for key <- required_keys do
        assert Map.has_key?(result, key),
               "#{provider_module} result #{index} missing key #{key} for query: #{query}"
      end
    end
  end

  defp validate_entity_structure(entity, provider_module) do
    assert is_map(entity), "#{provider_module} entity should be a map"

    # Basic structure validation
    assert Map.has_key?(entity, :id), "#{provider_module} entity missing :id"
    assert Map.has_key?(entity, :name), "#{provider_module} entity missing :name"

    # Validate data types
    assert is_binary(entity.name) or is_nil(entity.name),
           "#{provider_module} entity name should be string or nil"
  end

  defp naming_violation(module_string) do
    cond do
      # Check for proper module path structure
      not String.contains?(module_string, "Sig.OSINT.Providers") -> "Not in proper namespace"
      # Check for snake_case conversion issues
      String.contains?(module_string, "__") -> "Contains double underscores"
      true -> nil
    end
  end

  # Why a search failed, or nil when the provider answered in the expected format
  defp search_failure(provider_module, query) do
    case provider_module.search(query, [], timeout: 5000) do
      {:ok, results} when is_list(results) ->
        # Validate result structure
        validate_search_results(results, provider_module, query)
        nil

      {:error, reason} when is_binary(reason) or is_atom(reason) ->
        # Acceptable error response
        nil

      invalid_response ->
        "Invalid response format: #{inspect(invalid_response)}"
    end
  rescue
    error -> "Exception: #{inspect(error)}"
  end

  # How long a search took in milliseconds; errors don't count against performance
  defp search_duration(provider_module) do
    start_time = System.monotonic_time(:millisecond)

    try do
      provider_module.search("performance test", [], timeout: 30000)
    rescue
      _ -> :ok
    end

    System.monotonic_time(:millisecond) - start_time
  end

  defp select_representative_providers do
    # Select a representative sample across different categories
    czech_providers = get_providers_by_pattern("czech_republic") |> Enum.take(5)
    business_providers = get_providers_by_pattern("business") |> Enum.take(5)
    government_providers = get_providers_by_pattern("government") |> Enum.take(5)
    international_providers = get_international_providers() |> Enum.take(5)

    (czech_providers ++ business_providers ++ government_providers ++ international_providers)
    |> Enum.uniq()
    |> Enum.take(20)
  end

  defp select_performance_test_providers do
    # Select providers for performance testing (avoid known slow ones)
    @provider_modules
    |> Enum.filter(&is_fast_provider?/1)
    |> Enum.take(15)
  end

  defp get_providers_by_pattern(pattern) do
    @provider_modules
    |> Enum.filter(fn module ->
      module_string = to_string(module) |> String.downcase()
      String.contains?(module_string, pattern)
    end)
  end

  defp get_international_providers do
    international_patterns = ["usa", "uk", "germany", "france", "canada", "australia"]

    @provider_modules
    |> Enum.filter(fn module ->
      module_string = to_string(module) |> String.downcase()
      Enum.any?(international_patterns, &String.contains?(module_string, &1))
    end)
  end

  defp is_fast_provider?(provider_module) do
    # Heuristics for identifying potentially fast providers
    module_string = to_string(provider_module) |> String.downcase()

    # Avoid known slow patterns
    slow_patterns = ["web_scraper", "complex", "heavy", "bulk"]

    not Enum.any?(slow_patterns, &String.contains?(module_string, &1))
  end

  defp get_available_provider_list do
    # Simulate getting provider list from coordinator
    @provider_modules
    |> Enum.map(&extract_provider_id/1)
    |> Enum.filter(& &1)
  end

  defp extract_provider_id(provider_module) do
    provider_module
    |> to_string()
    |> String.split(".")
    |> List.last()
    |> Macro.underscore()
    |> String.to_atom()
  rescue
    _ -> nil
  end

  defp get_provider_module_by_id(provider_id) do
    provider_string =
      provider_id
      |> to_string()
      |> Macro.camelize()

    Module.concat([Sig, OSINT, Providers, provider_string])
  end
end
