defmodule Sig.Telemetry.Examples.CustomPhoenixMetrics do
  @moduledoc """
  Examples of custom Phoenix metrics that can be added to extend the professional dashboard.

  These examples show how to create specialized metrics for specific business needs,
  API monitoring, and advanced performance tracking.
  """

  import TelemetryUI.Metrics

  @doc """
  Example: API-specific metrics for REST API monitoring.
  """
  def api_metrics do
    [
      # API version usage tracking
      counter("phoenix.router_dispatch.stop.duration",
        description: "API Requests by Version",
        tags: [:api_version],
        keep: &keep_api_routes/1,
        ui_options: [unit: " requests"]
      ),

      # API response size tracking
      summary("phoenix.router_dispatch.stop.duration",
        description: "API Response Size",
        tags: [:route],
        keep: &keep_api_routes/1,
        ui_options: [unit: " bytes"]
      ),

      # API rate limiting by client
      counter("phoenix.router_dispatch.stop.duration",
        description: "API Requests by Client",
        tags: [:client_id],
        keep: &keep_authenticated_api_routes/1,
        ui_options: [unit: " requests"]
      ),

      # API endpoint popularity
      counter("phoenix.router_dispatch.stop.duration",
        description: "Top API Endpoints",
        tags: [:route],
        keep: &keep_api_routes/1,
        ui_options: [unit: " calls"]
      )
    ]
  end

  @doc """
  Example: E-commerce specific metrics for online stores.
  """
  def ecommerce_metrics do
    [
      # Shopping cart operations
      counter("phoenix.router_dispatch.stop.duration",
        description: "Cart Operations",
        # add, remove, update, checkout
        tags: [:action],
        keep: &keep_cart_routes/1,
        ui_options: [unit: " operations"]
      ),

      # Product view tracking
      counter("phoenix.router_dispatch.stop.duration",
        description: "Product Views",
        tags: [:product_category],
        keep: &keep_product_routes/1,
        ui_options: [unit: " views"]
      ),

      # Payment processing metrics
      counter("phoenix.router_dispatch.stop.duration",
        description: "Payment Attempts",
        tags: [:payment_method, :status],
        keep: &keep_payment_routes/1,
        ui_options: [unit: " attempts"]
      ),

      # Search functionality
      counter("phoenix.router_dispatch.stop.duration",
        description: "Product Searches",
        # category, full_text, filters
        tags: [:search_type],
        keep: &keep_search_routes/1,
        ui_options: [unit: " searches"]
      )
    ]
  end

  @doc """
  Example: User authentication and session metrics.
  """
  def auth_metrics do
    [
      # Login attempts by method
      counter("phoenix.router_dispatch.stop.duration",
        description: "Login Attempts by Method",
        # email, oauth, sso
        tags: [:auth_method],
        keep: &keep_auth_routes/1,
        ui_options: [unit: " attempts"]
      ),

      # Session duration tracking
      summary("phoenix.router_dispatch.stop.duration",
        description: "User Session Duration",
        keep: &keep_logout_routes/1,
        ui_options: [unit: " minutes"]
      ),

      # Password reset requests
      counter("phoenix.router_dispatch.stop.duration",
        description: "Password Reset Requests",
        keep: &keep_password_reset_routes/1,
        ui_options: [unit: " requests"]
      ),

      # Multi-factor authentication
      counter("phoenix.router_dispatch.stop.duration",
        description: "MFA Challenges",
        tags: [:mfa_method, :result],
        keep: &keep_mfa_routes/1,
        ui_options: [unit: " challenges"]
      )
    ]
  end

  @doc """
  Example: Admin and dashboard metrics for internal tools.
  """
  def admin_metrics do
    [
      # Admin action tracking
      counter("phoenix.router_dispatch.stop.duration",
        description: "Admin Actions",
        tags: [:admin_action, :admin_user],
        keep: &keep_admin_routes/1,
        ui_options: [unit: " actions"]
      ),

      # Report generation metrics
      summary("phoenix.router_dispatch.stop.duration",
        description: "Report Generation Time",
        tags: [:report_type],
        keep: &keep_report_routes/1,
        ui_options: [unit: "ms"]
      ),

      # Bulk operations
      counter("phoenix.router_dispatch.stop.duration",
        description: "Bulk Operations",
        tags: [:operation_type, :record_count_range],
        keep: &keep_bulk_routes/1,
        ui_options: [unit: " operations"]
      )
    ]
  end

  @doc """
  Example: File upload and media metrics.
  """
  def media_metrics do
    [
      # File upload tracking
      counter("phoenix.router_dispatch.stop.duration",
        description: "File Uploads",
        tags: [:file_type, :size_range],
        keep: &keep_upload_routes/1,
        ui_options: [unit: " uploads"]
      ),

      # Media processing time
      summary("phoenix.router_dispatch.stop.duration",
        description: "Media Processing Duration",
        tags: [:media_type, :operation],
        keep: &keep_media_processing_routes/1,
        ui_options: [unit: "ms"]
      ),

      # Storage utilization
      last_value("phoenix.router_dispatch.stop.duration",
        description: "Storage Usage",
        tags: [:storage_type],
        ui_options: [unit: " GB"]
      )
    ]
  end

  # Filter functions for custom metrics

  # API routes (typically /api/v1/*, /api/v2/*)
  defp keep_api_routes(metadata) do
    route = metadata[:route] || ""
    String.starts_with?(route, "/api/")
  end

  # Authenticated API routes (with client_id or auth token)
  defp keep_authenticated_api_routes(metadata) do
    keep_api_routes(metadata) and
      (Map.has_key?(metadata, :client_id) or Map.has_key?(metadata, :user_id))
  end

  # Shopping cart routes
  defp keep_cart_routes(metadata) do
    route = metadata[:route] || ""
    String.contains?(route, ["/cart", "/basket", "/shopping"])
  end

  # Product-related routes
  defp keep_product_routes(metadata) do
    route = metadata[:route] || ""
    String.contains?(route, ["/product", "/item", "/catalog"])
  end

  # Payment processing routes
  defp keep_payment_routes(metadata) do
    route = metadata[:route] || ""
    String.contains?(route, ["/payment", "/checkout", "/billing"])
  end

  # Search routes
  defp keep_search_routes(metadata) do
    route = metadata[:route] || ""
    String.contains?(route, ["/search", "/find", "/query"])
  end

  # Authentication routes
  defp keep_auth_routes(metadata) do
    route = metadata[:route] || ""
    String.contains?(route, ["/login", "/signin", "/authenticate"])
  end

  # Logout routes
  defp keep_logout_routes(metadata) do
    route = metadata[:route] || ""
    String.contains?(route, ["/logout", "/signout"])
  end

  # Password reset routes
  defp keep_password_reset_routes(metadata) do
    route = metadata[:route] || ""
    String.contains?(route, ["/password", "/reset", "/forgot"])
  end

  # Multi-factor authentication routes
  defp keep_mfa_routes(metadata) do
    route = metadata[:route] || ""
    String.contains?(route, ["/mfa", "/2fa", "/totp", "/sms_verification"])
  end

  # Admin routes
  defp keep_admin_routes(metadata) do
    route = metadata[:route] || ""
    String.starts_with?(route, "/admin/") or String.starts_with?(route, "/dashboard/")
  end

  # Report generation routes
  defp keep_report_routes(metadata) do
    route = metadata[:route] || ""
    String.contains?(route, ["/report", "/export", "/analytics"])
  end

  # Bulk operation routes
  defp keep_bulk_routes(metadata) do
    route = metadata[:route] || ""
    String.contains?(route, ["/bulk", "/batch", "/mass_"])
  end

  # File upload routes
  defp keep_upload_routes(metadata) do
    route = metadata[:route] || ""
    String.contains?(route, ["/upload", "/file", "/media"])
  end

  # Media processing routes
  defp keep_media_processing_routes(metadata) do
    route = metadata[:route] || ""
    String.contains?(route, ["/process", "/convert", "/resize", "/thumbnail"])
  end
end

# Example usage in main config:
#
# In lib/sig/telemetry/config.ex, you could add:
#
# defp collect_all_metrics do
#   []
#   |> add_vm_metrics()
#   |> add_phoenix_metrics()
#   |> add_database_metrics()
#   |> add_liveview_metrics()
#   |> add_blackboard_metrics()
#   |> add_custom_api_metrics()        # Add this
#   |> add_custom_ecommerce_metrics()  # Add this
# end
#
# defp add_custom_api_metrics(metrics) do
#   metrics ++ Sig.Telemetry.Examples.CustomPhoenixMetrics.api_metrics()
# end
#
# defp add_custom_ecommerce_metrics(metrics) do
#   metrics ++ Sig.Telemetry.Examples.CustomPhoenixMetrics.ecommerce_metrics()
# end
