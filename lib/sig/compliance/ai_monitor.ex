defmodule Sig.Compliance.AIMonitor do
  @moduledoc """
  Compliance AI system for B2B enterprise monitoring and audit trail management.

  Revenue Model: 60% probability, €1M/year potential
  Target Market: PR agencies, regulated sectors, financial institutions
  Integration: Slack/Teams bots, real-time compliance monitoring

  Features:
  - Real-time message scanning for compliance violations
  - Automated risk assessment and escalation
  - Audit trail generation with detailed reporting
  - Slack/Teams integration with compliance alerts
  - Regulatory framework support (GDPR, SOX, HIPAA, etc.)
  """

  use GenServer
  require Logger

  alias Sig.Traits.Engine
  alias Sig.Streaming.MessageProducer

  defstruct [
    :monitor_id,
    :organization_id,
    :enabled_frameworks,
    :alert_channels,
    :risk_threshold,
    :scan_queue,
    :violation_history,
    :compliance_agent_id
  ]

  ## Public API

  def start_link(opts \\ []) do
    monitor_id = Keyword.get(opts, :monitor_id, "compliance_monitor_#{:rand.uniform(10000)}")
    GenServer.start_link(__MODULE__, opts, name: via_tuple(monitor_id))
  end

  def scan_message(monitor_id, message, context \\ %{}) do
    GenServer.call(via_tuple(monitor_id), {:scan_message, message, context})
  end

  def get_compliance_status(monitor_id) do
    GenServer.call(via_tuple(monitor_id), :get_compliance_status)
  end

  def enable_framework(monitor_id, framework) when framework in [:gdpr, :hipaa, :sox, :pci_dss] do
    GenServer.cast(via_tuple(monitor_id), {:enable_framework, framework})
  end

  def disable_framework(monitor_id, framework) do
    GenServer.cast(via_tuple(monitor_id), {:disable_framework, framework})
  end

  def set_alert_channel(monitor_id, channel_type, webhook_url)
      when channel_type in [:slack, :teams, :webhook] do
    GenServer.cast(via_tuple(monitor_id), {:set_alert_channel, channel_type, webhook_url})
  end

  def get_violation_report(monitor_id, timeframe \\ :last_24h) do
    GenServer.call(via_tuple(monitor_id), {:get_violation_report, timeframe})
  end

  ## GenServer Implementation

  @impl true
  def init(opts) do
    monitor_id = Keyword.get(opts, :monitor_id, "compliance_monitor_#{:rand.uniform(10000)}")
    organization_id = Keyword.get(opts, :organization_id, "default_org")

    # Initialize compliance monitoring agent with specialized traits
    # Engine.initialize_tabula_rasa/2 replies {:ok, :initialized}; the id is ours
    compliance_agent_id = "compliance_agent_#{monitor_id}"

    {:ok, :initialized} =
      Engine.initialize_tabula_rasa(compliance_agent_id, specialized_compliance_traits())

    state = %__MODULE__{
      monitor_id: monitor_id,
      organization_id: organization_id,
      # Default to GDPR
      enabled_frameworks: [:gdpr],
      alert_channels: %{},
      # 70% confidence threshold for violations
      risk_threshold: 0.7,
      scan_queue: :queue.new(),
      violation_history: [],
      compliance_agent_id: compliance_agent_id
    }

    Logger.info("[ComplianceAI] Started monitor #{monitor_id} for org #{organization_id}")

    # Schedule periodic violation report generation
    # Every hour
    :timer.send_interval(3600_000, :generate_hourly_report)

    {:ok, state}
  end

  @impl true
  def handle_call({:scan_message, message, context}, _from, state) do
    Logger.debug("[ComplianceAI] Scanning message: #{inspect(String.slice(message, 0..100))}")

    scan_result = scan_for_violations(message, context, state)

    # Update violation history
    updated_history =
      case scan_result.violations do
        [] ->
          state.violation_history

        violations ->
          violation_entry = %{
            timestamp: DateTime.utc_now(),
            message_id: Map.get(context, :message_id, generate_message_id()),
            channel: Map.get(context, :channel, "unknown"),
            author: Map.get(context, :author, "anonymous"),
            violations: violations,
            risk_score: scan_result.risk_score,
            frameworks: scan_result.triggered_frameworks
          }

          # Keep last 1000 violations
          [violation_entry | Enum.take(state.violation_history, 999)]
      end

    # Send alert if risk threshold exceeded
    if scan_result.risk_score >= state.risk_threshold do
      send_compliance_alert(scan_result, state, context)

      # Stream violation event
      MessageProducer.queue_message(%{
        type: :compliance_violation,
        monitor_id: state.monitor_id,
        organization_id: state.organization_id,
        risk_score: scan_result.risk_score,
        violations: scan_result.violations,
        timestamp: DateTime.utc_now()
      })
    end

    {:reply, scan_result, %{state | violation_history: updated_history}}
  end

  @impl true
  def handle_call(:get_compliance_status, _from, state) do
    recent_violations = Enum.take(state.violation_history, 100)

    status = %{
      monitor_id: state.monitor_id,
      organization_id: state.organization_id,
      enabled_frameworks: state.enabled_frameworks,
      risk_threshold: state.risk_threshold,
      total_violations_24h: count_violations_in_timeframe(state.violation_history, :last_24h),
      total_violations_7d: count_violations_in_timeframe(state.violation_history, :last_7d),
      average_risk_score: calculate_average_risk_score(recent_violations),
      alert_channels: Map.keys(state.alert_channels),
      compliance_agent_id: state.compliance_agent_id,
      last_scan: get_last_scan_timestamp(state.violation_history)
    }

    {:reply, status, state}
  end

  @impl true
  def handle_call({:get_violation_report, timeframe}, _from, state) do
    violations_in_timeframe = filter_violations_by_timeframe(state.violation_history, timeframe)

    report = generate_violation_report(violations_in_timeframe, timeframe, state)
    {:reply, report, state}
  end

  @impl true
  def handle_cast({:enable_framework, framework}, state) do
    updated_frameworks = [framework | state.enabled_frameworks] |> Enum.uniq()
    Logger.info("[ComplianceAI] Enabled framework: #{framework}")
    {:noreply, %{state | enabled_frameworks: updated_frameworks}}
  end

  @impl true
  def handle_cast({:disable_framework, framework}, state) do
    updated_frameworks = List.delete(state.enabled_frameworks, framework)
    Logger.info("[ComplianceAI] Disabled framework: #{framework}")
    {:noreply, %{state | enabled_frameworks: updated_frameworks}}
  end

  @impl true
  def handle_cast({:set_alert_channel, channel_type, webhook_url}, state) do
    updated_channels = Map.put(state.alert_channels, channel_type, webhook_url)
    Logger.info("[ComplianceAI] Set alert channel: #{channel_type}")
    {:noreply, %{state | alert_channels: updated_channels}}
  end

  @impl true
  def handle_info(:generate_hourly_report, state) do
    # Generate and send hourly compliance report
    violations_last_hour = filter_violations_by_timeframe(state.violation_history, :last_1h)

    if length(violations_last_hour) > 0 do
      report = generate_violation_report(violations_last_hour, :last_1h, state)
      send_compliance_report(report, state)

      Logger.info(
        "[ComplianceAI] Generated hourly report: #{length(violations_last_hour)} violations"
      )
    end

    {:noreply, state}
  end

  ## Private Functions

  defp scan_for_violations(message, context, state) do
    violations = []
    risk_score = 0.0
    triggered_frameworks = []

    # Scan against each enabled framework
    {violations, risk_score, triggered_frameworks} =
      Enum.reduce(
        state.enabled_frameworks,
        {violations, risk_score, triggered_frameworks},
        fn framework, {acc_violations, acc_risk, acc_frameworks} ->
          framework_config = get_compliance_frameworks()[framework]
          framework_violations = scan_against_framework(message, framework, framework_config)

          if length(framework_violations) > 0 do
            framework_risk = calculate_framework_risk(framework_violations, framework_config)

            {
              acc_violations ++ framework_violations,
              max(acc_risk, framework_risk),
              [framework | acc_frameworks]
            }
          else
            {acc_violations, acc_risk, acc_frameworks}
          end
        end
      )

    # Use compliance agent for contextual analysis
    enhanced_analysis =
      analyze_with_compliance_agent(message, context, violations, state.compliance_agent_id)

    %{
      violations: violations,
      risk_score: min(risk_score + enhanced_analysis.risk_adjustment, 1.0),
      triggered_frameworks: triggered_frameworks,
      context_analysis: enhanced_analysis.context_insights,
      recommendations: enhanced_analysis.recommendations
    }
  end

  defp get_compliance_frameworks do
    %{
      gdpr: %{
        name: "GDPR (EU)",
        risk_patterns: [
          ~r/personal\s+data/i,
          ~r/email.*address/i,
          ~r/phone.*number/i,
          ~r/credit.*card/i,
          ~r/social.*security/i
        ],
        severity_weights: %{high: 0.9, medium: 0.6, low: 0.3}
      },
      hipaa: %{
        name: "HIPAA (Healthcare)",
        risk_patterns: [
          ~r/patient.*record/i,
          ~r/medical.*history/i,
          ~r/diagnosis/i,
          ~r/prescription/i,
          ~r/health.*information/i
        ],
        severity_weights: %{high: 0.95, medium: 0.7, low: 0.4}
      },
      sox: %{
        name: "SOX (Financial)",
        risk_patterns: [
          ~r/financial.*statement/i,
          ~r/insider.*trading/i,
          ~r/audit.*report/i,
          ~r/revenue.*recognition/i
        ],
        severity_weights: %{high: 0.85, medium: 0.5, low: 0.25}
      },
      pci_dss: %{
        name: "PCI DSS (Payment)",
        risk_patterns: [
          ~r/credit.*card/i,
          ~r/payment.*data/i,
          ~r/cardholder.*data/i,
          ~r/cvv/i,
          ~r/payment.*process/i
        ],
        severity_weights: %{high: 0.9, medium: 0.65, low: 0.4}
      }
    }
  end

  defp scan_against_framework(message, framework, framework_config) do
    framework_config.risk_patterns
    |> Enum.map(&scan_pattern(&1, message, framework))
    |> Enum.filter(&(&1 != nil))
  end

  defp scan_pattern(pattern, message, framework) do
    case Regex.run(pattern, message, capture: :all) do
      nil ->
        nil

      matches ->
        %{
          framework: framework,
          pattern: Regex.source(pattern),
          matches: matches,
          severity: determine_severity(matches, pattern),
          context: extract_context(message, matches)
        }
    end
  end

  defp determine_severity(matches, _pattern) do
    # Simple severity determination based on match characteristics
    cond do
      Enum.any?(matches, &String.contains?(&1, ["ssn", "credit card", "password"])) -> :high
      Enum.any?(matches, &String.contains?(&1, ["email", "phone", "address"])) -> :medium
      true -> :low
    end
  end

  defp extract_context(message, matches) do
    # Extract surrounding context for better analysis
    primary_match = List.first(matches)

    case String.split(message, primary_match) do
      [before_text, after_text] ->
        %{
          before: String.slice(before_text, -50..-1) || "",
          after: String.slice(after_text, 0..50) || "",
          match: primary_match
        }

      _ ->
        %{match: primary_match}
    end
  end

  defp calculate_framework_risk(violations, framework_config) do
    violations
    |> Enum.map(fn violation ->
      severity_weight = framework_config.severity_weights[violation.severity] || 0.5
      # Scale to 0.3-1.0 range
      base_risk = 0.3 + severity_weight * 0.7
      base_risk
    end)
    |> Enum.max(fn -> 0.0 end)
  end

  defp analyze_with_compliance_agent(message, context, violations, agent_id) do
    # Enhanced analysis using the compliance-specialized agent
    case Engine.get_trait_profile(agent_id) do
      {:ok, profile} ->
        # The regulatory_knowledge trait scales the risk adjustment
        regulatory_knowledge = get_trait_value(profile, :regulatory_knowledge, 0.7)

        # Adjust risk by ±0.1
        risk_adjustment = (regulatory_knowledge - 0.5) * 0.2

        %{
          risk_adjustment: risk_adjustment,
          context_insights: generate_context_insights(message, context, violations, profile),
          recommendations: generate_recommendations(violations, profile)
        }

      {:error, _reason} ->
        %{
          risk_adjustment: 0.0,
          context_insights: "Agent analysis unavailable",
          recommendations: []
        }
    end
  end

  defp get_trait_value(profile, trait_name, default) do
    case Map.get(profile.trait_scores, trait_name) do
      nil -> default
      value -> value
    end
  end

  defp generate_context_insights(message, context, violations, _profile) do
    insights = []

    # Channel context analysis
    channel_risk =
      case Map.get(context, :channel) do
        "#public" ->
          "High visibility channel - increased compliance risk"

        "#general" ->
          "General channel - monitor for policy violations"

        channel when is_binary(channel) ->
          if String.starts_with?(channel, "#private") do
            "Private channel - ensure confidentiality compliance"
          else
            "Channel #{channel} - monitor for violations"
          end

        _ ->
          "Unknown channel context"
      end

    insights = [channel_risk | insights]

    # Message characteristics
    insights =
      if String.length(message) > 1000 do
        ["Long message detected - may contain detailed sensitive information" | insights]
      else
        insights
      end

    # Framework-specific insights
    framework_insights =
      violations
      |> Enum.map(& &1.framework)
      |> Enum.uniq()
      |> Enum.map(fn framework ->
        case framework do
          :gdpr -> "GDPR compliance required - ensure data processing consent"
          :hipaa -> "HIPAA protected information detected - verify authorization"
          :sox -> "Financial data compliance - ensure audit trail documentation"
          :pci_dss -> "Payment data detected - verify PCI compliance standards"
          _ -> "Regulatory compliance required"
        end
      end)

    Enum.join(insights ++ framework_insights, "; ")
  end

  defp generate_recommendations(violations, _profile) do
    base_recommendations = [
      "Review message content for compliance violations",
      "Ensure proper data handling procedures are followed",
      "Document compliance review in audit trail"
    ]

    framework_recommendations =
      violations
      |> Enum.map(& &1.framework)
      |> Enum.uniq()
      |> Enum.flat_map(fn framework ->
        case framework do
          :gdpr ->
            [
              "Verify data subject consent for personal data processing",
              "Ensure data minimization principles are applied",
              "Document legal basis for data processing"
            ]

          :hipaa ->
            [
              "Verify minimum necessary standard for PHI disclosure",
              "Ensure business associate agreements are in place",
              "Document authorization for PHI use"
            ]

          :sox ->
            [
              "Ensure financial disclosure controls are followed",
              "Document management review of financial communications",
              "Verify accuracy of financial representations"
            ]

          :pci_dss ->
            [
              "Encrypt cardholder data if transmitted",
              "Ensure secure payment processing procedures",
              "Document payment data handling compliance"
            ]

          _ ->
            []
        end
      end)

    base_recommendations ++ framework_recommendations
  end

  defp send_compliance_alert(scan_result, state, context) do
    alert_payload = %{
      type: "compliance_violation",
      organization_id: state.organization_id,
      monitor_id: state.monitor_id,
      timestamp: DateTime.utc_now() |> DateTime.to_iso8601(),
      risk_score: scan_result.risk_score,
      violations: length(scan_result.violations),
      frameworks: scan_result.triggered_frameworks,
      channel: Map.get(context, :channel, "unknown"),
      author: Map.get(context, :author, "anonymous"),
      message_preview: extract_safe_preview(context[:message] || "", 100),
      recommendations: scan_result.recommendations
    }

    # Send to configured alert channels
    Enum.each(state.alert_channels, fn {channel_type, webhook_url} ->
      send_alert_to_channel(channel_type, webhook_url, alert_payload)
    end)
  end

  defp send_alert_to_channel(:slack, webhook_url, payload) do
    slack_payload = %{
      text: "🚨 Compliance Violation Detected",
      attachments: [
        %{
          color: determine_alert_color(payload.risk_score),
          fields: [
            %{
              title: "Risk Score",
              value: "#{Float.round(payload.risk_score * 100, 1)}%",
              short: true
            },
            %{title: "Frameworks", value: Enum.join(payload.frameworks, ", "), short: true},
            %{title: "Channel", value: payload.channel, short: true},
            %{title: "Violations", value: payload.violations, short: true},
            %{
              title: "Recommendations",
              value: Enum.join(payload.recommendations, "\\n"),
              short: false
            }
          ],
          ts: DateTime.utc_now() |> DateTime.to_unix()
        }
      ]
    }

    Task.start(fn ->
      Req.post(webhook_url, json: slack_payload)
    end)
  end

  defp send_alert_to_channel(:teams, webhook_url, payload) do
    teams_payload = %{
      "@type" => "MessageCard",
      "@context" => "http://schema.org/extensions",
      themeColor: determine_alert_color(payload.risk_score),
      summary: "Compliance Violation Detected",
      sections: [
        %{
          activityTitle: "🚨 Compliance Violation Alert",
          activitySubtitle: "Organization: #{payload.organization_id}",
          facts: [
            %{name: "Risk Score", value: "#{Float.round(payload.risk_score * 100, 1)}%"},
            %{name: "Frameworks", value: Enum.join(payload.frameworks, ", ")},
            %{name: "Channel", value: payload.channel},
            %{name: "Violations", value: payload.violations},
            %{name: "Time", value: payload.timestamp}
          ],
          text: "Recommendations: #{Enum.join(payload.recommendations, "; ")}"
        }
      ]
    }

    Task.start(fn ->
      Req.post(webhook_url, json: teams_payload)
    end)
  end

  defp send_alert_to_channel(:webhook, webhook_url, payload) do
    Task.start(fn ->
      Req.post(webhook_url, json: payload)
    end)
  end

  defp determine_alert_color(risk_score) do
    cond do
      # Red
      risk_score >= 0.8 -> "danger"
      # Orange
      risk_score >= 0.6 -> "warning"
      # Yellow
      risk_score >= 0.4 -> "good"
      # Green
      true -> "good"
    end
  end

  defp extract_safe_preview(message, max_length) do
    # Extract safe preview without exposing sensitive data
    preview = String.slice(message, 0..max_length)

    # Mask potential sensitive patterns
    preview
    |> String.replace(~r/\b\d{4}[\s-]?\d{4}[\s-]?\d{4}[\s-]?\d{4}\b/, "[CARD-REDACTED]")
    |> String.replace(~r/\b\d{3}-\d{2}-\d{4}\b/, "[SSN-REDACTED]")
    |> String.replace(~r/\b[\w._%+-]+@[\w.-]+\.[A-Z|a-z]{2,}\b/, "[EMAIL-REDACTED]")
  end

  defp count_violations_in_timeframe(violation_history, timeframe) do
    filter_violations_by_timeframe(violation_history, timeframe) |> length()
  end

  defp filter_violations_by_timeframe(violation_history, timeframe) do
    cutoff_time =
      case timeframe do
        :last_1h -> DateTime.add(DateTime.utc_now(), -3600, :second)
        :last_24h -> DateTime.add(DateTime.utc_now(), -86400, :second)
        :last_7d -> DateTime.add(DateTime.utc_now(), -604_800, :second)
        :last_30d -> DateTime.add(DateTime.utc_now(), -2_592_000, :second)
        # Default to 24h
        _ -> DateTime.add(DateTime.utc_now(), -86400, :second)
      end

    Enum.filter(violation_history, fn violation ->
      DateTime.compare(violation.timestamp, cutoff_time) == :gt
    end)
  end

  defp calculate_average_risk_score([]), do: 0.0

  defp calculate_average_risk_score(violations) do
    total_risk =
      Enum.reduce(violations, 0.0, fn violation, acc ->
        acc + violation.risk_score
      end)

    total_risk / length(violations)
  end

  defp get_last_scan_timestamp([]), do: nil
  defp get_last_scan_timestamp([latest | _]), do: latest.timestamp

  defp generate_violation_report(violations, timeframe, state) do
    %{
      monitor_id: state.monitor_id,
      organization_id: state.organization_id,
      timeframe: timeframe,
      generated_at: DateTime.utc_now(),
      summary: %{
        total_violations: length(violations),
        unique_channels: violations |> Enum.map(& &1.channel) |> Enum.uniq() |> length(),
        frameworks_triggered: violations |> Enum.flat_map(& &1.frameworks) |> Enum.uniq(),
        average_risk_score: calculate_average_risk_score(violations),
        highest_risk_score: violations |> Enum.map(& &1.risk_score) |> Enum.max(fn -> 0.0 end)
      },
      violations_by_framework: group_violations_by_framework(violations),
      violations_by_channel: group_violations_by_channel(violations),
      risk_distribution: calculate_risk_distribution(violations),
      recommendations: generate_report_recommendations(violations, state)
    }
  end

  defp group_violations_by_framework(violations) do
    violations
    |> Enum.flat_map(fn violation ->
      Enum.map(violation.frameworks, fn framework -> {framework, violation} end)
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {framework, framework_violations} ->
      {framework,
       %{
         count: length(framework_violations),
         average_risk: calculate_average_risk_score(framework_violations)
       }}
    end)
    |> Enum.into(%{})
  end

  defp group_violations_by_channel(violations) do
    violations
    |> Enum.group_by(& &1.channel)
    |> Enum.map(fn {channel, channel_violations} ->
      {channel,
       %{
         count: length(channel_violations),
         average_risk: calculate_average_risk_score(channel_violations),
         unique_authors: channel_violations |> Enum.map(& &1.author) |> Enum.uniq() |> length()
       }}
    end)
    |> Enum.into(%{})
  end

  defp calculate_risk_distribution(violations) do
    risk_scores = Enum.map(violations, & &1.risk_score)

    %{
      low: Enum.count(risk_scores, &(&1 < 0.4)),
      medium: Enum.count(risk_scores, &(&1 >= 0.4 and &1 < 0.7)),
      high: Enum.count(risk_scores, &(&1 >= 0.7 and &1 < 0.9)),
      critical: Enum.count(risk_scores, &(&1 >= 0.9))
    }
  end

  defp generate_report_recommendations(violations, _state) do
    base_recommendations = []

    # Framework-specific recommendations
    framework_recommendations =
      violations
      |> Enum.flat_map(& &1.frameworks)
      |> Enum.uniq()
      |> Enum.flat_map(fn framework ->
        case framework do
          :gdpr ->
            ["Implement enhanced GDPR training for staff", "Review data processing agreements"]

          :hipaa ->
            ["Strengthen PHI handling procedures", "Review business associate agreements"]

          :sox ->
            ["Enhance financial disclosure controls", "Implement management review processes"]

          :pci_dss ->
            ["Review payment processing security measures", "Implement card data encryption"]

          _ ->
            []
        end
      end)

    # Risk-based recommendations
    risk_recommendations =
      if length(violations) > 10 do
        [
          "Consider implementing automated compliance training",
          "Review and update compliance policies",
          "Increase monitoring frequency for high-risk channels"
        ]
      else
        ["Continue current monitoring practices", "Focus on high-risk violation patterns"]
      end

    base_recommendations ++ framework_recommendations ++ risk_recommendations
  end

  defp send_compliance_report(report, state) do
    # Send comprehensive compliance report to configured channels
    report_payload = %{
      type: "compliance_report",
      organization_id: state.organization_id,
      monitor_id: state.monitor_id,
      report: report
    }

    Enum.each(state.alert_channels, fn {channel_type, webhook_url} ->
      send_report_to_channel(channel_type, webhook_url, report_payload)
    end)
  end

  defp send_report_to_channel(_channel_type, _webhook_url, _payload) do
    # Implementation would depend on channel type - simplified for now
    :ok
  end

  defp specialized_compliance_traits do
    [
      # Regulatory knowledge and expertise
      {:regulatory_knowledge, 0.9},
      {:risk_assessment, 0.85},
      {:pattern_recognition, 0.8},
      {:context_analysis, 0.75},

      # Analytical and attention traits
      {:analytical_rigor, 0.9},
      {:attention_span, 0.85},
      {:detail_orientation, 0.9},
      {:systematic_thinking, 0.8},

      # Communication and reporting
      {:clear_communication, 0.8},
      {:documentation_skills, 0.85},
      {:escalation_judgment, 0.75},
      {:stakeholder_awareness, 0.7},

      # Ethical and professional traits
      {:ethical_consistency, 0.95},
      {:confidentiality_awareness, 0.9},
      {:professional_integrity, 0.9},
      {:objectivity, 0.85}
    ]
  end

  defp generate_message_id do
    "msg_#{:crypto.strong_rand_bytes(8) |> Base.encode16(case: :lower)}"
  end

  defp via_tuple(monitor_id) do
    {:via, Registry, {Sig.ComplianceRegistry, monitor_id}}
  end
end
