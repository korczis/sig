defmodule SigWeb.SwaggerController do
  @moduledoc """
  Swagger UI Controller for API Documentation.

  Provides a comprehensive interface for exploring all API endpoints,
  including OSINT, blackboard, search, monetization, and system APIs.
  """

  use SigWeb, :controller

  def index(conn, _params) do
    conn
    |> put_layout(html: {SigWeb.Layouts, :root})
    |> render(:index)
  end
end
