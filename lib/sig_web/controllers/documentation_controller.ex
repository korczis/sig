defmodule SigWeb.DocumentationController do
  @moduledoc """
  Serves the project's Markdown documents and ADRs under `/docs` (ADR-0052).

  The files are read from the documentation root (`documentation_root/0`), with the
  repository's layout (`README.md`, `docs/adrs/*.md`): in a release, the application's
  `priv/documentation`, which the image fills from `sources/0` before it compiles; in
  development and test, the checkout itself (`config :sig, :documentation_root`).
  """

  use SigWeb, :controller
  require Logger

  # The documents served at /docs/<name>, and the ADR directory served at /docs/adrs
  @documents ["README.md", "MVP.md", "AGENTS.md", "CLAUDE.md"]
  @adr_dir "docs/adrs"

  @doc """
  The repository paths this controller serves; the release image copies each of them to
  the same path under `priv/documentation`.
  """
  def sources, do: @documents ++ [@adr_dir]

  @doc """
  Where the served files are read from: `config :sig, :documentation_root` when set,
  otherwise the application's `priv/documentation`.
  """
  def documentation_root do
    Application.get_env(:sig, :documentation_root) || release_root()
  end

  @doc "The documentation root of a release: the application's `priv/documentation`."
  def release_root, do: Application.app_dir(:sig, "priv/documentation")

  def docs_index(conn, _params) do
    docs_content = """
    # Sig Project Documentation

    This is the production documentation server implementing ADR-0052.

    ## Available Documentation

    - [README](/docs/readme) - Project overview and setup
    - [MVP Status](/docs/mvp) - Current MVP status and priorities
    - [Agent Guidelines](/docs/agents) - Complete agent behavioral standards
    - [Claude Instructions](/docs/claude) - Claude Code specific instructions
    - [Architecture Decision Records](/docs/adrs) - All ADRs

    ## API Documentation

    - [OpenAPI Specification](/api/openapi.json) - Complete API specification
    - [Swagger UI](/api/swagger) - Interactive API documentation

    ## Live Applications

    - [Labs](/labs) - Interactive AI demonstrations
    - [OSINT](/osint) - Intelligence gathering interface
    - [Blackboard](/blackboard) - Real-time collaboration system
    - [Ideas](/ideas) - Idea management and development
    - [Garden](/garden) - Knowledge garden and exploration

    ---
    *Documentation served from production static assets*
    """

    conn
    |> put_resp_content_type("text/html")
    |> html(render_markdown_as_html(docs_content, "Sig Documentation"))
  end

  def readme(conn, _params) do
    serve_static_file(conn, "README.md", "README - Sig Project")
  end

  def mvp(conn, _params) do
    serve_static_file(conn, "MVP.md", "MVP Status")
  end

  def agents(conn, _params) do
    serve_static_file(conn, "AGENTS.md", "Agent Guidelines")
  end

  def claude(conn, _params) do
    serve_static_file(conn, "CLAUDE.md", "Claude Instructions")
  end

  def adrs_index(conn, _params) do
    adr_dir = Path.join(documentation_root(), @adr_dir)

    case File.ls(adr_dir) do
      {:ok, files} ->
        adr_files =
          files
          |> Enum.filter(&String.ends_with?(&1, ".md"))
          |> Enum.sort()

        content = render_adr_index(adr_files)

        conn
        |> put_resp_content_type("text/html")
        |> html(render_markdown_as_html(content, "Architecture Decision Records"))

      {:error, _} ->
        conn
        |> put_status(:not_found)
        |> html(
          render_markdown_as_html(
            "# ADRs Not Found\n\nADR directory not available.",
            "ADRs Not Found"
          )
        )
    end
  end

  def adr_file(conn, %{"adr_file" => filename}) do
    # Sanitize filename to prevent directory traversal
    safe_filename = Path.basename(filename)

    safe_filename =
      if String.ends_with?(safe_filename, ".md"), do: safe_filename, else: safe_filename <> ".md"

    serve_static_file(conn, Path.join(@adr_dir, safe_filename), "ADR: #{safe_filename}")
  end

  # Private helper functions

  defp serve_static_file(conn, relative_path, title) do
    file_path = Path.join(documentation_root(), relative_path)

    case File.read(file_path) do
      # Every served path is a Markdown document (adr_file/2 appends .md)
      {:ok, content} ->
        conn
        |> put_resp_content_type("text/html")
        |> html(render_markdown_as_html(content, title))

      {:error, reason} ->
        Logger.warning("Failed to read static file #{file_path}: #{inspect(reason)}")

        conn
        |> put_status(:not_found)
        |> html(
          render_markdown_as_html(
            "# File Not Found\n\nRequested file is not available.",
            "Not Found"
          )
        )
    end
  end

  defp render_markdown_as_html(markdown_content, title) do
    # Simple HTML rendering since we don't have markdown parser in prod
    escaped_content =
      markdown_content
      |> html_escape()
      |> String.replace("\n", "<br>\n")

    """
    <!DOCTYPE html>
    <html lang="en">
    <head>
        <meta charset="UTF-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <title>#{html_escape(title)} - Sig Project</title>
        <style>
            body {
                font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif;
                max-width: 800px;
                margin: 2rem auto;
                padding: 1rem;
                line-height: 1.6;
                color: #333;
            }
            pre {
                background: #f5f5f5;
                padding: 1rem;
                border-radius: 4px;
                overflow-x: auto;
            }
            h1, h2, h3 { color: #2c3e50; }
            a { color: #3498db; text-decoration: none; }
            a:hover { text-decoration: underline; }
            .back-nav {
                margin-bottom: 2rem;
                padding-bottom: 1rem;
                border-bottom: 1px solid #eee;
            }
        </style>
    </head>
    <body>
        <div class="back-nav">
            <a href="/docs">← Back to Documentation Index</a>
        </div>
        <pre style="white-space: pre-wrap;">#{escaped_content}</pre>
    </body>
    </html>
    """
  end

  defp render_adr_index(adr_files) do
    adr_links =
      adr_files
      |> Enum.map(fn file ->
        "- [#{file}](/docs/adrs/#{URI.encode(file)})"
      end)
      |> Enum.join("\n")

    """
    # Architecture Decision Records

    ## Available ADRs

    #{adr_links}

    ---
    *ADRs served from production static assets*
    """
  end

  defp html_escape(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
    |> String.replace("'", "&#39;")
  end
end
