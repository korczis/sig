defmodule SigWeb.Schemas.AgentSocietySchemas do
  @moduledoc """
  OpenAPI schemas for Agent Society API endpoints with comprehensive documentation and examples.

  This module defines all schemas related to:
  - Agent Society creation and management
  - Investigation execution and monitoring
  - Agent coordination and communication
  - Society persistence and restoration
  - Real-time monitoring and metrics
  """

  require OpenApiSpex
  alias OpenApiSpex.Schema
  alias SigWeb.Schemas.Base

  # Society Creation Schemas

  defmodule SocietyCreationRequest do
    @moduledoc """
    Schema for creating a new agent society with comprehensive configuration options.

    Supports multiple society types for different investigation scenarios:
    - `osint_investigation`: OSINT intelligence gathering and analysis
    - `threat_analysis`: Cybersecurity threat detection and assessment
    - `compliance_monitoring`: Regulatory compliance monitoring and auditing
    """

    OpenApiSpex.schema(%{
      title: "Society Creation Request",
      description: "Request payload for creating a new agent society",
      type: :object,
      required: [:query, :society_type],
      properties: %{
        query: %Schema{
          type: :string,
          description: "Investigation query or objective that defines the society's purpose",
          minLength: 10,
          maxLength: 1000,
          example: "Comprehensive analysis of AI startup ecosystem and emerging technologies"
        },
        society_type: %Schema{
          type: :string,
          description:
            "Type of agent society to create, determines agent composition and capabilities",
          enum: [:osint_investigation, :threat_analysis, :compliance_monitoring],
          example: "osint_investigation"
        },
        priority: %Schema{
          type: :string,
          description:
            "Investigation priority level affecting resource allocation and response times",
          enum: [:low, :medium, :high, :critical],
          default: "medium",
          example: "high"
        },
        providers: %Schema{
          type: :array,
          description: "List of OSINT providers to use for intelligence gathering",
          items: %Schema{type: :string},
          example: ["ares", "companies_house", "sec_edgar"],
          default: ["ares", "test_provider"]
        },
        semantic_search: %Schema{
          type: :boolean,
          description: "Enable semantic search capabilities with vector embeddings",
          default: true,
          example: true
        },
        real_time_coordination: %Schema{
          type: :boolean,
          description: "Enable real-time IRC and blackboard coordination",
          default: true,
          example: true
        },
        configuration: %Schema{
          type: :object,
          description: "Advanced society configuration options",
          properties: %{
            agent_count_limit: %Schema{
              type: :integer,
              description: "Maximum number of agents in the society",
              minimum: 1,
              maximum: 50,
              default: 10,
              example: 15
            },
            coordination_timeout: %Schema{
              type: :integer,
              description: "Coordination timeout in milliseconds",
              minimum: 1000,
              maximum: 300_000,
              default: 30000,
              example: 60000
            },
            semantic_threshold: %Schema{
              type: :number,
              description: "Semantic similarity threshold for vector search",
              minimum: 0.0,
              maximum: 1.0,
              default: 0.75,
              example: 0.8
            }
          }
        }
      },
      example: %{
        query: "Analyze emerging fintech companies and their regulatory compliance status",
        society_type: "compliance_monitoring",
        priority: "high",
        providers: ["ares", "sec_edgar", "companies_house"],
        semantic_search: true,
        real_time_coordination: true,
        configuration: %{
          agent_count_limit: 12,
          coordination_timeout: 45000,
          semantic_threshold: 0.8
        }
      }
    })
  end

  defmodule AgentConfiguration do
    @moduledoc """
    Schema defining individual agent configuration within a society.
    """

    OpenApiSpex.schema(%{
      title: "Agent Configuration",
      description: "Configuration for an individual agent within a society",
      type: :object,
      required: [:id, :type, :capabilities],
      properties: %{
        id: %Schema{
          type: :string,
          description: "Unique agent identifier within the society",
          example: "coordinator_osint_001"
        },
        type: %Schema{
          type: :string,
          description: "Agent type determining role and responsibilities",
          enum: [
            :coordinator,
            :intelligence_gatherer,
            :semantic_analyzer,
            :reporter,
            :threat_hunter,
            :risk_assessor,
            :compliance_auditor
          ],
          example: "intelligence_gatherer"
        },
        capabilities: %Schema{
          type: :array,
          description: "List of agent capabilities and specializations",
          items: %Schema{type: :string},
          example: ["osint_search", "data_validation", "pattern_recognition"]
        },
        society_id: %Schema{
          type: :string,
          description: "ID of the society this agent belongs to",
          example: "osint_investigation_20250113_001"
        },
        blackboard_id: %Schema{
          type: :string,
          description: "Blackboard ID for agent coordination",
          example: "osint_investigation_20250113_001"
        },
        prompt_library: %Schema{
          type: :object,
          description: "Agent-specific prompts and instructions",
          properties: %{
            system_prompt: %Schema{type: :string, description: "Core system prompt"},
            investigation_prompt: %Schema{
              type: :string,
              description: "Investigation-specific prompt"
            },
            coordination_prompt: %Schema{
              type: :string,
              description: "Multi-agent coordination prompt"
            }
          }
        },
        semantic_model: %Schema{
          type: :string,
          description: "Semantic embedding model used by the agent",
          example: "sentence-transformers/all-MiniLM-L12-v2"
        }
      }
    })
  end

  defmodule IRCChannelConfiguration do
    @moduledoc """
    Schema for IRC channel configuration within agent societies.
    """

    OpenApiSpex.schema(%{
      title: "IRC Channel Configuration",
      description: "Configuration for IRC communication channels in agent societies",
      type: :object,
      required: [:channel_name, :purpose],
      properties: %{
        channel_name: %Schema{
          type: :string,
          description: "IRC channel name (includes # prefix)",
          pattern: "^#[a-zA-Z0-9_-]+$",
          example: "#osint_coordination_001"
        },
        society_id: %Schema{
          type: :string,
          description: "Society ID this channel belongs to",
          example: "osint_investigation_20250113_001"
        },
        purpose: %Schema{
          type: :string,
          description: "Channel purpose and usage description",
          example: "General coordination and task assignment"
        },
        participants: %Schema{
          type: :array,
          description: "List of agent IDs with access to this channel",
          items: %Schema{type: :string},
          example: ["coordinator_001", "intel_gatherer_001", "analyst_001"]
        },
        settings: %Schema{
          type: :object,
          description: "Channel-specific settings and configurations",
          properties: %{
            logging_enabled: %Schema{type: :boolean, default: true},
            semantic_analysis: %Schema{type: :boolean, default: true},
            priority_level: %Schema{
              type: :string,
              enum: [:low, :medium, :high],
              default: "medium"
            }
          }
        },
        semantic_logging: %Schema{
          type: :boolean,
          description: "Enable semantic indexing of channel messages",
          default: true
        }
      }
    })
  end

  # Society Response Schemas

  defmodule SocietyResponse do
    @moduledoc """
    Schema for agent society response with complete state information.
    """

    OpenApiSpex.schema(%{
      title: "Agent Society Response",
      description: "Complete agent society state and configuration",
      type: :object,
      required: [:society_id, :investigation_spec, :agents, :coordination_state],
      properties: %{
        society_id: %Schema{
          type: :string,
          description: "Unique society identifier",
          example: "osint_investigation_20250113_001"
        },
        investigation_spec: SocietyCreationRequest.schema().properties.query,
        blackboard_id: %Schema{
          type: :string,
          description: "Associated blackboard ID for coordination",
          example: "osint_investigation_20250113_001"
        },
        agents: %Schema{
          type: :array,
          description: "List of agents in the society",
          items: AgentConfiguration,
          minItems: 1
        },
        irc_channels: %Schema{
          type: :array,
          description: "IRC channels for real-time communication",
          items: IRCChannelConfiguration
        },
        semantic_context: %Schema{
          type: :object,
          description: "Semantic search context and embeddings",
          properties: %{
            query_embedding: %Schema{
              type: :array,
              description: "768-dimensional vector embedding of investigation query",
              items: %Schema{type: :number},
              minItems: 768,
              maxItems: 768
            },
            semantic_threshold: %Schema{
              type: :number,
              description: "Similarity threshold for semantic matching",
              minimum: 0.0,
              maximum: 1.0,
              example: 0.75
            },
            vector_dimensions: %Schema{
              type: :integer,
              description: "Embedding vector dimensions",
              example: 768
            }
          }
        },
        coordination_state: %Schema{
          type: :string,
          description: "Current coordination state of the society",
          enum: [
            :initializing,
            :initialized,
            :active,
            :investigating,
            :analyzing,
            :reporting,
            :completed,
            :error
          ],
          example: "initialized"
        },
        created_at: Base.timestamp_field("Society creation timestamp"),
        updated_at: Base.timestamp_field("Last update timestamp"),
        performance_metrics: %Schema{
          type: :object,
          description: "Society performance metrics and statistics",
          properties: %{
            total_messages: %Schema{type: :integer, example: 145},
            coordination_events: %Schema{type: :integer, example: 23},
            average_response_time: %Schema{type: :number, example: 2.3},
            active_investigations: %Schema{type: :integer, example: 1}
          }
        }
      },
      example: %{
        society_id: "osint_investigation_20250113_001",
        investigation_spec: %{
          query: "Analysis of AI startup ecosystem in Europe",
          society_type: "osint_investigation",
          priority: "high",
          providers: ["ares", "companies_house", "sec_edgar"]
        },
        blackboard_id: "osint_investigation_20250113_001",
        agents: [
          %{
            id: "coordinator_001",
            type: "coordinator",
            capabilities: ["task_assignment", "progress_tracking", "coordination"],
            society_id: "osint_investigation_20250113_001"
          },
          %{
            id: "intel_gatherer_001",
            type: "intelligence_gatherer",
            capabilities: ["osint_search", "data_collection", "source_validation"],
            society_id: "osint_investigation_20250113_001"
          }
        ],
        irc_channels: [
          %{
            channel_name: "#osint_coordination_001",
            purpose: "General coordination and task assignment",
            participants: ["coordinator_001", "intel_gatherer_001"]
          }
        ],
        coordination_state: "initialized",
        created_at: "2025-01-13T10:30:00Z",
        performance_metrics: %{
          total_messages: 0,
          coordination_events: 1,
          average_response_time: 0.0,
          active_investigations: 0
        }
      }
    })
  end

  # Investigation Execution Schemas

  defmodule InvestigationPlan do
    @moduledoc """
    Schema for investigation execution plan with phase definitions and objectives.
    """

    OpenApiSpex.schema(%{
      title: "Investigation Plan",
      description: "Comprehensive investigation execution plan with phases and objectives",
      type: :object,
      required: [:phases],
      properties: %{
        phases: %Schema{
          type: :array,
          description: "Investigation phases to execute in sequence",
          items: %Schema{
            type: :string,
            enum: [
              :intelligence_gathering,
              :semantic_analysis,
              :agent_coordination,
              :threat_assessment,
              :compliance_checking,
              :reporting,
              :validation
            ]
          },
          example: [
            "intelligence_gathering",
            "semantic_analysis",
            "agent_coordination",
            "reporting"
          ]
        },
        intelligence_scope: %Schema{
          type: :string,
          description: "Scope of intelligence gathering operations",
          enum: [:basic, :comprehensive, :deep_dive, :focused],
          default: "comprehensive",
          example: "comprehensive"
        },
        semantic_correlation: %Schema{
          type: :boolean,
          description: "Enable cross-system semantic correlation analysis",
          default: true
        },
        real_time_updates: %Schema{
          type: :boolean,
          description: "Enable real-time progress updates via IRC and blackboard",
          default: true
        },
        coordination_pattern: %Schema{
          type: :string,
          description: "Agent coordination pattern for the investigation",
          enum: [:sequential, :parallel, :collaborative],
          default: "collaborative",
          example: "collaborative"
        },
        success_criteria: %Schema{
          type: :array,
          description: "Success criteria for investigation completion",
          items: %Schema{type: :string},
          example: [
            "Complete entity profiling",
            "Risk assessment completed",
            "Final report generated"
          ]
        },
        timeline: %Schema{
          type: :object,
          description: "Investigation timeline and deadlines",
          properties: %{
            estimated_duration: %Schema{
              type: :integer,
              description: "Estimated duration in minutes",
              example: 45
            },
            hard_deadline: %Schema{
              type: :string,
              format: :"date-time",
              description: "Hard deadline for completion"
            },
            phase_deadlines: %Schema{
              type: :object,
              description: "Deadlines for individual phases"
            }
          }
        }
      },
      example: %{
        phases: ["intelligence_gathering", "semantic_analysis", "agent_coordination", "reporting"],
        intelligence_scope: "comprehensive",
        semantic_correlation: true,
        real_time_updates: true,
        coordination_pattern: "collaborative",
        success_criteria: [
          "Complete entity profiling with 95% confidence",
          "Cross-reference validation completed",
          "Executive summary generated"
        ],
        timeline: %{
          estimated_duration: 60,
          hard_deadline: "2025-01-13T15:00:00Z"
        }
      }
    })
  end

  defmodule InvestigationResult do
    @moduledoc """
    Schema for comprehensive investigation results with all findings and analysis.
    """

    OpenApiSpex.schema(%{
      title: "Investigation Result",
      description:
        "Comprehensive investigation results with findings, analysis, and recommendations",
      type: :object,
      required: [:society_id, :investigation_query, :report_generated_at],
      properties: %{
        society_id: %Schema{
          type: :string,
          description: "Society that conducted the investigation",
          example: "osint_investigation_20250113_001"
        },
        investigation_query: %Schema{
          type: :string,
          description: "Original investigation query",
          example: "AI startup ecosystem analysis in European markets"
        },
        report_generated_at: Base.timestamp_field("Report generation timestamp"),
        intelligence_summary: %Schema{
          type: :object,
          description: "Summary of intelligence gathering results",
          properties: %{
            providers_queried: %Schema{type: :integer, example: 5},
            results_found: %Schema{type: :integer, example: 127},
            semantic_matches: %Schema{type: :integer, example: 43},
            data_quality_score: %Schema{type: :number, minimum: 0, maximum: 1, example: 0.87}
          }
        },
        key_findings: %Schema{
          type: :array,
          description: "Key findings from the investigation",
          items: %Schema{
            type: :object,
            properties: %{
              category: %Schema{type: :string, example: "Market Analysis"},
              finding: %Schema{
                type: :string,
                example: "Identified 23 AI startups with Series A funding"
              },
              confidence: %Schema{type: :number, minimum: 0, maximum: 1, example: 0.92},
              sources: %Schema{type: :array, items: %Schema{type: :string}},
              impact: %Schema{
                type: :string,
                enum: [:low, :medium, :high, :critical],
                example: "high"
              }
            }
          }
        },
        agent_contributions: %Schema{
          type: :object,
          description: "Individual agent contributions to the investigation",
          example: %{
            coordinator: %{
              tasks_managed: 15,
              coordination_events: 8,
              efficiency_score: 0.94
            },
            intelligence_gatherer: %{
              entities_discovered: 67,
              sources_validated: 23,
              data_quality: 0.89
            },
            semantic_analyzer: %{
              correlations_found: 12,
              patterns_identified: 7,
              accuracy_score: 0.91
            }
          }
        },
        recommendations: %Schema{
          type: :array,
          description: "Actionable recommendations based on investigation findings",
          items: %Schema{
            type: :object,
            properties: %{
              priority: %Schema{type: :string, enum: [:low, :medium, :high, :critical]},
              action: %Schema{type: :string},
              rationale: %Schema{type: :string},
              timeline: %Schema{type: :string},
              resources_required: %Schema{type: :array, items: %Schema{type: :string}}
            }
          }
        },
        performance_metrics: %Schema{
          type: :object,
          description: "Investigation performance metrics and statistics",
          properties: %{
            investigation_duration: %Schema{type: :string, example: "42 minutes"},
            agent_response_time: %Schema{type: :string, example: "2.1 seconds"},
            semantic_accuracy: %Schema{type: :number, example: 0.87},
            resource_utilization: %Schema{type: :number, example: 0.73},
            coordination_efficiency: %Schema{type: :number, example: 0.91}
          }
        },
        data_sources: %Schema{
          type: :array,
          description: "Data sources used in the investigation",
          items: %Schema{
            type: :object,
            properties: %{
              provider: %Schema{type: :string, example: "ares"},
              records_processed: %Schema{type: :integer, example: 1247},
              quality_score: %Schema{type: :number, example: 0.89},
              response_time: %Schema{type: :number, example: 1.2}
            }
          }
        },
        semantic_analysis: %Schema{
          type: :object,
          description: "Semantic analysis results and correlations",
          properties: %{
            similarity_clusters: %Schema{type: :integer, example: 7},
            cross_references: %Schema{type: :integer, example: 23},
            correlation_strength: %Schema{type: :number, example: 0.84},
            anomaly_detection: %Schema{
              type: :object,
              properties: %{
                anomalies_found: %Schema{type: :integer, example: 3},
                confidence_scores: %Schema{type: :array, items: %Schema{type: :number}}
              }
            }
          }
        }
      }
    })
  end

  # Monitoring and Metrics Schemas

  defmodule SocietyMetrics do
    @moduledoc """
    Schema for real-time society performance metrics and monitoring data.
    """

    OpenApiSpex.schema(%{
      title: "Society Metrics",
      description: "Real-time performance metrics and monitoring data for agent societies",
      type: :object,
      properties: %{
        society_id: %Schema{type: :string, example: "osint_investigation_20250113_001"},
        timestamp: Base.timestamp_field("Metrics collection timestamp"),
        agent_metrics: %Schema{
          type: :object,
          description: "Per-agent performance metrics",
          additionalProperties: %Schema{
            type: :object,
            properties: %{
              status: %Schema{type: :string, enum: [:active, :idle, :processing, :error]},
              message_count: %Schema{type: :integer},
              average_response_time: %Schema{type: :number},
              task_completion_rate: %Schema{type: :number, minimum: 0, maximum: 1},
              error_count: %Schema{type: :integer},
              last_activity: Base.timestamp_field("Last activity timestamp")
            }
          }
        },
        coordination_metrics: %Schema{
          type: :object,
          description: "Society-level coordination metrics",
          properties: %{
            total_messages: %Schema{type: :integer, example: 1247},
            coordination_events: %Schema{type: :integer, example: 89},
            blackboard_utilization: %Schema{type: :number, example: 0.76},
            irc_channel_activity: %Schema{
              type: :object,
              additionalProperties: %Schema{type: :integer}
            },
            semantic_search_queries: %Schema{type: :integer, example: 34}
          }
        },
        resource_utilization: %Schema{
          type: :object,
          description: "Resource utilization metrics",
          properties: %{
            memory_usage: %Schema{
              type: :number,
              description: "Memory usage in MB",
              example: 127.5
            },
            cpu_utilization: %Schema{
              type: :number,
              description: "CPU utilization percentage",
              example: 23.4
            },
            network_io: %Schema{type: :number, description: "Network I/O in KB/s", example: 45.7},
            storage_usage: %Schema{
              type: :number,
              description: "Storage usage in MB",
              example: 89.3
            }
          }
        },
        investigation_metrics: %Schema{
          type: :object,
          description: "Investigation-specific metrics",
          properties: %{
            active_investigations: %Schema{type: :integer, example: 2},
            completed_investigations: %Schema{type: :integer, example: 5},
            average_investigation_time: %Schema{
              type: :number,
              description: "Average time in minutes",
              example: 34.5
            },
            success_rate: %Schema{type: :number, minimum: 0, maximum: 1, example: 0.94}
          }
        }
      }
    })
  end

  # Error Response Schemas

  defmodule SocietyError do
    @moduledoc """
    Schema for agent society API error responses.
    """

    OpenApiSpex.schema(%{
      title: "Society Error Response",
      description: "Error response for agent society operations",
      type: :object,
      required: [:error, :message, :timestamp],
      properties: %{
        error: %Schema{
          type: :string,
          description: "Error type classification",
          enum: [
            :validation_error,
            :society_not_found,
            :coordination_failure,
            :resource_limit,
            :timeout,
            :internal_error
          ],
          example: "society_not_found"
        },
        message: %Schema{
          type: :string,
          description: "Human-readable error message",
          example: "Society with ID 'invalid_society_123' not found"
        },
        details: %Schema{
          type: :object,
          description: "Additional error details and context",
          properties: %{
            society_id: %Schema{type: :string},
            attempted_operation: %Schema{type: :string},
            validation_errors: %Schema{type: :array, items: %Schema{type: :string}},
            retry_after: %Schema{
              type: :integer,
              description: "Retry after seconds for rate limits"
            }
          }
        },
        timestamp: Base.timestamp_field("Error occurrence timestamp"),
        request_id: %Schema{
          type: :string,
          description: "Unique request identifier for debugging",
          example: "req_20250113_001_abc123"
        }
      },
      example: %{
        error: "validation_error",
        message: "Invalid society configuration: query must be at least 10 characters",
        details: %{
          validation_errors: [
            "query: minimum length is 10 characters",
            "society_type: must be one of [osint_investigation, threat_analysis, compliance_monitoring]"
          ]
        },
        timestamp: "2025-01-13T10:30:00Z",
        request_id: "req_20250113_001_abc123"
      }
    })
  end

  # Batch Operations Schemas

  defmodule BatchSocietyOperation do
    @moduledoc """
    Schema for batch operations on multiple societies.
    """

    OpenApiSpex.schema(%{
      title: "Batch Society Operation",
      description: "Execute operations on multiple societies simultaneously",
      type: :object,
      required: [:operation, :society_ids],
      properties: %{
        operation: %Schema{
          type: :string,
          description: "Operation to perform on all specified societies",
          enum: [:pause, :resume, :terminate, :get_metrics, :get_status],
          example: "get_metrics"
        },
        society_ids: %Schema{
          type: :array,
          description: "List of society IDs to operate on",
          items: %Schema{type: :string},
          minItems: 1,
          maxItems: 20,
          example: ["osint_001", "threat_002", "compliance_003"]
        },
        parameters: %Schema{
          type: :object,
          description: "Operation-specific parameters",
          properties: %{
            force: %Schema{
              type: :boolean,
              description: "Force operation even if conflicts exist",
              default: false
            },
            timeout: %Schema{
              type: :integer,
              description: "Operation timeout in seconds",
              default: 30
            }
          }
        }
      }
    })
  end

  defmodule BatchOperationResult do
    @moduledoc """
    Schema for batch operation results with per-society status.
    """

    OpenApiSpex.schema(%{
      title: "Batch Operation Result",
      description: "Results of batch operations on multiple societies",
      type: :object,
      required: [:operation, :results, :summary],
      properties: %{
        operation: %Schema{type: :string, example: "get_metrics"},
        results: %Schema{
          type: :array,
          description: "Per-society operation results",
          items: %Schema{
            type: :object,
            properties: %{
              society_id: %Schema{type: :string, example: "osint_001"},
              success: %Schema{type: :boolean, example: true},
              data: %Schema{description: "Operation-specific result data"},
              error: %Schema{type: :string, description: "Error message if operation failed"}
            }
          }
        },
        summary: %Schema{
          type: :object,
          description: "Summary of batch operation results",
          properties: %{
            total: %Schema{type: :integer, example: 5},
            successful: %Schema{type: :integer, example: 4},
            failed: %Schema{type: :integer, example: 1},
            execution_time: %Schema{
              type: :number,
              description: "Total execution time in seconds",
              example: 2.3
            }
          }
        },
        timestamp: Base.timestamp_field("Batch operation completion timestamp")
      }
    })
  end
end
