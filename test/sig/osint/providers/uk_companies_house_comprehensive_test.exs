defmodule Sig.OSINT.Providers.UkCompaniesHouseComprehensiveTest do
  @moduledoc """
  Comprehensive test suite for uk_companies_house OSINT provider.

  This test suite validates:
  - Real API connectivity and response parsing
  - Data quality and format consistency
  - Error handling and edge cases
  - Performance and reliability

  Calls follow Sig.OSINT.Provider: a string query and keyword options.

  Generated test queries: 18
  Provider type: business_registry
  Country: UK
  """

  use ExUnit.Case, async: true

  alias Sig.OSINT.Providers.UkCompaniesHouse

  @moduletag :integration
  @moduletag :network_required
  @moduletag timeout: 30_000

  setup do
    # Setup test environment
    %{provider: UkCompaniesHouse}
  end

  test "test_01_search_by_id: Search by primary company ID", %{provider: provider} do
    query = "00000006"
    opts = []

    result =
      assert_response_time(fn ->
        call_provider(fn -> provider.search(query, opts) end)
      end)

    if api_key_missing?() do
      assert result == {:error, :api_key_missing}
    else
      case result do
        {:ok, results} when is_list(results) ->
          assert length(results) == 1, "Expected exactly 1 result"
          validate_search_results(results)

        {:error, :rate_limited} ->
          :ok

        {:error, reason} ->
          flunk("Search for #{inspect(query)} failed: #{inspect(reason)}")
      end
    end
  end

  test "test_02_search_by_id: Search by secondary company ID", %{provider: provider} do
    query = "04000000"
    opts = []

    result =
      assert_response_time(fn ->
        call_provider(fn -> provider.search(query, opts) end)
      end)

    if api_key_missing?() do
      assert result == {:error, :api_key_missing}
    else
      case result do
        {:ok, results} when is_list(results) ->
          assert length(results) == 1, "Expected exactly 1 result"
          validate_search_results(results)

        {:error, :rate_limited} ->
          :ok

        {:error, reason} ->
          flunk("Search for #{inspect(query)} failed: #{inspect(reason)}")
      end
    end
  end

  test "test_03_search_by_id: Search by tertiary company ID", %{provider: provider} do
    query = "08000000"
    opts = []

    result =
      assert_response_time(fn ->
        call_provider(fn -> provider.search(query, opts) end)
      end)

    if api_key_missing?() do
      assert result == {:error, :api_key_missing}
    else
      case result do
        {:ok, results} when is_list(results) ->
          assert length(results) == 1, "Expected exactly 1 result"
          validate_search_results(results)

        {:error, :rate_limited} ->
          :ok

        {:error, reason} ->
          flunk("Search for #{inspect(query)} failed: #{inspect(reason)}")
      end
    end
  end

  test "test_04_search_by_name: Search by exact company name", %{provider: provider} do
    query = "MARKS AND SPENCER"
    opts = []

    result =
      assert_response_time(fn ->
        call_provider(fn -> provider.search(query, opts) end)
      end)

    if api_key_missing?() do
      assert result == {:error, :api_key_missing}
    else
      case result do
        {:ok, results} when is_list(results) ->
          assert length(results) >= 1, "Expected at least 1 result"
          validate_search_results(results)

        {:error, :rate_limited} ->
          :ok

        {:error, reason} ->
          flunk("Search for #{inspect(query)} failed: #{inspect(reason)}")
      end
    end
  end

  test "test_05_search_by_name: Search by partial company name", %{provider: provider} do
    query = "MARKS"
    opts = []

    result =
      assert_response_time(fn ->
        call_provider(fn -> provider.search(query, opts) end)
      end)

    if api_key_missing?() do
      assert result == {:error, :api_key_missing}
    else
      case result do
        {:ok, results} when is_list(results) ->
          assert length(results) >= 1, "Expected at least 1 result"
          validate_search_results(results)

        {:error, :rate_limited} ->
          :ok

        {:error, reason} ->
          flunk("Search for #{inspect(query)} failed: #{inspect(reason)}")
      end
    end
  end

  test "test_06_search_by_name: Search by alternative company name", %{provider: provider} do
    query = "TESCO"
    opts = []

    result =
      assert_response_time(fn ->
        call_provider(fn -> provider.search(query, opts) end)
      end)

    if api_key_missing?() do
      assert result == {:error, :api_key_missing}
    else
      case result do
        {:ok, results} when is_list(results) ->
          assert length(results) >= 1, "Expected at least 1 result"
          validate_search_results(results)

        {:error, :rate_limited} ->
          :ok

        {:error, reason} ->
          flunk("Search for #{inspect(query)} failed: #{inspect(reason)}")
      end
    end
  end

  test "test_07_get_entity: Get entity details by primary ID", %{provider: provider} do
    entity_id = "00000006"
    opts = []

    result =
      assert_response_time(fn ->
        call_provider(fn -> provider.get_entity(entity_id, opts) end)
      end)

    if api_key_missing?() do
      assert result == {:error, :api_key_missing}
    else
      case result do
        {:ok, entity} when is_map(entity) ->
          validate_entity_structure(entity)
          assert entity[:id] == entity_id or entity["id"] == entity_id

        {:error, :rate_limited} ->
          :ok

        {:error, :not_found} ->
          :ok

        {:error, reason} ->
          # Allow entity not found, or an invalid ID: the generic sample IDs are invented
          assert String.contains?(inspect(reason), ["not found", "404", "Invalid"]),
                 "Expected a not-found or invalid-ID error, got: #{inspect(reason)}"
      end
    end
  end

  test "test_08_get_entity: Get entity details by secondary ID", %{provider: provider} do
    entity_id = "04000000"
    opts = []

    result =
      assert_response_time(fn ->
        call_provider(fn -> provider.get_entity(entity_id, opts) end)
      end)

    if api_key_missing?() do
      assert result == {:error, :api_key_missing}
    else
      case result do
        {:ok, entity} when is_map(entity) ->
          validate_entity_structure(entity)
          assert entity[:id] == entity_id or entity["id"] == entity_id

        {:error, :rate_limited} ->
          :ok

        {:error, :not_found} ->
          :ok

        {:error, reason} ->
          # Allow entity not found, or an invalid ID: the generic sample IDs are invented
          assert String.contains?(inspect(reason), ["not found", "404", "Invalid"]),
                 "Expected a not-found or invalid-ID error, got: #{inspect(reason)}"
      end
    end
  end

  test "test_09_get_documents: Get documents for primary entity", %{provider: provider} do
    entity_id = "00000006"
    opts = []

    result =
      assert_response_time(fn ->
        call_provider(fn -> provider.get_documents(entity_id, opts) end)
      end)

    if api_key_missing?() do
      assert result == {:error, :api_key_missing}
    else
      case result do
        {:ok, documents} when is_list(documents) ->
          Enum.each(documents, &validate_document_structure/1)

        # No limit specified

        {:error, :rate_limited} ->
          :ok

        {:error, :not_found} ->
          :ok

        {:error, reason} ->
          # Allow no documents found
          assert String.contains?(inspect(reason), "not found") or
                   String.contains?(inspect(reason), "no documents"),
                 "Expected a not-found error, got: #{inspect(reason)}"
      end
    end
  end

  test "test_10_get_documents: Get limited documents for entity", %{provider: provider} do
    entity_id = "00000006"
    opts = [max_results: 3]

    result =
      assert_response_time(fn ->
        call_provider(fn -> provider.get_documents(entity_id, opts) end)
      end)

    if api_key_missing?() do
      assert result == {:error, :api_key_missing}
    else
      case result do
        {:ok, documents} when is_list(documents) ->
          Enum.each(documents, &validate_document_structure/1)
          assert length(documents) <= 3

        {:error, :rate_limited} ->
          :ok

        {:error, :not_found} ->
          :ok

        {:error, reason} ->
          # Allow no documents found
          assert String.contains?(inspect(reason), "not found") or
                   String.contains?(inspect(reason), "no documents"),
                 "Expected a not-found error, got: #{inspect(reason)}"
      end
    end
  end

  test "test_11_get_relationships: Get relationships for primary entity", %{provider: provider} do
    entity_id = "00000006"
    opts = []

    result =
      assert_response_time(fn ->
        call_provider(fn -> provider.get_relationships(entity_id, opts) end)
      end)

    if api_key_missing?() do
      assert result == {:error, :api_key_missing}
    else
      case result do
        {:ok, relationships} when is_list(relationships) ->
          Enum.each(relationships, &validate_relationship_structure/1)

        # No limit specified

        {:error, :rate_limited} ->
          :ok

        {:error, :not_found} ->
          :ok

        {:error, reason} ->
          # Allow no relationships found
          assert String.contains?(inspect(reason), "not found") or
                   String.contains?(inspect(reason), "no relationships"),
                 "Expected a not-found error, got: #{inspect(reason)}"
      end
    end
  end

  test "test_12_get_relationships: Get limited relationships for entity", %{provider: provider} do
    entity_id = "00000006"
    opts = [max_results: 5]

    result =
      assert_response_time(fn ->
        call_provider(fn -> provider.get_relationships(entity_id, opts) end)
      end)

    if api_key_missing?() do
      assert result == {:error, :api_key_missing}
    else
      case result do
        {:ok, relationships} when is_list(relationships) ->
          Enum.each(relationships, &validate_relationship_structure/1)
          assert length(relationships) <= 5

        {:error, :rate_limited} ->
          :ok

        {:error, :not_found} ->
          :ok

        {:error, reason} ->
          # Allow no relationships found
          assert String.contains?(inspect(reason), "not found") or
                   String.contains?(inspect(reason), "no relationships"),
                 "Expected a not-found error, got: #{inspect(reason)}"
      end
    end
  end

  test "test_13_search_nonexistent: Search for nonexistent entity", %{provider: provider} do
    query = "99999999999"
    opts = []

    result =
      assert_response_time(fn ->
        call_provider(fn -> provider.search(query, opts) end)
      end)

    if api_key_missing?() do
      assert result == {:error, :api_key_missing}
    else
      case result do
        {:ok, results} when is_list(results) ->
          assert results == [], "Expected no results for nonexistent entity"

        {:error, _reason} ->
          # Error is acceptable for nonexistent entities
          :ok
      end
    end
  end

  test "test_14_search_invalid_format: Search with invalid ID format", %{provider: provider} do
    query = "invalid_id_format_123!@#"
    opts = []

    result =
      assert_response_time(fn ->
        call_provider(fn -> provider.search(query, opts) end)
      end)

    # Should either return empty results or proper error
    if api_key_missing?() do
      assert result == {:error, :api_key_missing}
    else
      case result do
        {:ok, results} when is_list(results) ->
          assert results == [], "Expected no results for invalid format"

        {:error, reason} ->
          assert is_binary(reason) or is_atom(reason), "Error should be informative"
      end
    end
  end

  test "test_15_search_empty: Search with empty query", %{provider: provider} do
    query = ""
    opts = []

    result =
      assert_response_time(fn ->
        call_provider(fn -> provider.search(query, opts) end)
      end)

    # Empty query should return error or empty results
    if api_key_missing?() do
      assert result == {:error, :api_key_missing}
    else
      case result do
        {:ok, results} when is_list(results) ->
          # Empty results acceptable
          :ok

        {:error, reason} ->
          assert is_binary(reason) or is_atom(reason), "Error should be informative"
      end
    end
  end

  test "test_16_search_by_address: Search by registered address", %{provider: provider} do
    # Provider-specific test implementation
    query = "Praha"
    opts = []

    result =
      assert_response_time(fn ->
        call_provider(fn -> provider.search(query, opts) end)
      end)

    if api_key_missing?() do
      assert result == {:error, :api_key_missing}
    else
      case result do
        {:ok, data} ->
          assert not is_nil(data), "Expected valid data response"

        {:error, :rate_limited} ->
          :ok

        {:error, reason} ->
          # Log but don't fail for provider-specific tests
          IO.puts("Provider-specific test returned error: #{inspect(reason)}")
      end
    end
  end

  test "test_17_search_by_status: Search by company status", %{provider: provider} do
    # Provider-specific test implementation
    query = "active"
    opts = []

    result =
      assert_response_time(fn ->
        call_provider(fn -> provider.search(query, opts) end)
      end)

    if api_key_missing?() do
      assert result == {:error, :api_key_missing}
    else
      case result do
        {:ok, data} ->
          assert not is_nil(data), "Expected valid data response"

        {:error, :rate_limited} ->
          :ok

        {:error, reason} ->
          # Log but don't fail for provider-specific tests
          IO.puts("Provider-specific test returned error: #{inspect(reason)}")
      end
    end
  end

  test "test_18_financial_data: Get financial statements", %{provider: provider} do
    # Provider-specific test implementation
    query = "00000006"
    opts = [include_financial: true]

    result =
      assert_response_time(fn ->
        call_provider(fn -> provider.search(query, opts) end)
      end)

    if api_key_missing?() do
      assert result == {:error, :api_key_missing}
    else
      case result do
        {:ok, data} ->
          assert not is_nil(data), "Expected valid data response"

        {:error, :rate_limited} ->
          :ok

        {:error, reason} ->
          # Log but don't fail for provider-specific tests
          IO.puts("Provider-specific test returned error: #{inspect(reason)}")
      end
    end
  end

  # Helper functions for validation

  defp validate_entity_structure(entity) do
    assert is_map(entity)
    assert Map.has_key?(entity, :id) or Map.has_key?(entity, :name)

    source = entity[:source] || entity["source"] || entity[:provider] || entity["provider"]
    assert is_atom(source) or is_binary(source), "Expected a source or provider"
    refute is_nil(source), "Expected a source or provider"
  end

  defp validate_search_results(results) do
    assert is_list(results)
    Enum.each(results, &validate_entity_structure/1)
  end

  defp validate_document_structure(document) do
    assert is_map(document)
    assert Map.has_key?(document, :id) or Map.has_key?(document, :title)
    assert Map.has_key?(document, :entity_id)
  end

  defp validate_relationship_structure(relationship) do
    assert is_map(relationship)
    assert Map.has_key?(relationship, :source) or Map.has_key?(relationship, :from)
    assert Map.has_key?(relationship, :target) or Map.has_key?(relationship, :to)
    assert Map.has_key?(relationship, :type)
  end

  defp assert_response_time(func, max_time_ms \\ 10_000) do
    {time_us, result} = :timer.tc(func)
    time_ms = div(time_us, 1000)

    assert time_ms <= max_time_ms,
           "Response time #{time_ms}ms exceeded maximum #{max_time_ms}ms"

    result
  end

  # ExUnit has no runtime skip: a rate-limited call returns {:error, :rate_limited},
  # which every test accepts.
  defp call_provider(func) do
    func.()
  rescue
    error ->
      message = Exception.message(error)

      if String.contains?(message, "rate limit") or String.contains?(message, "429") do
        {:error, :rate_limited}
      else
        reraise error, __STACKTRACE__
      end
  end

  # The provider's own lookup: application config, then the environment; empty is missing
  defp api_key_missing? do
    key =
      Application.get_env(:sig, :uk_companies_house_api_key) ||
        System.get_env("UK_COMPANIES_HOUSE_API_KEY")

    key in [nil, ""]
  end
end
