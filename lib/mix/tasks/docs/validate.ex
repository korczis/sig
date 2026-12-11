defmodule Mix.Tasks.Docs.Validate do
  @moduledoc """
  Checks that every relative link in the repository's Markdown resolves.

  A relative link is a Markdown link (`[text](target)`, an image, or a reference definition
  `[id]: target`) whose target has no URL scheme and does not start with `#`. Its target,
  without `#fragment` or `?query`, must name a file or directory inside the repository, every
  segment in exactly the case of the entry it names (a case-insensitive file system, the macOS
  default, would otherwise accept a link that every Linux checkout breaks), and is read
  relative to the linking file, or to the repository root when it starts with `/`. Links in
  fenced code blocks and in inline code are examples, not links, and are skipped.

  The check reports:

    * `broken`: the target does not exist, or lies outside the repository
    * `ignored`: the target exists but git ignores it, so it is missing from every clone and
      from CI; a warning, and an error with `--strict`

  External links are not fetched, and ADR structure is `mix adr.validate`'s job.

  ## Usage

      mix docs.validate [links] [--strict] [--staged-only] [--format FORMAT] [--output FILE]

  ## Options

    * `--strict` - fail on warnings too
    * `--staged-only` - read only the Markdown files staged in git (the pre-commit mode)
    * `--format FORMAT` - `text` (the default), `json` or `junit`
    * `--output FILE` - write the json or junit report to FILE instead of printing it
    * `--verbose` - also print the number of links read in each top-level directory
    * `--quick` and `--ci` - accepted for the `mix docs.quick` and `mix docs.ci` aliases; the
      check is a local read with no network, so there is no slower mode to skip
    * `links` - accepted for `mix docs.validate links`, since every check is a link check

  Without `--staged-only`, every Markdown file git knows (tracked, or untracked and not ignored)
  is read; outside a git repository, every `*.md` under the current directory except `deps/`,
  `_build/` and `node_modules/`. A symlinked file is read where it points, not at the link.
  `garden/` is skipped: it holds read-only legacy clones kept for study (ADR-0008), whose links
  point into trees this repository does not carry. The task exits non-zero when it finds an
  error.
  """

  use Mix.Task

  @shortdoc "Checks that every relative link in the Markdown resolves"

  @switches [
    strict: :boolean,
    quick: :boolean,
    ci: :boolean,
    staged_only: :boolean,
    links: :boolean,
    format: :string,
    output: :string,
    verbose: :boolean,
    help: :boolean
  ]

  @aliases [s: :strict, q: :quick, f: :format, o: :output, v: :verbose, h: :help]

  @formats ~w(text json junit)

  # `](target` after any link text, nested image links included; `<target>` allowed
  @inline_link ~r/\]\(\s*(<[^>]*>|[^)\s]*)/
  @reference_definition ~r/^\s{0,3}\[[^\]]+\]:\s*(<[^>]*>|\S+)/
  @scheme ~r/^[a-zA-Z][a-zA-Z0-9+.-]*:/
  @fence ~r/^\s{0,3}(`{3,}|~{3,})/
  @code_span ~r/(`+)(?:(?!\1).)+?\1/

  # Paths per `git check-ignore` call, well under the argument length limit
  @check_ignore_chunk 500

  @type link :: {Path.t(), pos_integer(), String.t()}
  @type issue :: %{
          kind: :broken | :ignored,
          file: Path.t(),
          line: pos_integer(),
          target: String.t()
        }

  @impl Mix.Task
  def run(args) do
    {opts, rest} = OptionParser.parse!(args, strict: @switches, aliases: @aliases)
    format = opts[:format] || "text"

    cond do
      opts[:help] ->
        Mix.shell().info(@moduledoc)

      rest not in [[], ["links"]] ->
        Mix.raise("docs.validate: unexpected arguments #{inspect(rest)}")

      format not in @formats ->
        Mix.raise("docs.validate: --format must be one of #{Enum.join(@formats, ", ")}")

      true ->
        validate(opts, format)
    end
  end

  defp validate(opts, format) do
    files = files(opts[:staged_only] || false)
    links = Enum.flat_map(files, &links/1)
    issues = check(links)
    {errors, _warnings} = Enum.split_with(issues, &(&1.kind == :broken or opts[:strict]))

    summary =
      "#{length(files)} files, #{length(links)} relative links: " <>
        "#{count(issues, :broken)} broken, #{count(issues, :ignored)} into git-ignored paths"

    report(format, opts, %{files: files, links: links, issues: issues, summary: summary})

    if errors != [], do: Mix.raise("docs.validate: " <> summary)
    :ok
  end

  defp count(issues, kind), do: Enum.count(issues, &(&1.kind == kind))

  @doc """
  The relative links of a Markdown file, as `{file, line, target}` in reading order.
  """
  @spec links(Path.t()) :: [link()]
  def links(file) do
    file
    |> File.read!()
    |> String.split("\n")
    |> Enum.with_index(1)
    |> Enum.reduce({[], nil}, fn {line, number}, {acc, fence} ->
      case {fence, Regex.run(@fence, line, capture: :all_but_first)} do
        {nil, [opening]} ->
          {acc, opening}

        {nil, nil} ->
          found = for target <- line_targets(line), do: {file, number, target}
          {Enum.reverse(found, acc), nil}

        {open, [closing]} ->
          {acc, if(closes?(open, closing, line), do: nil, else: open)}

        {open, nil} ->
          {acc, open}
      end
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  # A fence closes with the same character, at least as many times, and nothing after it
  defp closes?(open, closing, line) do
    same_character? = String.first(closing) == String.first(open)

    same_character? and String.length(closing) >= String.length(open) and
      String.trim(line) == closing
  end

  defp line_targets(line) do
    prose = Regex.replace(@code_span, line, "")

    references =
      case Regex.run(@reference_definition, prose, capture: :all_but_first) do
        [target] -> [target]
        nil -> []
      end

    inline = @inline_link |> Regex.scan(prose, capture: :all_but_first) |> List.flatten()

    (references ++ inline)
    |> Enum.map(&(&1 |> String.trim_leading("<") |> String.trim_trailing(">")))
    |> Enum.filter(&relative?/1)
  end

  defp relative?(""), do: false
  defp relative?("#" <> _), do: false
  defp relative?("//" <> _), do: false
  defp relative?(target), do: not Regex.match?(@scheme, target)

  @doc """
  The issues among `links`, sorted by file and line: a target that does not resolve inside the
  repository, or one git ignores. Paths are relative to the current directory, the root.
  """
  @spec check([link()]) :: [issue()]
  def check(links) do
    root = File.cwd!()

    {broken, existing} =
      links
      |> Enum.map(fn {file, line, target} ->
        {file, line, target, resolve(file, target, root)}
      end)
      |> Enum.split_with(fn {_file, _line, _target, path} ->
        path == :outside or not exists_exactly?(root, path)
      end)

    ignored = ignored_paths(existing |> Enum.map(&elem(&1, 3)) |> Enum.uniq(), root)

    issues =
      Enum.map(broken, &issue(:broken, &1)) ++
        for {_, _, _, path} = link <- existing, MapSet.member?(ignored, path) do
          issue(:ignored, link)
        end

    Enum.sort_by(issues, &{&1.file, &1.line, &1.target})
  end

  # Each segment must be an entry of its directory under exactly that name. `File.exists?`
  # follows the file system, and the case-insensitive one macOS uses by default found
  # `IDEA-0012-x.md` where git and every Linux checkout (CI, GitHub Pages) hold `idea-0012-x.md`
  defp exists_exactly?(_root, "."), do: true

  defp exists_exactly?(root, path) do
    path
    |> Path.split()
    |> Enum.reduce_while(root, fn segment, dir ->
      case File.ls(dir) do
        {:ok, names} ->
          if segment in names, do: {:cont, Path.join(dir, segment)}, else: {:halt, nil}

        {:error, _} ->
          {:halt, nil}
      end
    end)
    |> is_binary()
  end

  defp issue(kind, {file, line, target, _path}),
    do: %{kind: kind, file: file, line: line, target: target}

  defp resolve(file, target, root) do
    path = target |> String.split(["#", "?"], parts: 2) |> hd() |> URI.decode()
    base = if String.starts_with?(path, "/"), do: root, else: Path.join(root, Path.dirname(file))
    expanded = Path.expand(String.trim_leading(path, "/"), base)

    cond do
      expanded == root -> "."
      String.starts_with?(expanded, root <> "/") -> Path.relative_to(expanded, root)
      true -> :outside
    end
  end

  # The paths git ignores; none outside a git repository
  defp ignored_paths(paths, root) do
    paths
    |> Enum.chunk_every(@check_ignore_chunk)
    |> Enum.flat_map(fn chunk ->
      case System.cmd("git", ["check-ignore", "--" | chunk], cd: root, stderr_to_stdout: true) do
        {output, 0} -> String.split(output, "\n", trim: true)
        _ -> []
      end
    end)
    |> MapSet.new()
  end

  @doc """
  The Markdown files to read: the staged ones when `staged_only`, otherwise every one git knows,
  or, outside a git repository, every `*.md` under the current directory.
  """
  @spec files(boolean()) :: [Path.t()]
  def files(staged_only) do
    args =
      if staged_only,
        do: ["diff", "--cached", "--name-only", "--diff-filter=ACMR", "-z", "--", "*.md"],
        else: ["ls-files", "-co", "--exclude-standard", "-z", "--", "*.md"]

    case System.cmd("git", args, stderr_to_stdout: true) do
      {output, 0} ->
        output |> String.split("\0", trim: true) |> Enum.filter(&markdown_file?/1) |> Enum.sort()

      _ when staged_only ->
        []

      _ ->
        "**/*.md"
        |> Path.wildcard()
        |> Enum.reject(&String.starts_with?(&1, ["deps/", "_build/", "node_modules/"]))
        |> Enum.filter(&markdown_file?/1)
        |> Enum.sort()
    end
  end

  # garden/ is read-only legacy (ADR-0008); a symlink is read at the file it points to
  defp markdown_file?(path) do
    not String.starts_with?(path, "garden/") and
      match?({:ok, %File.Stat{type: :regular}}, File.lstat(path))
  end

  # Reports

  defp report("text", opts, %{issues: issues, summary: summary} = result) do
    Enum.each(issues, &Mix.shell().error("  #{format_issue(&1)}"))

    if opts[:verbose] do
      result.links
      |> Enum.frequencies_by(fn {file, _, _} -> top_directory(file) end)
      |> Enum.sort()
      |> Enum.each(fn {directory, n} -> Mix.shell().info("  #{directory}: #{n} links") end)
    end

    Mix.shell().info(summary)
  end

  defp report("json", opts, %{files: files, links: links, issues: issues, summary: summary}) do
    %{
      files: length(files),
      links: length(links),
      summary: summary,
      issues: Enum.map(issues, &Map.put(&1, :message, message(&1)))
    }
    |> Jason.encode!(pretty: true)
    |> write(opts[:output])
  end

  defp report("junit", opts, %{files: files, issues: issues}) do
    by_file = Enum.group_by(issues, & &1.file)

    cases =
      Enum.map_join(files, "\n", fn file ->
        case Map.get(by_file, file, []) do
          [] ->
            ~s(  <testcase classname="docs.validate" name="#{xml(file)}"/>)

          file_issues ->
            body = Enum.map_join(file_issues, "\n", &xml(format_issue(&1)))

            ~s(  <testcase classname="docs.validate" name="#{xml(file)}">\n) <>
              ~s(    <failure message="#{length(file_issues)} link issues">#{body}</failure>\n) <>
              "  </testcase>"
        end
      end)

    """
    <?xml version="1.0" encoding="UTF-8"?>
    <testsuite name="docs.validate" tests="#{length(files)}" failures="#{map_size(by_file)}">
    #{cases}
    </testsuite>
    """
    |> write(opts[:output])
  end

  defp write(report, nil), do: Mix.shell().info(report)

  defp write(report, path) do
    File.write!(path, report)
    Mix.shell().info("Wrote #{path}")
  end

  defp format_issue(issue), do: "#{issue.file}:#{issue.line}: #{message(issue)}"

  defp message(%{kind: :broken, target: target}),
    do: "broken link #{target} (no such file or directory in the repository)"

  defp message(%{kind: :ignored, target: target}),
    do: "link into a git-ignored path #{target} (missing from every clone)"

  defp top_directory(file) do
    case Path.split(file) do
      [_file] -> "."
      [directory | _] -> directory
    end
  end

  defp xml(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
  end
end
