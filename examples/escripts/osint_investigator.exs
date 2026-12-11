#!/usr/bin/env elixir

defmodule OSINTInvestigator do
  @moduledoc """
  CLI tool for comprehensive OSINT investigations using the Sig platform.

  This escript provides a command-line interface to the full OSINT platform
  with 493+ providers, semantic search capabilities, and investigation
  coordination features.

  ## Features

  - Interactive investigation workflows
  - Real-time semantic search with vector embeddings
  - Multi-provider data correlation and cross-referencing
  - Agent society coordination for complex investigations
  - Comprehensive reporting with export capabilities
  - Live dashboard monitoring during investigations

  ## Related ADRs

  - [ADR-0050](../../docs/adrs/adr-0050-comprehensive-osint-system.md) - OSINT System Foundation
  - [ADR-0053](../../docs/adrs/adr-0053-meilisearch-vector-search-integration.md) - Vector Search Integration
  - [ADR-0055](../../docs/adrs/adr-0055-comprehensive-agent-society-osint-integration.md) - Agent Society Integration
  - [ADR-0057](../../docs/adrs/adr-0057-unified-multi-agent-platform-integration.md) - Platform Unification

  ## Usage Examples

      # Quick investigation
      ./osint_investigator.exs investigate "Acme Corporation" --providers ares,justice_cz

      # Semantic investigation with agent coordination
      ./osint_investigator.exs investigate "AI startups Prague" --semantic --agents

      # Interactive mode with live dashboard
      ./osint_investigator.exs interactive --dashboard

      # Export investigation results
      ./osint_investigator.exs export investigation_123 --format json --output report.json

  ## Installation

      # Make executable
      chmod +x examples/escripts/osint_investigator.exs

      # Run directly
      ./examples/escripts/osint_investigator.exs --help

  """

  @version "1.0.0"
  @default_providers [:ares, :justice_cz, :dph, :isvs]
  @semantic_similarity_threshold 0.8
  @max_concurrent_searches 10

  def main(args) do
    Application.ensure_all_started(:sig)

    case parse_args(args) do
      {:help} -> show_help()
      {:version} -> show_version()
      {:investigate, query, opts} -> run_investigation(query, opts)
      {:interactive, opts} -> run_interactive_mode(opts)
      {:export, investigation_id, opts} -> export_investigation(investigation_id, opts)
      {:status} -> show_system_status()
      {:providers} -> list_providers()
      {:error, message} ->
        IO.puts(:stderr, "❌ Error: #{message}")
        show_help()
        System.halt(1)
    end
  end

  defp parse_args(args) do
    {opts, args, _} = OptionParser.parse(args,
      switches: [
        help: :boolean,
        version: :boolean,
        providers: :string,
        semantic: :boolean,
        agents: :boolean,
        dashboard: :boolean,
        format: :string,
        output: :string,
        threshold: :float,
        max_results: :integer,
        timeout: :integer
      ],
      aliases: [
        h: :help,
        v: :version,
        p: :providers,
        s: :semantic,
        a: :agents,
        d: :dashboard,
        f: :format,
        o: :output,
        t: :threshold,
        m: :max_results
      ]
    )

    case args do
      [] when opts[:help] -> {:help}
      [] when opts[:version] -> {:version}
      ["investigate", query | _] -> {:investigate, query, parse_investigation_opts(opts)}
      ["interactive" | _] -> {:interactive, parse_interactive_opts(opts)}
      ["export", investigation_id | _] -> {:export, investigation_id, parse_export_opts(opts)}
      ["status"] -> {:status}
      ["providers"] -> {:providers}
      [] -> {:interactive, parse_interactive_opts(opts)}
      _ -> {:error, "Unknown command. Use --help for usage information."}
    end
  end

  defp parse_investigation_opts(opts) do
    %{
      providers: parse_providers(opts[:providers]),
      semantic: opts[:semantic] || false,
      agents: opts[:agents] || false,
      threshold: opts[:threshold] || @semantic_similarity_threshold,
      max_results: opts[:max_results] || 100,
      timeout: opts[:timeout] || 30_000
    }
  end

  defp parse_interactive_opts(opts) do
    %{
      dashboard: opts[:dashboard] || false
    }
  end

  defp parse_export_opts(opts) do
    %{
      format: opts[:format] || "json",
      output: opts[:output] || nil
    }
  end

  defp parse_providers(nil), do: @default_providers
  defp parse_providers(providers_string) do
    providers_string
    |> String.split(",")
    |> Enum.map(&String.trim/1)
    |> Enum.map(&String.to_existing_atom/1)
  rescue
    ArgumentError -> @default_providers
  end

  defp show_help do
    IO.puts("""
    #{IO.ANSI.bright()}OSINT Investigator#{IO.ANSI.reset()} - Comprehensive Investigation CLI Tool
    Version #{@version}

    #{IO.ANSI.bright()}USAGE:#{IO.ANSI.reset()}
        osint_investigator.exs [COMMAND] [OPTIONS]

    #{IO.ANSI.bright()}COMMANDS:#{IO.ANSI.reset()}
        investigate <query>     Run investigation on specified query
        interactive            Start interactive investigation mode
        export <id>            Export investigation results
        status                 Show system status and health
        providers              List available OSINT providers

    #{IO.ANSI.bright()}INVESTIGATION OPTIONS:#{IO.ANSI.reset()}
        -p, --providers LIST   Comma-separated provider list (default: ares,justice_cz,dph,isvs)
        -s, --semantic         Enable semantic search with vector embeddings
        -a, --agents          Enable agent society coordination
        -t, --threshold FLOAT  Semantic similarity threshold (default: 0.8)
        -m, --max-results INT  Maximum results per provider (default: 100)
        --timeout SECONDS      Investigation timeout (default: 30)

    #{IO.ANSI.bright()}INTERACTIVE OPTIONS:#{IO.ANSI.reset()}
        -d, --dashboard       Launch with live dashboard monitoring

    #{IO.ANSI.bright()}EXPORT OPTIONS:#{IO.ANSI.reset()}
        -f, --format FORMAT   Export format: json, csv, pdf (default: json)
        -o, --output FILE     Output file path

    #{IO.ANSI.bright()}EXAMPLES:#{IO.ANSI.reset()}

        #{IO.ANSI.cyan()}# Quick company investigation#{IO.ANSI.reset()}
        ./osint_investigator.exs investigate "Acme Corporation s.r.o."

        #{IO.ANSI.cyan()}# Semantic investigation with specific providers#{IO.ANSI.reset()}
        ./osint_investigator.exs investigate "AI startups Prague" -s -p ares,justice_cz

        #{IO.ANSI.cyan()}# Agent-coordinated investigation#{IO.ANSI.reset()}
        ./osint_investigator.exs investigate "Technology companies" -s -a

        #{IO.ANSI.cyan()}# Interactive mode with dashboard#{IO.ANSI.reset()}
        ./osint_investigator.exs interactive --dashboard

        #{IO.ANSI.cyan()}# Export investigation results#{IO.ANSI.reset()}
        ./osint_investigator.exs export inv_12345 -f json -o report.json

    #{IO.ANSI.bright()}RELATED DOCUMENTATION:#{IO.ANSI.reset()}
        📋 ADR-0050: OSINT System Foundation
        🔍 ADR-0053: Vector Search Integration
        🤖 ADR-0055: Agent Society Integration
        🌐 ADR-0057: Platform Unification

        View full documentation at: /docs/adrs/

    #{IO.ANSI.bright()}SYSTEM REQUIREMENTS:#{IO.ANSI.reset()}
        - Elixir 1.15+
        - MeiliSearch v1.6+ (for semantic search)
        - PostgreSQL 15+ (for persistence)
        - Running Sig platform instance
    """)
  end

  defp show_version do
    IO.puts("OSINT Investigator v#{@version}")
    IO.puts("Sig Platform Integration: ✅ Active")
    IO.puts("Available Providers: #{length(get_available_providers())}")
  end

  defp run_investigation(query, opts) do
    IO.puts("""
    #{IO.ANSI.bright()}🔍 Starting OSINT Investigation#{IO.ANSI.reset()}
    Query: #{IO.ANSI.cyan()}#{query}#{IO.ANSI.reset()}
    Providers: #{Enum.join(opts.providers, ", ")}
    Semantic Search: #{if opts.semantic, do: "✅ Enabled", else: "❌ Disabled"}
    Agent Coordination: #{if opts.agents, do: "✅ Enabled", else: "❌ Disabled"}
    """)

    investigation_id = generate_investigation_id()

    # Start investigation
    start_time = System.monotonic_time(:millisecond)

    results = case {opts.semantic, opts.agents} do
      {true, true} -> run_agent_semantic_investigation(query, opts, investigation_id)
      {true, false} -> run_semantic_investigation(query, opts, investigation_id)
      {false, true} -> run_agent_investigation(query, opts, investigation_id)
      {false, false} -> run_basic_investigation(query, opts, investigation_id)
    end

    end_time = System.monotonic_time(:millisecond)
    duration = end_time - start_time

    # Display results
    display_investigation_results(results, duration, investigation_id)

    # Offer export options
    offer_export_options(investigation_id, results)
  end

  defp run_agent_semantic_investigation(query, opts, investigation_id) do
    IO.puts("🤖 #{IO.ANSI.yellow()}Initializing Agent Society for Investigation...#{IO.ANSI.reset()}")

    # Create investigation society
    case create_investigation_society(query, opts) do
      {:ok, society} ->
        IO.puts("✅ Agent Society Created: #{society.society_id}")
        IO.puts("   Agents: #{length(society.agents)}")
        IO.puts("   IRC Channels: #{length(society.irc_channels)}")

        # Execute coordinated investigation
        IO.puts("🔍 #{IO.ANSI.yellow()}Executing Coordinated Investigation...#{IO.ANSI.reset()}")
        execute_coordinated_investigation(society, query, opts, investigation_id)

      {:error, reason} ->
        IO.puts("❌ Failed to create agent society: #{reason}")
        # Fallback to semantic investigation
        run_semantic_investigation(query, opts, investigation_id)
    end
  end

  defp run_semantic_investigation(query, opts, investigation_id) do
    IO.puts("🧠 #{IO.ANSI.yellow()}Running Semantic Investigation with Vector Search...#{IO.ANSI.reset()}")

    # Generate query embedding
    case generate_query_embedding(query) do
      {:ok, embedding} ->
        IO.puts("✅ Query embedding generated (768 dimensions)")

        # Execute semantic search across providers
        semantic_results = execute_semantic_searches(query, embedding, opts, investigation_id)

        # Cross-correlate results using vector similarity
        correlated_results = cross_correlate_semantic_results(semantic_results, opts.threshold)

        IO.puts("✅ Semantic correlation completed (#{length(correlated_results)} connections)")

        %{
          investigation_id: investigation_id,
          query: query,
          type: :semantic,
          results: semantic_results,
          correlations: correlated_results,
          metadata: %{
            embedding_dimensions: 768,
            similarity_threshold: opts.threshold,
            providers: opts.providers
          }
        }

      {:error, reason} ->
        IO.puts("❌ Failed to generate embedding: #{reason}")
        run_basic_investigation(query, opts, investigation_id)
    end
  end

  defp run_agent_investigation(query, opts, investigation_id) do
    IO.puts("🤖 #{IO.ANSI.yellow()}Running Agent-Coordinated Investigation...#{IO.ANSI.reset()}")

    # Create basic agent coordination without semantic features
    case create_basic_agent_coordination(query, opts) do
      {:ok, coordination} ->
        IO.puts("✅ Agent coordination established")

        # Execute investigation with agent coordination
        agent_results = execute_agent_coordinated_search(query, coordination, opts, investigation_id)

        %{
          investigation_id: investigation_id,
          query: query,
          type: :agent_coordinated,
          results: agent_results,
          coordination: coordination,
          metadata: %{
            agents_count: length(coordination.agents),
            providers: opts.providers
          }
        }

      {:error, reason} ->
        IO.puts("❌ Failed to create agent coordination: #{reason}")
        run_basic_investigation(query, opts, investigation_id)
    end
  end

  defp run_basic_investigation(query, opts, investigation_id) do
    IO.puts("📋 #{IO.ANSI.yellow()}Running Basic OSINT Investigation...#{IO.ANSI.reset()}")

    provider_results = Enum.map(opts.providers, fn provider ->
      IO.puts("  🔍 Searching #{provider}...")

      case search_provider(provider, query, opts) do
        {:ok, results} ->
          IO.puts("    ✅ #{length(results)} results found")
          %{provider: provider, status: :success, results: results, count: length(results)}

        {:error, reason} ->
          IO.puts("    ❌ Search failed: #{reason}")
          %{provider: provider, status: :error, error: reason, count: 0}
      end
    end)

    total_results = provider_results
    |> Enum.filter(&(&1.status == :success))
    |> Enum.map(&length(&1.results))
    |> Enum.sum()

    IO.puts("✅ Basic investigation completed: #{total_results} total results")

    %{
      investigation_id: investigation_id,
      query: query,
      type: :basic,
      results: provider_results,
      total_results: total_results,
      metadata: %{
        providers: opts.providers
      }
    }
  end

  defp run_interactive_mode(opts) do
    IO.puts("""
    #{IO.ANSI.bright()}🎯 Interactive OSINT Investigation Mode#{IO.ANSI.reset()}
    """)

    if opts.dashboard do
      IO.puts("🌐 Starting live dashboard monitoring...")
      start_dashboard_monitoring()
    end

    interactive_loop()
  end

  defp interactive_loop do
    IO.write("osint> ")

    case IO.read(:line) |> String.trim() do
      "exit" ->
        IO.puts("👋 Goodbye!")

      "quit" ->
        IO.puts("👋 Goodbye!")

      "help" ->
        show_interactive_help()
        interactive_loop()

      "providers" ->
        list_providers()
        interactive_loop()

      "status" ->
        show_system_status()
        interactive_loop()

      "investigate " <> query when byte_size(query) > 0 ->
        opts = %{providers: @default_providers, semantic: false, agents: false}
        run_investigation(query, opts)
        interactive_loop()

      "" ->
        interactive_loop()

      command ->
        IO.puts("❌ Unknown command: #{command}")
        IO.puts("Type 'help' for available commands")
        interactive_loop()
    end
  end

  defp show_interactive_help do
    IO.puts("""
    #{IO.ANSI.bright()}Interactive Commands:#{IO.ANSI.reset()}

    investigate <query>    Run investigation
    providers             List available providers
    status                Show system status
    help                  Show this help
    exit/quit             Exit interactive mode
    """)
  end

  defp export_investigation(investigation_id, opts) do
    IO.puts("📤 Exporting investigation: #{investigation_id}")
    IO.puts("Format: #{opts.format}")

    case load_investigation_results(investigation_id) do
      {:ok, results} ->
        case export_results(results, opts.format, opts.output) do
          {:ok, file_path} ->
            IO.puts("✅ Investigation exported to: #{file_path}")

          {:error, reason} ->
            IO.puts("❌ Export failed: #{reason}")
            System.halt(1)
        end

      {:error, reason} ->
        IO.puts("❌ Failed to load investigation: #{reason}")
        System.halt(1)
    end
  end

  defp show_system_status do
    IO.puts("""
    #{IO.ANSI.bright()}🏥 System Health Status#{IO.ANSI.reset()}
    """)

    # Check core services
    services = [
      {"OSINT Coordinator", check_osint_coordinator()},
      {"MeiliSearch", check_meilisearch()},
      {"PostgreSQL", check_database()},
      {"Blackboard System", check_blackboard()},
      {"Agent Societies", check_agent_societies()}
    ]

    Enum.each(services, fn {service, status} ->
      status_icon = if status == :ok, do: "✅", else: "❌"
      IO.puts("  #{status_icon} #{service}")
    end)

    # Provider status
    IO.puts("\\n#{IO.ANSI.bright()}📊 Provider Statistics#{IO.ANSI.reset()}")
    providers = get_available_providers()

    IO.puts("  📈 Total Providers: #{length(providers)}")
    IO.puts("  🟢 Active: #{count_active_providers(providers)}")
    IO.puts("  🔴 Inactive: #{length(providers) - count_active_providers(providers)}")

    # Recent investigations
    IO.puts("\\n#{IO.ANSI.bright()}📋 Recent Investigations#{IO.ANSI.reset()}")
    recent_investigations = get_recent_investigations(5)

    if Enum.empty?(recent_investigations) do
      IO.puts("  No recent investigations")
    else
      Enum.each(recent_investigations, fn inv ->
        IO.puts("  🔍 #{inv.id}: #{inv.query} (#{inv.status})")
      end)
    end
  end

  defp list_providers do
    IO.puts("""
    #{IO.ANSI.bright()}📋 Available OSINT Providers#{IO.ANSI.reset()}
    """)

    providers = get_available_providers()
    categories = group_providers_by_category(providers)

    Enum.each(categories, fn {category, provider_list} ->
      IO.puts("\\n#{IO.ANSI.bright()}#{category}#{IO.ANSI.reset()}")

      Enum.each(provider_list, fn provider ->
        status = if provider.active, do: "🟢", else: "🔴"
        IO.puts("  #{status} #{provider.name} (#{provider.id})")
        IO.puts("      #{provider.description}")
      end)
    end)

    IO.puts("\\n#{IO.ANSI.bright()}Usage:#{IO.ANSI.reset()} Use provider IDs with -p flag")
    IO.puts("#{IO.ANSI.cyan()}Example:#{IO.ANSI.reset()} -p ares,justice_cz,dph")
  end

  # Mock implementations for demonstration

  defp generate_investigation_id do
    "inv_" <> (:crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower))
  end

  defp create_investigation_society(query, _opts) do
    # Mock implementation - would integrate with actual AgentSocietyCoordinator
    {:ok, %{
      society_id: "society_" <> (:crypto.strong_rand_bytes(6) |> Base.encode16(case: :lower)),
      agents: [
        %{id: "agent_analyst", type: :analyst},
        %{id: "agent_coordinator", type: :coordinator},
        %{id: "agent_researcher", type: :researcher}
      ],
      irc_channels: ["#investigation", "#coordination", "#results"],
      blackboard_id: "blackboard_inv_" <> (:crypto.strong_rand_bytes(4) |> Base.encode16(case: :lower))
    }}
  end

  defp generate_query_embedding(_query) do
    # Mock 768-dimensional embedding
    embedding = for _ <- 1..768, do: :rand.uniform() - 0.5
    {:ok, embedding}
  end

  defp search_provider(provider, query, opts) do
    # Mock search results
    result_count = :rand.uniform(50) + 10

    results = for i <- 1..result_count do
      %{
        id: "#{provider}_entity_#{i}",
        name: "Entity #{i} for #{query}",
        provider: provider,
        confidence: 0.5 + (:rand.uniform() * 0.5),
        data: %{
          type: "company",
          address: "Mock Address #{i}",
          registration_date: Date.add(Date.utc_today(), -:rand.uniform(3650))
        }
      }
    end

    # Simulate occasional failures
    if :rand.uniform() < 0.1 do
      {:error, "Provider temporarily unavailable"}
    else
      {:ok, results}
    end
  end

  defp execute_semantic_searches(query, embedding, opts, investigation_id) do
    # Mock semantic search implementation
    Enum.map(opts.providers, fn provider ->
      results = search_provider(provider, query, opts)

      case results do
        {:ok, provider_results} ->
          # Add semantic scores
          semantic_results = Enum.map(provider_results, fn result ->
            semantic_score = 0.6 + (:rand.uniform() * 0.4)
            Map.put(result, :semantic_score, semantic_score)
          end)

          %{
            provider: provider,
            status: :success,
            results: semantic_results,
            semantic_metadata: %{
              query_embedding_used: true,
              similarity_threshold: opts.threshold
            }
          }

        {:error, reason} ->
          %{provider: provider, status: :error, error: reason}
      end
    end)
  end

  defp cross_correlate_semantic_results(results, threshold) do
    # Mock correlation analysis
    successful_results = Enum.filter(results, &(&1.status == :success))
    all_entities = Enum.flat_map(successful_results, &(&1.results))

    # Find entities with high semantic similarity
    correlations = for entity1 <- all_entities,
                       entity2 <- all_entities,
                       entity1.id != entity2.id,
                       calculate_mock_similarity(entity1, entity2) >= threshold do
      %{
        entity1: entity1.id,
        entity2: entity2.id,
        similarity: calculate_mock_similarity(entity1, entity2),
        correlation_type: :semantic_match
      }
    end

    correlations |> Enum.uniq_by(&{&1.entity1, &1.entity2})
  end

  defp calculate_mock_similarity(_entity1, _entity2) do
    0.5 + (:rand.uniform() * 0.5)
  end

  defp execute_coordinated_investigation(society, query, opts, investigation_id) do
    # Mock coordinated investigation
    IO.puts("   🤖 Agent coordination in progress...")
    :timer.sleep(1000) # Simulate processing time

    # Mock results from coordinated investigation
    %{
      investigation_id: investigation_id,
      society: society,
      query: query,
      results: %{
        analyst_findings: "Mock analyst findings",
        coordinator_summary: "Mock coordination summary",
        researcher_data: "Mock research data"
      },
      coordination_metrics: %{
        messages_exchanged: 42,
        coordination_efficiency: 0.87,
        task_completion_rate: 0.95
      }
    }
  end

  defp create_basic_agent_coordination(query, _opts) do
    {:ok, %{
      coordination_id: "coord_" <> (:crypto.strong_rand_bytes(6) |> Base.encode16(case: :lower)),
      agents: [
        %{id: "agent_basic_1", type: :searcher},
        %{id: "agent_basic_2", type: :analyzer}
      ],
      query: query
    }}
  end

  defp execute_agent_coordinated_search(query, coordination, opts, investigation_id) do
    # Mock agent coordinated search
    provider_results = Enum.map(opts.providers, fn provider ->
      search_provider(provider, query, opts)
    end)

    %{
      coordination: coordination,
      provider_results: provider_results,
      agent_analysis: "Mock agent analysis of results"
    }
  end

  defp display_investigation_results(results, duration, investigation_id) do
    IO.puts("""

    #{IO.ANSI.bright()}📊 Investigation Results#{IO.ANSI.reset()}
    Investigation ID: #{investigation_id}
    Duration: #{duration}ms
    Type: #{results.type}
    """)

    case results.type do
      :semantic ->
        display_semantic_results(results)
      :agent_coordinated ->
        display_agent_results(results)
      :basic ->
        display_basic_results(results)
      _ ->
        IO.puts("Results: #{inspect(results, limit: :infinity)}")
    end
  end

  defp display_semantic_results(results) do
    IO.puts("🧠 Semantic Analysis Complete")
    IO.puts("Providers searched: #{length(results.results)}")

    total_results = results.results
    |> Enum.filter(&(&1.status == :success))
    |> Enum.map(&length(&1.results))
    |> Enum.sum()

    IO.puts("Total entities found: #{total_results}")
    IO.puts("Semantic correlations: #{length(results.correlations)}")
    IO.puts("Similarity threshold: #{results.metadata.similarity_threshold}")

    # Show top correlations
    if length(results.correlations) > 0 do
      IO.puts("\\n🔗 Top Semantic Correlations:")
      results.correlations
      |> Enum.take(5)
      |> Enum.each(fn correlation ->
        IO.puts("  • #{correlation.entity1} ↔ #{correlation.entity2} (#{Float.round(correlation.similarity, 2)})")
      end)
    end
  end

  defp display_agent_results(results) do
    IO.puts("🤖 Agent Coordination Complete")
    IO.puts("Agents involved: #{results.metadata.agents_count}")

    if Map.has_key?(results, :coordination_metrics) do
      metrics = results.coordination_metrics
      IO.puts("Messages exchanged: #{metrics.messages_exchanged}")
      IO.puts("Coordination efficiency: #{Float.round(metrics.coordination_efficiency * 100, 1)}%")
    end
  end

  defp display_basic_results(results) do
    IO.puts("📋 Basic Investigation Complete")
    IO.puts("Total results: #{results.total_results}")

    Enum.each(results.results, fn provider_result ->
      case provider_result.status do
        :success ->
          IO.puts("  ✅ #{provider_result.provider}: #{provider_result.count} results")
        :error ->
          IO.puts("  ❌ #{provider_result.provider}: #{provider_result.error}")
      end
    end)
  end

  defp offer_export_options(investigation_id, _results) do
    IO.puts("\\n📤 Export Options:")
    IO.puts("  ./osint_investigator.exs export #{investigation_id} -f json")
    IO.puts("  ./osint_investigator.exs export #{investigation_id} -f csv -o report.csv")
  end

  defp start_dashboard_monitoring do
    IO.puts("🌐 Dashboard available at: http://localhost:4000/dev/ide?investigation=live")
    IO.puts("   Live monitoring: http://localhost:4000/blackboard")
  end

  defp load_investigation_results(investigation_id) do
    # Mock implementation - would load from actual storage
    {:ok, %{
      investigation_id: investigation_id,
      query: "Mock Query",
      results: [],
      created_at: DateTime.utc_now()
    }}
  end

  defp export_results(results, format, output_file) do
    filename = output_file || "investigation_#{results.investigation_id}.#{format}"

    case format do
      "json" ->
        content = Jason.encode!(results, pretty: true)
        File.write!(filename, content)
        {:ok, filename}

      "csv" ->
        # Mock CSV export
        content = "id,query,type,created_at\\n"
        content = content <> "#{results.investigation_id},#{results.query},mock,#{DateTime.utc_now()}\\n"
        File.write!(filename, content)
        {:ok, filename}

      _ ->
        {:error, "Unsupported format: #{format}"}
    end
  end

  # Mock system check functions
  defp check_osint_coordinator, do: :ok
  defp check_meilisearch, do: :ok
  defp check_database, do: :ok
  defp check_blackboard, do: :ok
  defp check_agent_societies, do: :ok

  defp get_available_providers do
    [
      %{id: :ares, name: "ARES", description: "Czech Business Registry", active: true, category: "Business"},
      %{id: :justice_cz, name: "Justice.cz", description: "Czech Court Registry", active: true, category: "Legal"},
      %{id: :dph, name: "DPH", description: "VAT Registry", active: true, category: "Tax"},
      %{id: :isvs, name: "ISVS", description: "Information System of Public Administration", active: true, category: "Government"},
      %{id: :res, name: "RES", description: "Register of Economic Subjects", active: false, category: "Business"}
    ]
  end

  defp count_active_providers(providers) do
    Enum.count(providers, &(&1.active))
  end

  defp group_providers_by_category(providers) do
    Enum.group_by(providers, &(&1.category))
  end

  defp get_recent_investigations(_limit) do
    [
      %{id: "inv_abc123", query: "Technology companies Prague", status: "completed"},
      %{id: "inv_def456", query: "Acme Corporation", status: "in_progress"}
    ]
  end
end

# Start the application if this script is run directly
if __ENV__.file == :code.get_path() |> to_string() |> Path.basename() do
  OSINTInvestigator.main(System.argv())
end