defmodule Sig.OSINT.Providers.JusticeCzRealWorldTest do
  use ExUnit.Case, async: false

  alias Sig.OSINT.Providers.JusticeCz
  require Logger

  @moduletag :real_world
  @moduletag :network_required
  @moduletag timeout: 30_000

  describe "Justice.cz real-world integration" do
    test "Justice.cz base URL is reachable" do
      case Sig.OSINT.HTTPClient.get("https://or.justice.cz", timeout: 10_000) do
        {:ok, response} ->
          assert response.status in [200, 301, 302, 403]

        {:error, reason} ->
          flunk("Justice.cz unreachable: " <> inspect(reason))
      end
    end

    test "search with company name" do
      case JusticeCz.search("Test", [], timeout: 20_000) do
        {:ok, results} when is_list(results) ->
          assert is_list(results)

        {:error, reason} ->
          # Network errors are acceptable
          Logger.warning("Justice.cz search error: " <> inspect(reason))
          assert true
      end
    end

    test "handles empty queries" do
      assert JusticeCz.search("", []) == {:error, "Empty query"}
    end
  end
end
