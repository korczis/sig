defmodule Sig.ProjectDocsConfigTest do
  @moduledoc """
  The ExDoc configuration in mix.exs must build: no key given twice, no asset that does not
  exist, and a `main` page that one extra really produces. Each of these once made `mix docs`
  exit 1 or left /docs/api/index.html pointing at a missing page.
  """
  use ExUnit.Case, async: true

  # mix.exs passes `docs: &docs/0`; ExDoc calls it, and so does this test. The result holds
  # closures (the head and body hooks), so it is read per test, not stored in an attribute.
  defp docs do
    case Mix.Project.config()[:docs] do
      fun when is_function(fun, 0) -> fun.()
      list -> list
    end
  end

  test "no ExDoc option is given twice" do
    keys = Keyword.keys(docs())
    assert keys -- Enum.uniq(keys) == []
  end

  test "every file asset the config names exists" do
    for key <- [:cover, :logo], path = docs()[key], is_binary(path) do
      assert File.exists?(path), "#{key}: #{path} does not exist"
    end

    for {source, _target} <- docs()[:assets] || %{} do
      assert File.dir?(source), "assets: #{source} is not a directory"
    end
  end

  test "source links point at this repository" do
    assert docs()[:source_url] == "https://github.com/korczis/sig"
    assert docs()[:homepage_url] == docs()[:source_url]
    assert Mix.Project.config()[:source_url] == docs()[:source_url]
    assert Mix.Project.config()[:homepage_url] == docs()[:source_url]

    assert docs()[:source_url_pattern] ==
             docs()[:source_url] <> "/blob/main/%{path}#L%{line}"
  end

  test "documents Sig, Mix.Tasks and the Blackboard namespace the guides link to" do
    keep? = docs()[:filter_modules]

    for module <- [Sig.Repo, Mix.Tasks.Docs.Sync, Blackboard, Blackboard.Server] do
      assert keep?.(module, %{}), "#{inspect(module)} is filtered out"
    end

    for module <- [BlackboardX, Phoenix, :erlang_module] do
      refute keep?.(module, %{}), "#{inspect(module)} is documented"
    end
  end

  test "only the HTML formatter runs, the one the app serves" do
    assert docs()[:formatters] == ["html"]
    assert docs()[:output] == "priv/static/docs/api"
  end

  test "extras produce unique page names and the main page is one of them" do
    names = Enum.map(docs()[:extras], &page_name/1)

    assert names -- Enum.uniq(names) == [],
           "extras collide: #{inspect(Enum.uniq(names -- Enum.uniq(names)))}"

    assert docs()[:main] in names
  end

  test "the root README is the readme page and nested READMEs are named after their path" do
    assert {"README.md", [filename: "readme"]} in docs()[:extras]

    nested =
      for {path, opts} <- docs()[:extras], path != "README.md", do: {path, opts[:filename]}

    for {path, filename} <- nested, Path.basename(path) == "README.md" do
      assert filename == path |> Path.rootname() |> String.downcase() |> String.replace("/", "-")
    end

    assert Sig.MixProject.documentation_extra("docs/garden/README.md") ==
             {"docs/garden/README.md", [filename: "docs-garden-readme"]}

    assert Sig.MixProject.documentation_extra("docs/adrs/adr-0001-x.md") ==
             "docs/adrs/adr-0001-x.md"
  end

  test "a link to README.md opens the root README: it is the last extra of that base name" do
    readmes = for extra <- docs()[:extras], basename(extra) == "README.md", do: extra
    assert length(readmes) > 1
    assert List.last(readmes) == {"README.md", [filename: "readme"]}
    assert Sig.MixProject.documentation_extras() == docs()[:extras]
  end

  # Both once threw on every ExDoc page in the browser: a missing meta tag ExDoc's search reads,
  # and an emoji character class without the `u` flag ("Range out of order")
  test "the head and body hooks give ExDoc's scripts what they read and parse" do
    assert docs()[:before_closing_head_tag].(:html) =~
             ~s(<meta name="exdoc:autocomplete-limit" content="10">)

    body = docs()[:before_closing_body_tag].(:html)
    assert body =~ ~S"/^[\u{1F300}-\u{1FAFF}]/u"
    refute body =~ ~r/\/\^\[[^\]]*\]\/(?!u)/u
  end

  defp basename({path, _opts}), do: Path.basename(path)
  defp basename(path), do: Path.basename(path)

  # The page name ExDoc gives an extra: its :filename, or the base name, downcased, with
  # anything but letters, digits, `-` and `_` turned into `-`.
  defp page_name({path, opts}), do: opts[:filename] || default_name(path)
  defp page_name(path), do: default_name(path)

  defp default_name(path) do
    path
    |> Path.basename()
    |> Path.rootname()
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9_-]+/, "-")
  end
end
