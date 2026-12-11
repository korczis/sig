# Composable TelemetryUI Configuration

This directory contains a modular, composable configuration system for TelemetryUI metrics in the Sig application.

## Structure

```
lib/sig/telemetry/
├── README.md                      # This file
├── config.ex                      # Main configuration coordinator
├── vm.ex                         # 🖥️  ERLANG VM DASHBOARD (50+ metrics)
├── phoenix.ex                    # 🌐 PHOENIX HTTP DASHBOARD (30+ metrics)
├── database.ex                   # 🗄️  DATABASE & ECTO DASHBOARD (40+ metrics)
├── live_view.ex                  # 📱 LIVEVIEW DASHBOARD (35+ metrics)
├── blackboard.ex                 # 📋 BLACKBOARD SYSTEM DASHBOARD (45+ metrics)
├── llm.ex                        # 🤖 LLM & AI OPERATIONS DASHBOARD (40+ metrics)
├── agents.ex                     # 🤝 MULTI-AGENT SYSTEM DASHBOARD (50+ metrics)
├── phoenix-metrics-guide.md      # Professional Phoenix dashboard guide
└── examples/
    └── custom_phoenix_metrics.ex # Custom metric examples
```

## How It Works

### 1. Main Configuration (`config.ex`)
The `Sig.Telemetry.Config` module acts as the central coordinator that:
- Collects metrics from all individual metric modules
- Configures the TelemetryUI backend (EctoPostgres)
- Sets up the dashboard theme
- Exposes a single `config/0` function used by `application.ex`

### 2. Individual Metric Modules
Each module follows the same pattern:
- Imports `TelemetryUI.Metrics`
- Exports a `metrics/0` function that returns a list of metric definitions
- Focuses on a specific domain (VM, Phoenix, Database, etc.)

### 3. Usage in Application
The application simply calls:
```elixir
defp telemetry_ui_config do
  Sig.Telemetry.Config.config()
end
```

## Adding New Metrics

To add a new group of metrics:

### 1. Create a new module:
```elixir
# lib/sig/telemetry/my_feature.ex
defmodule Sig.Telemetry.MyFeature do
  @moduledoc """
  My feature related telemetry metrics.
  """

  import TelemetryUI.Metrics

  @doc """
  Returns a list of my feature metrics for TelemetryUI.
  """
  def metrics do
    [
      counter("my_feature.events", description: "My feature events"),
      last_value("my_feature.state", description: "My feature state")
    ]
  end
end
```

### 2. Add to main config:
```elixir
# In lib/sig/telemetry/config.ex

# Update collect_all_metrics/0:
defp collect_all_metrics do
  []
  |> add_vm_metrics()
  |> add_phoenix_metrics()
  |> add_database_metrics()
  |> add_liveview_metrics()
  |> add_blackboard_metrics()
  |> add_my_feature_metrics()  # Add this line
end

# Add the helper function:
defp add_my_feature_metrics(metrics) do
  metrics ++ Sig.Telemetry.MyFeature.metrics()
end
```

## 🌟 Professional Phoenix Metrics

The `phoenix.ex` module provides **enterprise-grade HTTP monitoring** with 30+ metrics covering:

### 📊 **7 Dashboard Categories:**
1. **HTTP Request Metrics** - Volume, performance, method/route analysis
2. **Endpoint Metrics** - Lifecycle and processing performance  
3. **Routing & Dispatch** - Route matching and pipeline performance
4. **Performance Metrics** - Slow request detection, response time analysis
5. **Error & Exception Tracking** - Complete error monitoring with status codes
6. **Security Metrics** - Attack detection, auth failures, suspicious patterns
7. **Connection & Transport** - WebSocket, Channel, real-time connections

### 🔧 **Professional Features:**
- **Smart Filtering**: Auto-excludes dev/health/internal routes
- **Performance Thresholds**: 1s/5s slow request detection
- **Security Monitoring**: Attack pattern detection (WordPress, admin scans)
- **Error Classification**: Automatic 4xx/5xx categorization
- **Histogram Optimization**: Web-optimized response time buckets

### 📈 **Dashboard Ready:**
See `phoenix-metrics-guide.md` for complete dashboard layout recommendations and `examples/custom_phoenix_metrics.ex` for API, e-commerce, and auth-specific extensions.

## Benefits

1. **Modularity**: Each domain has its own file and concerns
2. **Maintainability**: Easy to find and update specific metrics
3. **Extensibility**: Simple to add new metric groups
4. **Professional Grade**: Production-ready Phoenix monitoring out-of-the-box
5. **Separation of Concerns**: Configuration logic is separate from metric definitions
6. **Testability**: Each module can be tested independently
7. **Documentation**: Each module can have domain-specific documentation

## Available Metric Types

TelemetryUI supports these metric types:
- `counter/2` - Count events
- `sum/2` - Sum values  
- `last_value/2` - Track the most recent value
- `summary/2` - Calculate statistics (average, etc.)
- `distribution/2` - Build histograms

Each metric can have:
- `description` - Human readable description
- `tags` - Dimensions for grouping/filtering
- `keep` - Filter function to exclude certain events
- `ui_options` - Display options like units
- `event_name` - Custom event name (defaults to metric name)