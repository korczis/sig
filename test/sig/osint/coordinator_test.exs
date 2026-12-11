defmodule Sig.OSINT.CoordinatorTest.Stubs do
  @moduledoc false
  # Provider modules for the Coordinator tests. `Sig.OSINT.Providers` accepts any module that
  # exports `provider_info/0` and `search/2`, so the Coordinator runs against these and never
  # touches the network. A stub reports each call to the test process, which is the last
  # entry of the `$callers` chain of the tasks the Coordinator spawns.

  def notify(message) do
    with [_ | _] = callers <- Process.get(:"$callers") do
      send(List.last(callers), message)
    end

    :ok
  end

  defmodule Registry do
    @moduledoc false
    def provider_info,
      do: %{id: :registry, name: "Registry", primary: true, priority: 10, data_types: [:entity]}

    def search(_query, opts) do
      Sig.OSINT.CoordinatorTest.Stubs.notify({:searched, :registry, opts})

      {:ok,
       [
         %{id: "1", name: "Example Company", ico: "12345678"},
         %{id: "2", name: "Second Company", ico: "87654321"},
         %{id: "1", name: "Example Company", ico: "12345678"}
       ]}
    end
  end

  defmodule Mirror do
    @moduledoc false
    def provider_info,
      do: %{id: :mirror, name: "Mirror", primary: false, priority: 5, data_types: [:entity]}

    def search(_query, opts) do
      Sig.OSINT.CoordinatorTest.Stubs.notify({:searched, :mirror, opts})
      {:ok, [%{id: "1", name: "Example Company"}, %{id: "3"}]}
    end
  end

  defmodule Documents do
    @moduledoc false
    def provider_info,
      do: %{id: :documents, name: "Documents", priority: 3, data_types: [:document]}

    def search(_query, _opts),
      do: {:ok, [%{id: "d1", type: :document, document_type: "annual_report"}]}
  end

  defmodule Relationships do
    @moduledoc false
    def provider_info,
      do: %{id: :relationships, name: "Relationships", priority: 2, data_types: [:relationship]}

    def search(_query, _opts), do: {:ok, [%{source: "1", target: "2", type: :ownership}]}
  end

  defmodule Failing do
    @moduledoc false
    def provider_info, do: %{id: :failing, name: "Failing", priority: 1, data_types: [:entity]}
    def search(_query, _opts), do: {:error, :service_unavailable}
  end

  defmodule Empty do
    @moduledoc false
    def provider_info, do: %{id: :empty, name: "Empty", primary: true, data_types: [:entity]}
    def search(_query, _opts), do: {:ok, []}
  end

  defmodule Delayed do
    @moduledoc false
    def provider_info, do: %{id: :delayed, name: "Delayed", data_types: [:entity]}

    def search(_query, _opts) do
      Process.sleep(100)
      {:ok, [%{id: "delayed"}]}
    end
  end

  defmodule Slow do
    @moduledoc false
    def provider_info, do: %{id: :slow, name: "Slow", priority: 1, data_types: [:entity]}

    def search(_query, _opts) do
      Process.sleep(2_000)
      {:ok, [%{id: "slow"}]}
    end
  end

  defmodule Raising do
    @moduledoc false
    def provider_info, do: %{id: :raising, name: "Raising", data_types: [:entity]}
    def search(_query, _opts), do: raise("provider exploded")
  end

  defmodule Exiting do
    @moduledoc false
    def provider_info, do: %{id: :exiting, name: "Exiting", data_types: [:entity]}
    def search(_query, _opts), do: exit(:provider_gone)
  end

  defmodule Blocking do
    @moduledoc false
    # Tells the process in the query that it runs, waits until that process watches it,
    # then never answers
    def provider_info, do: %{id: :blocking, name: "Blocking", data_types: [:entity]}

    def search(%{notify: pid}, _opts) do
      send(pid, {:blocking, self()})

      receive do
        :watched -> send(pid, {:watched, self()})
      end

      Process.sleep(:infinity)
    end
  end

  defmodule Many do
    @moduledoc false
    def provider_info, do: %{id: :many, name: "Many", data_types: [:entity]}
    def search(_query, _opts), do: {:ok, Enum.map(1..20, &%{id: "many_#{&1}"})}
  end
end

