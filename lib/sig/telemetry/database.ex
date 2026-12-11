defmodule Sig.Telemetry.Database do
  @moduledoc """
  🗄️ **DATABASE & ECTO DASHBOARD PAGE**

  Complete database monitoring dashboard with comprehensive Ecto metrics:
  - Query performance and optimization
  - Connection pool management
  - Transaction monitoring
  - Query pattern analysis
  - Database health and availability
  - Performance bottleneck identification
  """

  import TelemetryUI.Metrics

  @doc """
  Returns complete database dashboard metrics - designed as a full monitoring page.
  """
  def metrics do
    query_metrics() ++
      connection_metrics() ++
      transaction_metrics() ++
      performance_metrics() ++
      error_metrics() ++
      optimization_metrics()
  end

  # Core query monitoring
  defp query_metrics do
    [
      # Query volume tracking
      counter("sig.repo.query.stop.total_time",
        event_name: [:sig, :repo, :query],
        description: "Total Database Queries",
        keep: &keep_db_queries/1,
        ui_options: [unit: " queries"]
      ),
      sum("sig.repo.query.stop.total_time",
        event_name: [:sig, :repo, :query],
        description: "Queries Over Time",
        keep: &keep_db_queries/1,
        ui_options: [unit: " queries/min"]
      ),

      # Query performance
      summary("sig.repo.query.stop.total_time",
        event_name: [:sig, :repo, :query],
        description: "Query Response Time",
        keep: &keep_db_queries/1,
        ui_options: [unit: "ms"]
      ),
      distribution("sig.repo.query.stop.total_time",
        event_name: [:sig, :repo, :query],
        description: "Query Duration Distribution",
        keep: &keep_db_queries/1,
        ui_options: [unit: "ms"],
        reporter_options: [
          buckets: [0, 1, 5, 10, 25, 50, 100, 250, 500, 1000, 2000]
        ]
      ),

      # Query by type/operation
      counter("sig.repo.query.stop.total_time",
        event_name: [:sig, :repo, :query],
        description: "Queries by Operation",
        tags: [:source],
        keep: &keep_db_queries/1,
        ui_options: [unit: " queries"]
      ),

      # Query by result status
      counter("sig.repo.query.stop.total_time",
        event_name: [:sig, :repo, :query],
        description: "Queries by Result",
        tags: [:result],
        keep: &keep_db_queries/1,
        ui_options: [unit: " queries"]
      ),

      # Query complexity (by decoded time)
      summary("sig.repo.query.stop.decode_time",
        event_name: [:sig, :repo, :query],
        description: "Query Decode Time",
        keep: &keep_db_queries/1,
        ui_options: [unit: "ms"]
      )
    ]
  end

  # Connection pool monitoring
  defp connection_metrics do
    [
      # Pool size and utilization
      last_value("sig.repo.pool.size",
        description: "Connection Pool Size"
      ),
      last_value("sig.repo.pool.available",
        description: "Available Connections"
      ),
      last_value("sig.repo.pool.used",
        description: "Used Connections"
      ),
      summary("sig.repo.pool.utilization",
        description: "Pool Utilization",
        ui_options: [unit: "%"]
      ),
      value_over_time("sig.repo.pool.used",
        description: "Connection Usage Over Time"
      ),

      # Connection queue metrics are currently not available in standard Ecto telemetry

      # Connection establishment
      counter("sig.repo.connection.established",
        description: "Connections Established",
        ui_options: [unit: " connections"]
      ),
      counter("sig.repo.connection.dropped",
        description: "Connections Dropped",
        ui_options: [unit: " connections"]
      ),

      # Pool overflow events
      counter("sig.repo.pool.overflow",
        description: "Pool Overflow Events",
        ui_options: [unit: " events"]
      )
    ]
  end

  # Transaction monitoring
  defp transaction_metrics do
    [
      # Transaction volume
      counter("sig.repo.transaction.start",
        description: "Transactions Started",
        ui_options: [unit: " transactions"]
      ),
      counter("sig.repo.transaction.commit",
        description: "Transactions Committed",
        ui_options: [unit: " transactions"]
      ),
      counter("sig.repo.transaction.rollback",
        description: "Transactions Rolled Back",
        ui_options: [unit: " transactions"]
      ),

      # Transaction duration
      summary("sig.repo.transaction.duration",
        description: "Transaction Duration",
        ui_options: [unit: "ms"]
      ),
      distribution("sig.repo.transaction.duration",
        description: "Transaction Duration Distribution",
        ui_options: [unit: "ms"],
        reporter_options: [buckets: [0, 10, 50, 100, 500, 1000, 5000]]
      ),

      # Transaction success rate
      summary("sig.repo.transaction.success_rate",
        description: "Transaction Success Rate",
        ui_options: [unit: "%"]
      ),

      # Concurrent transactions
      last_value("sig.repo.transaction.active",
        description: "Active Transactions"
      ),

      # Lock wait time
      summary("sig.repo.transaction.lock_wait",
        description: "Lock Wait Time",
        ui_options: [unit: "ms"]
      )
    ]
  end

  # Performance monitoring
  defp performance_metrics do
    [
      # Slow query detection
      counter("sig.repo.query.slow",
        event_name: [:sig, :repo, :query],
        description: "Slow Queries (>100ms)",
        keep: &keep_slow_queries/1,
        ui_options: [unit: " queries"]
      ),
      counter("sig.repo.query.very_slow",
        event_name: [:sig, :repo, :query],
        description: "Very Slow Queries (>1s)",
        keep: &keep_very_slow_queries/1,
        ui_options: [unit: " queries"]
      ),

      # Query pattern analysis
      counter("sig.repo.query.select",
        event_name: [:sig, :repo, :query],
        description: "SELECT Queries",
        keep: &keep_select_queries/1,
        ui_options: [unit: " queries"]
      ),
      counter("sig.repo.query.insert",
        event_name: [:sig, :repo, :query],
        description: "INSERT Queries",
        keep: &keep_insert_queries/1,
        ui_options: [unit: " queries"]
      ),
      counter("sig.repo.query.update",
        event_name: [:sig, :repo, :query],
        description: "UPDATE Queries",
        keep: &keep_update_queries/1,
        ui_options: [unit: " queries"]
      ),
      counter("sig.repo.query.delete",
        event_name: [:sig, :repo, :query],
        description: "DELETE Queries",
        keep: &keep_delete_queries/1,
        ui_options: [unit: " queries"]
      )

      # Cache hit ratios would need custom implementation
    ]
  end

  # Error and exception monitoring
  defp error_metrics do
    [
      # Database errors by type
      counter("sig.repo.query.error",
        event_name: [:sig, :repo, :query],
        description: "Database Errors",
        tags: [:error_type],
        keep: &keep_db_errors/1,
        ui_options: [unit: " errors"]
      ),

      # Connection errors
      counter("sig.repo.connection.error",
        description: "Connection Errors",
        tags: [:error_reason],
        ui_options: [unit: " errors"]
      ),

      # Timeout errors
      counter("sig.repo.query.timeout",
        event_name: [:sig, :repo, :query],
        description: "Query Timeouts",
        keep: &keep_timeout_queries/1,
        ui_options: [unit: " timeouts"]
      ),

      # Constraint violations
      counter("sig.repo.query.constraint_error",
        event_name: [:sig, :repo, :query],
        description: "Constraint Violations",
        tags: [:constraint_type],
        keep: &keep_constraint_errors/1,
        ui_options: [unit: " violations"]
      ),

      # Deadlocks
      counter("sig.repo.transaction.deadlock",
        description: "Transaction Deadlocks",
        ui_options: [unit: " deadlocks"]
      ),

      # Error rate
      summary("sig.repo.error.rate",
        description: "Database Error Rate",
        ui_options: [unit: "%"]
      )
    ]
  end

  # Query optimization insights
  defp optimization_metrics do
    [
      # Table access patterns
      counter("sig.repo.table.access",
        description: "Table Access Frequency",
        tags: [:table_name],
        ui_options: [unit: " accesses"]
      ),

      # Query plan analysis
      counter("sig.repo.query.full_scan",
        description: "Full Table Scans",
        keep: &keep_full_scan_queries/1,
        ui_options: [unit: " scans"]
      )

      # Database health indicators would need custom implementation
      # Performance trend would need custom metrics collection
    ]
  end

  # Filter functions for query analysis

  # Standard database queries (exclude telemetry_ui internal)
  defp keep_db_queries(metadata) do
    source = metadata[:source]
    source not in [nil, ""] and not String.starts_with?(source || "", "telemetry_ui")
  end

  # Slow queries (>100ms)
  defp keep_slow_queries(metadata) do
    # 100ms in microseconds
    keep_db_queries(metadata) and
      (metadata[:total_time] || 0) > 100_000
  end

  # Very slow queries (>1s)
  defp keep_very_slow_queries(metadata) do
    # 1s in microseconds
    keep_db_queries(metadata) and
      (metadata[:total_time] || 0) > 1_000_000
  end

  # SELECT queries
  defp keep_select_queries(metadata) do
    keep_db_queries(metadata) and
      String.contains?(String.downcase(metadata[:source] || ""), "select")
  end

  # INSERT queries
  defp keep_insert_queries(metadata) do
    keep_db_queries(metadata) and
      String.contains?(String.downcase(metadata[:source] || ""), "insert")
  end

  # UPDATE queries
  defp keep_update_queries(metadata) do
    keep_db_queries(metadata) and
      String.contains?(String.downcase(metadata[:source] || ""), "update")
  end

  # DELETE queries
  defp keep_delete_queries(metadata) do
    keep_db_queries(metadata) and
      String.contains?(String.downcase(metadata[:source] || ""), "delete")
  end

  # Database errors
  defp keep_db_errors(metadata) do
    metadata[:result] == :error
  end

  # Timeout queries
  defp keep_timeout_queries(metadata) do
    keep_db_errors(metadata) and
      String.contains?(String.downcase(metadata[:error] || ""), "timeout")
  end

  # Constraint errors
  defp keep_constraint_errors(metadata) do
    keep_db_errors(metadata) and
      String.contains?(String.downcase(metadata[:error] || ""), [
        "constraint",
        "violation",
        "duplicate"
      ])
  end

  # Full table scan queries
  defp keep_full_scan_queries(metadata) do
    keep_db_queries(metadata) and
      (metadata[:full_scan] == true or
         String.contains?(String.downcase(metadata[:plan] || ""), "seq scan"))
  end
end
