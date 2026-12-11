defmodule Sig.OSINT.Providers.UkCompaniesHouseKeyTest do
  @moduledoc """
  UK Companies House consults its API key before anything else: without a key every call,
  an empty query included, answers `{:error, :api_key_missing}` and makes no request.
  """

  # Sets the application's API key, which every test of the provider reads
  use ExUnit.Case, async: false

  alias Sig.OSINT.Providers.UkCompaniesHouse

  setup do
    previous = Application.fetch_env(:sig, :uk_companies_house_api_key)
    test_pid = self()

    Req.Test.stub(Sig.OSINT.HTTPClient, fn conn ->
      send(test_pid, {:uk_request, conn.request_path})
      Req.Test.json(conn, %{"items" => []})
    end)

    on_exit(fn ->
      case previous do
        {:ok, key} -> Application.put_env(:sig, :uk_companies_house_api_key, key)
        :error -> Application.delete_env(:sig, :uk_companies_house_api_key)
      end
    end)
  end

  test "without a key every call is api_key_missing, an empty query too" do
    # An empty configured key counts as missing and hides the environment variable
    Application.put_env(:sig, :uk_companies_house_api_key, "")

    assert UkCompaniesHouse.search("", []) == {:error, :api_key_missing}
    assert UkCompaniesHouse.search("Google UK", []) == {:error, :api_key_missing}
    assert UkCompaniesHouse.get_entity("08085233", []) == {:error, :api_key_missing}
    refute_received {:uk_request, _path}
  end

  test "with a key an empty query is refused before any request" do
    Application.put_env(:sig, :uk_companies_house_api_key, "test-key")

    assert UkCompaniesHouse.search("  ", []) == {:error, "Empty query"}
    refute_received {:uk_request, _path}

    assert UkCompaniesHouse.search("Google UK", []) == {:ok, []}
    assert_received {:uk_request, "/search/companies"}
  end
end
