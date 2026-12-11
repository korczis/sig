defmodule Mix.Tasks.Docs.SyncTest do
  # Changes the working directory and the Mix shell, so not async
  use ExUnit.Case, async: false

  alias Mix.Tasks.Docs.Sync

  @begin "<!-- contents:begin -->"
  @end_ "<!-- contents:end -->"

  setup do
    # Outside the repository, so the repository's .gitignore does not apply
    root = Path.join(System.tmp_dir!(), "docs_sync_#{System.unique_integer([:positive])}")
    File.mkdir_p!(root)
    Mix.shell(Mix.Shell.Process)

    on_exit(fn ->
      Mix.shell(Mix.Shell.IO)
      File.rm_rf!(root)
    end)

    %{root: root}
  end

  defp tree(root, files) do
    for file <- files do
      path = Path.join(root, file)

      if String.ends_with?(file, "/"),
        do: File.mkdir_p!(path),
        else: File.mkdir_p!(Path.dirname(path)) && File.write!(path, "x")
    end
  end

  defp readme(root, section, before \\ "# Fixture\n\n", after_ \\ "\nMore text.\n") do
    path = Path.join(root, "README.md")
    File.write!(path, before <> section <> after_)
    path
  end

  defp section(lines), do: Enum.join([@begin | lines] ++ [@end_], "\n")

  defp git(root, args), do: {_, 0} = System.cmd("git", args, cd: root, stderr_to_stdout: true)

  defp errors do
    receive do
      {:mix_shell, :error, [line]} -> [line | errors()]
    after
      0 -> []
    end
  end

  defp infos do
    receive do
      {:mix_shell, :info, [line]} -> [line | infos()]
    after
      0 -> []
    end
  end

  defp refused(args) do
    error = assert_raise Mix.Error, fn -> Sync.run(args) end
    {error.message, errors()}
  end

  describe "--check" do
    test "passes a section that lists the directory", %{root: root} do
      tree(root, ["lib/", "mix.exs", ".hidden"])

      path =
        readme(
          root,
          section([
            "- [lib/](lib/) - the code",
            "  continued on an indented line",
            "",
            "* [mix.exs](./mix.exs#deps) - the project"
          ])
        )

      Sync.run(["--check", path])
      assert infos() == ["1 contents sections: 0 issues"]
    end

    test "refuses a missing entry, an extra item and a duplicate", %{root: root} do
      tree(root, ["lib/", "mix.exs", "new.ex"])

      path =
        readme(
          root,
          section([
            "- [lib/](lib/)",
            "- [mix.exs](mix.exs)",
            "- [mix.exs](mix.exs) - again",
            "- [gone.ex](gone.ex)"
          ])
        )

      {message, errors} = refused([path])

      assert message == "docs.sync: 1 contents sections: 3 issues"

      assert errors == [
               "  #{path}: missing new.ex (in the directory, not in the contents section)",
               "  #{path}: extra gone.ex (in the contents section, not in the directory)",
               "  #{path}: duplicate mix.exs"
             ]
    end

    test "an item linking to a URL is named by its text, which the URL must end with",
         %{root: root} do
      tree(root, ["lib/", "mix.exs"])
      url = "https://github.com/korczis/sig/tree/main/x"

      path =
        readme(
          root,
          section(["- [lib/](#{url}/lib) - the code", "- [mix.exs](#{url}/mix.exs#L1)"])
        )

      Sync.run(["--check", path])
      assert infos() == ["1 contents sections: 0 issues"]

      readme(root, section(["- [lib/](#{url}/src)", "- [mix.exs](#{url}/mix.exs)"]))
      {_, errors} = refused([path])

      assert errors == [
               "  #{path}: missing lib (in the directory, not in the contents section)",
               "  #{path}: malformed line \"- [lib/](#{url}/src)\" (not an item, a continuation or blank)"
             ]
    end

    test "refuses a line that is not an item", %{root: root} do
      tree(root, ["mix.exs"])
      path = readme(root, section(["Some prose.", "- [mix.exs](mix.exs)", "  - nested"]))

      {_, errors} = refused([path])

      assert errors == [
               "  #{path}: malformed line \"Some prose.\" (not an item, a continuation or blank)"
             ]
    end

    test "refuses an indented line with no item above it", %{root: root} do
      tree(root, ["mix.exs"])
      path = readme(root, section(["  stray", "- [mix.exs](mix.exs)"]))

      {_, [error]} = refused([path])
      assert error =~ ~s(malformed line "  stray")
    end

    test "refuses broken markers", %{root: root} do
      cases = [
        {"#{@begin}\n- [a](a)\n", "a begin marker without an end marker"},
        {"- [a](a)\n#{@end_}\n", "an end marker without a begin marker"},
        {"#{@end_}\n#{@begin}\n", "the end marker comes before the begin marker"},
        {section([]) <> "\n" <> section([]), "more than one contents section"}
      ]

      for {content, reason} <- cases do
        path = readme(root, content)
        {_, errors} = refused([path])
        assert errors == ["  #{path}: #{reason}"]
      end
    end

    test "skips a README without a contents section", %{root: root} do
      tree(root, ["mix.exs"])
      path = readme(root, "No section here.")

      Sync.run([path])
      assert infos() == ["0 contents sections: 0 issues"]
    end

    test "leaves out dotfiles, the README and what git ignores", %{root: root} do
      git(root, ["init", "--quiet"])
      tree(root, ["kept.ex", "ignored.log", "build/", ".env"])
      File.write!(Path.join(root, ".gitignore"), "*.log\nbuild/\n")
      path = readme(root, section(["- [kept.ex](kept.ex)"]))

      assert Sync.entries(root) == ["kept.ex"]
      Sync.run([path])
      assert infos() == ["1 contents sections: 0 issues"]
    end

    test "takes an empty section for a directory holding only the README", %{root: root} do
      path = readme(root, section([]))

      assert Sync.entries(root) == []
      Sync.run([path])
      assert infos() == ["1 contents sections: 0 issues"]
    end

    test "rejects an unknown option" do
      assert_raise OptionParser.ParseError, fn -> Sync.run(["--check-only"]) end
    end
  end

  describe "--fix" do
    test "rewrites the section and keeps the rest of the README", %{root: root} do
      tree(root, ["b.ex", "c/", "d.ex"])

      path =
        readme(
          root,
          section([
            "",
            "- [d.ex](d.ex) - kept, with its text",
            "  and its continuation",
            "- [gone.ex](gone.ex)",
            "- [d.ex](d.ex) - duplicate",
            ""
          ])
        )

      Sync.run(["--fix", path])

      assert File.read!(path) ==
               "# Fixture\n\n" <>
                 section([
                   "",
                   "- [d.ex](d.ex) - kept, with its text",
                   "  and its continuation",
                   "- [b.ex](b.ex)",
                   "- [c/](c/)"
                 ]) <> "\nMore text.\n"

      assert infos() == [
               "Fixed the contents section of #{path}",
               "1 contents sections: 0 issues"
             ]

      Sync.run(["--check", path])
      assert infos() == ["1 contents sections: 0 issues"]
    end

    test "accepts --update, its former name", %{root: root} do
      tree(root, ["a.ex"])
      path = readme(root, section([]))

      Sync.run(["--update", path])
      assert File.read!(path) =~ "- [a.ex](a.ex)"
    end

    test "leaves malformed lines for a person and still fails", %{root: root} do
      tree(root, ["a.ex"])
      path = readme(root, section(["prose", "- [a.ex](a.ex)"]))

      {_, [error]} = refused(["--fix", path])
      assert error =~ "malformed"
      assert infos() == []
      assert File.read!(path) =~ "prose"
    end

    test "fails on broken markers without writing", %{root: root} do
      path = readme(root, "#{@begin}\n")

      refused(["--fix", path])
      assert File.read!(path) == "# Fixture\n\n#{@begin}\n\nMore text.\n"
    end
  end

  describe "--dry-run" do
    test "prints the section --fix would write, writes nothing and fails", %{root: root} do
      tree(root, ["a.ex"])
      path = readme(root, section(["- [b.ex](b.ex)"]))
      before = File.read!(path)

      {_, errors} = refused(["--dry-run", path])

      assert File.read!(path) == before
      assert infos() == ["Would write the contents section of #{path}:", "  - [a.ex](a.ex)"]
      assert length(errors) == 2
    end

    test "prints nothing when the section is in sync", %{root: root} do
      tree(root, ["a.ex"])
      path = readme(root, section(["- [a.ex](a.ex)"]))

      Sync.run(["--dry-run", path])
      assert infos() == ["1 contents sections: 0 issues"]
    end
  end

  describe "README discovery" do
    test "reads every README.md git knows, tracked or not", %{root: root} do
      git(root, ["init", "--quiet"])
      tree(root, ["docs/a.md", "skipped/x.md"])
      File.write!(Path.join(root, "docs/README.md"), section(["- [a.md](a.md)"]))
      File.write!(Path.join(root, "skipped/README.md"), section([]))
      File.write!(Path.join(root, ".gitignore"), "skipped/\n")
      File.write!(Path.join(root, "README.md"), "No section.\n")

      # Staged, then deleted from the working tree: git lists it, the task skips it
      tree(root, ["gone/README.md"])
      git(root, ["add", "gone/README.md"])
      File.rm_rf!(Path.join(root, "gone"))

      File.cd!(root, fn -> Sync.run([]) end)
      assert infos() == ["1 contents sections: 0 issues"]
    end

    test "--staged-only reads only the staged READMEs", %{root: root} do
      git(root, ["init", "--quiet"])
      tree(root, ["a/x.md", "b/y.md"])
      File.write!(Path.join(root, "a/README.md"), section(["- [x.md](x.md)"]))
      File.write!(Path.join(root, "b/README.md"), section(["- [wrong.md](wrong.md)"]))

      File.cd!(root, fn -> Sync.run(["--staged-only"]) end)
      assert infos() == ["0 contents sections: 0 issues"]

      git(root, ["add", "a/README.md"])
      File.cd!(root, fn -> Sync.run(["--staged-only"]) end)
      assert infos() == ["1 contents sections: 0 issues"]
    end

    test "--staged-only outside a git repository reads nothing", %{root: root} do
      tree(root, ["a.md"])
      readme(root, section([]))

      File.cd!(root, fn -> Sync.run(["--staged-only"]) end)
      assert infos() == ["0 contents sections: 0 issues"]
    end

    test "outside a git repository it finds READMEs by wildcard", %{root: root} do
      tree(root, ["docs/a.md", "deps/dep/x.ex", "node_modules/pkg/y.js"])
      File.write!(Path.join(root, "docs/README.md"), section(["- [a.md](a.md)"]))
      File.write!(Path.join(root, "deps/dep/README.md"), section([]))
      File.write!(Path.join(root, "node_modules/pkg/README.md"), section([]))

      File.cd!(root, fn -> Sync.run([]) end)
      assert infos() == ["1 contents sections: 0 issues"]
    end
  end

  test "the repository's own contents sections list their directories" do
    Sync.run(["--check"])
    assert [summary] = infos()
    assert summary =~ ~r/^[1-9]\d* contents sections: 0 issues$/
  end
end
