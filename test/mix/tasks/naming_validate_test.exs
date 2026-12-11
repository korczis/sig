defmodule Mix.Tasks.NamingValidateTest do
  # Changes the working directory, so not async
  use ExUnit.Case, async: false

  alias Mix.Tasks.Naming.Validate

  setup do
    root = Path.join(System.tmp_dir!(), "naming_validate_#{System.unique_integer([:positive])}")
    File.mkdir_p!(root)
    on_exit(fn -> File.rm_rf!(root) end)
    %{root: root}
  end

  defp write(root, paths) do
    for path <- paths do
      full = Path.join(root, path)
      File.mkdir_p!(Path.dirname(full))
      File.write!(full, "x\n")
    end
  end

  test "skips the Majordomus .ai/ layer and assets/node_modules, and checks the rest",
       %{root: root} do
    write(root, [
      ".ai/repo/rules/project/some-rule.v1.md",
      ".ai/repo/adrs/0001-a-decision.md",
      "assets/node_modules/Some_Package/Index.js",
      "docs/Bad_Name.md"
    ])

    {:ok, result} = File.cd!(root, fn -> Validate.validate(staged_only: false) end)

    assert %{status: :fail, violations: violations} = result
    assert Enum.map(violations, & &1.file_path) |> Enum.uniq() == ["docs/Bad_Name.md"]
  end

  test "in a git checkout, judges what can be committed and skips git-ignored output",
       %{root: root} do
    {_, 0} = System.cmd("git", ["init", "--quiet"], cd: root)
    File.write!(Path.join(root, ".gitignore"), "/priv/static/docs/\n")

    write(root, [
      "priv/static/docs/api/dist/search_data-4BE34289.js",
      "lib/good_module.ex"
    ])

    assert {:ok, %{status: :pass}} =
             File.cd!(root, fn -> Validate.validate(staged_only: false) end)

    write(root, ["docs/Untracked_Bad.md"])

    {:ok, result} = File.cd!(root, fn -> Validate.validate(staged_only: false) end)
    assert %{status: :fail, violations: violations} = result
    assert Enum.map(violations, & &1.file_path) |> Enum.uniq() == ["docs/Untracked_Bad.md"]
  end

  test "accepts the conventions Mix, Ecto, Cargo, GitHub and model tags impose",
       %{root: root} do
    write(root, [
      "lib/mix/tasks/osint.generate_providers.ex",
      "priv/repo/migrations/20250913000001_create_osint_tables.exs",
      "docs/osint/API_DOCUMENTATION.md",
      "docs/section/_index.md",
      ".github/pull_request_template.md",
      ".github/workflows/ci.yml",
      ".github/CODEOWNERS",
      "Cargo.toml",
      "crates/sig-core/Cargo.toml",
      "docker-compose.meilisearch.yml",
      "models/qwen2.5/README.md",
      "models/prismatic-sig/eval/eval-prompts.md"
    ])

    assert {:ok, %{status: :pass}} =
             File.cd!(root, fn -> Validate.validate(staged_only: false) end)
  end

  test "refuses a migration without its timestamp and snake_case Markdown", %{root: root} do
    write(root, ["priv/repo/migrations/create_things.exs", "docs/eval_prompts.md"])

    {:ok, %{status: :fail, violations: violations}} =
      File.cd!(root, fn -> Validate.validate(staged_only: false) end)

    assert Enum.map(violations, & &1.type) |> Enum.sort() == ["migration", "nested_markdown"]
  end

  test "mix naming.validate exits non-zero on a violation", %{root: root} do
    write(root, ["docs/Bad_Name.md"])
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)

    assert_raise Mix.Error, ~r/naming conventions/, fn ->
      File.cd!(root, fn -> Validate.run([]) end)
    end

    File.rm!(Path.join(root, "docs/Bad_Name.md"))
    assert {:ok, %{status: :pass}} = File.cd!(root, fn -> Validate.run([]) end)
  end
end
