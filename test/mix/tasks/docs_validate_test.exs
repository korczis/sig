defmodule Mix.Tasks.DocsValidateTest do
  @moduledoc """
  Tests of `mix docs.validate` on fixture trees it must accept or refuse, and on the repository.
  """

  # Changes the working directory and the Mix shell, so not async
  use ExUnit.Case, async: false

  alias Mix.Tasks.Docs.Validate

  @moduletag :docs_validate

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)

    root = Path.join(System.tmp_dir!(), "docs_validate_#{System.unique_integer([:positive])}")
    File.mkdir_p!(root)
    on_exit(fn -> File.rm_rf!(root) end)
    {:ok, root: root}
  end

  defp output(acc \\ []) do
    receive do
      {:mix_shell, kind, [line]} when kind in [:info, :error] -> output([line | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp write(root, files) do
    for {path, content} <- files do
      full = Path.join(root, path)
      File.mkdir_p!(Path.dirname(full))
      File.write!(full, content)
    end
  end

  defp git(root, args), do: {_, 0} = System.cmd("git", args, cd: root, stderr_to_stdout: true)

  @good """
  # Good

  [sibling](other.md), [dir](sub/), [anchored](other.md#a-heading), [query](other.md?plain=1)
  [root-relative](/sub/deep.md) and ![image](sub/deep.md "title") and [angle](<other.md>)
  [encoded](with%20space.md) [external](https://example.com) [mail](mailto:a@b.c) [anchor](#x)
  [protocol-relative](//example.com/x) [stray percent](100%.md) [empty]()

  [ref]: other.md

  `[in code](missing-in-span.md)`

  ```elixir
  [in a fence](missing-in-fence.md)
  ```elixir
  still in the fence: [x](missing-too.md)
  ```

  ~~~
  [tilde fence](missing-tilde.md)
  ~~~
  """

  test "accepts a tree whose relative links all resolve", %{root: root} do
    write(root, [
      {"README.md", @good},
      {"other.md", "# Other\n"},
      {"with space.md", "x\n"},
      {"100%.md", "x\n"},
      {"sub/deep.md", "[up](../README.md)\n"}
    ])

    git(root, ["init", "-q"])

    File.cd!(root, fn -> assert Validate.run(["--verbose"]) == :ok end)

    assert output() == [
             "  .: 10 links",
             "  sub: 1 links",
             "5 files, 11 relative links: 0 broken, 0 into git-ignored paths"
           ]
  end

  test "refuses broken links, links outside the repository and broken references",
       %{root: root} do
    write(root, [
      {"README.md", "[gone](gone.md)\n\n[out](../../outside.md)\n[r]: missing/\n"},
      {"docs/a.md", "text [nested ![img](pic.png)](../README.md)\n"}
    ])

    git(root, ["init", "-q"])

    assert_raise Mix.Error,
                 "docs.validate: 2 files, 5 relative links: 4 broken, 0 into git-ignored paths",
                 fn -> File.cd!(root, fn -> Validate.run([]) end) end

    broken = "(no such file or directory in the repository)"

    assert output() == [
             "  README.md:1: broken link gone.md #{broken}",
             "  README.md:3: broken link ../../outside.md #{broken}",
             "  README.md:4: broken link missing/ #{broken}",
             "  docs/a.md:1: broken link pic.png #{broken}",
             "2 files, 5 relative links: 4 broken, 0 into git-ignored paths"
           ]
  end

  # macOS file systems ignore case by default, git and Linux (CI, GitHub Pages) do not
  test "refuses a link whose case differs from the file or directory it names", %{root: root} do
    write(root, [
      {"README.md",
       "[a](docs/IDEA-0012-x.md) [b](Docs/idea-0012-x.md) [ok](docs/idea-0012-x.md)\n"},
      {"docs/idea-0012-x.md", "[up](../readme.md) [dir](../DOCS/) [root](../)\n"}
    ])

    git(root, ["init", "-q"])

    assert_raise Mix.Error,
                 "docs.validate: 2 files, 6 relative links: 4 broken, 0 into git-ignored paths",
                 fn -> File.cd!(root, fn -> Validate.run([]) end) end

    broken = "(no such file or directory in the repository)"

    assert output() == [
             "  README.md:1: broken link Docs/idea-0012-x.md #{broken}",
             "  README.md:1: broken link docs/IDEA-0012-x.md #{broken}",
             "  docs/idea-0012-x.md:1: broken link ../DOCS/ #{broken}",
             "  docs/idea-0012-x.md:1: broken link ../readme.md #{broken}",
             "2 files, 6 relative links: 4 broken, 0 into git-ignored paths"
           ]
  end

  test "warns on a link into a git-ignored path, and fails on it with --strict", %{root: root} do
    write(root, [
      {".gitignore", "build/\n"},
      {"build/out.md", "x\n"},
      {"README.md", "[built](build/out.md)\n"}
    ])

    git(root, ["init", "-q"])

    File.cd!(root, fn -> assert Validate.run(["--verbose"]) == :ok end)

    assert output() == [
             "  README.md:1: link into a git-ignored path build/out.md (missing from every clone)",
             "  .: 1 links",
             "1 files, 1 relative links: 0 broken, 1 into git-ignored paths"
           ]

    assert_raise Mix.Error, ~r/1 into git-ignored paths/, fn ->
      File.cd!(root, fn -> Validate.run(["--strict"]) end)
    end
  end

  test "skips symlinked files, which are read where they point", %{root: root} do
    write(root, [{"real/doc.md", "[ok](../other.md)\n"}, {"other.md", "x\n"}])
    File.ln_s!("real/doc.md", Path.join(root, "link.md"))
    git(root, ["init", "-q"])

    File.cd!(root, fn -> assert Validate.files(false) == ["other.md", "real/doc.md"] end)
  end

  test "--staged-only reads only staged Markdown, and nothing outside git", %{root: root} do
    write(root, [{"staged.md", "[x](gone.md)\n"}, {"unstaged.md", "[y](gone.md)\n"}])
    git(root, ["init", "-q"])
    git(root, ["add", "staged.md"])

    assert_raise Mix.Error, ~r/^docs.validate: 1 files, 1 relative links: 1 broken/, fn ->
      File.cd!(root, fn -> Validate.run(["--staged-only"]) end)
    end

    File.rm_rf!(Path.join(root, ".git"))
    File.cd!(root, fn -> assert Validate.files(true) == [] end)
  end

  test "outside git reads every *.md except dependencies and build output", %{root: root} do
    write(root, [
      {"a.md", "x"},
      {"docs/b.md", "x"},
      {"deps/c.md", "x"},
      {"_build/d.md", "x"},
      {"node_modules/e.md", "x"},
      {"garden/legacy/f.md", "x"}
    ])

    File.cd!(root, fn -> assert Validate.files(false) == ["a.md", "docs/b.md"] end)
  end

  test "writes json and junit reports, to a file or the shell", %{root: root} do
    write(root, [{"README.md", "[ok](a.md) [gone](b.md)\n"}, {"a.md", "x\n"}])
    git(root, ["init", "-q"])
    json = Path.join(root, "report.json")

    assert_raise Mix.Error, fn ->
      File.cd!(root, fn -> Validate.run(["--format", "json", "--output", json]) end)
    end

    assert %{"files" => 2, "links" => 2, "issues" => [issue]} =
             json |> File.read!() |> Jason.decode!()

    assert %{"kind" => "broken", "file" => "README.md", "line" => 1, "target" => "b.md"} = issue
    assert output() == ["Wrote #{json}"]

    assert_raise Mix.Error, fn ->
      File.cd!(root, fn -> Validate.run(["links", "--ci", "--quick", "--format", "junit"]) end)
    end

    assert [xml] = output()
    assert xml =~ ~s(<testsuite name="docs.validate" tests="2" failures="1">)
    assert xml =~ ~s(<testcase classname="docs.validate" name="a.md"/>)
    assert xml =~ ~s(<failure message="1 link issues">README.md:1: broken link b.md)

    File.write!(Path.join(root, "README.md"), "[ok](a.md)\n")
    File.cd!(root, fn -> assert Validate.run(["--format", "json"]) == :ok end)
    assert [report] = output()
    assert %{"issues" => []} = Jason.decode!(report)
  end

  test "escapes file names in the junit report", %{root: root} do
    write(root, [{"a&<\">.md", "[x](gone.md)\n"}])
    git(root, ["init", "-q"])

    assert_raise Mix.Error, fn ->
      File.cd!(root, fn -> Validate.run(["--format", "junit"]) end)
    end

    assert [xml] = output()
    assert xml =~ ~s(name="a&amp;&lt;&quot;&gt;.md")
  end

  test "--help prints the moduledoc; bad arguments are refused" do
    Validate.run(["--help"])
    assert [help] = output()
    assert help =~ "Checks that every relative link in the repository's Markdown resolves"

    assert_raise Mix.Error, ~r/unexpected arguments \["other"\]/, fn ->
      Validate.run(["other"])
    end

    assert_raise Mix.Error, ~r/--format must be one of/, fn -> Validate.run(["-f", "xml"]) end
    assert_raise OptionParser.ParseError, fn -> Validate.run(["--fix"]) end
  end

  test "the repository's relative links all resolve" do
    issues =
      Validate.files(false)
      |> Enum.flat_map(&Validate.links/1)
      |> Validate.check()

    assert issues == []
  end
end
