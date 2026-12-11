defmodule Sig.OSINT.Providers.EuropeanSecuritiesAuthorityTest do
  use ExUnit.Case, async: true
  alias Sig.OSINT.Providers.EuropeanSecuritiesAuthority, as: Provider

  @moduletag :provider_test
  @moduletag provider: :european_securities_authority
  @moduletag category: :general

  # Calls follow Sig.OSINT.Provider: a string query and keyword options. They go through
  # the context's `provider`, not the alias: the compiler would otherwise infer this one
  # module's return type (a stub never errs) and flag the contract's other clauses.
  describe "european_securities_authority provider" do
    setup do
      %{provider: Provider}
    end

    test "implements the Sig.OSINT.Provider functions" do
      assert Code.ensure_loaded?(Provider)
      assert function_exported?(Provider, :search, 2)
      assert function_exported?(Provider, :get_entity, 2)
      assert function_exported?(Provider, :get_documents, 2)
      assert function_exported?(Provider, :get_relationships, 2)
    end

    test "search function returns proper format", %{provider: provider} do
      case provider.search("test query", timeout: 5000) do
        {:ok, results} when is_list(results) ->
          assert true

        {:error, reason} when is_binary(reason) or is_atom(reason) ->
          assert true

        other ->
          flunk("Invalid response format from search/2: #{inspect(other)}")
      end
    end

    test "get_entity function handles basic input", %{provider: provider} do
      case provider.get_entity("test_id", []) do
        {:ok, entity} when is_map(entity) ->
          assert Map.has_key?(entity, :id)
          assert Map.has_key?(entity, :name)

        {:error, _reason} ->
          assert true

        other ->
          flunk("Invalid response format from get_entity/2: #{inspect(other)}")
      end
    end

    test "get_documents function returns list", %{provider: provider} do
      case provider.get_documents("test_entity_id", []) do
        {:ok, documents} when is_list(documents) ->
          assert true

        {:error, _reason} ->
          assert true

        other ->
          flunk("Invalid response format from get_documents/2: #{inspect(other)}")
      end
    end

    test "get_relationships function returns list", %{provider: provider} do
      case provider.get_relationships("test_entity_id", []) do
        {:ok, relationships} when is_list(relationships) ->
          assert true

        {:error, _reason} ->
          assert true

        other ->
          flunk("Invalid response format from get_relationships/2: #{inspect(other)}")
      end
    end

    test "handles timeout properly", %{provider: provider} do
      start_time = System.monotonic_time(:millisecond)

      try do
        provider.search("timeout test", timeout: 100)
      rescue
        _ -> :ok
      catch
        :exit, {:timeout, _} -> :ok
      end

      end_time = System.monotonic_time(:millisecond)
      duration = end_time - start_time

      assert duration <= 1000, "Should respect timeout"
    end

    test "handles blank and oversized queries gracefully", %{provider: provider} do
      # search/2 takes a String.t() or a map; nil is outside the contract.
      invalid_inputs = ["", "   ", String.duplicate("x", 1000)]

      for input <- invalid_inputs do
        case provider.search(input, timeout: 5000) do
          {:ok, _results} -> :ok
          {:error, _reason} -> :ok
          _ -> flunk("Should handle invalid input: #{inspect(input)}")
        end
      end
    end
  end

  describe "integration tests" do
    @describetag :integration

    test "works with coordinator" do
      case Sig.OSINT.Coordinator.search("integration test", providers: [Provider], timeout: 5_000) do
        {:ok, %{results: results}} -> assert is_list(results)
        {:error, _reason} -> :ok
        other -> flunk("Coordinator integration failed: #{inspect(other)}")
      end
    end
  end
end
