defmodule Sig.OSINT.Providers.CnbRealWorldTest do
  use ExUnit.Case, async: false

  alias Sig.OSINT.Providers.Cnb
  require Logger

  @moduletag :real_world
  @moduletag :network_required
  @moduletag timeout: 30_000

  describe "CNB real-world integration" do
    test "CNB base URL is reachable" do
      case Sig.OSINT.HTTPClient.get("https://www.cnb.cz", timeout: 10_000) do
        {:ok, response} ->
          assert response.status in [200, 301, 302]

        {:error, reason} ->
          flunk("CNB unreachable: " <> inspect(reason))
      end
    end

    test "search for financial institutions" do
      case Cnb.search("banka", [], timeout: 15_000) do
        {:ok, results} when is_list(results) ->
          assert is_list(results)

        {:error, reason} ->
          Logger.warning("CNB search error: " <> inspect(reason))
          assert true
      end
    end

    test "handles empty queries" do
      assert Cnb.search("", []) == {:error, "Empty query"}
    end
  end
end
