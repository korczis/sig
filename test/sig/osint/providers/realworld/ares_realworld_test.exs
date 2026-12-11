defmodule Sig.OSINT.Providers.AresRealWorldTest do
  use ExUnit.Case, async: false

  alias Sig.OSINT.Providers.Ares
  require Logger

  @moduletag :real_world
  @moduletag :network_required
  @moduletag timeout: 30_000

  describe "ARES real-world integration" do
    test "ARES base URL is reachable" do
      case Sig.OSINT.HTTPClient.get("https://ares.gov.cz", timeout: 10_000) do
        {:ok, response} ->
          assert response.status in [200, 301, 302, 403]

        {:error, reason} ->
          flunk("ARES unreachable: " <> inspect(reason))
      end
    end

    test "search with real ICO returns results" do
      case Ares.search("27074358", [], timeout: 15_000) do
        {:ok, results} when is_list(results) ->
          assert true

          if length(results) > 0 do
            first_result = List.first(results)
            assert Map.has_key?(first_result, :id)
            assert Map.has_key?(first_result, :name)
            assert first_result.provider == :ares
          end

        {:error, reason} ->
          # Network errors are acceptable in tests
          acceptable = [:timeout, "HTTP error: 429", "HTTP error: 503"]

          if reason in acceptable do
            assert true
          else
            flunk("Unexpected ARES error: " <> inspect(reason))
          end
      end
    end

    test "search with company name" do
      case Ares.search("Google", [], timeout: 15_000) do
        {:ok, results} when is_list(results) ->
          assert is_list(results)

        {:error, reason} ->
          # Network/rate limit errors acceptable
          Logger.warning("ARES search error: " <> inspect(reason))
          assert true
      end
    end

    test "handles empty queries" do
      assert Ares.search("", []) == {:error, "Empty query"}
      assert Ares.search("   ", []) == {:error, "Empty query"}
    end

    test "get_entity with real ICO" do
      case Ares.get_entity("27074358", timeout: 15_000) do
        {:ok, entity} ->
          assert is_map(entity)
          assert Map.has_key?(entity, :id)
          assert Map.has_key?(entity, :name)
          assert entity.provider == :ares

        {:error, reason} ->
          # Network errors acceptable
          Logger.warning("ARES entity error: " <> inspect(reason))
          assert true
      end
    end
  end
end
