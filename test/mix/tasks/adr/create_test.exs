defmodule Mix.Tasks.Adr.CreateTest do
  # Reads docs/adrs to number the ADR; --dry-run writes nothing
  use ExUnit.Case, async: false

  alias Mix.Tasks.Adr.Create

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  test "a title with --dry-run plans the ADR without writing it" do
    before = File.ls!("docs/adrs")

    Create.run(["Dry run decision", "--dry-run"])

    assert_received {:mix_shell, :info, ["📝 Creating new Architecture Decision Record..."]}
    assert_received {:mix_shell, :info, ["✅ ADR would be created successfully (dry run)"]}
    assert File.ls!("docs/adrs") == before
  end

  test "without a title it shows the usage instead of crashing" do
    Create.run([])

    assert_received {:mix_shell, :info, [usage]}
    assert usage =~ ~s(mix adr.create "Decision Title")
  end

  test "--help shows the usage" do
    Create.run(["Some title", "--help"])

    assert_received {:mix_shell, :info, [usage]}
    assert usage =~ "Create Architecture Decision Record"
  end

  test "an invalid status is refused with a Mix error, not a halt" do
    assert_raise Mix.Error, ~r/Invalid status 'bogus'/, fn ->
      Create.run(["Title", "--status", "bogus", "--dry-run"])
    end
  end
end
