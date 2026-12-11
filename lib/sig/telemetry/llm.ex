defmodule Sig.Telemetry.LLM do
  @moduledoc """
  🤖 **LLM & AI OPERATIONS DASHBOARD PAGE**

  Complete LLM and AI operations monitoring dashboard:
  - LLM request/response tracking
  - Model performance analysis
  - Token usage and cost monitoring
  - Circuit breaker and fault tolerance
  - Provider comparison and optimization
  - AI safety and compliance metrics
  """

  import TelemetryUI.Metrics

  @doc """
  Returns complete LLM dashboard metrics - designed as a full monitoring page.
  """
  def metrics do
    request_metrics() ++
      performance_metrics() ++
      token_metrics() ++
      cost_metrics() ++
      circuit_breaker_metrics() ++
      model_metrics() ++
      safety_metrics()
  end

  # LLM request tracking
  defp request_metrics do
    [
      # Request volume
      counter("sig.llm_client.request.count",
        description: "Total LLM Requests",
        tags: [:adapter, :model],
        ui_options: [unit: " requests"]
      ),
      sum("sig.llm_client.request.count",
        description: "Requests Over Time",
        tags: [:adapter],
        ui_options: [unit: " requests/min"]
      ),

      # Request success/failure
      counter("sig.llm_client.request.count",
        description: "Requests by Status",
        tags: [:adapter, :model, :status],
        ui_options: [unit: " requests"]
      ),

      # Success rate
      summary("sig.llm_client.request.success_rate",
        description: "Request Success Rate",
        tags: [:adapter, :model],
        ui_options: [unit: "%"]
      ),

      # Request by provider
      counter("sig.llm_client.request.count",
        description: "Requests by Provider",
        tags: [:adapter],
        ui_options: [unit: " requests"]
      ),

      # Request by model
      counter("sig.llm_client.request.count",
        description: "Requests by Model",
        tags: [:model],
        ui_options: [unit: " requests"]
      ),

      # Request types
      counter("sig.llm_client.request.count",
        description: "Requests by Type",
        tags: [:request_type],
        ui_options: [unit: " requests"]
      )
    ]
  end

  # Performance monitoring
  defp performance_metrics do
    [
      # Response time tracking
      summary("sig.llm_client.request.duration",
        description: "LLM Response Time",
        tags: [:adapter, :model],
        ui_options: [unit: "ms"]
      ),
      distribution("sig.llm_client.request.duration",
        description: "Response Time Distribution",
        tags: [:adapter],
        ui_options: [unit: "ms"],
        reporter_options: [
          buckets: [0, 500, 1000, 2000, 5000, 10000, 30000, 60000, 120_000]
        ]
      ),

      # Performance by model
      summary("sig.llm_client.request.duration",
        description: "Performance by Model",
        tags: [:model],
        ui_options: [unit: "ms"]
      ),

      # Slow requests
      counter("sig.llm_client.request.slow",
        description: "Slow Requests (>30s)",
        keep: &keep_slow_requests/1,
        ui_options: [unit: " requests"]
      ),
      counter("sig.llm_client.request.very_slow",
        description: "Very Slow Requests (>60s)",
        keep: &keep_very_slow_requests/1,
        ui_options: [unit: " requests"]
      ),

      # Throughput metrics
      summary("sig.llm_client.throughput.tokens_per_second",
        description: "Throughput (tokens/sec)",
        tags: [:adapter, :model],
        ui_options: [unit: " tokens/s"]
      ),

      # Queue time
      summary("sig.llm_client.request.queue_time",
        description: "Request Queue Time",
        tags: [:adapter],
        ui_options: [unit: "ms"]
      ),

      # Concurrent requests
      last_value("sig.llm_client.concurrent.requests",
        description: "Concurrent Requests",
        tags: [:adapter]
      )
    ]
  end

  # Token usage tracking
  defp token_metrics do
    [
      # Token consumption
      sum("sig.llm_client.token.usage",
        description: "Total Tokens Used",
        tags: [:adapter, :model, :token_type],
        ui_options: [unit: " tokens"]
      ),
      value_over_time("sig.llm_client.token.usage",
        description: "Token Usage Over Time",
        tags: [:adapter, :token_type],
        ui_options: [unit: " tokens/hour"]
      ),

      # Input vs Output tokens
      sum("sig.llm_client.token.input",
        description: "Input Tokens",
        tags: [:adapter, :model],
        ui_options: [unit: " tokens"]
      ),
      sum("sig.llm_client.token.output",
        description: "Output Tokens",
        tags: [:adapter, :model],
        ui_options: [unit: " tokens"]
      ),

      # Token efficiency
      summary("sig.llm_client.token.efficiency",
        description: "Token Efficiency Ratio",
        tags: [:model],
        ui_options: [unit: "%"]
      ),

      # Average tokens per request
      summary("sig.llm_client.token.per_request",
        description: "Tokens per Request",
        tags: [:adapter, :model],
        ui_options: [unit: " tokens"]
      ),

      # Context window utilization
      summary("sig.llm_client.context.utilization",
        description: "Context Window Utilization",
        tags: [:model],
        ui_options: [unit: "%"]
      ),

      # Token rate limiting
      counter("sig.llm_client.token.rate_limit",
        description: "Token Rate Limit Hits",
        tags: [:adapter],
        ui_options: [unit: " hits"]
      )
    ]
  end

  # Cost monitoring
  defp cost_metrics do
    [
      # Total cost tracking
      sum("sig.llm_client.cost.total",
        description: "Total LLM Costs",
        tags: [:adapter, :model],
        ui_options: [unit: " USD"]
      ),
      value_over_time("sig.llm_client.cost.total",
        description: "Cost Over Time",
        tags: [:adapter],
        ui_options: [unit: " USD/hour"]
      ),

      # Cost by provider
      sum("sig.llm_client.cost.total",
        description: "Cost by Provider",
        tags: [:adapter],
        ui_options: [unit: " USD"]
      ),

      # Cost by model
      sum("sig.llm_client.cost.total",
        description: "Cost by Model",
        tags: [:model],
        ui_options: [unit: " USD"]
      ),

      # Cost per request
      summary("sig.llm_client.cost.per_request",
        description: "Cost per Request",
        tags: [:adapter, :model],
        ui_options: [unit: " USD"]
      ),

      # Cost per token
      summary("sig.llm_client.cost.per_token",
        description: "Cost per Token",
        tags: [:adapter, :model],
        ui_options: [unit: " USD"]
      ),

      # Budget tracking
      last_value("sig.llm_client.budget.remaining",
        description: "Remaining Budget",
        tags: [:adapter],
        ui_options: [unit: " USD"]
      ),
      summary("sig.llm_client.budget.utilization",
        description: "Budget Utilization",
        tags: [:adapter],
        ui_options: [unit: "%"]
      ),

      # Cost alerts
      counter("sig.llm_client.cost.alert",
        description: "Cost Alerts",
        tags: [:alert_type, :adapter],
        ui_options: [unit: " alerts"]
      )
    ]
  end

  # Circuit breaker metrics
  defp circuit_breaker_metrics do
    [
      # Circuit breaker state
      last_value("sig.circuit_breaker.state",
        description: "Circuit Breaker State",
        tags: [:name, :adapter]
      ),

      # State changes
      counter("sig.circuit_breaker.state.count",
        description: "Circuit Breaker State Changes",
        tags: [:name, :state, :adapter],
        ui_options: [unit: " changes"]
      ),

      # Circuit breaker calls
      counter("sig.circuit_breaker.call.count",
        description: "Circuit Breaker Calls",
        tags: [:name, :result, :adapter],
        ui_options: [unit: " calls"]
      ),

      # Failure tracking
      counter("sig.circuit_breaker.failure.count",
        description: "Circuit Breaker Failures",
        tags: [:name, :failure_type, :adapter],
        ui_options: [unit: " failures"]
      ),

      # Recovery metrics
      summary("sig.circuit_breaker.recovery.time",
        description: "Recovery Time",
        tags: [:name, :adapter],
        ui_options: [unit: " seconds"]
      ),

      # Health metrics
      summary("sig.circuit_breaker.health.score",
        description: "Circuit Breaker Health",
        tags: [:adapter],
        ui_options: [unit: "/100"]
      )
    ]
  end

  # Model-specific metrics
  defp model_metrics do
    [
      # Model performance comparison
      summary("sig.llm_client.model.performance",
        description: "Model Performance Score",
        tags: [:model],
        ui_options: [unit: "/100"]
      ),

      # Model reliability
      summary("sig.llm_client.model.reliability",
        description: "Model Reliability",
        tags: [:model],
        ui_options: [unit: "%"]
      ),

      # Model usage patterns
      counter("sig.llm_client.model.usage",
        description: "Model Usage Patterns",
        tags: [:model, :use_case],
        ui_options: [unit: " uses"]
      ),

      # Model capabilities
      counter("sig.llm_client.capability.usage",
        description: "Capability Usage",
        tags: [:capability, :model],
        ui_options: [unit: " uses"]
      ),

      # Model errors
      counter("sig.llm_client.model.error",
        description: "Model Errors",
        tags: [:model, :error_type],
        ui_options: [unit: " errors"]
      ),

      # Model selection optimization
      summary("sig.llm_client.model.selection.score",
        description: "Model Selection Score",
        tags: [:model, :task_type],
        ui_options: [unit: "/100"]
      )
    ]
  end

  # Safety and compliance metrics
  defp safety_metrics do
    [
      # Content filtering
      counter("sig.llm_client.safety.content_filter",
        description: "Content Filter Triggers",
        tags: [:filter_type, :severity],
        ui_options: [unit: " triggers"]
      ),

      # Safety violations
      counter("sig.llm_client.safety.violation",
        description: "Safety Violations",
        tags: [:violation_type, :model],
        ui_options: [unit: " violations"]
      ),

      # Compliance checks
      counter("sig.llm_client.compliance.check",
        description: "Compliance Checks",
        tags: [:check_type, :result],
        ui_options: [unit: " checks"]
      ),

      # Data privacy metrics
      counter("sig.llm_client.privacy.data_handling",
        description: "Data Privacy Events",
        tags: [:event_type],
        ui_options: [unit: " events"]
      ),

      # Audit trail
      counter("sig.llm_client.audit.event",
        description: "Audit Events",
        tags: [:event_type, :user_type],
        ui_options: [unit: " events"]
      ),

      # Safety score
      last_value("sig.llm_client.safety.score",
        description: "Overall Safety Score",
        ui_options: [unit: "/100"]
      ),

      # Ethical AI metrics
      summary("sig.llm_client.ethics.fairness",
        description: "Fairness Score",
        tags: [:model],
        ui_options: [unit: "/100"]
      ),
      summary("sig.llm_client.ethics.bias_detection",
        description: "Bias Detection Score",
        tags: [:model, :bias_type],
        ui_options: [unit: "/100"]
      )
    ]
  end

  # Filter functions for LLM analysis

  # Slow requests (>30s)
  defp keep_slow_requests(metadata) do
    # 30s in microseconds
    (metadata[:duration] || 0) > 30_000_000
  end

  # Very slow requests (>60s)
  defp keep_very_slow_requests(metadata) do
    # 60s in microseconds
    (metadata[:duration] || 0) > 60_000_000
  end
end
