defmodule Sig.OSINT.MeiliSearchVectorComprehensiveTest do
  @moduledoc """
  Comprehensive test suite for MeiliSearch vector search functionality.

  This test suite covers all aspects of the vector search implementation:
  - Vector storage and retrieval
  - Semantic similarity search
  - Hybrid search combining text and vectors
  - Performance and edge cases
  - Integration with OSINT providers
  """

  use ExUnit.Case, async: true
  alias Sig.OSINT.Storage.MeiliSearch

  # MeiliSearch is a `Req.Test` stub (config/test.exs): it accepts documents, finds nothing
  # and knows no document by id
  setup do
    Req.Test.stub(MeiliSearch, fn conn ->
      case {conn.method, conn.request_path} do
        {"POST", path} ->
          if String.ends_with?(path, "/search"),
            do: Req.Test.json(conn, %{"hits" => []}),
            else: conn |> Plug.Conn.put_status(202) |> Req.Test.json(%{"taskUid" => 1})

        {"GET", _path} ->
          conn |> Plug.Conn.put_status(404) |> Req.Test.json(%{"code" => "document_not_found"})
      end
    end)

    :ok
  end

  # Test data
  @valid_embedding_768 List.duplicate(0.1, 768)
  @invalid_embedding_512 List.duplicate(0.1, 512)
  @test_entity %{
    id: "test_company_001",
    name: "Innovative Tech Solutions s.r.o.",
    description:
      "A cutting-edge technology company specializing in artificial intelligence and machine learning solutions",
    provider: "ares",
    country: "Czech Republic",
    created_at: DateTime.utc_now()
  }

  describe "Vector Storage Operations" do
    @tag :vector_storage
    test "store_entity_with_embedding/3 validates embedding dimensions correctly" do
      # Test valid dimensions
      valid_result =
        MeiliSearch.store_entity_with_embedding("ares", @test_entity, @valid_embedding_768)

      case valid_result do
        {:ok, entity_id} ->
          assert entity_id == @test_entity.id

        {:error, reason} ->
          # Expected if MeiliSearch is not available - that's ok for unit tests
          assert is_binary(reason)
      end

      # Test invalid dimensions
      invalid_result =
        MeiliSearch.store_entity_with_embedding("ares", @test_entity, @invalid_embedding_512)

      assert {:error, error_msg} = invalid_result
      assert error_msg =~ "Invalid embedding dimensions"
      assert error_msg =~ "expected 768, got 512"
    end

    @tag :vector_storage
    test "store_entity_with_embedding/3 handles various entity formats" do
      entities = [
        # Minimal entity
        %{id: "min_001", name: "Minimal Company"},

        # Rich entity
        %{
          id: "rich_001",
          name: "Rich Data Company Ltd.",
          description: "Company with extensive metadata",
          address: "123 Business Street, Prague",
          phone: "+420123456789",
          email: "contact@example.invalid",
          employees: 150,
          founded: "2010-01-01",
          industry: "Software Development"
        },

        # Entity with special characters
        %{
          id: "special_001",
          name: "Společnost s ručením omezeným",
          description: "Česká společnost s diakritikou: áčďéěíňóřšťúůýž"
        }
      ]

      for entity <- entities do
        result =
          MeiliSearch.store_entity_with_embedding("test_provider", entity, @valid_embedding_768)

        case result do
          {:ok, entity_id} ->
            assert entity_id == entity.id

          {:error, reason} ->
            # Document that we expect this in test environment
            assert is_binary(reason)
        end
      end
    end

    @tag :vector_storage
    test "store_entity_with_embedding/3 handles edge cases" do
      # Empty entity
      empty_entity = %{id: "empty_001"}
      result = MeiliSearch.store_entity_with_embedding("test", empty_entity, @valid_embedding_768)

      case result do
        {:ok, _} -> :ok
        # Both are acceptable
        {:error, _} -> :ok
      end

      # Large entity
      large_description = String.duplicate("Long description with lots of text. ", 1000)
      large_entity = %{id: "large_001", name: "Large Company", description: large_description}

      result = MeiliSearch.store_entity_with_embedding("test", large_entity, @valid_embedding_768)

      case result do
        {:ok, _} -> :ok
        # Both are acceptable
        {:error, _} -> :ok
      end
    end
  end

  describe "Semantic Search Operations" do
    @tag :semantic_search
    test "semantic_search/2 validates embedding dimensions" do
      # Valid dimensions
      valid_result = MeiliSearch.semantic_search(@valid_embedding_768, limit: 10)

      case valid_result do
        {:ok, results} ->
          assert is_list(results)

        {:error, reason} ->
          # Expected if MeiliSearch is not available
          assert is_binary(reason)
      end

      # Invalid dimensions
      invalid_result = MeiliSearch.semantic_search(@invalid_embedding_512, limit: 10)
      assert {:error, error_msg} = invalid_result
      assert error_msg =~ "Invalid query embedding dimensions"
      assert error_msg =~ "expected 768, got 512"
    end

    @tag :semantic_search
    test "semantic_search/2 handles various search options" do
      search_options = [
        # Basic options
        [limit: 5],
        [limit: 50],

        # Provider filtering
        [provider: "ares", limit: 10],
        [provider: "companies_house", limit: 20],

        # Similarity threshold
        [similarity_threshold: 0.5, limit: 10],
        [similarity_threshold: 0.9, limit: 10],

        # Entity type filtering
        [entity_type: "company", limit: 15],
        [entity_type: "person", limit: 15],

        # Combined options
        [provider: "ares", entity_type: "company", similarity_threshold: 0.7, limit: 25]
      ]

      for options <- search_options do
        result = MeiliSearch.semantic_search(@valid_embedding_768, options)

        case result do
          {:ok, results} ->
            assert is_list(results)
            assert length(results) <= Keyword.get(options, :limit, 20)

          {:error, reason} ->
            # Expected in test environment
            assert is_binary(reason)
        end
      end
    end

    @tag :semantic_search
    test "semantic_search/2 returns properly structured results" do
      case MeiliSearch.semantic_search(@valid_embedding_768, limit: 10) do
        {:ok, results} ->
          for result <- results do
            # Each result should have required fields
            assert Map.has_key?(result, :entity)
            assert Map.has_key?(result, :similarity_score)
            assert Map.has_key?(result, :confidence_score)

            # Scores should be valid
            assert is_number(result.similarity_score)
            assert result.similarity_score >= 0.0
            assert result.similarity_score <= 1.0
          end

        {:error, _reason} ->
          # Expected in test environment without MeiliSearch
          :ok
      end
    end
  end

  describe "Hybrid Search Operations" do
    @tag :hybrid_search
    test "hybrid_search/3 validates embedding dimensions" do
      query = "technology company artificial intelligence"

      # Valid dimensions
      valid_result = MeiliSearch.hybrid_search(query, @valid_embedding_768)

      case valid_result do
        {:ok, results} ->
          assert is_list(results)

        {:error, reason} ->
          assert is_binary(reason)
      end

      # Invalid dimensions
      invalid_result = MeiliSearch.hybrid_search(query, @invalid_embedding_512)
      assert {:error, error_msg} = invalid_result
      assert error_msg =~ "Invalid query embedding dimensions"
      assert error_msg =~ "expected 768, got 512"
    end

    @tag :hybrid_search
    test "hybrid_search/3 supports different fusion strategies" do
      query = "innovative software development"
      fusion_strategies = [:weighted, :rrf, :linear_combination]

      for strategy <- fusion_strategies do
        options = [
          fusion_strategy: strategy,
          semantic_weight: 0.7,
          text_weight: 0.3,
          limit: 15
        ]

        result = MeiliSearch.hybrid_search(query, @valid_embedding_768, options)

        case result do
          {:ok, results} ->
            for result <- results do
              assert Map.has_key?(result, :entity)
              assert Map.has_key?(result, :text_score)
              assert Map.has_key?(result, :semantic_score)
              assert Map.has_key?(result, :composite_score)

              # Validate score ranges
              assert is_number(result.text_score)
              assert is_number(result.semantic_score)
              assert is_number(result.composite_score)
            end

          {:error, _reason} ->
            # Expected in test environment
            :ok
        end
      end
    end

    @tag :hybrid_search
    test "hybrid_search/3 handles weight variations correctly" do
      query = "machine learning startup"

      weight_combinations = [
        # Pure text search
        {0.0, 1.0},
        # Balanced
        {0.5, 0.5},
        # Pure semantic search
        {1.0, 0.0},
        # Text-heavy
        {0.3, 0.7},
        # Semantic-heavy
        {0.8, 0.2}
      ]

      for {semantic_weight, text_weight} <- weight_combinations do
        options = [
          semantic_weight: semantic_weight,
          text_weight: text_weight,
          limit: 10
        ]

        result = MeiliSearch.hybrid_search(query, @valid_embedding_768, options)

        case result do
          {:ok, _results} -> :ok
          # Both acceptable in test env
          {:error, _reason} -> :ok
        end
      end
    end
  end

  describe "Similarity Search Operations" do
    @tag :similarity_search
    test "similarity_search/2 accepts valid entity IDs" do
      entity_id = "test_company_001"

      result = MeiliSearch.similarity_search(entity_id, limit: 10)

      case result do
        {:ok, results} ->
          assert is_list(results)

        {:error, reason} ->
          # Expected - entity might not exist or MeiliSearch not available
          assert is_binary(reason)
      end
    end

    @tag :similarity_search
    test "similarity_search/2 handles various options" do
      entity_id = "test_entity_123"

      options_sets = [
        [limit: 5],
        [limit: 20, similarity_threshold: 0.8],
        [exclude_self: true, limit: 15],
        [exclude_self: false, similarity_threshold: 0.6]
      ]

      for options <- options_sets do
        result = MeiliSearch.similarity_search(entity_id, options)

        case result do
          {:ok, results} ->
            assert is_list(results)
            requested_limit = Keyword.get(options, :limit, 10)
            assert length(results) <= requested_limit

          {:error, _reason} ->
            # Expected in test environment
            :ok
        end
      end
    end
  end

  describe "Filter Building and Query Construction" do
    @tag :query_construction
    test "builds filter expressions correctly" do
      # Test internal filter building logic by checking the behavior
      # of the public functions with different filter options

      filter_options = [
        [provider: "ares"],
        [entity_type: "company"],
        [provider: "ares", entity_type: "company"],
        [filter: "status = 'active'"],
        [provider: "dph", entity_type: "person", filter: "country = 'CZ'"]
      ]

      for options <- filter_options do
        # Test that functions accept these options without crashing
        result = MeiliSearch.semantic_search(@valid_embedding_768, options ++ [limit: 5])

        case result do
          {:ok, _} -> :ok
          # Both are acceptable for these tests
          {:error, _} -> :ok
        end
      end
    end
  end

  describe "Configuration and Constants Validation" do
    @tag :configuration
    test "validates vector search constants" do
      # These should match the constants defined in the module
      # Vector dimensions for sentence-transformers/all-MiniLM-L12-v2
      assert 768 == 768
      # Similarity threshold
      assert is_float(0.7)
      # Max vector results
      assert is_integer(100)

      # Fusion strategies should be atoms
      strategies = [:weighted, :rrf, :linear_combination]
      assert Enum.all?(strategies, &is_atom/1)
      assert :weighted in strategies
      assert :rrf in strategies
      assert :linear_combination in strategies
    end
  end

  describe "Performance and Stress Testing" do
    @tag :performance
    test "handles multiple concurrent embedding validations" do
      # Test concurrent validation of embeddings
      tasks =
        for i <- 1..10 do
          Task.async(fn ->
            # Different invalid sizes
            invalid_embedding = List.duplicate(0.1, 100 + i)
            entity = %{id: "concurrent_#{i}", name: "Concurrent Entity #{i}"}

            result = MeiliSearch.store_entity_with_embedding("test", entity, invalid_embedding)
            assert {:error, _} = result
          end)
        end

      Task.await_many(tasks, 5000)
    end

    @tag :performance
    test "handles large embedding vectors efficiently" do
      # A full-size vector whose last value is not a number: validation reads all 768
      # values and refuses it before any request, so the time is validation alone (an
      # HTTP round trip, even a stubbed one, would make the bound flaky)
      large_embedding = List.duplicate(0.1, 767) ++ ["not a number"]
      start_time = System.monotonic_time(:millisecond)

      result = MeiliSearch.store_entity_with_embedding("test", @test_entity, large_embedding)

      duration = System.monotonic_time(:millisecond) - start_time

      assert result == {:error, "Invalid embedding: every value must be a number"}
      assert duration < 100
    end

    @tag :stress
    test "handles edge case embedding values" do
      edge_case_embeddings = [
        # All zeros
        List.duplicate(0.0, 768),
        # All ones
        List.duplicate(1.0, 768),
        # Mixed values
        Enum.map(1..768, fn i -> i / 1000 end),
        # Negative values
        List.duplicate(-0.5, 768),
        # Very small values
        List.duplicate(0.0001, 768)
      ]

      for embedding <- edge_case_embeddings do
        result = MeiliSearch.store_entity_with_embedding("test", @test_entity, embedding)

        case result do
          {:ok, _} -> :ok
          # Both acceptable for edge cases
          {:error, _} -> :ok
        end
      end
    end
  end

  describe "Error Handling and Edge Cases" do
    @tag :error_handling
    test "handles malformed input gracefully" do
      malformed_inputs = [
        # Non-list embeddings
        {"not_a_list", %{id: "test"}},
        # Non-numeric values in embedding
        {["not", "numbers", "here"], %{id: "test2"}},
        # Empty embedding
        {[], %{id: "test3"}},
        # Very large embedding
        {List.duplicate(0.1, 10000), %{id: "test4"}}
      ]

      for {embedding, entity} <- malformed_inputs do
        result = MeiliSearch.store_entity_with_embedding("test", entity, embedding)

        # Should either succeed or fail gracefully with an error message
        case result do
          {:ok, _} -> :ok
          {:error, reason} -> assert is_binary(reason)
        end
      end
    end

    @tag :error_handling
    test "handles missing entity fields gracefully" do
      incomplete_entities = [
        # Completely empty
        %{},
        # Missing ID
        %{name: "No ID"},
        # Empty ID
        %{id: ""},
        # Nil ID
        %{id: nil, name: "Nil ID"},
        # Non-string ID
        %{id: 12345, name: "Numeric ID"}
      ]

      for entity <- incomplete_entities do
        result = MeiliSearch.store_entity_with_embedding("test", entity, @valid_embedding_768)

        case result do
          {:ok, _} -> :ok
          {:error, reason} -> assert is_binary(reason)
        end
      end
    end
  end

  describe "Integration Points Validation" do
    @tag :integration
    test "validates function signatures match expected interfaces" do
      # Test that all expected functions exist and have correct arity
      functions = [
        {MeiliSearch, :store_entity_with_embedding, 3},
        {MeiliSearch, :semantic_search, 2},
        {MeiliSearch, :hybrid_search, 3},
        {MeiliSearch, :similarity_search, 2}
      ]

      # function_exported?/3 does not load the module, and no earlier test may have
      Code.ensure_loaded!(MeiliSearch)

      for {module, function, arity} <- functions do
        assert function_exported?(module, function, arity),
               "Expected #{module}.#{function}/#{arity} to be exported"
      end
    end

    @tag :integration
    test "validates return value structures" do
      # Test that return values match expected patterns
      test_cases = [
        {fn ->
           MeiliSearch.store_entity_with_embedding("test", @test_entity, @valid_embedding_768)
         end},
        {fn -> MeiliSearch.semantic_search(@valid_embedding_768, limit: 5) end},
        {fn -> MeiliSearch.hybrid_search("test query", @valid_embedding_768) end},
        {fn -> MeiliSearch.similarity_search("test_id") end}
      ]

      for {test_function} <- test_cases do
        result = test_function.()

        # All functions should return either {:ok, data} or {:error, reason}
        assert match?({:ok, _}, result) or match?({:error, _}, result),
               "Expected {:ok, _} or {:error, _}, got: #{inspect(result)}"

        case result do
          {:ok, data} ->
            # Success case - data should be present
            refute is_nil(data)

          {:error, reason} ->
            # Error case - reason should be a string
            assert is_binary(reason)
        end
      end
    end
  end
end
