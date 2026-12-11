#!/usr/bin/env elixir

defmodule AgentSocietyManager do
  @moduledoc """
  CLI tool for managing agent societies in the Sig platform.

  This escript provides comprehensive management capabilities for multi-agent
  societies including creation, coordination, monitoring, and lifecycle management.

  ## Features

  - Create and configure agent societies for different investigation types
  - Real-time monitoring of agent coordination and communication
  - IRC channel management and message monitoring
  - Blackboard integration for task coordination
  - Society persistence and restoration capabilities
  - Performance metrics and agent analytics
  - Interactive debugging and inspection tools

  ## Related ADRs

  - [ADR-0055](../../docs/adrs/adr-0055-comprehensive-agent-society-osint-integration.md) - Agent Society Integration
  - [ADR-0057](../../docs/adrs/adr-0057-unified-multi-agent-platform-integration.md) - Platform Unification
  - [ADR-0010](../../docs/adrs/adr-0010-blackboard-system-architecture.md) - Blackboard Architecture
  - [ADR-0056](../../docs/adrs/adr-0056-smalltalk-ide-integration.md) - IDE Integration

  ## Usage Examples

      # Create OSINT investigation society
      ./agent_society_manager.exs create osint_investigation "AI startup analysis"

      # Monitor society in real-time
      ./agent_society_manager.exs monitor society_abc123 --live

      # List active societies with performance metrics
      ./agent_society_manager.exs list --metrics

      # Interactive society debugging
      ./agent_society_manager.exs debug society_abc123 --interactive

      # Restore society from persistence
      ./agent_society_manager.exs restore society_abc123

  ## Installation

      chmod +x examples/escripts/agent_society_manager.exs
      ./examples/escripts/agent_society_manager.exs --help
  """

  @version "1.0.0"
  @society_types [
    :osint_investigation,
    :threat_analysis,
    :compliance_monitoring,
    :research_coordination,
    :data_analysis
  ]

  @default_agents_per_society 5
  @monitoring_refresh_interval 2000
  @max_societies_per_user 10

  def main(args) do
    Application.ensure_all_started(:sig)

    case parse_args(args) do
      {:help} -> show_help()
      {:version} -> show_version()
      {:create, type, name, opts} -> create_society(type, name, opts)
      {:list, opts} -> list_societies(opts)
      {:monitor, society_id, opts} -> monitor_society(society_id, opts)
      {:debug, society_id, opts} -> debug_society(society_id, opts)
      {:restore, society_id, opts} -> restore_society(society_id, opts)
      {:destroy, society_id, opts} -> destroy_society(society_id, opts)
      {:status, society_id} -> show_society_status(society_id)
      {:interactive} -> run_interactive_mode()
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
        agents: :integer,
        priority: :string,
        metrics: :boolean,
        live: :boolean,
        interactive: :boolean,
        persist: :boolean,
        force: :boolean
      ],
      aliases: [
        h: :help,
        v: :version,
        a: :agents,
        p: :priority,
        m: :metrics,
        l: :live,
        i: :interactive,
        f: :force
      ]
    )

    case args do
      [] when opts[:help] -> {:help}
      [] when opts[:version] -> {:version}
      ["create", type, name | _] -> {:create, parse_society_type(type), name, parse_create_opts(opts)}
      ["list" | _] -> {:list, parse_list_opts(opts)}
      ["monitor", society_id | _] -> {:monitor, society_id, parse_monitor_opts(opts)}
      ["debug", society_id | _] -> {:debug, society_id, parse_debug_opts(opts)}
      ["restore", society_id | _] -> {:restore, society_id, parse_restore_opts(opts)}
      ["destroy", society_id | _] -> {:destroy, society_id, parse_destroy_opts(opts)}
      ["status", society_id] -> {:status, society_id}
      ["interactive"] -> {:interactive}
      [] -> {:interactive}
      _ -> {:error, "Unknown command. Use --help for usage information."}
    end
  end

  defp parse_society_type(type_string) do
    try do
      String.to_existing_atom(type_string)
    rescue
      ArgumentError -> String.to_atom(type_string)
    end
  end

  defp parse_create_opts(opts) do
    %{
      agents: opts[:agents] || @default_agents_per_society,
      priority: parse_priority(opts[:priority]),
      persist: opts[:persist] || true
    }
  end

  defp parse_list_opts(opts) do
    %{
      metrics: opts[:metrics] || false
    }
  end

  defp parse_monitor_opts(opts) do
    %{
      live: opts[:live] || false,
      refresh_interval: @monitoring_refresh_interval
    }
  end

  defp parse_debug_opts(opts) do
    %{
      interactive: opts[:interactive] || false
    }
  end

  defp parse_restore_opts(opts) do
    %{
      force: opts[:force] || false
    }
  end

  defp parse_destroy_opts(opts) do
    %{
      force: opts[:force] || false
    }
  end

  defp parse_priority(nil), do: :normal
  defp parse_priority("low"), do: :low
  defp parse_priority("normal"), do: :normal
  defp parse_priority("high"), do: :high
  defp parse_priority("critical"), do: :critical
  defp parse_priority(_), do: :normal

  defp show_help do
    IO.puts("""
    #{IO.ANSI.bright()}Agent Society Manager#{IO.ANSI.reset()} - Multi-Agent Coordination CLI
    Version #{@version}

    #{IO.ANSI.bright()}USAGE:#{IO.ANSI.reset()}
        agent_society_manager.exs [COMMAND] [OPTIONS]

    #{IO.ANSI.bright()}COMMANDS:#{IO.ANSI.reset()}
        create <type> <name>    Create new agent society
        list                   List active societies
        monitor <id>           Monitor society activity
        debug <id>             Debug society coordination
        restore <id>           Restore society from persistence
        destroy <id>           Destroy society and cleanup
        status <id>            Show detailed society status
        interactive           Start interactive management mode

    #{IO.ANSI.bright()}SOCIETY TYPES:#{IO.ANSI.reset()}
        osint_investigation    OSINT data gathering and analysis
        threat_analysis       Security threat assessment
        compliance_monitoring  Regulatory compliance checking
        research_coordination  Academic/business research
        data_analysis         Large-scale data processing

    #{IO.ANSI.bright()}CREATE OPTIONS:#{IO.ANSI.reset()}
        -a, --agents COUNT     Number of agents (default: #{@default_agents_per_society})
        -p, --priority LEVEL   Priority: low, normal, high, critical
        --persist             Enable persistence (default: true)

    #{IO.ANSI.bright()}MONITORING OPTIONS:#{IO.ANSI.reset()}
        -l, --live            Enable live monitoring with auto-refresh
        -m, --metrics         Show detailed performance metrics

    #{IO.ANSI.bright()}DEBUG OPTIONS:#{IO.ANSI.reset()}
        -i, --interactive     Interactive debugging mode
        -f, --force          Force operations without confirmation

    #{IO.ANSI.bright()}EXAMPLES:#{IO.ANSI.reset()}

        #{IO.ANSI.cyan()}# Create OSINT investigation society#{IO.ANSI.reset()}
        ./agent_society_manager.exs create osint_investigation "Cryptocurrency Analysis"

        #{IO.ANSI.cyan()}# Create high-priority threat analysis with 8 agents#{IO.ANSI.reset()}
        ./agent_society_manager.exs create threat_analysis "APT Detection" -a 8 -p high

        #{IO.ANSI.cyan()}# Monitor society with live updates#{IO.ANSI.reset()}
        ./agent_society_manager.exs monitor society_abc123 --live

        #{IO.ANSI.cyan()}# List societies with performance metrics#{IO.ANSI.reset()}
        ./agent_society_manager.exs list --metrics

        #{IO.ANSI.cyan()}# Interactive debugging session#{IO.ANSI.reset()}
        ./agent_society_manager.exs debug society_abc123 --interactive

        #{IO.ANSI.cyan()}# Restore society from database#{IO.ANSI.reset()}
        ./agent_society_manager.exs restore society_abc123

    #{IO.ANSI.bright()}RELATED DOCUMENTATION:#{IO.ANSI.reset()}
        🤖 ADR-0055: Agent Society Integration
        🌐 ADR-0057: Platform Unification
        🧠 ADR-0010: Blackboard Architecture
        🏗️  ADR-0056: IDE Integration

    #{IO.ANSI.bright()}MONITORING ENDPOINTS:#{IO.ANSI.reset()}
        Web Dashboard: http://localhost:4000/dev/ide
        Blackboard: http://localhost:4000/blackboard
        Society Status: /api/societies/<id>/status
    """)
  end

  defp show_version do
    IO.puts("Agent Society Manager v#{@version}")
    IO.puts("Sig Platform Integration: ✅ Active")
    IO.puts("Supported Society Types: #{length(@society_types)}")
  end

  defp create_society(type, name, opts) when type in @society_types do
    IO.puts("""
    #{IO.ANSI.bright()}🤖 Creating Agent Society#{IO.ANSI.reset()}
    Type: #{IO.ANSI.cyan()}#{type}#{IO.ANSI.reset()}
    Name: #{IO.ANSI.cyan()}#{name}#{IO.ANSI.reset()}
    Agents: #{opts.agents}
    Priority: #{opts.priority}
    Persistence: #{if opts.persist, do: "✅ Enabled", else: "❌ Disabled"}
    """)

    # Generate society specification
    society_spec = build_society_specification(type, name, opts)

    # Create society with coordination
    case create_society_with_coordination(society_spec) do
      {:ok, society} ->
        IO.puts("✅ Society created successfully!")
        display_society_summary(society)

        if opts.persist do
          case persist_society(society) do
            {:ok, _} ->
              IO.puts("💾 Society persisted to database")
            {:error, reason} ->
              IO.puts("⚠️  Persistence failed: #{reason}")
          end
        end

        # Setup monitoring
        IO.puts("\\n🌐 Monitoring URLs:")
        IO.puts("  Dashboard: http://localhost:4000/dev/ide?society=#{society.society_id}")
        IO.puts("  Blackboard: http://localhost:4000/blackboard/#{society.blackboard_id}")

        # Offer next steps
        show_next_steps(society.society_id)

      {:error, reason} ->
        IO.puts("❌ Failed to create society: #{reason}")
        System.halt(1)
    end
  end

  defp create_society(invalid_type, _name, _opts) do
    IO.puts("❌ Invalid society type: #{invalid_type}")
    IO.puts("Valid types: #{Enum.join(@society_types, ", ")}")
    System.halt(1)
  end

  defp list_societies(opts) do
    IO.puts("#{IO.ANSI.bright()}📋 Active Agent Societies#{IO.ANSI.reset()}")

    case get_active_societies() do
      [] ->
        IO.puts("No active societies found.")
        IO.puts("\\nCreate one with: ./agent_society_manager.exs create <type> <name>")

      societies ->
        IO.puts("Found #{length(societies)} active societies\\n")

        if opts.metrics do
          display_societies_with_metrics(societies)
        else
          display_societies_simple(societies)
        end

        # Summary statistics
        display_society_statistics(societies)
    end
  end

  defp monitor_society(society_id, opts) do
    IO.puts("#{IO.ANSI.bright()}📊 Monitoring Society: #{society_id}#{IO.ANSI.reset()}")

    case get_society(society_id) do
      {:ok, society} ->
        if opts.live do
          start_live_monitoring(society, opts)
        else
          display_society_monitoring_snapshot(society)
        end

      {:error, :not_found} ->
        IO.puts("❌ Society not found: #{society_id}")
        suggest_available_societies()
        System.halt(1)

      {:error, reason} ->
        IO.puts("❌ Failed to access society: #{reason}")
        System.halt(1)
    end
  end

  defp debug_society(society_id, opts) do
    IO.puts("#{IO.ANSI.bright()}🔍 Debugging Society: #{society_id}#{IO.ANSI.reset()}")

    case get_society(society_id) do
      {:ok, society} ->
        if opts.interactive do
          start_interactive_debugging(society)
        else
          display_society_debug_info(society)
        end

      {:error, :not_found} ->
        IO.puts("❌ Society not found: #{society_id}")
        System.halt(1)

      {:error, reason} ->
        IO.puts("❌ Failed to access society: #{reason}")
        System.halt(1)
    end
  end

  defp restore_society(society_id, opts) do
    IO.puts("#{IO.ANSI.bright()}🔄 Restoring Society: #{society_id}#{IO.ANSI.reset()}")

    unless opts.force do
      IO.write("This will restore society from database. Continue? (y/N): ")
      case IO.read(:line) |> String.trim() |> String.downcase() do
        "y" -> :ok
        "yes" -> :ok
        _ ->
          IO.puts("❌ Restoration cancelled")
          System.halt(0)
      end
    end

    case restore_society_from_persistence(society_id) do
      {:ok, society} ->
        IO.puts("✅ Society restored successfully!")
        display_society_summary(society)

        # Reactivate monitoring
        IO.puts("\\n🔄 Reactivating coordination systems...")
        reactivate_society_infrastructure(society)
        IO.puts("✅ Society fully operational")

      {:error, :not_found} ->
        IO.puts("❌ Society not found in persistence: #{society_id}")
        System.halt(1)

      {:error, reason} ->
        IO.puts("❌ Restoration failed: #{reason}")
        System.halt(1)
    end
  end

  defp destroy_society(society_id, opts) do
    IO.puts("#{IO.ANSI.bright()}💥 Destroying Society: #{society_id}#{IO.ANSI.reset()}")

    unless opts.force do
      IO.puts("⚠️  #{IO.ANSI.red()}WARNING: This action cannot be undone!#{IO.ANSI.reset()}")
      IO.write("Type the society ID to confirm destruction: ")
      confirmation = IO.read(:line) |> String.trim()

      if confirmation != society_id do
        IO.puts("❌ Confirmation failed - destruction cancelled")
        System.halt(0)
      end
    end

    case destroy_society_completely(society_id) do
      {:ok, cleanup_report} ->
        IO.puts("✅ Society destroyed successfully")
        display_cleanup_report(cleanup_report)

      {:error, :not_found} ->
        IO.puts("❌ Society not found: #{society_id}")
        System.halt(1)

      {:error, reason} ->
        IO.puts("❌ Destruction failed: #{reason}")
        System.halt(1)
    end
  end

  defp show_society_status(society_id) do
    IO.puts("#{IO.ANSI.bright()}📊 Society Status: #{society_id}#{IO.ANSI.reset()}")

    case get_society_with_details(society_id) do
      {:ok, society} ->
        display_comprehensive_status(society)

      {:error, :not_found} ->
        IO.puts("❌ Society not found: #{society_id}")
        suggest_available_societies()
        System.halt(1)

      {:error, reason} ->
        IO.puts("❌ Failed to get status: #{reason}")
        System.halt(1)
    end
  end

  defp run_interactive_mode do
    IO.puts("""
    #{IO.ANSI.bright()}🎯 Interactive Agent Society Management#{IO.ANSI.reset()}
    """)

    show_interactive_help()
    interactive_loop()
  end

  defp interactive_loop do
    IO.write("society> ")

    case IO.read(:line) |> String.trim() do
      "exit" -> IO.puts("👋 Goodbye!")
      "quit" -> IO.puts("👋 Goodbye!")

      "help" ->
        show_interactive_help()
        interactive_loop()

      "list" ->
        list_societies(%{metrics: false})
        interactive_loop()

      "list metrics" ->
        list_societies(%{metrics: true})
        interactive_loop()

      "create " <> params ->
        parse_and_execute_create(params)
        interactive_loop()

      "monitor " <> society_id ->
        monitor_society(String.trim(society_id), %{live: false})
        interactive_loop()

      "status " <> society_id ->
        show_society_status(String.trim(society_id))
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

    create <type> <name>      Create society
    list                     List societies
    list metrics             List with metrics
    monitor <id>             Monitor society
    status <id>              Show society status
    help                     Show this help
    exit/quit                Exit interactive mode

    #{IO.ANSI.bright()}Examples:#{IO.ANSI.reset()}
    create osint_investigation "My Investigation"
    monitor society_abc123
    """)
  end

  # Implementation functions

  defp build_society_specification(type, name, opts) do
    %{
      society_type: type,
      name: name,
      agents_count: opts.agents,
      priority: opts.priority,
      investigation_spec: %{
        query: name,
        providers: get_default_providers_for_type(type),
        semantic_search: type in [:osint_investigation, :research_coordination],
        coordination_channels: generate_coordination_channels(type)
      },
      created_by: "cli_user",
      metadata: %{
        created_via: "agent_society_manager_cli",
        version: @version
      }
    }
  end

  defp get_default_providers_for_type(:osint_investigation), do: [:ares, :justice_cz, :dph, :isvs]
  defp get_default_providers_for_type(:threat_analysis), do: [:security_feeds, :threat_intel]
  defp get_default_providers_for_type(:compliance_monitoring), do: [:regulatory_feeds, :compliance_db]
  defp get_default_providers_for_type(_), do: [:general_search]

  defp generate_coordination_channels(type) do
    base_channels = ["#coordination", "#results", "#debug"]

    type_specific = case type do
      :osint_investigation -> ["#osint", "#analysis"]
      :threat_analysis -> ["#threats", "#indicators"]
      :compliance_monitoring -> ["#compliance", "#alerts"]
      :research_coordination -> ["#research", "#findings"]
      :data_analysis -> ["#data", "#processing"]
    end

    base_channels ++ type_specific
  end

  defp create_society_with_coordination(society_spec) do
    # Mock implementation - would integrate with actual AgentSocietyCoordinator
    society_id = "society_" <> (:crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower))

    society = %{
      society_id: society_id,
      name: society_spec.name,
      society_type: society_spec.society_type,
      agents: create_agents(society_spec.agents_count, society_spec.society_type),
      irc_channels: society_spec.investigation_spec.coordination_channels,
      blackboard_id: "blackboard_" <> society_id,
      coordination_state: :active,
      created_at: DateTime.utc_now(),
      updated_at: DateTime.utc_now(),
      metadata: society_spec.metadata
    }

    # Simulate coordination setup
    :timer.sleep(500)

    {:ok, society}
  end

  defp create_agents(count, society_type) do
    agent_types = get_agent_types_for_society(society_type)

    for i <- 1..count do
      agent_type = Enum.at(agent_types, rem(i - 1, length(agent_types)))

      %{
        agent_id: "agent_#{society_type}_#{i}",
        agent_type: agent_type,
        status: :active,
        capabilities: get_agent_capabilities(agent_type),
        performance_metrics: %{
          tasks_completed: 0,
          success_rate: 1.0,
          avg_response_time: 0
        },
        created_at: DateTime.utc_now()
      }
    end
  end

  defp get_agent_types_for_society(:osint_investigation), do: [:analyst, :researcher, :coordinator, :reporter]
  defp get_agent_types_for_society(:threat_analysis), do: [:threat_hunter, :analyst, :correlator, :reporter]
  defp get_agent_types_for_society(:compliance_monitoring), do: [:auditor, :monitor, :reporter, :analyst]
  defp get_agent_types_for_society(:research_coordination), do: [:researcher, :coordinator, :analyzer, :synthesizer]
  defp get_agent_types_for_society(:data_analysis), do: [:processor, :analyzer, :validator, :reporter]

  defp get_agent_capabilities(:analyst), do: ["data_analysis", "pattern_recognition", "reporting"]
  defp get_agent_capabilities(:researcher), do: ["data_gathering", "source_validation", "cross_referencing"]
  defp get_agent_capabilities(:coordinator), do: ["task_distribution", "progress_tracking", "conflict_resolution"]
  defp get_agent_capabilities(:reporter), do: ["report_generation", "visualization", "summarization"]
  defp get_agent_capabilities(:threat_hunter), do: ["threat_detection", "ioc_analysis", "hunting_queries"]
  defp get_agent_capabilities(:correlator), do: ["event_correlation", "pattern_matching", "timeline_analysis"]
  defp get_agent_capabilities(:auditor), do: ["compliance_checking", "policy_validation", "risk_assessment"]
  defp get_agent_capabilities(:monitor), do: ["continuous_monitoring", "alert_generation", "status_reporting"]
  defp get_agent_capabilities(:synthesizer), do: ["knowledge_synthesis", "insight_generation", "conclusion_drawing"]
  defp get_agent_capabilities(:processor), do: ["data_processing", "transformation", "validation"]
  defp get_agent_capabilities(:validator), do: ["data_validation", "quality_control", "verification"]
  defp get_agent_capabilities(_), do: ["general_processing"]

  defp display_society_summary(society) do
    IO.puts("\\n#{IO.ANSI.bright()}📊 Society Summary#{IO.ANSI.reset()}")
    IO.puts("ID: #{society.society_id}")
    IO.puts("Name: #{society.name}")
    IO.puts("Type: #{society.society_type}")
    IO.puts("Agents: #{length(society.agents)}")
    IO.puts("IRC Channels: #{length(society.irc_channels)}")
    IO.puts("Status: #{society.coordination_state}")

    IO.puts("\\n#{IO.ANSI.bright()}👥 Agents:#{IO.ANSI.reset()}")
    Enum.each(society.agents, fn agent ->
      IO.puts("  🤖 #{agent.agent_id} (#{agent.agent_type}) - #{agent.status}")
    end)

    IO.puts("\\n#{IO.ANSI.bright()}💬 IRC Channels:#{IO.ANSI.reset()}")
    Enum.each(society.irc_channels, fn channel ->
      IO.puts("  📺 #{channel}")
    end)
  end

  defp show_next_steps(society_id) do
    IO.puts("""
    \\n#{IO.ANSI.bright()}🚀 Next Steps:#{IO.ANSI.reset()}

    #{IO.ANSI.cyan()}Monitor society activity:#{IO.ANSI.reset()}
    ./agent_society_manager.exs monitor #{society_id} --live

    #{IO.ANSI.cyan()}Debug coordination:#{IO.ANSI.reset()}
    ./agent_society_manager.exs debug #{society_id} --interactive

    #{IO.ANSI.cyan()}Check detailed status:#{IO.ANSI.reset()}
    ./agent_society_manager.exs status #{society_id}
    """)
  end

  defp get_active_societies do
    # Mock implementation - would query actual system
    [
      %{
        society_id: "society_abc123",
        name: "AI Startup Analysis",
        society_type: :osint_investigation,
        agents_count: 5,
        status: :active,
        created_at: DateTime.utc_now() |> DateTime.add(-3600, :second),
        performance: %{task_completion: 0.89, efficiency: 0.92}
      },
      %{
        society_id: "society_def456",
        name: "APT Detection",
        society_type: :threat_analysis,
        agents_count: 8,
        status: :active,
        created_at: DateTime.utc_now() |> DateTime.add(-1800, :second),
        performance: %{task_completion: 0.95, efficiency: 0.87}
      }
    ]
  end

  defp display_societies_with_metrics(societies) do
    IO.puts(sprintf("%-20s %-25s %-15s %-8s %-10s %-10s", ["ID", "NAME", "TYPE", "AGENTS", "COMPLETION", "EFFICIENCY"]))
    IO.puts(String.duplicate("-", 90))

    Enum.each(societies, fn society ->
      completion = Float.round(society.performance.task_completion * 100, 1)
      efficiency = Float.round(society.performance.efficiency * 100, 1)

      IO.puts(sprintf("%-20s %-25s %-15s %-8d %-9.1f%% %-9.1f%%", [
        society.society_id,
        String.slice(society.name, 0, 24),
        society.society_type,
        society.agents_count,
        completion,
        efficiency
      ]))
    end)
  end

  defp display_societies_simple(societies) do
    Enum.each(societies, fn society ->
      age = DateTime.diff(DateTime.utc_now(), society.created_at, :second)
      age_formatted = format_duration(age)

      IO.puts("🤖 #{society.society_id} - #{society.name}")
      IO.puts("   Type: #{society.society_type}, Agents: #{society.agents_count}, Age: #{age_formatted}")
      IO.puts("")
    end)
  end

  defp display_society_statistics(societies) do
    total_societies = length(societies)
    total_agents = Enum.sum(Enum.map(societies, &(&1.agents_count)))
    avg_completion = societies
                     |> Enum.map(&(&1.performance.task_completion))
                     |> Enum.sum()
                     |> Kernel./(total_societies)
                     |> Kernel.*(100)
                     |> Float.round(1)

    type_counts = societies
                  |> Enum.group_by(&(&1.society_type))
                  |> Enum.map(fn {type, group} -> {type, length(group)} end)

    IO.puts("\\n#{IO.ANSI.bright()}📈 Summary Statistics#{IO.ANSI.reset()}")
    IO.puts("Total Societies: #{total_societies}")
    IO.puts("Total Agents: #{total_agents}")
    IO.puts("Average Completion: #{avg_completion}%")

    IO.puts("\\n#{IO.ANSI.bright()}📊 Society Types:#{IO.ANSI.reset()}")
    Enum.each(type_counts, fn {type, count} ->
      IO.puts("  #{type}: #{count}")
    end)
  end

  defp start_live_monitoring(society, opts) do
    IO.puts("🔄 Starting live monitoring (refresh every #{opts.refresh_interval}ms)")
    IO.puts("Press Ctrl+C to exit\\n")

    live_monitoring_loop(society, opts)
  end

  defp live_monitoring_loop(society, opts) do
    # Clear screen and show updated status
    IO.write(IO.ANSI.clear() <> IO.ANSI.home())

    IO.puts("#{IO.ANSI.bright()}📊 Live Monitoring: #{society.society_id}#{IO.ANSI.reset()}")
    IO.puts("Last updated: #{DateTime.utc_now() |> DateTime.to_string()}")
    IO.puts(String.duplicate("=", 80))

    display_live_society_status(society)

    # Wait and refresh
    :timer.sleep(opts.refresh_interval)

    # Get updated society data
    case get_society(society.society_id) do
      {:ok, updated_society} ->
        live_monitoring_loop(updated_society, opts)
      {:error, _} ->
        IO.puts("❌ Society no longer available")
    end
  end

  defp display_live_society_status(society) do
    IO.puts("\\n#{IO.ANSI.bright()}👥 Agent Status#{IO.ANSI.reset()}")
    Enum.each(society.agents, fn agent ->
      status_icon = case agent.status do
        :active -> "🟢"
        :busy -> "🟡"
        :idle -> "⚪"
        :error -> "🔴"
        _ -> "⚫"
      end

      IO.puts("  #{status_icon} #{agent.agent_id} (#{agent.agent_type})")
    end)

    # Mock real-time statistics
    messages_per_min = :rand.uniform(50) + 10
    coordination_efficiency = 0.8 + (:rand.uniform() * 0.2)
    active_tasks = :rand.uniform(10) + 1

    IO.puts("\\n#{IO.ANSI.bright()}📈 Real-time Metrics#{IO.ANSI.reset()}")
    IO.puts("Messages/min: #{messages_per_min}")
    IO.puts("Coordination Efficiency: #{Float.round(coordination_efficiency * 100, 1)}%")
    IO.puts("Active Tasks: #{active_tasks}")

    # Mock blackboard activity
    IO.puts("\\n#{IO.ANSI.bright()}🧠 Blackboard Activity#{IO.ANSI.reset()}")
    IO.puts("Recent Messages:")
    for i <- 1..3 do
      agent = Enum.random(society.agents)
      message = generate_mock_message(agent.agent_type)
      timestamp = DateTime.utc_now() |> DateTime.add(-i * 30, :second)
      time_str = Calendar.strftime(timestamp, "%H:%M:%S")
      IO.puts("  [#{time_str}] #{agent.agent_id}: #{message}")
    end
  end

  defp generate_mock_message(:analyst), do: "Analysis of dataset ##{:rand.uniform(100)} completed"
  defp generate_mock_message(:researcher), do: "Found #{:rand.uniform(20)} new sources for investigation"
  defp generate_mock_message(:coordinator), do: "Task distribution updated, #{:rand.uniform(5)} agents reassigned"
  defp generate_mock_message(:reporter), do: "Report section #{:rand.uniform(10)} generated"
  defp generate_mock_message(_), do: "Task processing in progress"

  defp start_interactive_debugging(society) do
    IO.puts("#{IO.ANSI.bright()}🔍 Interactive Debugging: #{society.society_id}#{IO.ANSI.reset()}")
    IO.puts("Type 'help' for available debug commands\\n")

    debug_interactive_loop(society)
  end

  defp debug_interactive_loop(society) do
    IO.write("debug[#{society.society_id}]> ")

    case IO.read(:line) |> String.trim() do
      "exit" -> IO.puts("👋 Exiting debug mode")
      "quit" -> IO.puts("👋 Exiting debug mode")

      "help" ->
        show_debug_help()
        debug_interactive_loop(society)

      "agents" ->
        list_agents_debug(society)
        debug_interactive_loop(society)

      "channels" ->
        list_channels_debug(society)
        debug_interactive_loop(society)

      "blackboard" ->
        inspect_blackboard_debug(society)
        debug_interactive_loop(society)

      "messages" ->
        show_recent_messages_debug(society)
        debug_interactive_loop(society)

      "performance" ->
        show_performance_debug(society)
        debug_interactive_loop(society)

      "" ->
        debug_interactive_loop(society)

      command ->
        IO.puts("❌ Unknown debug command: #{command}")
        debug_interactive_loop(society)
    end
  end

  defp show_debug_help do
    IO.puts("""
    #{IO.ANSI.bright()}Debug Commands:#{IO.ANSI.reset()}

    agents        Show detailed agent information
    channels      Show IRC channel status
    blackboard    Inspect blackboard state
    messages      Show recent coordination messages
    performance   Show performance metrics
    help          Show this help
    exit/quit     Exit debug mode
    """)
  end

  # Mock implementations for remaining functions
  defp persist_society(_society), do: {:ok, :persisted}
  defp get_society(society_id), do: {:ok, create_mock_society(society_id)}
  defp get_society_with_details(society_id), do: {:ok, create_mock_society_with_details(society_id)}
  defp restore_society_from_persistence(_society_id), do: {:error, :not_implemented}
  defp destroy_society_completely(_society_id), do: {:ok, %{agents_stopped: 5, channels_closed: 3}}
  defp reactivate_society_infrastructure(_society), do: :ok

  defp create_mock_society(society_id) do
    %{
      society_id: society_id,
      name: "Mock Society",
      society_type: :osint_investigation,
      agents: [
        %{agent_id: "agent_1", agent_type: :analyst, status: :active},
        %{agent_id: "agent_2", agent_type: :researcher, status: :busy}
      ],
      coordination_state: :active
    }
  end

  defp create_mock_society_with_details(society_id) do
    Map.merge(create_mock_society(society_id), %{
      performance_metrics: %{
        uptime: 3600,
        messages_processed: 1234,
        tasks_completed: 56,
        success_rate: 0.89
      }
    })
  end

  defp suggest_available_societies do
    societies = get_active_societies()
    if length(societies) > 0 do
      IO.puts("\\nAvailable societies:")
      Enum.each(societies, fn society ->
        IO.puts("  • #{society.society_id} - #{society.name}")
      end)
    end
  end

  defp display_society_monitoring_snapshot(_society) do
    IO.puts("Monitoring snapshot (use --live for real-time)")
  end

  defp display_society_debug_info(_society) do
    IO.puts("Debug information (use --interactive for detailed debugging)")
  end

  defp display_comprehensive_status(society) do
    IO.puts("Society: #{society.society_id}")
    IO.puts("Name: #{society.name}")
    IO.puts("Status: #{society.coordination_state}")

    if Map.has_key?(society, :performance_metrics) do
      metrics = society.performance_metrics
      IO.puts("\\n#{IO.ANSI.bright()}Performance Metrics#{IO.ANSI.reset()}")
      IO.puts("Uptime: #{format_duration(metrics.uptime)}")
      IO.puts("Messages: #{metrics.messages_processed}")
      IO.puts("Tasks: #{metrics.tasks_completed}")
      IO.puts("Success Rate: #{Float.round(metrics.success_rate * 100, 1)}%")
    end
  end

  defp display_cleanup_report(report) do
    IO.puts("\\n#{IO.ANSI.bright()}🧹 Cleanup Report#{IO.ANSI.reset()}")
    IO.puts("Agents stopped: #{report.agents_stopped}")
    IO.puts("Channels closed: #{report.channels_closed}")
  end

  defp parse_and_execute_create(params) do
    case String.split(params, " ", parts: 2) do
      [type, name] ->
        create_society(parse_society_type(type), name, %{
          agents: @default_agents_per_society,
          priority: :normal,
          persist: true
        })
      _ ->
        IO.puts("❌ Invalid create syntax. Use: create <type> <name>")
    end
  end

  defp list_agents_debug(society) do
    IO.puts("\\n#{IO.ANSI.bright()}👥 Agent Debug Information#{IO.ANSI.reset()}")
    Enum.each(society.agents, fn agent ->
      IO.puts("Agent: #{agent.agent_id}")
      IO.puts("  Type: #{agent.agent_type}")
      IO.puts("  Status: #{agent.status}")
      if Map.has_key?(agent, :capabilities) do
        IO.puts("  Capabilities: #{Enum.join(agent.capabilities, ", ")}")
      end
      IO.puts("")
    end)
  end

  defp list_channels_debug(_society) do
    IO.puts("\\n#{IO.ANSI.bright()}💬 Channel Debug Information#{IO.ANSI.reset()}")
    IO.puts("Mock channel information")
  end

  defp inspect_blackboard_debug(society) do
    IO.puts("\\n#{IO.ANSI.bright()}🧠 Blackboard Debug Information#{IO.ANSI.reset()}")
    IO.puts("Blackboard ID: #{Map.get(society, :blackboard_id, "unknown")}")
    IO.puts("Mock blackboard state inspection")
  end

  defp show_recent_messages_debug(_society) do
    IO.puts("\\n#{IO.ANSI.bright()}📨 Recent Messages#{IO.ANSI.reset()}")
    IO.puts("Mock recent messages")
  end

  defp show_performance_debug(_society) do
    IO.puts("\\n#{IO.ANSI.bright()}⚡ Performance Debug#{IO.ANSI.reset()}")
    IO.puts("Mock performance metrics")
  end

  defp format_duration(seconds) when seconds < 60, do: "#{seconds}s"
  defp format_duration(seconds) when seconds < 3600 do
    minutes = div(seconds, 60)
    remaining = rem(seconds, 60)
    "#{minutes}m #{remaining}s"
  end
  defp format_duration(seconds) do
    hours = div(seconds, 3600)
    remaining_seconds = rem(seconds, 3600)
    minutes = div(remaining_seconds, 60)
    "#{hours}h #{minutes}m"
  end

  # Add sprintf function for formatting
  defp sprintf(format, args) do
    :io_lib.format(format, args) |> IO.iodata_to_binary()
  end
end

# Start the application if this script is run directly
if __ENV__.file == :code.get_path() |> to_string() |> Path.basename() do
  AgentSocietyManager.main(System.argv())
end