defmodule Sig.OSINT.Providers.CzechRepublic.Business.ARESTest do
  use ExUnit.Case, async: false
  alias Sig.OSINT.Providers.CzechRepublic.Business.ARES

  @moduletag :integration
  @moduletag timeout: 60_000

  describe "provider_info/0" do
    test "returns correct provider metadata" do
      info = ARES.provider_info()

      assert info.id == :ares_business
      assert info.name == "ARES - Administrative Register of Economic Subjects"
      assert info.country == "CZ"
      assert info.category == :business_registry
      assert info.subcategory == :government_official
      assert info.primary == true
      assert info.reliability >= 0.9
      assert :entity_search in info.features
      assert :relationship_mapping in info.features
    end
  end

  describe "search/2" do
    @tag :real_api
    @tag :network_required
    test "searches by valid IČO - České dráhy (national railway)" do
      # IČO: 70994226 - České dráhy, a.s. (Czech Railways)
      query = "70994226"

      assert {:ok, results} = ARES.search(query)
      assert length(results) >= 1

      entity = List.first(results)
      assert entity.ico == "70994226"

      assert String.contains?(String.downcase(entity.name), "české dráhy") or
               String.contains?(String.downcase(entity.name), "ceske drahy")

      assert entity.type == :company
    end

    @tag :real_api
    @tag :network_required
    test "searches by valid IČO - Česká pošta (national postal service)" do
      # IČO: 47114983 - Česká pošta, s.p.
      query = "47114983"

      assert {:ok, results} = ARES.search(query)
      assert length(results) >= 1

      entity = List.first(results)
      assert entity.ico == "47114983"

      assert String.contains?(String.downcase(entity.name), "česká pošta") or
               String.contains?(String.downcase(entity.name), "ceska posta")
    end

    @tag :real_api
    @tag :network_required
    test "searches by valid IČO - ČEZ (energy company)" do
      # IČO: 45274649 - ČEZ, a. s.
      query = "45274649"

      assert {:ok, results} = ARES.search(query)
      assert length(results) >= 1

      entity = List.first(results)
      assert entity.ico == "45274649"

      assert String.contains?(String.downcase(entity.name), "čez") or
               String.contains?(String.downcase(entity.name), "cez")
    end

    @tag :real_api
    @tag :network_required
    test "searches by valid IČO - Škoda Auto" do
      # IČO: 00177041 - ŠKODA AUTO a.s.
      query = "00177041"

      assert {:ok, results} = ARES.search(query)
      assert length(results) >= 1

      entity = List.first(results)
      assert entity.ico == "00177041"

      assert String.contains?(String.downcase(entity.name), "škoda") or
               String.contains?(String.downcase(entity.name), "skoda")
    end

    @tag :real_api
    @tag :network_required
    test "searches by valid IČO - Česká televize" do
      # IČO: 00027383 - Česká televize
      query = "00027383"

      assert {:ok, results} = ARES.search(query)
      assert length(results) >= 1

      entity = List.first(results)
      assert entity.ico == "00027383"

      assert String.contains?(String.downcase(entity.name), "česká televize") or
               String.contains?(String.downcase(entity.name), "ceska televize")
    end

    @tag :real_api
    @tag :network_required
    test "searches by company name - T-Mobile" do
      query = "T-Mobile Czech Republic"

      assert {:ok, results} = ARES.search(query)
      assert length(results) >= 1

      # Should find T-Mobile related entity
      t_mobile_entity =
        Enum.find(results, fn entity ->
          String.contains?(String.downcase(entity.name), "t-mobile")
        end)

      assert t_mobile_entity != nil
      assert t_mobile_entity.type == :company
    end

    @tag :real_api
    @tag :network_required
    test "searches by company name - Vodafone" do
      query = "Vodafone Czech Republic"

      assert {:ok, results} = ARES.search(query)
      assert length(results) >= 1

      vodafone_entity =
        Enum.find(results, fn entity ->
          String.contains?(String.downcase(entity.name), "vodafone")
        end)

      assert vodafone_entity != nil
      assert vodafone_entity.type == :company
    end

    @tag :real_api
    @tag :network_required
    test "searches by company name - O2" do
      query = "O2 Czech Republic"

      assert {:ok, results} = ARES.search(query)
      assert length(results) >= 1

      o2_entity =
        Enum.find(results, fn entity ->
          String.contains?(String.downcase(entity.name), "o2") or
            String.contains?(String.downcase(entity.name), "telefónica")
        end)

      assert o2_entity != nil
    end

    @tag :real_api
    @tag :network_required
    test "searches by company name - Alza" do
      query = "Alza.cz"

      assert {:ok, results} = ARES.search(query)
      assert length(results) >= 1

      alza_entity =
        Enum.find(results, fn entity ->
          String.contains?(String.downcase(entity.name), "alza")
        end)

      assert alza_entity != nil
      assert alza_entity.type == :company
    end

    @tag :real_api
    @tag :network_required
    test "searches by company name - Avast" do
      query = "Avast Software"

      assert {:ok, results} = ARES.search(query)
      assert length(results) >= 1

      avast_entity =
        Enum.find(results, fn entity ->
          String.contains?(String.downcase(entity.name), "avast")
        end)

      assert avast_entity != nil
      assert avast_entity.type == :company
    end

    @tag :real_api
    @tag :network_required
    test "searches by company name - JetBrains" do
      query = "JetBrains"

      assert {:ok, results} = ARES.search(query)
      assert length(results) >= 1

      jetbrains_entity =
        Enum.find(results, fn entity ->
          String.contains?(String.downcase(entity.name), "jetbrains")
        end)

      assert jetbrains_entity != nil
      assert jetbrains_entity.type == :company
    end

    @tag :real_api
    @tag :network_required
    test "searches by address - Prague city center" do
      # ARES holds Czech street names ("Wenceslas Square" matches nothing) and refuses an
      # address matching over 1,000 subjects ("Václavské náměstí, Praha" does)
      query = %{address: "Václavské náměstí 832/19, Praha"}

      assert {:ok, results} = ARES.search(query)
      assert length(results) >= 1

      # Should find entities with Prague addresses
      prague_entities =
        Enum.filter(results, fn entity ->
          entity.address &&
            (String.contains?(String.downcase(entity.address[:city] || ""), "prague") or
               String.contains?(String.downcase(entity.address[:city] || ""), "praha"))
        end)

      assert length(prague_entities) >= 1
    end

    @tag :network_required
    test "handles invalid IČO format" do
      invalid_queries = ["1234", "12345", "1234567", "123456789", "abcd1234", ""]

      for query <- invalid_queries do
        case ARES.search(query) do
          # No results is acceptable for invalid format
          {:ok, []} ->
            :ok

          # Error is acceptable for invalid format
          {:error, _} ->
            :ok

          {:ok, results} ->
            # If results are returned, they should be valid
            assert is_list(results)
        end
      end
    end

    test "handles empty query" do
      assert {:error, _} = ARES.search("")
    end

    test "handles nil query" do
      assert {:error, _} = ARES.search(nil)
    end

    @tag :network_required
    test "respects max_results parameter" do
      # A name word with more matches than max_results; ARES refuses one matching over 1,000
      # subjects ("s.r.o." matches 588,727)
      query = "dráhy"
      max_results = 5

      assert {:ok, results} = ARES.search(query, max_results: max_results)
      assert length(results) <= max_results
    end
  end

  describe "get_entity/2" do
    @tag :real_api
    @tag :network_required
    test "gets detailed entity information - České dráhy" do
      # České dráhy, a.s.
      ico = "70994226"

      assert {:ok, entity} = ARES.get_entity(ico)

      assert entity.ico == ico
      assert entity.name != nil
      assert entity.type == :company
      assert entity.address != nil
      assert entity.status != nil
      assert is_map(entity.address)
      assert entity.confidence >= 0.9
    end

    @tag :real_api
    @tag :network_required
    test "gets detailed entity information - ČEZ" do
      # ČEZ, a. s.
      ico = "45274649"

      assert {:ok, entity} = ARES.get_entity(ico)

      assert entity.ico == ico
      assert entity.type == :company
      assert entity.address != nil
      assert entity.legal_form != nil
    end

    @tag :real_api
    @tag :network_required
    test "gets entity with financial data" do
      # ČEZ, a. s.
      ico = "45274649"

      assert {:ok, entity} = ARES.get_entity(ico, include_financial: true)

      assert entity.ico == ico
      assert Map.has_key?(entity, :financial)
      assert is_map(entity.financial)
    end

    @tag :real_api
    @tag :network_required
    test "gets entity without financial data" do
      # ČEZ, a. s.
      ico = "45274649"

      assert {:ok, entity} = ARES.get_entity(ico, include_financial: false)

      assert entity.ico == ico
      # Financial data should not be included or should be nil (`refute a or b` held for no
      # entity at all: it asserted a present, non-nil :financial while saying the opposite)
      assert entity[:financial] == nil
    end

    test "handles invalid IČO in get_entity" do
      invalid_icos = ["1234", "abcd1234", "", nil, "123456789"]

      for ico <- invalid_icos do
        assert {:error, message} = ARES.get_entity(ico)
        assert String.contains?(String.downcase(message), "invalid")
      end
    end
  end

  describe "get_documents/2" do
    @tag :real_api
    test "gets document references for entity" do
      # České dráhy, a.s.
      ico = "70994226"

      assert {:ok, documents} = ARES.get_documents(ico)

      assert is_list(documents)
      assert length(documents) >= 1

      doc = List.first(documents)
      assert doc.entity_id == ico
      assert doc.type == "external_reference"
      assert String.contains?(doc.url, "justice.cz")
      assert doc.confidence >= 0.9
    end

    test "handles invalid IČO in get_documents" do
      assert {:ok, []} = ARES.get_documents("invalid")
    end
  end

  describe "get_relationships/2" do
    @tag :real_api
    @tag :network_required
    test "gets relationships for entity - large company with subsidiaries" do
      # ČEZ, a. s. - likely to have subsidiaries
      ico = "45274649"

      assert {:ok, relationships} = ARES.get_relationships(ico)

      assert is_list(relationships)

      if length(relationships) > 0 do
        rel = List.first(relationships)
        assert rel.from_entity != nil
        assert rel.to_entity != nil
        assert rel.relationship_type != nil
        assert rel.confidence >= 0.9
        assert rel.source == "ARES"
      end
    end

    @tag :real_api
    @tag :network_required
    test "filters relationships by type" do
      # ČEZ, a. s.
      ico = "45274649"

      assert {:ok, all_relationships} = ARES.get_relationships(ico)

      assert {:ok, parent_relationships} =
               ARES.get_relationships(ico, relationship_types: :parent_company)

      assert is_list(all_relationships)
      assert is_list(parent_relationships)
      assert length(parent_relationships) <= length(all_relationships)
    end
  end

  describe "integration tests" do
    @tag :real_api
    @tag :network_required
    test "complete workflow - search, get entity, get documents, get relationships" do
      # Search for a known large company
      # ČEZ IČO
      query = "45274649"

      # Step 1: Search
      assert {:ok, search_results} = ARES.search(query)
      assert length(search_results) >= 1

      entity_id = List.first(search_results).ico

      # Step 2: Get detailed entity
      assert {:ok, entity} = ARES.get_entity(entity_id, include_financial: true)
      assert entity.ico == entity_id

      # Step 3: Get documents
      assert {:ok, documents} = ARES.get_documents(entity_id)
      assert is_list(documents)

      # Step 4: Get relationships
      assert {:ok, relationships} = ARES.get_relationships(entity_id)
      assert is_list(relationships)
    end

    @tag :real_api
    @tag :network_required
    test "performance test - multiple concurrent searches" do
      queries = [
        # České dráhy
        "70994226",
        # ČEZ
        "45274649",
        # Škoda Auto
        "00177041",
        # Česká pošta
        "47114983",
        # Česká televize
        "00027383"
      ]

      start_time = System.monotonic_time(:millisecond)

      tasks =
        Enum.map(queries, fn query ->
          Task.async(fn -> ARES.search(query) end)
        end)

      results = Task.await_many(tasks, 30_000)

      end_time = System.monotonic_time(:millisecond)
      duration = end_time - start_time

      # Should complete within reasonable time
      assert duration < 30_000

      # All searches should succeed
      Enum.each(results, fn result ->
        assert {:ok, entities} = result
        assert is_list(entities)
      end)
    end

    @tag :real_api
    @tag :network_required
    test "error handling and recovery" do
      # Test with various edge cases
      test_cases = [
        {"", :error},
        {"invalid_ico", :error_or_empty},
        # Potentially invalid IČO
        {"00000000", :error_or_empty},
        # Likely non-existent IČO
        {"99999999", :error_or_empty},
        # Valid IČO
        {"70994226", :success}
      ]

      for {query, expected_result} <- test_cases do
        result = ARES.search(query)

        case expected_result do
          :error ->
            assert {:error, _} = result

          :error_or_empty ->
            case result do
              {:ok, []} -> :ok
              {:error, _} -> :ok
              {:ok, results} -> assert is_list(results)
            end

          :success ->
            assert {:ok, results} = result
            assert length(results) >= 1
        end
      end
    end
  end

  describe "data validation" do
    @tag :real_api
    @tag :network_required
    test "validates entity data structure" do
      # České dráhy, a.s.
      ico = "70994226"

      assert {:ok, entity} = ARES.get_entity(ico)

      # Required fields
      assert is_binary(entity.id)
      assert is_binary(entity.name)
      assert entity.type in [:company, :entrepreneur, :branch, :subsidiary]
      assert is_binary(entity.ico)
      assert is_map(entity.address)
      assert entity.status in [:active, :inactive, :dissolved]
      assert is_float(entity.confidence)
      assert entity.confidence >= 0.0 and entity.confidence <= 1.0
      assert is_binary(entity.source)
      assert %DateTime{} = entity.last_updated

      # Address structure
      address = entity.address
      assert is_binary(address.city)
      assert is_binary(address.country)
    end

    @tag :real_api
    @tag :network_required
    test "validates relationship data structure" do
      # ČEZ, a. s.
      ico = "45274649"

      assert {:ok, relationships} = ARES.get_relationships(ico)

      if length(relationships) > 0 do
        rel = List.first(relationships)

        assert is_binary(rel.id)
        assert is_binary(rel.from_entity)
        assert is_binary(rel.to_entity)
        assert rel.relationship_type in [:parent_company, :subsidiary, :branch, :owner, :manager]
        assert is_float(rel.strength)
        assert rel.strength >= 0.0 and rel.strength <= 1.0
        assert is_float(rel.confidence)
        assert rel.confidence >= 0.0 and rel.confidence <= 1.0
        assert is_binary(rel.source)
      end
    end
  end
end
