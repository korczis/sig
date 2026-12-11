defmodule App.Web.Router do
  @moduledoc false
  use Phoenix.Router

  scope "/", App.Web do
    live "/", PageLive, :index
  end
end
