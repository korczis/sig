defmodule Sig.OSINT.Providers.SecEdgarHTTPTest do
  @moduledoc """
  The SEC EDGAR provider against `Req.Test` stubs of `Sig.OSINT.HTTPClient`
  (config/test.exs): how it maps the HTTP answers to the provider contract, and how it
  reads a query map. Hand-written, so it lives apart from the generated
  `sec_edgar_test.exs`, which a regeneration rewrites.
  """

  use ExUnit.Case, async: true

  alias Sig.OSINT.Providers.SecEdgar

  # Sig.OSINT.HTTPClient logs every non-2xx answer
  @moduletag :capture_log

  defp stub_sec(status, body) do
    test_pid = self()

    Req.Test.stub(Sig.OSINT.HTTPClient, fn conn ->
      send(test_pid, {:sec_request, conn.request_path})
      conn |> Plug.Conn.put_status(status) |> Req.Test.json(body)
    end)
  end

  test "describes itself as a live US provider" do
    assert %{id: :sec_edgar, country: "US", primary: true, live: true} = SecEdgar.provider_info()
    assert Sig.OSINT.Providers.provider_exists?(SecEdgar)
  end

  test "searches a query map by its CIK, else by its identifier" do
    stub_sec(200, %{"entityName" => "Apple Inc.", "cik" => 320_193})

    for query <- [%{cik: "320193"}, %{"cik" => "320193", name: "Apple"}, %{id: "320193"}] do
      assert {:ok, [%{id: "320193", name: "Apple Inc."}]} = SecEdgar.search(query, timeout: 1_000)
      assert_received {:sec_request, "/api/xbrl/companyfacts/CIK0000320193.json"}
    end

    # A map without any search text is an empty query
    assert SecEdgar.search(%{cik: "", country: "US"}) == {:error, "Empty query"}
  end

  test "an unknown CIK is not found, without a retry" do
    stub_sec(404, %{"message" => "Not Found"})

    assert SecEdgar.get_entity("320193", timeout: 1_000) == {:error, :not_found}
    assert_received {:sec_request, "/api/xbrl/companyfacts/CIK0000320193.json"}
    refute_received {:sec_request, _path}

    assert SecEdgar.get_documents("320193", timeout: 1_000) == {:error, :not_found}
    assert_received {:sec_request, "/submissions/CIK0000320193.json"}
  end

  test "any other error is reported with its status" do
    stub_sec(403, %{"message" => "Forbidden"})

    assert {:error, "Entity fetch failed: " <> reason} = SecEdgar.get_entity("320193", [])
    assert reason =~ "403"

    assert {:error, "Submissions fetch failed: " <> reason} = SecEdgar.get_documents("320193", [])
    assert reason =~ "403"
  end
end
