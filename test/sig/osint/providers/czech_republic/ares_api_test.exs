defmodule Sig.OSINT.Providers.CzechRepublic.AresApiTest do
  @moduledoc """
  The ARES REST client against `Req.Test` stubs of `Sig.OSINT.HTTPClient` (config/test.exs),
  answering as ARES does, plus the providers built on it. The live API is exercised by
  the `:network_required` provider tests.
  """

  use ExUnit.Case, async: true

  # Sig.OSINT.HTTPClient logs every 404 and 400 these stubs answer
  @moduletag :capture_log

  alias Sig.OSINT.Providers.CzechRepublic.AresApi
  alias Sig.OSINT.Providers.CzechRepublic.Business.ARES
  alias Sig.OSINT.Providers.{Ares, DPH, RES, Rzp}

  doctest AresApi

  @skoda %{
    "ico" => "00177041",
    "obchodniJmeno" => "Škoda Auto a.s.",
    "dic" => "CZ00177041",
    "pravniForma" => "121",
    "financniUrad" => "048",
    "datumVzniku" => "1990-11-20",
    "datumAktualizace" => "2026-06-05",
    "sidlo" => %{
      "kodStatu" => "CZ",
      "nazevObce" => "Mladá Boleslav",
      "nazevUlice" => "tř. Václava Klementa",
      "cisloDomovni" => 869,
      "psc" => 29_301,
      "textovaAdresa" => "tř. Václava Klementa 869, Mladá Boleslav II, 29301 Mladá Boleslav"
    },
    "seznamRegistraci" => %{
      "stavZdrojeDph" => "AKTIVNI",
      "stavZdrojeRes" => "AKTIVNI",
      "stavZdrojeRzp" => "AKTIVNI"
    }
  }

  @not_found %{"kod" => "NENALEZENO", "subKod" => "VYSTUP_SUBJEKT_NENALEZEN"}
  @too_many %{"kod" => "CHYBA_VSTUPU", "subKod" => "VYSTUP_PRILIS_MNOHO_VYSLEDKU"}

  # Answers like ARES: GET /<source>/<ico> and POST /<source>/vyhledat; records each request
  defp stub_ares(routes) do
    test_pid = self()

    Req.Test.stub(Sig.OSINT.HTTPClient, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_pid, {:ares_request, conn.method, conn.request_path, body})

      {status, json} = routes.(conn.method, conn.request_path, body)
      conn |> Plug.Conn.put_status(status) |> Req.Test.json(json)
    end)
  end

  defp path(source, rest), do: URI.parse(AresApi.url(source, rest)).path

  describe "get/3" do
    test "returns the decoded subject" do
      stub_ares(fn "GET", _path, _body -> {200, @skoda} end)

      assert AresApi.get(:subjects, "00177041") == {:ok, @skoda}
      assert_received {:ares_request, "GET", request_path, ""}
      assert request_path == path(:subjects, "00177041")
    end

    test "maps HTTP 404 to :not_found, without a retry" do
      stub_ares(fn "GET", _path, _body -> {404, @not_found} end)

      assert AresApi.get(:vr, "12345678") == {:error, :not_found}
      assert_received {:ares_request, "GET", _path, _body}
      refute_received {:ares_request, _method, _path, _body}
    end

    test "refuses a malformed IČO without a request" do
      for ico <- ["1234", "abcd1234", "123456789", "", nil] do
        assert AresApi.get(:subjects, ico) == {:error, :invalid_ico}
      end

      refute_received {:ares_request, _method, _path, _body}
    end
  end

  describe "search/3" do
    test "posts the filter as JSON" do
      stub_ares(fn "POST", _path, _body ->
        {200, %{"pocetCelkem" => 1, "ekonomickeSubjekty" => [@skoda]}}
      end)

      assert {:ok, %{"pocetCelkem" => 1}} =
               AresApi.search(:subjects, %{obchodniJmeno: "Škoda Auto", start: 0, pocet: 5})

      assert_received {:ares_request, "POST", request_path, body}
      assert request_path == path(:subjects, "vyhledat")
      assert Jason.decode!(body) == %{"obchodniJmeno" => "Škoda Auto", "start" => 0, "pocet" => 5}
    end

    test "maps a search matching too many subjects to :too_many_results" do
      stub_ares(fn "POST", _path, _body -> {400, @too_many} end)

      assert AresApi.search(:subjects, %{obchodniJmeno: "České"}) ==
               {:error, :too_many_results}
    end

    test "keeps any other bad request as {:bad_request, reason}" do
      stub_ares(fn "POST", _path, _body -> {400, %{"kod" => "CHYBA_VSTUPU"}} end)

      assert {:error, {:bad_request, %{"kod" => "CHYBA_VSTUPU"}}} = AresApi.search(:rzp, %{})
    end
  end

  describe "providers on ARES" do
    test "Ares looks an IČO up and treats an unknown one as no result" do
      stub_ares(fn
        "GET", "/ekonomicke-subjekty-v-be/rest/ekonomicke-subjekty/00177041", _ -> {200, @skoda}
        "GET", _path, _body -> {404, @not_found}
      end)

      assert {:ok, [entity]} = Ares.search("00177041", timeout: 1_000)
      assert %{id: "00177041", name: "Škoda Auto a.s.", provider: :ares} = entity
      assert Ares.search("12345678", []) == {:ok, []}
      assert Ares.search("99999999999", []) == {:ok, []}
      assert Ares.get_entity("12345678", []) == {:error, :not_found}
    end

    test "Ares searches names with POST, not as an IČO" do
      stub_ares(fn "POST", _path, _body ->
        {200, %{"pocetCelkem" => 1, "ekonomickeSubjekty" => [@skoda]}}
      end)

      assert {:ok, [%{ico: "00177041"}]} = Ares.search("Škoda Auto", max_results: 3)
      assert_received {:ares_request, "POST", _path, body}
      assert %{"obchodniJmeno" => "Škoda Auto", "pocet" => 3} = Jason.decode!(body)
    end

    test "Ares takes a query map, as Sig.OSINT.Provider.search/2 may pass" do
      stub_ares(fn
        "GET", _path, _body -> {200, @skoda}
        "POST", _path, _body -> {200, %{"pocetCelkem" => 1, "ekonomickeSubjekty" => [@skoda]}}
      end)

      # The identifier wins over the name; a map without either is an empty query
      assert {:ok, [%{ico: "00177041"}]} = Ares.search(%{id: "00177041", name: "Škoda"}, [])
      assert_received {:ares_request, "GET", _path, ""}

      assert {:ok, [%{ico: "00177041"}]} = Ares.search(%{"name" => "Škoda Auto"}, [])
      assert_received {:ares_request, "POST", _path, body}
      assert %{"obchodniJmeno" => "Škoda Auto"} = Jason.decode!(body)

      assert Ares.search(%{country: "CZ"}, []) == {:error, "Empty query"}
    end

    test "the nested ARES provider maps the subject and its tax registration" do
      stub_ares(fn "GET", _path, _body -> {200, @skoda} end)

      assert {:ok, entity} = ARES.get_entity("00177041")
      assert %{ico: "00177041", type: :company, status: :active, source: "ARES"} = entity
      assert entity.address.city == "Mladá Boleslav"
      assert entity.address.country == "CZ"
      assert %DateTime{} = entity.last_updated
      assert entity.financial == %{vat_number: "CZ00177041", tax_office: "048", vat_payer: true}

      assert {:ok, without} = ARES.get_entity("00177041", include_financial: false)
      refute Map.has_key?(without, :financial)
    end

    test "the nested ARES provider reads managers and owners from the public register" do
      register = %{
        "zaznamy" => [
          %{
            "primarniZaznam" => true,
            "statutarniOrgany" => [
              %{
                "clenoveOrganu" => [
                  %{
                    "nazevAngazma" => "Člen statutárního orgánu",
                    "datumZapisu" => "2020-01-01",
                    "fyzickaOsoba" => %{"jmeno" => "Jan", "prijmeni" => "Novák"}
                  },
                  %{
                    "datumVymazu" => "2019-01-01",
                    "fyzickaOsoba" => %{"jmeno" => "Old", "prijmeni" => "Member"}
                  }
                ]
              }
            ],
            "akcionari" => [
              %{
                "clenoveOrganu" => [
                  %{
                    "nazevAngazma" => "Akcionář",
                    "pravnickaOsoba" => %{"ico" => "00000001", "obchodniJmeno" => "Parent a.s."}
                  }
                ]
              }
            ]
          }
        ]
      }

      stub_ares(fn "GET", _path, _body -> {200, register} end)

      assert {:ok, [manager, owner]} = ARES.get_relationships("00177041")
      assert %{relationship_type: :manager, to_entity: "Jan Novák", source: "ARES"} = manager
      assert %{relationship_type: :owner, to_entity: "00000001", to_name: "Parent a.s."} = owner

      assert {:ok, [^owner]} = ARES.get_relationships("00177041", relationship_types: :owner)
    end

    test "DPH returns VAT payers only, keyed by VAT number" do
      not_a_payer = put_in(@skoda, ["seznamRegistraci", "stavZdrojeDph"], "NEEXISTUJICI")

      stub_ares(fn
        "GET", _path, _body ->
          {200, @skoda}

        "POST", _path, _body ->
          {200, %{"ekonomickeSubjekty" => [@skoda, Map.put(not_a_payer, "ico", "00000002")]}}
      end)

      assert {:ok, [%{id: "CZ00177041", ico: "00177041"}]} = DPH.search("CZ00177041")
      assert {:ok, %{id: "CZ00177041"}} = DPH.get_entity("CZ00177041")
      assert {:ok, [%{ico: "00177041"}]} = DPH.search("Škoda Auto")
      assert DPH.search("CZ7103192745") == {:ok, []}
    end

    test "RES and RZP read their ARES sources" do
      stub_ares(fn
        "GET", "/ekonomicke-subjekty-v-be/rest/ekonomicke-subjekty-res/" <> _, _ ->
          {200, %{"zaznamy" => [Map.put(@skoda, "primarniZaznam", true)]}}

        "GET", "/ekonomicke-subjekty-v-be/rest/ekonomicke-subjekty-rzp/" <> _, _ ->
          {200, %{"zaznamy" => [%{"ico" => "00177041", "obchodniJmeno" => "Škoda Auto a.s."}]}}
      end)

      assert {:ok, [%{ico: "00177041", source: :res}]} = RES.search("00177041")
      assert {:ok, %{ico: "00177041", trade_licenses: []}} = Rzp.get_entity("00177041")
    end
  end
end
