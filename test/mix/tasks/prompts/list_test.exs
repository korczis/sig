defmodule Mix.Tasks.Prompts.ListTest do
  # The task reads `prompts/` under the working directory, which File.cd!/2 changes for the
  # whole VM, so these tests do not run concurrently
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Mix.Tasks.Prompts.List, as: PromptsList

  @moduletag :tmp_dir

  setup %{tmp_dir: tmp_dir} do
    write = fn path, content ->
      full_path = Path.join([tmp_dir, "prompts", path])
      File.mkdir_p!(Path.dirname(full_path))
      File.write!(full_path, content)
    end

    write.("development/feature.md.eex", """
    ---
    description: Build a feature end to end
    tags: elixir, phoenix
    version: 2.0.0
    ---
    Build <%= @feature %>
    """)

    write.("architecture/adr.md.eex", """
    @description Write an architecture decision record
    @tags adr, architecture
    """)

    write.("quality/review.md.eex", "Review the change\n")
    write.("quality/notes.txt", "Not a prompt template\n")

    :ok
  end

  defp list(dir, args), do: File.cd!(dir, fn -> capture_io(fn -> PromptsList.run(args) end) end)

  test "lists every template by category with its metadata", %{tmp_dir: dir} do
    output = list(dir, [])

    assert output =~ "DEVELOPMENT (Feature development, bug fixing, refactoring workflows)"
    assert output =~ "feature.md"
    assert output =~ "Build a feature end to end"
    assert output =~ "adr.md"
    assert output =~ "Write an architecture decision record"
    assert output =~ "review.md"
    assert output =~ "No description available"
    refute output =~ "notes"
    assert output =~ "Summary: 3 prompts available"
  end

  test "lists one category", %{tmp_dir: dir} do
    output = list(dir, ["quality"])

    assert output =~ "review.md"
    refute output =~ "feature.md"
    assert output =~ "Summary: 1 prompts available"
  end

  test "searches names, descriptions and tags", %{tmp_dir: dir} do
    assert list(dir, ["--search", "ARCHITECTURE"]) =~ "Summary: 1 prompts available"
    assert list(dir, ["--search", "review"]) =~ "review.md"
    assert list(dir, ["--search", "phoenix"]) =~ "feature.md"
  end

  test "keeps templates carrying every requested tag", %{tmp_dir: dir} do
    output = list(dir, ["--tags", "Elixir, phoenix"])

    assert output =~ "feature.md"
    refute output =~ "adr.md"

    assert list(dir, ["--tags", "elixir,adr"]) =~ "No prompts found matching criteria"
  end

  test "shows details with --verbose", %{tmp_dir: dir} do
    output = list(dir, ["--verbose", "development"])

    assert output =~ "Description: Build a feature end to end"
    assert output =~ "Tags: elixir, phoenix"
    assert output =~ "Version: 2.0.0"
    assert output =~ "Modified: #{Date.utc_today()}"
    assert output =~ ~r/Size: \d+ B/
  end

  test "prints JSON", %{tmp_dir: dir} do
    json = list(dir, ["--format", "json"]) |> Jason.decode!()

    assert json["total_count"] == 3
    assert Enum.map(json["prompts"], & &1["name"]) == ["adr.md", "feature.md", "review.md"]
    assert json["categories"]["quality"] =~ "Code review"
  end

  test "prints YAML", %{tmp_dir: dir} do
    output = list(dir, ["--format", "yaml"])

    assert output =~ "prompts:\n  architecture:\n    - name: adr.md"
    assert output =~ ~s(description: "Build a feature end to end")
    assert output =~ "tags: [elixir, phoenix]"
    assert output =~ "total_count: 3"
  end

  test "stops with an error for an unknown format", %{tmp_dir: dir} do
    assert_raise Mix.Error, ~r/Unknown format: xml.*table, json, yaml/, fn ->
      list(dir, ["--format", "xml"])
    end
  end

  test "refuses an unknown switch", %{tmp_dir: dir} do
    assert_raise OptionParser.ParseError, ~r/--colour/, fn -> list(dir, ["--colour"]) end
  end

  test "reports a missing prompts directory", %{tmp_dir: dir} do
    empty = Path.join(dir, "empty")
    File.mkdir_p!(empty)

    stderr = capture_io(:stderr, fn -> assert list(empty, []) =~ "No prompts found" end)

    assert stderr =~ "Prompts directory not found"
  end
end
