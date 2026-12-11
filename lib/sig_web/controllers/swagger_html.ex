defmodule SigWeb.SwaggerHTML do
  @moduledoc """
  HTML views for Swagger UI interface.

  Renders a comprehensive API documentation interface with Swagger UI,
  providing interactive access to all system APIs.
  """

  use SigWeb, :html

  embed_templates "swagger_html/*"
end
