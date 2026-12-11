defmodule Mix.Tasks.Docs.Sync do
  @moduledoc """
  Checks that a README's contents section lists the README's directory.

  A README opts in with a marked section:

      <!-- contents:begin -->
      - [scripts/](scripts/) - build and smoke-test scripts
      - [_index.md](_index.md) - the section index of the documentation site
      <!-- contents:end -->

  Each item starts with a link whose target names one entry of the README's directory; a
  trailing `/` marks a directory. An entry ExDoc does not publish (a directory, a source file)
  may link to its URL instead, as `- [scripts/](https://github.com/korczis/sig/tree/main/x/scripts)`:
  then the link text names the entry, and the URL must end with that name. Indented lines continue the item above them, and blank lines
  are allowed. The entries of a directory are its files and directories, except the README
  itself, dotfiles and anything git ignores. READMEs without the markers are not checked.

  The check reports:

    * `missing`: an entry of the directory the section does not list
    * `extra`: an item that names nothing in the directory
    * `duplicate`: an entry listed twice
    * `malformed`: a line in the section that is neither an item, its continuation nor blank
    * `markers`: a begin marker without its end marker, markers out of order, or more than one
      section

  ## Usage

      mix docs.sync [--check | --fix | --dry-run] [--staged-only] [README.md ...]

  ## Options

    * `--check` - report the issues and exit non-zero if there are any (the default)
    * `--fix` - rewrite the sections: keep the items that still name an entry, with their text
      and order, drop the extra and duplicate items, and append the missing entries in sorted
      order. Malformed lines and broken markers are left for a person, and still fail.
      `--update` is the former name of `--fix`.
    * `--dry-run` - print the sections `--fix` would write, write nothing, and report the
      issues as `--check` does
    * `--staged-only` - read only the READMEs staged in git (the pre-commit mode)

  Without README paths, every `README.md` git knows (tracked, or untracked and not ignored) is
  read; outside a git repository, every `README.md` under the current directory except
  `deps/`, `_build/` and `node_modules/`.
  """

  use Mix.Task

  @shortdoc "Checks that README contents sections list their directories"

  @begin_marker "<!-- contents:begin -->"
  @end_marker "<!-- contents:end -->"

  @switches [
    check: :boolean,
    fix: :boolean,
    update: :boolean,
    dry_run: :boolean,
    staged_only: :boolean
  ]

  @item ~r/^[-*] \[([^\]]*)\]\(([^)\s]+)\)/

  @impl Mix.Task
  def run(args) do
    {opts, paths} = OptionParser.parse!(args, strict: @switches)

    readmes = readmes(paths, opts)
    mode = mode(opts)

    {issues, sections} =
      Enum.reduce(readmes, {[], 0}, fn readme, {issues, sections} ->
        case process(readme, mode) do
          :none -> {issues, sections}
          readme_issues -> {issues ++ readme_issues, sections + 1}
        end
      end)

    Enum.each(issues, &Mix.shell().error("  #{format_issue(&1)}"))
    summary = "#{sections} contents sections: #{length(issues)} issues"

    if issues == [] do
      Mix.shell().info(summary)
    else
      Mix.raise("docs.sync: #{summary}")
    end
  end

  defp mode(opts) do
    cond do
      opts[:fix] || opts[:update] -> :fix
      opts[:dry_run] -> :dry_run
      true -> :check
    end
  end

  defp process(readme, mode) do
    content = File.read!(readme)

    case parse(content) do
      :none ->
        :none

      {:error, reason} ->
        [%{file: readme, type: :markers, detail: reason}]

      {:ok, section} ->
        entries = entries(Path.dirname(readme))
        issues = issues(readme, section, entries)

        if issues == [] or mode == :check,
          do: issues,
          else: apply_fix(mode, readme, content, fix_section(section, entries), entries, issues)
    end
  end

  # --fix writes the section and reports what is left; --dry-run prints it and reports all
  defp apply_fix(:fix, readme, content, fixed, entries, _issues) do
    new_content = render(fixed)

    if new_content != content do
      File.write!(readme, new_content)
      Mix.shell().info("Fixed the contents section of #{readme}")
    end

    issues(readme, fixed, entries)
  end

  defp apply_fix(:dry_run, readme, _content, fixed, _entries, issues) do
    Mix.shell().info("Would write the contents section of #{readme}:")
    Enum.each(section_lines(fixed), &Mix.shell().info("  #{&1}"))
    issues
  end

  @doc """
  Parses a README into the text before its contents section, the section and the text after.

  Returns `:none` without markers, `{:error, reason}` when the markers are broken, and
  `{:ok, section}` otherwise; the section's `tokens` are `{:item, name, lines}`, `{:blank, line}`
  and `{:malformed, line}`.
  """
  def parse(content) do
    lines = String.split(content, "\n")
    begins = marker_indexes(lines, @begin_marker)
    ends = marker_indexes(lines, @end_marker)

    case {begins, ends} do
      {[], []} ->
        :none

      {[b], [e]} when b < e ->
        {before, [_begin | rest]} = Enum.split(lines, b)
        {body, [_end | after_lines]} = Enum.split(rest, e - b - 1)
        {:ok, %{before: before, tokens: tokenize(body), after: after_lines}}

      {[_], [_]} ->
        {:error, "the end marker comes before the begin marker"}

      {begins, ends} when length(begins) > 1 or length(ends) > 1 ->
        {:error, "more than one contents section"}

      {[], _} ->
        {:error, "an end marker without a begin marker"}

      {_, []} ->
        {:error, "a begin marker without an end marker"}
    end
  end

  defp marker_indexes(lines, marker) do
    lines
    |> Enum.with_index()
    |> Enum.filter(fn {line, _} -> String.trim(line) == marker end)
    |> Enum.map(&elem(&1, 1))
  end

  defp tokenize(body) do
    body
    |> Enum.reduce([], fn line, tokens ->
      cond do
        String.trim(line) == "" ->
          [{:blank, line} | tokens]

        match = Regex.run(@item, line) ->
          [_, text, target] = match

          case entry_name(text, target) do
            {:ok, name} -> [{:item, name, [line]} | tokens]
            :error -> [{:malformed, line} | tokens]
          end

        String.match?(line, ~r/^\s/) and match?([{:item, _, _} | _], tokens) ->
          [{:item, name, item_lines} | rest] = tokens
          [{:item, name, item_lines ++ [line]} | rest]

        true ->
          [{:malformed, line} | tokens]
      end
    end)
    |> Enum.reverse()
  end

  # a URL target: the text names the entry, and the URL's path must end with it
  defp entry_name(text, target) do
    if target =~ ~r{\Ahttps?://} do
      name = text |> String.trim() |> path_name()
      url_path = URI.parse(target).path || ""

      if name != "" and String.ends_with?(String.trim_trailing(url_path, "/"), "/" <> name),
        do: {:ok, name},
        else: :error
    else
      {:ok, path_name(target)}
    end
  end

  defp path_name(target) do
    target
    |> String.split("#")
    |> hd()
    |> String.trim_leading("./")
    |> String.trim_trailing("/")
  end

  @doc """
  The entries a contents section of `directory`'s README must list: names of its files and
  directories (directories with a trailing `/`), sorted, without the README, dotfiles and
  anything git ignores.
  """
  def entries(directory) do
    names =
      directory
      |> File.ls!()
      |> Enum.reject(&(String.starts_with?(&1, ".") or &1 == "README.md"))
      |> Enum.map(fn name ->
        if File.dir?(Path.join(directory, name)), do: name <> "/", else: name
      end)

    ignored = ignored(directory, names)

    names
    |> Enum.reject(&MapSet.member?(ignored, &1))
    |> Enum.sort()
  end

  defp ignored(_directory, []), do: MapSet.new()

  defp ignored(directory, names) do
    case System.cmd("git", ["check-ignore", "--" | names], cd: directory, stderr_to_stdout: true) do
      {output, 0} -> output |> String.split("\n", trim: true) |> MapSet.new()
      _none_or_not_a_repository -> MapSet.new()
    end
  end

  defp issues(readme, section, entries) do
    listed = for {:item, name, _} <- section.tokens, do: name
    names = Enum.map(entries, &String.trim_trailing(&1, "/"))

    missing = for name <- names, name not in listed, do: {:missing, name}
    extra = for name <- Enum.uniq(listed), name not in names, do: {:extra, name}
    duplicate = for {name, n} <- Enum.frequencies(listed), n > 1, do: {:duplicate, name}
    malformed = for {:malformed, line} <- section.tokens, do: {:malformed, line}

    for {type, detail} <- missing ++ extra ++ Enum.sort(duplicate) ++ malformed do
      %{file: readme, type: type, detail: detail}
    end
  end

  defp fix_section(section, entries) do
    names = Enum.map(entries, &String.trim_trailing(&1, "/"))

    {kept, _seen} =
      Enum.reduce(section.tokens, {[], MapSet.new()}, fn
        {:item, name, _} = token, {kept, seen} ->
          if name in names and not MapSet.member?(seen, name),
            do: {[token | kept], MapSet.put(seen, name)},
            else: {kept, seen}

        token, {kept, seen} ->
          {[token | kept], seen}
      end)

    kept = Enum.reverse(kept)
    listed = for {:item, name, _} <- kept, do: name

    added =
      for entry <- entries, String.trim_trailing(entry, "/") not in listed do
        {:item, String.trim_trailing(entry, "/"), ["- [#{entry}](#{entry})"]}
      end

    %{section | tokens: trim_blanks(kept) ++ added}
  end

  defp trim_blanks(tokens) do
    tokens
    |> Enum.reverse()
    |> Enum.drop_while(&match?({:blank, _}, &1))
    |> Enum.reverse()
  end

  defp section_lines(section) do
    Enum.flat_map(section.tokens, fn
      {:item, _, lines} -> lines
      {_, line} -> [line]
    end)
  end

  defp render(section) do
    Enum.join(
      section.before ++
        [@begin_marker] ++ section_lines(section) ++ [@end_marker] ++ section.after,
      "\n"
    )
  end

  defp format_issue(%{file: file, type: :markers, detail: detail}), do: "#{file}: #{detail}"

  defp format_issue(%{file: file, type: :missing, detail: name}),
    do: "#{file}: missing #{name} (in the directory, not in the contents section)"

  defp format_issue(%{file: file, type: :extra, detail: name}),
    do: "#{file}: extra #{name} (in the contents section, not in the directory)"

  defp format_issue(%{file: file, type: :duplicate, detail: name}),
    do: "#{file}: duplicate #{name}"

  defp format_issue(%{file: file, type: :malformed, detail: line}),
    do: "#{file}: malformed line #{inspect(line)} (not an item, a continuation or blank)"

  # README discovery

  defp readmes([_ | _] = paths, _opts), do: paths

  defp readmes([], opts) do
    files =
      if opts[:staged_only],
        do: git_files(["diff", "--cached", "--name-only", "--diff-filter=ACMR"]) || [],
        else:
          git_files(["ls-files", "--cached", "--others", "--exclude-standard"]) ||
            wildcard_readmes()

    # git still lists a tracked README deleted from the working tree
    files
    |> Enum.filter(&(Path.basename(&1) == "README.md" and File.regular?(&1)))
    |> Enum.sort()
  end

  defp git_files(args) do
    case System.cmd("git", args, stderr_to_stdout: true) do
      {output, 0} -> String.split(output, "\n", trim: true)
      _not_a_repository -> nil
    end
  end

  defp wildcard_readmes do
    "**/README.md"
    |> Path.wildcard()
    |> Enum.reject(&String.match?(&1, ~r{(^|/)(deps|_build|node_modules)/}))
  end
end
