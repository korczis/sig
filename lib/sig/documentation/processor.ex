defmodule Sig.Documentation.Processor do
  @moduledoc """
  Document processing module for ADRs, IDEAs, and other markdown documents.

  This module provides unified processing for documentation with TOML frontmatter,
  MDEx-based markdown rendering, metadata extraction, and cross-reference resolution.

  ## Features

  - TOML frontmatter parsing with fallback to YAML
  - GitHub-flavoured markdown rendering using MDEx (raw HTML and unsafe links are dropped)
  - Metadata extraction and validation
  - Cross-reference resolution
  - Document discovery and processing

  ## Example Usage

      iex> Sig.Documentation.Processor.process_file("docs/adrs/adr-0001.md")
      {:ok, %{
        id: "adr-0001",
        metadata: %{title: "Example ADR", status: "accepted"},
        content: "<h1>Example ADR</h1>...",
        raw_content: "# Example ADR...",
        file_path: "docs/adrs/adr-0001.md"
      }}

  """

  require Logger

  @type document_metadata :: %{
          optional(:title) => String.t(),
          optional(:date) => String.t(),
          optional(:status) => String.t(),
          optional(:author) => String.t() | [String.t()],
          optional(:tags) => [String.t()],
          optional(:related) => [String.t()],
          optional(:category) => String.t(),
          optional(:priority) => String.t(),
          optional(:context) => String.t()
        }

  @type document :: %{
          id: String.t(),
          file_path: String.t(),
          metadata: document_metadata(),
          content: String.t(),
          raw_content: String.t(),
          summary: String.t(),
          title: String.t(),
          status: String.t(),
          date: String.t() | nil,
          author: String.t(),
          tags: [String.t()],
          related: [String.t()]
        }

  @doc """
  Processes a markdown file with frontmatter into a structured document.

  ## Parameters

  - `file_path`: Path to the markdown file to process

  ## Returns

  - `{:ok, document}` - Successfully processed document
  - `{:error, reason}` - Processing failed with reason

  ## Examples

      iex> Sig.Documentation.Processor.process_file("docs/adrs/adr-0001.md")
      {:ok, %{id: "adr-0001", ...}}

      iex> Sig.Documentation.Processor.process_file("nonexistent.md")
      {:error, :file_not_found}

  """
  @spec process_file(String.t()) :: {:ok, document()} | {:error, atom() | String.t()}
  def process_file(file_path) do
    with {:ok, content} <- File.read(file_path),
         {:ok, document} <- process_content(content, file_path) do
      {:ok, document}
    else
      {:error, :enoent} ->
        {:error, :file_not_found}

      {:error, reason} ->
        Logger.warning("Failed to process document #{file_path}: #{inspect(reason)}")
        {:error, reason}
    end
  end

  @doc """
  Processes markdown content with frontmatter into a structured document.

  ## Parameters

  - `content`: Raw markdown content with frontmatter
  - `file_path`: Path to the original file (for metadata)

  ## Returns

  - `{:ok, document}` - Successfully processed document
  - `{:error, reason}` - Processing failed with reason

  """
  @spec process_content(String.t(), String.t()) :: {:ok, document()} | {:error, String.t()}
  def process_content(content, file_path) do
    try do
      {metadata, body} = parse_frontmatter(content)
      id = extract_id_from_path(file_path)
      rendered_content = render_markdown(body)
      title = metadata["title"] || extract_title_from_content(body)
      summary = extract_summary(body)

      document = %{
        id: id,
        file_path: file_path,
        metadata: metadata,
        content: rendered_content,
        raw_content: content,
        summary: summary,
        title: title,
        status: metadata["status"] || "draft",
        date: metadata["date"],
        author: normalize_author(metadata["author"] || metadata["authors"] || "unknown"),
        tags: normalize_list(metadata["tags"] || []),
        related: normalize_list(metadata["related"] || []),
        context: metadata["context"] || "General"
      }

      {:ok, document}
    rescue
      exception ->
        {:error, "Processing failed: #{Exception.message(exception)}"}
    end
  end

  @doc """
  Renders markdown content to HTML using MDEx (GitHub-flavoured, safe by default).

  ## Parameters

  - `content`: Markdown content to render
  - `opts`: Optional `MDEx.to_html/2` options, merged over the defaults

  ## Returns

  - HTML string

  ## Examples

      iex> Sig.Documentation.Processor.render_markdown("# Hello World")
      "<h1>Hello World</h1>"

  """
  @spec render_markdown(String.t(), keyword()) :: String.t()
  def render_markdown(content, opts \\ []) do
    mdex_opts =
      Keyword.merge(
        [
          # GitHub-flavoured markdown: tables, task lists, strikethrough, autolinks
          extension: [table: true, tasklist: true, strikethrough: true, autolink: true],
          # Soft line breaks become <br>; raw HTML and javascript: links are dropped
          render: [hardbreaks: true, unsafe: false]
        ],
        opts
      )

    # Raises only on a NIF failure or invalid options; process_content/2 rescues both
    MDEx.to_html!(content, mdex_opts)
  end

  @doc """
  Discovers and loads all documents matching a pattern.

  ## Parameters

  - `pattern`: File glob pattern to match documents
  - `opts`: Processing options

  ## Returns

  - List of successfully processed documents

  ## Examples

      iex> Sig.Documentation.Processor.load_documents("docs/adrs/adr-*.md")
      [%{id: "adr-0001", ...}, %{id: "adr-0002", ...}]

  """
  @spec load_documents(String.t(), keyword()) :: [document()]
  def load_documents(pattern, opts \\ []) do
    limit = Keyword.get(opts, :limit)

    pattern
    |> Path.wildcard()
    |> maybe_limit(limit)
    |> Enum.map(&process_file/1)
    |> Enum.reduce([], fn
      {:ok, document}, acc -> [document | acc]
      {:error, _reason}, acc -> acc
    end)
    |> Enum.sort_by(
      fn doc ->
        case Date.from_iso8601(doc.date || "1900-01-01") do
          {:ok, date} -> date
          {:error, _} -> ~D[1900-01-01]
        end
      end,
      {:desc, Date}
    )
  end

  # Private functions

  defp parse_frontmatter(content) do
    case parse_toml_frontmatter(content) do
      {%{}, ^content} ->
        # Fallback to YAML if no TOML found
        parse_yaml_frontmatter(content)

      {metadata, body} ->
        {metadata, body}
    end
  end

  defp parse_toml_frontmatter(content) do
    case Regex.run(~r/^\+\+\+\n(.*?)\n\+\+\+\n(.*)$/s, content) do
      [_, toml_content, body] ->
        case Toml.decode(toml_content) do
          {:ok, metadata} ->
            {metadata, String.trim(body)}

          {:error, _reason} ->
            Logger.debug("Failed to parse TOML frontmatter, content: #{toml_content}")
            {%{}, content}
        end

      _ ->
        {%{}, content}
    end
  end

  defp parse_yaml_frontmatter(content) do
    case Regex.run(~r/^---\n(.*?)\n---\n(.*)$/s, content) do
      [_, yaml_content, body] ->
        metadata = parse_yaml_metadata(yaml_content)
        {metadata, String.trim(body)}

      _ ->
        {%{}, content}
    end
  end

  defp parse_yaml_metadata(yaml_content) do
    yaml_content
    |> String.split("\n")
    |> Enum.reduce(%{}, fn line, acc ->
      case String.split(line, ":", parts: 2) do
        [key, value] ->
          key = String.trim(key)
          value = String.trim(value) |> parse_yaml_value()
          Map.put(acc, key, value)

        _ ->
          acc
      end
    end)
  end

  defp parse_yaml_value(value) do
    cond do
      # Handle arrays [item1, item2]
      Regex.match?(~r/^\[.*\]$/, value) ->
        value
        |> String.trim_leading("[")
        |> String.trim_trailing("]")
        |> String.split(",")
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == ""))

      # Handle quoted strings
      Regex.match?(~r/^".*"$/, value) ->
        String.trim(value, "\"")

      # Handle dates
      Regex.match?(~r/^\d{4}-\d{2}-\d{2}$/, value) ->
        value

      # Plain values
      true ->
        value
    end
  end

  defp extract_id_from_path(file_path) do
    file_path
    |> Path.basename(".md")
  end

  defp extract_title_from_content(content) do
    case Regex.run(~r/^#\s+(.+)$/m, content) do
      [_, title] -> String.trim(title)
      _ -> "Untitled Document"
    end
  end

  defp extract_summary(content) do
    content
    |> String.split("\n\n")
    |> List.first()
    |> case do
      nil ->
        ""

      text ->
        text
        # Remove headers
        |> String.replace(~r/^#+\s*/, "")
        |> String.slice(0, 150)
        |> String.trim()
    end
  end

  defp normalize_author(authors) when is_list(authors) do
    Enum.join(authors, ", ")
  end

  defp normalize_author(author) when is_binary(author) do
    author
  end

  defp normalize_author(_), do: "unknown"

  defp normalize_list(list) when is_list(list), do: list
  defp normalize_list(_), do: []

  defp maybe_limit(list, nil), do: list
  defp maybe_limit(list, limit) when is_integer(limit), do: Enum.take(list, limit)
end
