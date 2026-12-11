defmodule App.Web.Badge do
  @moduledoc false
  use Phoenix.Component
  def badge(assigns), do: ~H"<span>{@label}</span>"
end
