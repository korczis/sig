defmodule Sig.Telemetry.Blackboard do
  @moduledoc """
  📋 **BLACKBOARD SYSTEM DASHBOARD PAGE**

  Complete blackboard coordination system monitoring dashboard:
  - Multi-agent communication backbone (ADR-0010)
  - Message posting and subscription patterns
  - Pattern matching and knowledge retrieval
  - Real-time collaboration monitoring
  - Memory and storage optimization
  - System coordination efficiency
  """

  import TelemetryUI.Metrics

  @doc """
  Returns complete blackboard dashboard metrics - designed as a full monitoring page.
  """
  def metrics do
    operation_metrics() ++
      messaging_metrics() ++
      subscription_metrics() ++
      pattern_matching_metrics() ++
      storage_metrics() ++
      coordination_metrics()
  end

  # Core blackboard operations
  defp operation_metrics do
    [
      # Operation volume
      counter("sig.blackboard.operation.count",
        description: "Blackboard Operations",
        tags: [:operation, :data_type, :status],
        ui_options: [unit: " operations"]
      ),
      sum("sig.blackboard.operation.count",
        description: "Operations Over Time",
        tags: [:operation],
        ui_options: [unit: " operations/min"]
      ),

      # Operation performance
      summary("sig.blackboard.operation.duration",
        description: "Operation Duration",
        tags: [:operation, :data_type],
        ui_options: [unit: "ms"]
      ),
      distribution("sig.blackboard.operation.duration",
        description: "Operation Duration Distribution",
        tags: [:operation],
        ui_options: [unit: "ms"],
        reporter_options: [buckets: [0, 1, 5, 10, 25, 50, 100, 250]]
      ),

      # Operations by type
      counter("sig.blackboard.operation.count",
        description: "Operations by Type",
        tags: [:operation],
        ui_options: [unit: " operations"]
      ),

      # Success/failure rates
      counter("sig.blackboard.operation.count",
        description: "Operations by Status",
        tags: [:status],
        ui_options: [unit: " operations"]
      ),
      summary("sig.blackboard.operation.success_rate",
        description: "Operation Success Rate",
        tags: [:operation],
        ui_options: [unit: "%"]
      ),

      # Concurrent operations
      last_value("sig.blackboard.operation.concurrent",
        description: "Concurrent Operations"
      )
    ]
  end

  # Message and communication metrics
  defp messaging_metrics do
    [
      # Message posting
      counter("sig.blackboard.message.posted",
        description: "Messages Posted",
        tags: [:message_type, :sender_type],
        ui_options: [unit: " messages"]
      ),
      counter("sig.blackboard.message.retrieved",
        description: "Messages Retrieved",
        tags: [:message_type, :retriever_type],
        ui_options: [unit: " messages"]
      ),

      # Message size tracking
      summary("sig.blackboard.message.size",
        description: "Message Size",
        tags: [:message_type],
        ui_options: [unit: " bytes"]
      ),

      # Message lifetime
      summary("sig.blackboard.message.lifetime",
        description: "Message Lifetime",
        tags: [:message_type],
        ui_options: [unit: " seconds"]
      ),

      # Message processing
      summary("sig.blackboard.message.processing_time",
        description: "Message Processing Time",
        tags: [:message_type],
        ui_options: [unit: "ms"]
      ),

      # Message queue metrics
      last_value("sig.blackboard.queue.size",
        description: "Message Queue Size",
        tags: [:queue_type]
      ),
      summary("sig.blackboard.queue.wait_time",
        description: "Queue Wait Time",
        tags: [:queue_type],
        ui_options: [unit: "ms"]
      ),

      # Broadcast efficiency
      counter("sig.blackboard.broadcast.sent",
        description: "Broadcasts Sent",
        tags: [:broadcast_type],
        ui_options: [unit: " broadcasts"]
      ),
      summary("sig.blackboard.broadcast.reach",
        description: "Broadcast Reach",
        tags: [:broadcast_type],
        ui_options: [unit: " recipients"]
      )
    ]
  end

  # Subscription and notification metrics
  defp subscription_metrics do
    [
      # Subscription management
      counter("sig.blackboard.subscription.created",
        description: "Subscriptions Created",
        tags: [:subscriber_type, :pattern_type],
        ui_options: [unit: " subscriptions"]
      ),
      counter("sig.blackboard.subscription.removed",
        description: "Subscriptions Removed",
        tags: [:subscriber_type, :reason],
        ui_options: [unit: " subscriptions"]
      ),
      last_value("sig.blackboard.subscription.active",
        description: "Active Subscriptions",
        tags: [:pattern_type]
      ),

      # Notification delivery
      counter("sig.blackboard.notification.sent",
        description: "Notifications Sent",
        tags: [:notification_type, :subscriber_type],
        ui_options: [unit: " notifications"]
      ),
      counter("sig.blackboard.notification.delivered",
        description: "Notifications Delivered",
        tags: [:notification_type],
        ui_options: [unit: " notifications"]
      ),
      summary("sig.blackboard.notification.delivery_time",
        description: "Notification Delivery Time",
        ui_options: [unit: "ms"]
      ),

      # Subscription effectiveness
      summary("sig.blackboard.subscription.hit_rate",
        description: "Subscription Hit Rate",
        tags: [:pattern_type],
        ui_options: [unit: "%"]
      ),
      summary("sig.blackboard.subscription.relevance",
        description: "Subscription Relevance Score",
        tags: [:subscriber_type],
        ui_options: [unit: "/100"]
      )
    ]
  end

  # Pattern matching and knowledge retrieval
  defp pattern_matching_metrics do
    [
      # Pattern matching operations
      counter("sig.blackboard.pattern.match",
        description: "Pattern Matches",
        tags: [:pattern_type, :match_result],
        ui_options: [unit: " matches"]
      ),
      summary("sig.blackboard.pattern.match_time",
        description: "Pattern Match Time",
        tags: [:pattern_complexity],
        ui_options: [unit: "ms"]
      ),

      # Pattern effectiveness
      summary("sig.blackboard.pattern.selectivity",
        description: "Pattern Selectivity",
        tags: [:pattern_type],
        ui_options: [unit: "%"]
      ),

      # Knowledge retrieval
      counter("sig.blackboard.knowledge.query",
        description: "Knowledge Queries",
        tags: [:query_type, :result_count_range],
        ui_options: [unit: " queries"]
      ),
      summary("sig.blackboard.knowledge.retrieval_time",
        description: "Knowledge Retrieval Time",
        tags: [:query_complexity],
        ui_options: [unit: "ms"]
      ),
      summary("sig.blackboard.knowledge.relevance",
        description: "Knowledge Relevance Score",
        tags: [:query_type],
        ui_options: [unit: "/100"]
      ),

      # Index performance
      summary("sig.blackboard.index.hit_rate",
        description: "Index Hit Rate",
        tags: [:index_type],
        ui_options: [unit: "%"]
      ),
      summary("sig.blackboard.index.efficiency",
        description: "Index Efficiency",
        tags: [:index_type],
        ui_options: [unit: "/100"]
      )
    ]
  end

  # Storage and memory management
  defp storage_metrics do
    [
      # Memory usage tracking
      last_value("sig.blackboard.memory.usage",
        description: "Blackboard Memory Usage",
        ui_options: [unit: " MB"]
      ),
      value_over_time("sig.blackboard.memory.usage",
        description: "Memory Usage Over Time",
        ui_options: [unit: " MB"]
      ),

      # Storage by type
      last_value("sig.blackboard.storage.size",
        description: "Storage Size by Type",
        tags: [:data_type],
        ui_options: [unit: " KB"]
      ),

      # ETS table metrics
      last_value("sig.blackboard.ets.table_count",
        description: "ETS Table Count"
      ),
      last_value("sig.blackboard.ets.total_objects",
        description: "Total ETS Objects"
      ),
      summary("sig.blackboard.ets.table_size",
        description: "Average ETS Table Size",
        ui_options: [unit: " objects"]
      ),

      # WAL (Write-Ahead Log) metrics
      counter("sig.blackboard.wal.write",
        description: "WAL Writes",
        ui_options: [unit: " writes"]
      ),
      summary("sig.blackboard.wal.write_time",
        description: "WAL Write Time",
        ui_options: [unit: "ms"]
      ),
      last_value("sig.blackboard.wal.size",
        description: "WAL Size",
        ui_options: [unit: " MB"]
      ),

      # Garbage collection
      counter("sig.blackboard.gc.cleanup",
        description: "Cleanup Operations",
        tags: [:cleanup_type],
        ui_options: [unit: " cleanups"]
      ),
      summary("sig.blackboard.gc.reclaimed",
        description: "Memory Reclaimed",
        ui_options: [unit: " KB"]
      )
    ]
  end

  # Coordination and system metrics
  defp coordination_metrics do
    [
      # State management
      counter("sig.blackboard.state.changes",
        description: "State Changes",
        tags: [:change_type, :component],
        ui_options: [unit: " changes"]
      ),

      # Coordination events
      counter("sig.blackboard.coordination.event",
        description: "Coordination Events",
        tags: [:event_type, :participants],
        ui_options: [unit: " events"]
      ),

      # Performance metrics
      summary("sig.blackboard.throughput.messages_per_second",
        description: "Message Throughput",
        ui_options: [unit: " msgs/sec"]
      ),
      summary("sig.blackboard.latency.average",
        description: "Average System Latency",
        ui_options: [unit: "ms"]
      ),

      # Load balancing
      summary("sig.blackboard.load.distribution",
        description: "Load Distribution Score",
        ui_options: [unit: "/100"]
      ),

      # Fault tolerance
      counter("sig.blackboard.fault.detected",
        description: "Faults Detected",
        tags: [:fault_type, :severity],
        ui_options: [unit: " faults"]
      ),
      counter("sig.blackboard.recovery.action",
        description: "Recovery Actions",
        tags: [:action_type, :success],
        ui_options: [unit: " actions"]
      ),

      # Real-time monitoring
      last_value("sig.blackboard.realtime.active_sessions",
        description: "Active Real-time Sessions"
      ),
      summary("sig.blackboard.realtime.update_frequency",
        description: "Real-time Update Frequency",
        ui_options: [unit: " updates/sec"]
      ),

      # System coordination efficiency
      summary("sig.blackboard.coordination.efficiency",
        description: "Coordination Efficiency",
        ui_options: [unit: "%"]
      ),

      # Multi-agent synchronization
      summary("sig.blackboard.sync.coherence",
        description: "Synchronization Coherence",
        ui_options: [unit: "/100"]
      )
    ]
  end
end
