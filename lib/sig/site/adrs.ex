defmodule Sig.Site.Adrs do
  @moduledoc """
  The architecture decisions of both collections, for the static site: the Phoenix-era ADRs
  in `docs/adrs` (`adr-NNNN-slug.md`; the template `adr-0000.md` has no slug and is left out)
  and the Majordomus-layer ADRs in `.ai/repo/adrs` (`NNNN-slug.md`).

  Each is rendered with MDEx. A relative link to another ADR points to its page; any other
  relative link points to the file on GitHub at the built revision, so no link leads to a
  path the site does not serve.
  """

  @type t :: %{
          slug: String.t(),
          number: String.t(),
          title: String.t(),
          status: String.t(),
          collection: String.t(),
          source: String.t(),
          markdown: String.t()
        }

  defp collections do
    [
      {"docs/adrs", ~r/\Aadr-(\d{4})-[a-z0-9].*\.md\z/, ""},
      {".ai/repo/adrs", ~r/\A(\d{4})-[a-z0-9].*\.md\z/, "ai-"}
    ]
  end

  @doc "Every ADR under `root`, in collection order, then by file name."
  @spec discover(Path.t()) :: [t()]
  def discover(root) do
    for {dir, pattern, prefix} <- collections(),
        file <- root |> Path.join(dir) |> File.ls!() |> Enum.sort(),
        [_, number] <- [Regex.run(pattern, file)] do
      text = File.read!(Path.join([root, dir, file]))
      body = strip_frontmatter(text)

      %{
        slug: prefix <> Path.rootname(file),
        number: number,
        title: title(body, file),
        status: status(text),
        collection: dir,
        source: Path.join(dir, file),
        markdown: body
      }
    end
  end

  defp strip_frontmatter(text) do
    Regex.replace(~r/\A(?:---\n.*?\n---|\+\+\+\n.*?\n\+\+\+)\n/s, text, "")
  end

  defp title(body, file) do
    case Regex.run(~r/^#\s+(.+)$/m, body) do
      [_, title] -> String.trim(title)
      nil -> file
    end
  end

  # front matter `status:`, `**Status:** X`, `Status: X`, or the paragraph under `## Status`
  defp status(text) do
    patterns = [
      ~r/^status:\s*["']?([^"'\n]+)/m,
      ~r/^\*\*Status:?\*\*:?\s*([^\n]+)/m,
      ~r/^Status:\s*([^\n]+)/m,
      ~r/^##\s+Status\s*\n+\s*([^\n]+)/m
    ]

    Enum.find_value(patterns, "unknown", fn pattern ->
      case Regex.run(pattern, text) do
        [_, status] -> status |> String.replace(~r/[*_`]/, "") |> String.trim()
        nil -> nil
      end
    end)
  end

  @doc """
  The ADR's body as HTML. `others` are all ADRs (for links between them), `blob` the base URL
  of a file on GitHub at the built revision (`<repo>/blob/<sha>`).
  """
  @spec render(t(), [t()], String.t()) :: String.t()
  def render(adr, others, blob) do
    pages = Map.new(others, &{&1.source, &1.slug <> ".html"})

    adr.markdown
    |> MDEx.to_html!(
      extension: [
        table: true,
        tasklist: true,
        strikethrough: true,
        autolink: true,
        header_id_prefix: ""
      ],
      render: [unsafe: false]
    )
    |> then(
      &Regex.replace(~r/(href|src)="([^"#:]+)(#[^"]*)?"/, &1, fn _, attr, path, fragment ->
        ~s(#{attr}="#{target(path, adr, pages, blob)}#{fragment}")
      end)
    )
  end

  # a relative link, resolved against the ADR's directory
  defp target(path, adr, pages, blob) do
    file = adr.source |> Path.dirname() |> Path.join(URI.decode(path)) |> Path.expand("/")
    file = String.trim_leading(file, "/")
    Map.get(pages, file, "#{blob}/#{URI.encode(file)}")
  end
end
