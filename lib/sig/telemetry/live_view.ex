defmodule Sig.Telemetry.LiveView do
  @moduledoc """
  📱 **PHOENIX LIVEVIEW DASHBOARD PAGE**

  Complete Phoenix LiveView monitoring dashboard with real-time metrics:
  - LiveView lifecycle management
  - Real-time event processing
  - Render performance optimization
  - WebSocket connection monitoring
  - User interaction analysis
  - State management efficiency
  """

  import TelemetryUI.Metrics

  @doc """
  Returns complete LiveView dashboard metrics - designed as a full monitoring page.
  """
  def metrics do
    lifecycle_metrics() ++
      event_metrics() ++
      render_metrics() ++
      websocket_metrics() ++
      performance_metrics() ++
      user_interaction_metrics()
  end

  # LiveView lifecycle monitoring
  defp lifecycle_metrics do
    [
      # Mount operations
      counter("phoenix.live_view.mount.stop.duration",
        description: "LiveView Mounts",
        ui_options: [unit: " mounts"]
      ),
      sum("phoenix.live_view.mount.stop.duration",
        description: "Mounts Over Time",
        ui_options: [unit: " mounts/min"]
      ),
      summary("phoenix.live_view.mount.stop.duration",
        description: "Mount Duration",
        ui_options: [unit: "ms"]
      ),
      distribution("phoenix.live_view.mount.stop.duration",
        description: "Mount Duration Distribution",
        ui_options: [unit: "ms"],
        reporter_options: [buckets: [0, 10, 25, 50, 100, 250, 500, 1000]]
      ),

      # LiveView by module
      counter("phoenix.live_view.mount.stop.duration",
        description: "Mounts by LiveView",
        tags: [:view],
        ui_options: [unit: " mounts"]
      ),

      # Connection establishment
      counter("phoenix.live_view.connect.duration",
        description: "LiveView Connections",
        ui_options: [unit: " connections"]
      ),

      # Disconnection tracking
      counter("phoenix.live_view.disconnect.duration",
        description: "LiveView Disconnections",
        tags: [:reason],
        ui_options: [unit: " disconnections"]
      ),

      # Session duration
      summary("phoenix.live_view.session.duration",
        description: "Session Duration",
        ui_options: [unit: " minutes"]
      ),

      # Active LiveView count
      last_value("phoenix.live_view.active.count",
        description: "Active LiveViews"
      )
    ]
  end

  # Event handling metrics
  defp event_metrics do
    [
      # Event volume
      counter("phoenix.live_view.handle_event.stop.duration",
        description: "LiveView Events",
        ui_options: [unit: " events"]
      ),
      sum("phoenix.live_view.handle_event.stop.duration",
        description: "Events Over Time",
        ui_options: [unit: " events/min"]
      ),

      # Event performance
      summary("phoenix.live_view.handle_event.stop.duration",
        description: "Event Processing Time",
        ui_options: [unit: "ms"]
      ),
      distribution("phoenix.live_view.handle_event.stop.duration",
        description: "Event Duration Distribution",
        ui_options: [unit: "ms"],
        reporter_options: [buckets: [0, 1, 5, 10, 25, 50, 100, 250]]
      ),

      # Events by type
      counter("phoenix.live_view.handle_event.stop.duration",
        description: "Events by Type",
        tags: [:event],
        ui_options: [unit: " events"]
      ),

      # Events by LiveView
      counter("phoenix.live_view.handle_event.stop.duration",
        description: "Events by LiveView",
        tags: [:view],
        ui_options: [unit: " events"]
      ),

      # Form events
      counter("phoenix.live_view.handle_event.stop.duration",
        description: "Form Events",
        keep: &keep_form_events/1,
        ui_options: [unit: " events"]
      ),

      # Click events
      counter("phoenix.live_view.handle_event.stop.duration",
        description: "Click Events",
        keep: &keep_click_events/1,
        ui_options: [unit: " events"]
      ),

      # Navigation events
      counter("phoenix.live_view.handle_event.stop.duration",
        description: "Navigation Events",
        keep: &keep_navigation_events/1,
        ui_options: [unit: " events"]
      )
    ]
  end

  # Render performance metrics
  defp render_metrics do
    [
      # Render operations
      counter("phoenix.live_view.render.stop.duration",
        description: "LiveView Renders",
        ui_options: [unit: " renders"]
      ),
      sum("phoenix.live_view.render.stop.duration",
        description: "Renders Over Time",
        ui_options: [unit: " renders/min"]
      ),

      # Render performance
      summary("phoenix.live_view.render.stop.duration",
        description: "Render Duration",
        ui_options: [unit: "ms"]
      ),
      distribution("phoenix.live_view.render.stop.duration",
        description: "Render Duration Distribution",
        ui_options: [unit: "ms"],
        reporter_options: [buckets: [0, 1, 5, 10, 25, 50, 100, 250]]
      ),

      # Renders by LiveView
      counter("phoenix.live_view.render.stop.duration",
        description: "Renders by LiveView",
        tags: [:view],
        ui_options: [unit: " renders"]
      ),

      # Template size tracking
      summary("phoenix.live_view.render.template_size",
        description: "Template Size",
        ui_options: [unit: " KB"]
      ),

      # Diff size tracking
      summary("phoenix.live_view.render.diff_size",
        description: "Diff Size",
        ui_options: [unit: " bytes"]
      ),

      # Component renders
      counter("phoenix.live_view.component.render",
        description: "Component Renders",
        tags: [:component],
        ui_options: [unit: " renders"]
      ),

      # Slow renders
      counter("phoenix.live_view.render.slow",
        description: "Slow Renders (>50ms)",
        keep: &keep_slow_renders/1,
        ui_options: [unit: " renders"]
      )
    ]
  end

  # WebSocket and transport metrics
  defp websocket_metrics do
    [
      # WebSocket messages
      counter("phoenix.live_view.websocket.in",
        description: "WebSocket Messages In",
        ui_options: [unit: " messages"]
      ),
      counter("phoenix.live_view.websocket.out",
        description: "WebSocket Messages Out",
        ui_options: [unit: " messages"]
      ),

      # Message size
      summary("phoenix.live_view.websocket.message_size",
        description: "WebSocket Message Size",
        ui_options: [unit: " bytes"]
      ),

      # Connection quality
      summary("phoenix.live_view.websocket.latency",
        description: "WebSocket Latency",
        ui_options: [unit: "ms"]
      ),

      # Transport fallback
      counter("phoenix.live_view.transport.fallback",
        description: "Transport Fallbacks",
        tags: [:from_transport, :to_transport],
        ui_options: [unit: " fallbacks"]
      ),

      # Heartbeat metrics
      counter("phoenix.live_view.heartbeat.missed",
        description: "Missed Heartbeats",
        ui_options: [unit: " missed"]
      ),

      # Reconnection attempts
      counter("phoenix.live_view.reconnect.attempt",
        description: "Reconnection Attempts",
        ui_options: [unit: " attempts"]
      ),
      summary("phoenix.live_view.reconnect.duration",
        description: "Reconnection Duration",
        ui_options: [unit: "ms"]
      )
    ]
  end

  # Performance and optimization metrics
  defp performance_metrics do
    [
      # Memory usage tracking
      summary("phoenix.live_view.memory.usage",
        description: "LiveView Memory Usage",
        tags: [:view],
        ui_options: [unit: " KB"]
      ),

      # State size tracking
      summary("phoenix.live_view.state.size",
        description: "State Size",
        tags: [:view],
        ui_options: [unit: " KB"]
      ),

      # Assigns tracking
      summary("phoenix.live_view.assigns.count",
        description: "Assigns Count",
        tags: [:view]
      ),

      # Update frequency
      counter("phoenix.live_view.handle_info.stop.duration",
        description: "Info Messages",
        ui_options: [unit: " messages"]
      ),
      summary("phoenix.live_view.handle_info.stop.duration",
        description: "Info Processing Time",
        ui_options: [unit: "ms"]
      ),

      # Parameter handling
      counter("phoenix.live_view.handle_params.stop.duration",
        description: "Parameter Updates",
        ui_options: [unit: " updates"]
      ),
      summary("phoenix.live_view.handle_params.stop.duration",
        description: "Parameter Processing Time",
        ui_options: [unit: "ms"]
      ),

      # Hook performance
      counter("phoenix.live_view.hook.execute",
        description: "Hook Executions",
        tags: [:hook_name],
        ui_options: [unit: " executions"]
      ),
      summary("phoenix.live_view.hook.duration",
        description: "Hook Duration",
        tags: [:hook_name],
        ui_options: [unit: "ms"]
      ),

      # Error tracking
      counter("phoenix.live_view.error.count",
        description: "LiveView Errors",
        tags: [:error_type, :view],
        ui_options: [unit: " errors"]
      )
    ]
  end

  # User interaction analysis
  defp user_interaction_metrics do
    [
      # User engagement
      summary("phoenix.live_view.user.session_length",
        description: "User Session Length",
        ui_options: [unit: " minutes"]
      ),
      summary("phoenix.live_view.user.interactions_per_session",
        description: "Interactions per Session"
      ),

      # Page interactions
      counter("phoenix.live_view.page.view",
        description: "Page Views",
        tags: [:page],
        ui_options: [unit: " views"]
      ),
      summary("phoenix.live_view.page.time_on_page",
        description: "Time on Page",
        tags: [:page],
        ui_options: [unit: " seconds"]
      ),

      # User actions
      counter("phoenix.live_view.user.action",
        description: "User Actions",
        tags: [:action_type],
        ui_options: [unit: " actions"]
      ),

      # Navigation patterns
      counter("phoenix.live_view.navigation.pattern",
        description: "Navigation Patterns",
        tags: [:from_page, :to_page],
        ui_options: [unit: " navigations"]
      ),

      # Device/browser tracking
      counter("phoenix.live_view.client.info",
        description: "Client Types",
        tags: [:browser, :device_type],
        ui_options: [unit: " clients"]
      ),

      # Performance by client
      summary("phoenix.live_view.client.performance",
        description: "Performance by Client",
        tags: [:browser],
        ui_options: [unit: "ms"]
      ),

      # Feature usage
      counter("phoenix.live_view.feature.usage",
        description: "Feature Usage",
        tags: [:feature_name],
        ui_options: [unit: " uses"]
      ),

      # Real-time activity
      last_value("phoenix.live_view.concurrent.users",
        description: "Concurrent Users"
      )
    ]
  end

  # Filter functions for event analysis

  # Form-related events
  defp keep_form_events(metadata) do
    event = String.downcase(metadata[:event] || "")
    String.contains?(event, ["submit", "change", "input", "form"])
  end

  # Click/button events
  defp keep_click_events(metadata) do
    event = String.downcase(metadata[:event] || "")
    String.contains?(event, ["click", "button", "select"])
  end

  # Navigation events
  defp keep_navigation_events(metadata) do
    event = String.downcase(metadata[:event] || "")
    String.contains?(event, ["navigate", "redirect", "patch", "push"])
  end

  # Slow renders (>50ms)
  defp keep_slow_renders(metadata) do
    # 50ms in microseconds
    (metadata[:duration] || 0) > 50_000
  end
end