defmodule Sig.OSINT.CoordinatorTest do
  @moduledoc """
  Tests for `Sig.OSINT.Coordinator`, the orchestrator of multi-source searches.

  They cover parallel execution, the search strategies, timeouts, error handling, result
  processing, metadata, telemetry, bulk search and the semantic and hybrid searches. Every
  provider is a stub module from `Sig.OSINT.CoordinatorTest.Stubs`, and MeiliSearch is a
  `Req.Test` stub (`config/test.exs`), so nothing reaches the network.
  """

  use ExUnit.Case, async: true

  alias Sig.OSINT.Coordinator
  alias Sig.OSINT.CoordinatorTest.Stubs

  @valid_query "Example Company"
  @structured_query %{name: "Example Company", ico: "12345678"}
  @valid_ico "12345678"
  @entity_providers [Stubs.Registry, Stubs.Mirror]

  describe "search/2 - basic functionality" do
    test "performs successful search with string query" do
      {:ok, result} = Coordinator.search(@valid_query, providers: @entity_providers)

      assert result.query == @valid_query
      assert is_list(result.results)
      assert is_map(result.metadata)
      assert Map.keys(result.providers) |> Enum.sort() == Enum.sort(@entity_providers)
    end

    test "performs successful search with structured query" do
      {:ok, result} = Coordinator.search(@structured_query, providers: @entity_providers)

      assert result.query == @structured_query
      assert map_size(result.providers) == 2

      for {_provider, provider_result} <- result.providers do
        assert provider_result.status == :ok
        assert provider_result.count == length(provider_result.results)
        assert is_integer(provider_result.execution_time_ms)
      end
    end

    test "handles empty query gracefully" do
      {:ok, result} = Coordinator.search("", providers: @entity_providers)

      assert result.query == ""
      assert is_list(result.results)
    end

    test "rejects a query that is neither a string nor a map" do
      assert {:error, reason} = Coordinator.search(nil)
      assert reason =~ "Invalid query"
    end
  end

  describe "search/2 - search strategies" do
    test "an unknown strategy searches all providers" do
      {:ok, result} =
        Coordinator.search(@valid_query, strategy: :unknown, providers: @entity_providers)

      assert map_size(result.providers) == 2
    end

    test "strategy :all searches all providers and combines results" do
      {:ok, result} =
        Coordinator.search(@valid_query, strategy: :all, providers: @entity_providers)

      assert result.metadata.strategy == :all
      assert map_size(result.providers) == 2
      assert Enum.any?(result.results, &(&1.id == "3"))
    end

    test "strategy :any returns as soon as one provider has results" do
      {:ok, result} =
        Coordinator.search(@valid_query,
          strategy: :any,
          providers: [Stubs.Registry, Stubs.Slow],
          timeout: 5_000
        )

      assert result.metadata.strategy == :any
      assert result.providers[Stubs.Registry].status == :ok
      # The slow provider was stopped, not awaited
      assert result.providers[Stubs.Slow].status == :timeout
      assert result.metadata.total_execution_time_ms < 2_000
    end

    test "strategy :any keeps waiting while providers return nothing" do
      {:ok, result} =
        Coordinator.search(@valid_query,
          strategy: :any,
          providers: [Stubs.Empty, Stubs.Failing, Stubs.Delayed]
        )

      assert result.providers[Stubs.Empty].status == :ok
      assert result.providers[Stubs.Failing].status == :error
      assert result.providers[Stubs.Delayed].count == 1
    end

    test "strategy :any reports a provider that outlives the timeout as timed out" do
      {:ok, result} =
        Coordinator.search(@valid_query,
          strategy: :any,
          providers: [Stubs.Slow],
          timeout: 100,
          provider_timeouts: %{Stubs.Slow => 5_000}
        )

      assert result.providers[Stubs.Slow].status == :timeout
    end

    test "strategy :primary_first returns primary results when they exist" do
      {:ok, result} =
        Coordinator.search(@valid_query,
          strategy: :primary_first,
          providers: [Stubs.Registry, Stubs.Mirror]
        )

      assert result.metadata.strategy == :primary_first
      assert Map.keys(result.providers) == [Stubs.Registry]
    end

    test "strategy :primary_first falls back to secondary providers" do
      {:ok, result} =
        Coordinator.search(@valid_query,
          strategy: :primary_first,
          providers: [Stubs.Empty, Stubs.Mirror]
        )

      assert Map.keys(result.providers) |> Enum.sort() == Enum.sort([Stubs.Empty, Stubs.Mirror])
    end

    test "strategy :prioritized searches providers one by one in priority order" do
      {:ok, result} =
        Coordinator.search(@valid_query,
          strategy: :prioritized,
          providers: [Stubs.Mirror, Stubs.Registry]
        )

      assert result.metadata.strategy == :prioritized
      assert_received {:searched, first, _opts}
      assert_received {:searched, second, _opts}
      assert [first, second] == [:registry, :mirror]
    end
  end

  describe "search/2 - provider selection" do
    test "searches only the specified providers" do
      {:ok, result} = Coordinator.search(@valid_query, providers: [Stubs.Mirror])

      assert Map.keys(result.providers) == [Stubs.Mirror]
    end

    test "skips providers that do not exist" do
      {:ok, result} =
        Coordinator.search(@valid_query, providers: [:nonexistent_provider, Stubs.Mirror])

      assert Map.keys(result.providers) == [Stubs.Mirror]
    end

    test "takes the registered providers when :all is specified" do
      # No registered provider supports this search type, so none is called (and no
      # real provider reaches the network)
      {:ok, result} =
        Coordinator.search(@valid_query, providers: :all, search_type: :coordinator_test_only)

      assert result.providers == %{}
      assert result.metadata.provider_count == 0
    end
  end

  describe "search/2 - timeout handling" do
    test "respects the global timeout" do
      start_time = System.monotonic_time(:millisecond)

      {:ok, result} = Coordinator.search(@valid_query, providers: [Stubs.Slow], timeout: 100)

      assert System.monotonic_time(:millisecond) - start_time < 1_500
      assert result.providers[Stubs.Slow].status == :timeout
    end

    test "respects per-provider timeouts" do
      {:ok, result} =
        Coordinator.search(@valid_query,
          providers: [Stubs.Slow, Stubs.Mirror],
          provider_timeouts: %{Stubs.Slow => 50}
        )

      assert result.providers[Stubs.Slow].status == :timeout
      assert result.providers[Stubs.Slow].error =~ "timed out after 50ms"
      assert result.providers[Stubs.Mirror].status == :ok
    end
  end

  describe "search/2 - result processing" do
    test "reports normalization in the metadata" do
      {:ok, normalized} =
        Coordinator.search(@valid_query, providers: @entity_providers, normalize_results: true)

      {:ok, raw} =
        Coordinator.search(@valid_query, providers: @entity_providers, normalize_results: false)

      assert normalized.metadata.normalized == true
      assert raw.metadata.normalized == false
    end

    test "deduplicates results when deduplicate is true" do
      {:ok, result} =
        Coordinator.search(@valid_query, providers: @entity_providers, deduplicate: true)

      assert result.metadata.deduplicated == true
      ids = Enum.map(result.results, & &1.id)
      assert Enum.sort(ids) == ["1", "2", "3"]
    end

    test "keeps duplicates when deduplicate is false" do
      {:ok, result} =
        Coordinator.search(@valid_query, providers: @entity_providers, deduplicate: false)

      assert result.metadata.deduplicated == false
      assert length(result.results) == 5
    end

    test "caps every provider at max_results_per_provider" do
      {:ok, result} =
        Coordinator.search(@valid_query,
          providers: [Stubs.Many, Stubs.Registry],
          max_results_per_provider: 2
        )

      assert result.providers[Stubs.Many].count == 2
      assert length(result.providers[Stubs.Many].results) == 2
      assert_received {:searched, :registry, opts}
      assert opts[:max_results] == 2
    end

    test "keeps every result when max_results_per_provider is :infinity" do
      {:ok, result} =
        Coordinator.search(@valid_query,
          providers: [Stubs.Many],
          max_results_per_provider: :infinity
        )

      assert result.providers[Stubs.Many].count == 20
    end
  end

  describe "search/2 - search types" do
    @typed_providers [Stubs.Registry, Stubs.Documents, Stubs.Relationships]

    test "searches entity providers only when search_type is :entity" do
      {:ok, result} =
        Coordinator.search(@valid_query, providers: @typed_providers, search_type: :entity)

      assert result.metadata.search_type == :entity
      assert Map.keys(result.providers) == [Stubs.Registry]
      refute Enum.any?(result.results, &Map.has_key?(&1, :document_type))
    end

    test "searches document providers only when search_type is :document" do
      {:ok, result} =
        Coordinator.search(@valid_query, providers: @typed_providers, search_type: :document)

      assert result.metadata.search_type == :document
      assert [%{document_type: "annual_report"}] = result.results
    end

    test "searches relationship providers only when search_type is :relationship" do
      {:ok, result} =
        Coordinator.search(@valid_query, providers: @typed_providers, search_type: :relationship)

      assert result.metadata.search_type == :relationship
      assert [%{source: "1", target: "2", type: :ownership}] = result.results
    end

    test "searches every provider when search_type is :all" do
      {:ok, result} =
        Coordinator.search(@valid_query, providers: @typed_providers, search_type: :all)

      assert result.metadata.search_type == :all
      assert map_size(result.providers) == 3
    end
  end

  describe "search/2 - metadata and telemetry" do
    test "includes full metadata when include_metadata is true" do
      {:ok, result} =
        Coordinator.search(@valid_query,
          providers: [Stubs.Registry, Stubs.Failing],
          include_metadata: true
        )

      metadata = result.metadata
      assert is_integer(metadata.total_execution_time_ms)
      assert metadata.total_results == 3
      assert metadata.provider_count == 2
      assert metadata.providers_contacted == 2
      assert metadata.providers_successful == 1
      assert metadata.providers_failed == 1
    end

    test "keeps only basic metadata when include_metadata is false" do
      {:ok, result} =
        Coordinator.search(@valid_query, providers: @entity_providers, include_metadata: false)

      assert Map.keys(result.metadata) |> Enum.sort() ==
               [:execution_time_ms, :timestamp, :total_results]
    end

    test "emits [:sig, :osint, :search, :start] and :stop events" do
      query = "telemetry #{System.unique_integer([:positive])}"
      attach_search_events(query)

      {:ok, _result} = Coordinator.search(query, providers: [Stubs.Mirror])

      assert_received {:telemetry, [:sig, :osint, :search, :start], start, %{query: ^query}}
      assert is_integer(start.system_time) and is_integer(start.monotonic_time)
      assert_received {:telemetry, [:sig, :osint, :search, :stop], stop, %{options: options}}
      assert is_integer(stop.duration) and stop.duration >= 0
      assert options[:providers] == [Stubs.Mirror]
    end

    test "ends a caller-provided telemetry span" do
      query = "span #{System.unique_integer([:positive])}"
      attach_search_events(query)
      span = make_ref()

      {:ok, _result} = Coordinator.search(query, providers: [Stubs.Mirror], telemetry_span: span)

      refute_received {:telemetry, [:sig, :osint, :search, :start], _, _}
      assert_received {:telemetry, [:sig, :osint, :search, :stop], stop, metadata}
      assert metadata.telemetry_span == span
      assert is_integer(stop.monotonic_time)
    end
  end

  describe "search/2 - error handling" do
    test "records failing providers and keeps the others" do
      {:ok, result} = Coordinator.search(@valid_query, providers: [Stubs.Failing, Stubs.Mirror])

      assert result.providers[Stubs.Failing].status == :error
      assert result.providers[Stubs.Failing].error == :service_unavailable
      assert result.providers[Stubs.Mirror].status == :ok
      assert length(result.results) == 2
    end
  end

  describe "search/2 - crashing providers" do
    # The crashed tasks' reports are logged at error level
    @describetag :capture_log

    # A provider that raises or exits is a failed provider. Were its task linked to the
    # caller, the crash would kill the caller (here the test process, in production a
    # LiveView, a controller or the AgentIntegration GenServer) and these tests with it.
    for strategy <- [:all, :any, :primary_first, :prioritized] do
      test "strategy #{inspect(strategy)} reports a crashed provider and keeps the caller" do
        assert {:ok, result} =
                 Coordinator.search(@valid_query,
                   providers: [Stubs.Raising, Stubs.Exiting],
                   strategy: unquote(strategy)
                 )

        assert %{status: :error, count: 0, results: []} = result.providers[Stubs.Raising]
        assert %{status: :error, count: 0, results: []} = result.providers[Stubs.Exiting]

        assert result.providers[Stubs.Raising].error ==
                 "Provider crashed: ** (RuntimeError) provider exploded"

        assert result.providers[Stubs.Exiting].error == "Provider crashed: :provider_gone"
        assert result.results == []
      end
    end

    test "the providers that answer are kept next to a crashed one" do
      assert {:ok, result} =
               Coordinator.search(@valid_query,
                 providers: [Stubs.Raising, Stubs.Registry],
                 include_metadata: true
               )

      assert result.providers[Stubs.Registry].status == :ok
      assert result.providers[Stubs.Raising].status == :error
      assert result.metadata.providers_successful == 1
      assert result.metadata.providers_failed == 1
    end

    test "a caller that dies stops the provider searches it started" do
      test_pid = self()

      caller =
        spawn(fn ->
          Coordinator.search(%{name: "Example", notify: test_pid},
            providers: [Stubs.Blocking],
            timeout: 30_000
          )
        end)

      caller_ref = Process.monitor(caller)

      # The provider answers once it is monitored, so its exit reason is always observed
      assert_receive {:blocking, provider_pid}, 5_000
      ref = Process.monitor(provider_pid)
      send(provider_pid, :watched)
      assert_receive {:watched, ^provider_pid}, 5_000

      Process.exit(caller, :kill)

      assert_receive {:DOWN, ^caller_ref, :process, ^caller, :killed}, 5_000

      # The provider call is linked to its stream task, which the caller's watcher stops
      assert_receive {:DOWN, ^ref, :process, ^provider_pid, {:shutdown, :caller_down}}, 5_000
    end
  end

  describe "bulk_search/2" do
    test "performs bulk search with multiple queries" do
      queries = [@valid_query, @structured_query, @valid_ico]

      {:ok, results} = Coordinator.bulk_search(queries, providers: [Stubs.Mirror])

      assert Enum.map(results, & &1.query) == queries
      assert Enum.all?(results, &(map_size(&1.providers) == 1))
    end

    test "handles empty bulk search" do
      assert {:ok, []} = Coordinator.bulk_search([])
    end

    test "turns a failed query into an empty result" do
      {:ok, [result]} = Coordinator.bulk_search([nil], providers: [Stubs.Mirror])

      assert result.results == []
      assert result.metadata.error =~ "Invalid query"
    end

    test "respects batch options" do
      queries = [@valid_query, @valid_ico]

      {:ok, results} =
        Coordinator.bulk_search(queries,
          batch_size: 1,
          max_concurrency: 1,
          providers: [Stubs.Mirror]
        )

      assert Enum.map(results, & &1.query) == queries
    end
  end

  describe "provider discovery" do
    test "a module with provider_info/0 is an available provider" do
      assert Sig.OSINT.Providers.provider_exists?(Stubs.Registry)
      refute Sig.OSINT.Providers.provider_exists?(:nonexistent_provider)
    end

    test "provider information comes from the provider module" do
      assert {:ok, %{id: :registry, name: "Registry"}} =
               Sig.OSINT.Providers.get_provider_info(Stubs.Registry)

      assert {:error, :provider_not_found} =
               Sig.OSINT.Providers.get_provider_info(:nonexistent_provider)
    end

    test "the registry reports the health of every registered provider" do
      health = Sig.OSINT.ProviderRegistry.get_health_status()

      for {_provider_id, status} <- health do
        assert Map.has_key?(status, :status)
        assert Map.has_key?(status, :last_check)
      end
    end
  end

  describe "enhanced_search/3" do
    setup do
      hits = [
        %{"id" => "1", "name" => "Semantic Co", "_semanticScore" => 0.9, "_rankingScore" => 0.8},
        %{"id" => "2", "name" => "Weak Co", "_semanticScore" => 0.1, "_rankingScore" => 0.2}
      ]

      Req.Test.stub(Sig.OSINT.Storage.MeiliSearch, fn conn ->
        Req.Test.json(conn, %{"hits" => hits})
      end)

      :ok
    end

    test "semantic search returns MeiliSearch results above the threshold" do
      {:ok, result} = Coordinator.enhanced_search("software", [:all], search_type: :semantic)

      assert result.search_type == :semantic
      assert result.semantic_metadata.embedding_dimensions == 768
      assert [%{entity: entity, enriched_at: %DateTime{}}] = result.results
      assert entity.name == "Semantic Co"
      assert entity.semantic_match
      # MeiliSearch's own fields (`_semanticScore`, ...) are not entity data
      refute Map.has_key?(entity, "_semanticScore")
    end

    test "hybrid search returns every MeiliSearch hit ranked by composite score" do
      {:ok, result} = Coordinator.enhanced_search("software", [:all], search_type: :hybrid)

      assert result.search_type == :hybrid
      assert Enum.map(result.results, & &1.entity.name) == ["Semantic Co", "Weak Co"]
      assert result.semantic_metadata.fusion_strategy == :weighted
    end

    test "keeps the hits of the requested providers, whatever type names them" do
      hits = [
        %{"id" => "1", "name" => "ARES Co", "provider" => "ares", "_semanticScore" => 0.9},
        %{
          "id" => "2",
          "name" => "Justice Co",
          "provider" => "justice_cz",
          "_semanticScore" => 0.9
        },
        %{"id" => "3", "name" => "Unnamed Co", "_semanticScore" => 0.9}
      ]

      Req.Test.stub(Sig.OSINT.Storage.MeiliSearch, &Req.Test.json(&1, %{"hits" => hits}))

      names = fn providers ->
        {:ok, result} = Coordinator.enhanced_search("software", providers, search_type: :semantic)
        result.results |> Enum.map(& &1.entity.name) |> Enum.sort()
      end

      # A stored entity names its provider as a string, a caller as an atom
      assert names.([:ares]) == ["ARES Co", "Unnamed Co"]
      assert names.(["justice_cz"]) == ["Justice Co", "Unnamed Co"]
      assert names.(:all) == ["ARES Co", "Justice Co", "Unnamed Co"]
    end

    test "a MeiliSearch failure is returned as an error" do
      Req.Test.stub(Sig.OSINT.Storage.MeiliSearch, &Req.Test.transport_error(&1, :econnrefused))

      {{semantic, hybrid}, log} =
        ExUnit.CaptureLog.with_log(fn ->
          {Coordinator.enhanced_search("software", [:all], search_type: :semantic),
           Coordinator.enhanced_search("software", [:all], search_type: :hybrid)}
        end)

      assert {:error, "Semantic search failed: %Req.TransportError{reason: :econnrefused}"} =
               semantic

      assert {:error, "Hybrid search failed: %Req.TransportError{reason: :econnrefused}"} =
               hybrid

      # MeiliSearch and the Coordinator each log the failure
      for line <- [
            "Failed to perform semantic search: %Req.TransportError{reason: :econnrefused}",
            "Semantic search failed: %Req.TransportError{reason: :econnrefused}",
            "Failed to perform hybrid search: %Req.TransportError{reason: :econnrefused}",
            "Hybrid search failed: %Req.TransportError{reason: :econnrefused}"
          ],
          do: assert(log =~ line)
    end

    test "traditional and unknown search types run a regular search" do
      {:ok, default} = Coordinator.enhanced_search(@valid_query, [Stubs.Mirror])

      {:ok, traditional} =
        Coordinator.enhanced_search(@valid_query, [Stubs.Mirror], search_type: :traditional)

      {{:ok, fallback}, log} =
        ExUnit.CaptureLog.with_log(fn ->
          Coordinator.enhanced_search(@valid_query, [Stubs.Mirror], search_type: :x)
        end)

      assert log =~ "Unknown search type x, falling back to traditional search"
      assert Map.keys(default.providers) == [Stubs.Mirror]
      assert Map.keys(traditional.providers) == [Stubs.Mirror]
      assert Map.keys(fallback.providers) == [Stubs.Mirror]
    end
  end

  defp attach_search_events(query) do
    test_pid = self()
    handler_id = {__MODULE__, make_ref()}

    :telemetry.attach_many(
      handler_id,
      [[:sig, :osint, :search, :start], [:sig, :osint, :search, :stop]],
      fn event, measurements, metadata, _config ->
        if metadata[:query] == query,
          do: send(test_pid, {:telemetry, event, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end
end
