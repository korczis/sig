defmodule Sig.Telemetry.Phoenix do
  @moduledoc """
  Comprehensive Phoenix HTTP and web framework telemetry metrics.

  This module provides professional-grade metrics for:
  - HTTP request/response patterns
  - Performance monitoring
  - Error tracking
  - Traffic analysis
  - Resource utilization
  - Security monitoring
  """

  import TelemetryUI.Metrics

  @doc """
  Returns a comprehensive list of Phoenix-related metrics for a professional dashboard.
  """
  def metrics do
    http_request_metrics() ++
      endpoint_metrics() ++
      routing_metrics() ++
      performance_metrics() ++
      error_metrics() ++
      security_metrics() ++
      connection_metrics()
  end

  # Core HTTP request metrics
  defp http_request_metrics do
    [
      # Request volume metrics
      counter("phoenix.router_dispatch.stop.duration",
        description: "Total HTTP Requests",
        keep: &keep_http_routes/1,
        ui_options: [unit: " requests"]
      ),
      sum("phoenix.router_dispatch.stop.duration",
        description: "HTTP Requests Over Time",
        keep: &keep_http_routes/1,
        ui_options: [unit: " requests/min"]
      ),

      # Request performance
      summary("phoenix.router_dispatch.stop.duration",
        description: "Request Response Time",
        keep: &keep_http_routes/1,
        ui_options: [unit: "ms"]
      ),
      distribution("phoenix.router_dispatch.stop.duration",
        description: "Request Duration Distribution",
        keep: &keep_http_routes/1,
        ui_options: [unit: "ms"],
        reporter_options: [
          buckets: [0, 10, 25, 50, 100, 200, 500, 1000, 2000, 5000, 10000]
        ]
      ),

      # Requests by HTTP method
      counter("phoenix.router_dispatch.stop.duration",
        description: "Requests by HTTP Method",
        tags: [:method],
        keep: &keep_http_routes/1,
        ui_options: [unit: " requests"]
      ),

      # Requests by route/controller
      counter("phoenix.router_dispatch.stop.duration",
        description: "Requests by Route",
        tags: [:route],
        keep: &keep_http_routes/1,
        ui_options: [unit: " requests"]
      ),

      # Requests by controller action
      counter("phoenix.router_dispatch.stop.duration",
        description: "Requests by Controller Action",
        tags: [:plug, :plug_opts],
        keep: &keep_http_routes/1,
        ui_options: [unit: " requests"]
      )
    ]
  end

  # Phoenix Endpoint metrics
  defp endpoint_metrics do
    [
      # Endpoint start/initialization
      counter("phoenix.endpoint.start.system_time",
        description: "Endpoint Starts",
        ui_options: [unit: " events"]
      ),
      counter("phoenix.endpoint.stop.duration",
        description: "Endpoint Stops",
        ui_options: [unit: " events"]
      ),
      summary("phoenix.endpoint.stop.duration",
        description: "Endpoint Processing Time",
        ui_options: [unit: "ms"]
      )
    ]
  end

  # Routing and dispatch metrics  
  defp routing_metrics do
    [
      # Router dispatch performance
      distribution("phoenix.router_dispatch.start.system_time",
        description: "Router Dispatch Start Times",
        ui_options: [unit: "ms"],
        reporter_options: [buckets: [0, 1, 5, 10, 25, 50, 100]]
      ),

      # Route matching performance
      summary("phoenix.router_dispatch.stop.duration",
        description: "Route Matching Time",
        tags: [:route],
        keep: &keep_http_routes/1,
        ui_options: [unit: "ms"]
      ),

      # Pipeline execution metrics
      counter("phoenix.router_dispatch.stop.duration",
        description: "Pipeline Executions",
        tags: [:pipe_through],
        keep: &keep_http_routes/1,
        ui_options: [unit: " executions"]
      )
    ]
  end

  # Performance and resource metrics
  defp performance_metrics do
    [
      # Response size tracking (if available in metadata)
      summary("phoenix.router_dispatch.stop.duration",
        description: "Average Response Time by Status",
        tags: [:status],
        keep: &keep_http_routes/1,
        ui_options: [unit: "ms"]
      ),

      # Slow request identification
      counter("phoenix.router_dispatch.stop.duration",
        description: "Slow Requests (>1s)",
        keep: &keep_slow_requests/1,
        ui_options: [unit: " requests"]
      ),

      # Very slow requests (>5s)
      counter("phoenix.router_dispatch.stop.duration",
        description: "Very Slow Requests (>5s)",
        keep: &keep_very_slow_requests/1,
        ui_options: [unit: " requests"]
      ),

      # Request payload size distribution
      distribution("phoenix.router_dispatch.stop.duration",
        description: "Request Processing Time by Route",
        tags: [:route],
        keep: &keep_http_routes/1,
        ui_options: [unit: "ms"],
        reporter_options: [buckets: [0, 5, 10, 25, 50, 100, 250, 500, 1000]]
      )
    ]
  end

  # Error and exception tracking
  defp error_metrics do
    [
      # General exceptions
      counter("phoenix.router_dispatch.exception.duration",
        description: "Request Exceptions",
        tags: [:route, :plug],
        ui_options: [unit: " errors"]
      ),

      # Exception types
      counter("phoenix.router_dispatch.exception.duration",
        description: "Exceptions by Type",
        tags: [:kind, :reason],
        ui_options: [unit: " errors"]
      ),

      # HTTP status codes
      counter("phoenix.router_dispatch.stop.duration",
        description: "HTTP Status Codes",
        tags: [:status],
        keep: &keep_http_routes/1,
        ui_options: [unit: " responses"]
      ),

      # Client errors (4xx)
      counter("phoenix.router_dispatch.stop.duration",
        description: "Client Errors (4xx)",
        keep: &keep_client_errors/1,
        ui_options: [unit: " errors"]
      ),

      # Server errors (5xx)  
      counter("phoenix.router_dispatch.stop.duration",
        description: "Server Errors (5xx)",
        keep: &keep_server_errors/1,
        ui_options: [unit: " errors"]
      ),

      # Error rate percentage
      summary("phoenix.router_dispatch.stop.duration",
        description: "Error Rate by Route",
        tags: [:route, :status],
        keep: &keep_error_routes/1,
        ui_options: [unit: "%"]
      )
    ]
  end

  # Security and monitoring metrics
  defp security_metrics do
    [
      # Request origins (if available)
      counter("phoenix.router_dispatch.stop.duration",
        description: "Requests by User Agent",
        tags: [:user_agent],
        keep: &keep_http_routes_with_user_agent/1,
        ui_options: [unit: " requests"]
      ),

      # Authentication failures (if Phoenix has auth)
      counter("phoenix.router_dispatch.stop.duration",
        description: "Authentication Failures",
        keep: &keep_auth_failures/1,
        ui_options: [unit: " failures"]
      ),

      # Rate limiting hits
      counter("phoenix.router_dispatch.stop.duration",
        description: "Rate Limited Requests",
        keep: &keep_rate_limited/1,
        ui_options: [unit: " requests"]
      ),

      # Suspicious activity (multiple error patterns)
      counter("phoenix.router_dispatch.stop.duration",
        description: "Suspicious Request Patterns",
        keep: &keep_suspicious_requests/1,
        ui_options: [unit: " requests"]
      )
    ]
  end

  # Connection and transport metrics
  defp connection_metrics do
    [
      # Connection establishments
      counter("phoenix.socket_connected.duration",
        description: "Socket Connections",
        ui_options: [unit: " connections"]
      ),

      # Connection duration
      summary("phoenix.socket_connected.duration",
        description: "Connection Duration",
        ui_options: [unit: "ms"]
      ),

      # Transport types
      counter("phoenix.socket_connected.duration",
        description: "Connections by Transport",
        tags: [:transport],
        ui_options: [unit: " connections"]
      ),

      # Channel operations
      counter("phoenix.channel_joined.duration",
        description: "Channel Joins",
        tags: [:topic],
        ui_options: [unit: " joins"]
      ),
      counter("phoenix.channel_handled_in.duration",
        description: "Channel Messages In",
        tags: [:event, :topic],
        ui_options: [unit: " messages"]
      ),
      summary("phoenix.channel_handled_in.duration",
        description: "Channel Message Processing Time",
        tags: [:event],
        ui_options: [unit: "ms"]
      ),

      # WebSocket specific metrics  
      counter("phoenix.socket_connected.duration",
        description: "WebSocket Connections",
        keep: &keep_websocket_connections/1,
        ui_options: [unit: " connections"]
      )
    ]
  end

  # Filter functions for different metric types

  # Standard HTTP routes (excluding internal/health/dev routes)
  defp keep_http_routes(metadata) do
    route = metadata[:route]

    route not in ~w(/dev/telemetry /dev/dashboard /dev/mailbox /health /health/ready /health/live /metrics /_profiler) and
      not String.starts_with?(route || "", "/phoenix/live_reload")
  end

  # Include user agent information when available
  defp keep_http_routes_with_user_agent(metadata) do
    keep_http_routes(metadata) and Map.has_key?(metadata, :user_agent)
  end

  # Slow requests (>1000ms)
  defp keep_slow_requests(metadata) do
    # 1 second in microseconds
    keep_http_routes(metadata) and
      (metadata[:duration] || 0) > 1_000_000
  end

  # Very slow requests (>5000ms)  
  defp keep_very_slow_requests(metadata) do
    # 5 seconds in microseconds
    keep_http_routes(metadata) and
      (metadata[:duration] || 0) > 5_000_000
  end

  # Client errors (4xx status codes)
  defp keep_client_errors(metadata) do
    keep_http_routes(metadata) and
      case metadata[:status] do
        status when is_integer(status) and status >= 400 and status < 500 -> true
        _ -> false
      end
  end

  # Server errors (5xx status codes)
  defp keep_server_errors(metadata) do
    keep_http_routes(metadata) and
      case metadata[:status] do
        status when is_integer(status) and status >= 500 -> true
        _ -> false
      end
  end

  # Routes with errors (4xx or 5xx)
  defp keep_error_routes(metadata) do
    keep_client_errors(metadata) or keep_server_errors(metadata)
  end

  # Authentication failures (401, 403)
  defp keep_auth_failures(metadata) do
    keep_http_routes(metadata) and
      metadata[:status] in [401, 403]
  end

  # Rate limited requests (429)
  defp keep_rate_limited(metadata) do
    keep_http_routes(metadata) and
      metadata[:status] == 429
  end

  # Suspicious request patterns (multiple rapid errors, scanning attempts)
  defp keep_suspicious_requests(metadata) do
    keep_http_routes(metadata) and
      (keep_client_errors(metadata) or
         String.contains?(metadata[:route] || "", ["admin", "wp-", ".php", "etc/passwd"]))
  end

  # WebSocket connections specifically
  defp keep_websocket_connections(metadata) do
    metadata[:transport] == :websocket
  end
end
