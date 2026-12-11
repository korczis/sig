defmodule SigWeb.LiveHelpers do
  @moduledoc """
  Helper functions for LiveView components and layouts.
  """

  def on_mount(:default, _params, _session, socket) do
    {:cont,
     socket
     |> Phoenix.Component.assign(:system_status, %{agents_count: 3})
     |> Phoenix.Component.assign(:current_user, %{name: "Developer"})}
  end
end
