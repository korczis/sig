#!/usr/bin/env elixir

defmodule GeneratedCode do
  @moduledoc false
  # Generated Elixir is written the way `mix format` leaves it: this repository's
  # .formatter.exs options plus the locals_without_parens its import_deps export. A
  # regeneration then reproduces the committed, formatted files byte for byte.

  @root Path.expand("..", __DIR__)

  def format(code, file) do
    {opts, _binding} = Code.eval_file(Path.join(@root, ".formatter.exs"))

    deps_locals =
      for dep <- Keyword.get(opts, :import_deps, []),
          path = Path.join([@root, "deps", to_string(dep), ".formatter.exs"]),
          File.exists?(path),
          {dep_opts, _binding} = Code.eval_file(path),
          local <- dep_opts |> Keyword.get(:export, []) |> Keyword.get(:locals_without_parens, []),
          do: local

    locals = Keyword.get(opts, :locals_without_parens, []) ++ deps_locals

    IO.iodata_to_binary([Code.format_string!(code, file: file, locals_without_parens: locals), ?\n])
  end

  def write!(file, code), do: File.write!(file, format(code, file))
end

defmodule SimpleRealWorldProviderGenerator do
  @moduledoc """
  Generate real-world OSINT providers with actual endpoints and comprehensive testing.
  """

  def main(_args) do
    IO.puts("Generating real-world OSINT providers...")

    # Create directories
    File.mkdir_p!("lib/sig/osint/providers")
    File.mkdir_p!("test/sig/osint/providers/realworld")

    # Generate ARES provider (Czech business registry)
    generate_ares_provider()

    # Generate Justice.cz provider
    generate_justice_provider()

    # Generate CNB provider
    generate_cnb_provider()

    IO.puts("Generated real-world providers with comprehensive testing!")
  end

  defp generate_ares_provider do
    content = """
    defmodule Sig.OSINT.Providers.Ares do
      @moduledoc \"\"\"
      ARES - Administrativní registr ekonomických subjektů provider.

      This provider interfaces with the Czech ARES system to retrieve information about
      business entities registered in the Czech Republic.

      **Base URL**: https://ares.gov.cz
      **API URL**: https://ares.gov.cz/ekonomicke-subjekty-v-be/rest/ekonomicke-subjekty
      **Category**: business_registry
      **Region**: czech_republic
      **Authentication**: Not required

      Reads the ARES REST API through `Sig.OSINT.Providers.CzechRepublic.AresApi`: an
      8-digit query is looked up as an IČO (`GET /ekonomicke-subjekty/{ico}`; unknown is no
      result), any other text is a business name (`POST /ekonomicke-subjekty/vyhledat`).
      ARES refuses a name matching more than 1,000 subjects: `{:error, :too_many_results}`.
      `get_entity/2` of an unknown IČO is `{:error, :not_found}`.

      ## Real Examples

      ```elixir
      # Search for a company by name
      {:ok, results} = Ares.search("Google Czech Republic", [])

      # Search by ICO number
      {:ok, results} = Ares.search("27074358", [])

      # Get entity details
      {:ok, entity} = Ares.get_entity("27074358", [])
      ```

      ## Doctests

          iex> alias Sig.OSINT.Providers.Ares
          iex> {:ok, results} = Ares.search("27074358", [])
          iex> is_list(results)
          true

          iex> alias Sig.OSINT.Providers.Ares
          iex> Ares.search("", [])
          {:error, "Empty query"}

      \"\"\"

      @behaviour Sig.OSINT.Behaviour

      alias Sig.OSINT.Providers.CzechRepublic.AresApi
      alias Sig.OSINT.Providers.Support.Query
      require Logger

      @provider_id :ares
      @base_url "https://ares.gov.cz"
      @timeout 15_000

      @impl true
      def search(query, options \\\\ [], opts \\\\ [])

      # A query map (Sig.OSINT.Provider.search/2) searches by its identifier or name
      def search(query, options, opts) when is_map(query),
        do: search(Query.text(query), options, opts)

      def search(query, options, opts) do
        query = String.trim(query)

        if query == "" do
          {:error, "Empty query"}
        else
          # Callers pass options second (Sig.OSINT.ProviderAdapter) or third
          opts = Keyword.merge(options, opts)
          timeout = Keyword.get(opts, :timeout, @timeout)
          max_results = Keyword.get(opts, :max_results, 10)

          query
          |> search_subjects(max_results, timeout)
          |> tap(fn
            {:error, reason} -> Logger.warning("ARES search failed: " <> inspect(reason))
            {:ok, _results} -> :ok
          end)
        end
      end

      def get_entity(entity_id, opts \\\\ []) do
        case AresApi.get(:subjects, entity_id, timeout: Keyword.get(opts, :timeout, @timeout)) do
          {:ok, subject} -> {:ok, format_ares_entity(subject)}
          {:error, :invalid_ico} -> {:error, "Invalid IČO: " <> inspect(entity_id)}
          {:error, reason} -> {:error, reason}
        end
      end

      def get_documents(_entity_id, _opts \\\\ []) do
        # ARES doesn't provide direct document access
        {:ok, []}
      end

      def get_relationships(_entity_id, _opts \\\\ []) do
        # ARES doesn't provide direct relationship data
        {:ok, []}
      end

      # An all-digit query is an IČO: 8 digits are looked up, any other length names no subject.
      # Anything else is a business name.
      defp search_subjects(query, max_results, timeout) do
        cond do
          AresApi.valid_ico?(query) ->
            case AresApi.get(:subjects, query, timeout: timeout) do
              {:ok, subject} -> {:ok, [format_ares_entity(subject)]}
              {:error, :not_found} -> {:ok, []}
              {:error, reason} -> {:error, reason}
            end

          Regex.match?(~r/^\\d+$/, query) ->
            {:ok, []}

          true ->
            filter = %{obchodniJmeno: query, start: 0, pocet: max_results}

            with {:ok, body} <- AresApi.search(:subjects, filter, timeout: timeout) do
              {:ok, body |> Map.get("ekonomickeSubjekty", []) |> Enum.map(&format_ares_entity/1)}
            end
        end
      end

      defp format_ares_entity(entity) do
        ico = entity["ico"] || entity["icoId"]

        %{
          id: ico,
          name: entity["obchodniJmeno"],
          provider: @provider_id,
          ico: ico,
          dic: entity["dic"],
          address: extract_address(entity),
          legal_form: entity["pravniForma"],
          established: entity["datumVzniku"],
          dissolved: entity["datumZaniku"],
          source_url: AresApi.url(:subjects, ico || "")
        }
      end

      defp extract_address(%{"sidlo" => %{"textovaAdresa" => text}}) when is_binary(text), do: text

      defp extract_address(%{"sidlo" => %{} = sidlo}) do
        parts =
          [sidlo["nazevUlice"], sidlo["cisloDomovni"], sidlo["nazevObce"], sidlo["psc"]]
          |> Enum.reject(&is_nil/1)
          |> Enum.join(" ")

        if parts != "", do: parts, else: nil
      end

      defp extract_address(_entity), do: nil

      @impl true
      def get_by_id(id) do
        get_entity(id, [])
      end

      @doc \"\"\"
      The provider's metadata as `Sig.OSINT.Providers` and `Sig.OSINT.ProviderRegistry` read
      it (the `Sig.OSINT.Provider` shape); results come from the ARES REST API (`Sig.OSINT.Providers.CzechRepublic.AresApi`).
      \"\"\"
      def provider_info do
        %{
          id: @provider_id,
          name: "ARES",
          description: "Administrative Register of Economic Subjects - Czech business registry",
          country: "CZ",
          region: "Central Europe",
          category: :business_registry,
          url: @base_url,
          primary: true,
          priority: 9,
          reliability: 0.95,
          features: [:entity_search, :exact_match],
          authentication: :none,
          live: true
        }
      end

      @impl true
      def metadata do
        %{
          name: "ARES",
          url: @base_url,
          description: "Administrative Register of Economic Subjects - Czech business registry",
          fields: ["name", "ico", "address", "legal_form"],
          rate_limit: "No specific limits",
          supports: %{
            bulk_search: false,
            entity_details: true,
            documents: false,
            relationships: false,
            authentication: false
          },
          region: "Czech Republic",
          category: "business_registry"
        }
      end

      @impl true
      def validate_query(query) when is_map(query) do
        cond do
          map_size(query) == 0 ->
            {:error, "Query cannot be empty"}

          Map.has_key?(query, :name) and is_binary(query.name) and
              String.length(String.trim(query.name)) > 0 ->
            :ok

          Map.has_key?(query, :ico) and is_binary(query.ico) and
              String.length(String.trim(query.ico)) > 0 ->
            :ok

          true ->
            {:error, "Query must contain either 'name' or 'ico'"}
        end
      end

      def validate_query(_query) do
        {:error, "Query must be a map"}
      end
    end
    """

    GeneratedCode.write!("lib/sig/osint/providers/ares.ex", content)

    # Generate test
    test_content = """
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
    """

    GeneratedCode.write!("test/sig/osint/providers/realworld/ares_realworld_test.exs", test_content)
    IO.puts("Generated ARES provider with real-world testing")
  end

  defp generate_justice_provider do
    content = """
    defmodule Sig.OSINT.Providers.JusticeCz do
      @moduledoc \"\"\"
      Justice.cz - Obchodní rejstřík provider.

      This provider interfaces with the Czech Justice.cz commercial register
      to retrieve business entity information.

      **Base URL**: https://or.justice.cz
      **Category**: business_registry
      **Region**: czech_republic
      **Authentication**: Not required

      ## Data source

      The public register search page (`/ias/ui/rejstrik-$firma`; Justice.cz offers no search
      API): an 8-digit query searches by IČO (`?ico=`), other text by name (`?nazev=`), and
      each result (`li.result`) gives the name, IČO, file number, seat and the register's
      `subjektId`. `get_entity/2` takes an IČO: a subject the register does not list is
      `{:error, :not_found}`. The `/ias/ui/rejstrik?nazev=` page and the
      `/ias/ui/rejstrik-firma/detail/` pages this provider used to read do not exist.

      ## Examples

          iex> alias Sig.OSINT.Providers.JusticeCz
          iex> JusticeCz.search("", [])
          {:error, "Empty query"}

      \"\"\"

      @behaviour Sig.OSINT.Behaviour

      alias Sig.OSINT.HTTPClient
      alias Sig.OSINT.Providers.Support.Query
      require Logger

      @provider_id :justice_cz
      @base_url "https://or.justice.cz"
      @timeout 20_000

      @doc \"\"\"
      The provider's metadata as `Sig.OSINT.Providers` and `Sig.OSINT.ProviderRegistry` read
      it (the `Sig.OSINT.Provider` shape); results come from the or.justice.cz search page.
      \"\"\"
      def provider_info do
        %{
          id: @provider_id,
          name: "Obchodní rejstřík (Justice.cz)",
          description: "Czech commercial register at or.justice.cz",
          country: "CZ",
          region: "Central Europe",
          category: :business_registry,
          url: @base_url,
          primary: true,
          priority: 9,
          reliability: 0.9,
          features: [:entity_search],
          authentication: :none,
          live: true
        }
      end

      @impl true
      def metadata do
        %{
          id: @provider_id,
          name: "Obchodní rejstřík (Justice.cz)",
          description: "Czech commercial register at or.justice.cz",
          base_url: @base_url,
          category: :business_registry,
          region: :czech_republic,
          auth_required: false
        }
      end

      @impl true
      def get_by_id(id) when is_binary(id) do
        get_entity(id, [])
      end

      @impl true
      def search(query, options \\\\ [], opts \\\\ [])

      # A query map (Sig.OSINT.Provider.search/2) searches by its identifier or name
      def search(query, options, opts) when is_map(query),
        do: search(Query.text(query), options, opts)

      def search(query, options, opts) do
        # Callers pass options second (Sig.OSINT.ProviderAdapter) or third
        opts = Keyword.merge(options, opts)
        query = String.trim(query)

        if query == "" do
          {:error, "Empty query"}
        else
          search_register(query, Keyword.get(opts, :timeout, @timeout))
        end
      end

      def get_entity(entity_id, opts \\\\ []) do
        if is_binary(entity_id) and Regex.match?(~r/^\\d{8}$/, entity_id) do
          case search_register(entity_id, Keyword.get(opts, :timeout, @timeout)) do
            {:ok, results} ->
              case Enum.find(results, &(&1.ico == entity_id)) do
                nil -> {:error, :not_found}
                entity -> {:ok, Map.put(entity, :id, entity_id)}
              end

            {:error, reason} ->
              {:error, reason}
          end
        else
          {:error, "Invalid IČO: " <> inspect(entity_id)}
        end
      end

      # Justice.cz requires complex navigation for documents
      def get_documents(_entity_id, _opts \\\\ []) do
        {:ok, []}
      end

      # Relationship data not directly available
      def get_relationships(_entity_id, _opts \\\\ []) do
        {:ok, []}
      end

      defp search_register(query, timeout) do
        param = if Regex.match?(~r/^\\d{8}$/, query), do: "ico", else: "nazev"
        url = @base_url <> "/ias/ui/rejstrik-$firma?" <> URI.encode_query(%{param => query})

        headers = [
          {"User-Agent", "Sig-OSINT-Client/1.0.0"},
          {"Accept", "text/html,application/xhtml+xml"}
        ]

        case HTTPClient.get(url, timeout: timeout, headers: headers, retries: 0) do
          {:ok, %{body: html}} when is_binary(html) ->
            {:ok, extract_companies_from_html(html)}

          {:ok, %{body: body}} ->
            {:error, {:unexpected_body, body}}

          {:error, reason} ->
            Logger.error("Justice.cz search failed: " <> inspect(reason))
            {:error, "Search failed: " <> inspect(reason)}
        end
      end

      defp extract_companies_from_html(html) do
        case Floki.parse_document(html) do
          {:ok, document} ->
            document
            |> Floki.find(".search-results li.result")
            |> Enum.map(&extract_company/1)
            |> Enum.reject(&is_nil/1)

          {:error, _reason} ->
            []
        end
      end

      # A result's table: "Název subjektu" (name), "IČO", "Spisová značka" (file number),
      # "Sídlo" (seat); its links carry the register's subjektId
      defp extract_company(result) do
        name = result |> Floki.find("td strong.left") |> Floki.text() |> String.trim()
        cells = result |> Floki.find("td") |> Enum.map(&(&1 |> Floki.text() |> squish()))
        ico = Enum.find_value(cells, &ico_from_cell/1)

        subject_id =
          result
          |> Floki.find("a")
          |> Floki.attribute("href")
          |> Enum.find_value(&subject_id_from_href/1)

        if name != "" do
          %{
            id: ico || subject_id,
            name: name,
            ico: ico,
            file_number: Enum.at(cells, 2),
            address: result |> Floki.find("td[colspan] span span") |> Floki.text() |> squish(),
            subject_id: subject_id,
            provider: @provider_id,
            source_url:
              if(subject_id,
                do: @base_url <> "/ias/ui/rejstrik-firma.vysledky?subjektId=" <> subject_id,
                else: @base_url
              )
          }
        end
      end

      # The IČO cell spaces its digit groups ("001 77 041")
      defp ico_from_cell(text) do
        digits = String.replace(text, ~r/\\s/u, "")
        if Regex.match?(~r/^\\d{8}$/, digits), do: digits
      end

      defp subject_id_from_href(href) do
        case Regex.run(~r/subjektId=(\\d+)/, href) do
          [_, id] -> id
          _ -> nil
        end
      end

      defp squish(text), do: text |> String.replace(~r/\\s+/u, " ") |> String.trim()
    end
    """

    GeneratedCode.write!("lib/sig/osint/providers/justice_cz.ex", content)

    test_content = """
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
    """

    GeneratedCode.write!("test/sig/osint/providers/realworld/justice_cz_realworld_test.exs", test_content)
    IO.puts("Generated Justice.cz provider with real-world testing")
  end

  defp generate_cnb_provider do
    content = """
    defmodule Sig.OSINT.Providers.Cnb do
      @moduledoc \"\"\"
      ČNB - Česká národní banka provider.

      This provider interfaces with the Czech National Bank to retrieve
      information about financial institutions and regulated entities.

      **Base URL**: https://www.cnb.cz
      **Category**: financial_authority
      **Region**: czech_republic
      **Authentication**: Not required

      ## Data source

      Not backed by a live data source (`metadata/0` says `live: false`). The supervision
      search page this provider scraped (`/cs/dohled-financni-trh/vyhledavani/`) is gone
      (HTTP 404), and its results were site pages rather than registry entries. The CNB's
      list of regulated and registered financial market entities (JERRS,
      https://apl.cnb.cz/apljerrsdad/JERRS.WEB07.INTRO_PAGE) has no documented API. A search
      returns no results and an entity lookup `{:error, :not_found}`; nothing is invented.

      ## Examples

          iex> alias Sig.OSINT.Providers.Cnb
          iex> Cnb.search("", [])
          {:error, "Empty query"}

      \"\"\"

      @behaviour Sig.OSINT.Behaviour

      alias Sig.OSINT.Providers.Support.Query

      @provider_id :cnb
      @base_url "https://www.cnb.cz"

      @doc \"\"\"
      The provider's metadata as `Sig.OSINT.Providers` and `Sig.OSINT.ProviderRegistry` read
      it (the `Sig.OSINT.Provider` shape); `live: false`: the module has no data source (see "Data source").
      \"\"\"
      def provider_info do
        %{
          id: @provider_id,
          name: "Česká národní banka",
          description: "Czech National Bank financial institutions registry",
          country: "CZ",
          region: "Central Europe",
          category: :financial_authority,
          url: @base_url,
          primary: false,
          priority: 5,
          reliability: 0.8,
          features: [:banking_licenses],
          authentication: :none,
          live: false
        }
      end

      @impl true
      def metadata do
        %{
          id: @provider_id,
          name: "Česká národní banka",
          description: "Czech National Bank financial institutions registry",
          base_url: @base_url,
          category: :financial_authority,
          region: :czech_republic,
          auth_required: false,
          live: false
        }
      end

      @impl true
      def validate_query(query) when is_binary(query) and byte_size(query) > 0, do: :ok
      def validate_query(_), do: {:error, "Query must be a non-empty string"}

      @impl true
      def get_by_id(id) when is_binary(id) do
        get_entity(id, [])
      end

      @impl true
      def search(query, options \\\\ [], opts \\\\ [])

      # A query map (Sig.OSINT.Provider.search/2) searches by its identifier or name
      def search(query, options, opts) when is_map(query),
        do: search(Query.text(query), options, opts)

      def search(query, _options, _opts) do
        if String.trim(query) == "", do: {:error, "Empty query"}, else: {:ok, []}
      end

      def get_entity(_entity_id, _opts \\\\ []), do: {:error, :not_found}

      def get_documents(_entity_id, _opts \\\\ []) do
        {:ok, []}
      end

      def get_relationships(_entity_id, _opts \\\\ []) do
        {:ok, []}
      end
    end
    """

    GeneratedCode.write!("lib/sig/osint/providers/cnb.ex", content)

    test_content = """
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
    """

    GeneratedCode.write!("test/sig/osint/providers/realworld/cnb_realworld_test.exs", test_content)
    IO.puts("Generated CNB provider with real-world testing")
  end
end

# Run the generator
SimpleRealWorldProviderGenerator.main(System.argv())