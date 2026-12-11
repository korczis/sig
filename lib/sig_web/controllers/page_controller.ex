defmodule SigWeb.PageController do
  @moduledoc """
  Controller for handling the main application pages.

  This controller serves the main entry points of the application,
  including the home page and other static content pages.

  ## Actions

  - `home/2` - Renders the main landing page

  ## Usage

  Routes are defined in the router and typically accessed via:

      get "/", PageController, :home

  The controller uses the standard Phoenix controller pattern with
  render/2 to display templates defined in PageHTML.
  """

  use SigWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
