defmodule Mix.Tasks.Adr.ValidateTest do
  # Changes the working directory and the Mix shell, so not async
  use ExUnit.Case, async: false

  alias Mix.Tasks.Adr.Validate

  # `mix adr.create` writes `**Status**: ...`; older ADRs write `**Status:** ...`
  test "reads the Status and Date fields in both bold forms" do
    {:ok, %{violations: violations}} = Validate.validate()

    flagged =
      for %{type: type, file: file} <- violations,
          type in ["missing_status", "missing_date"],
          do: file

    for file <- Path.wildcard("docs/adrs/adr-*.md"),
        content = File.read!(file),
        Regex.match?(~r/\*\*Status(?::\*\*|\*\*:)/, content) and
          Regex.match?(~r/\*\*Date(?::\*\*|\*\*:)/, content) do
      refute file in flagged, "#{file} declares Status and Date but is reported missing them"
    end

    refute "docs/adrs/adr-0058-blackboard-storage-one-working-path.md" in flagged
  end

  describe "warnings and errors" do
    setup do
      root = Path.join(System.tmp_dir!(), "adr_validate_#{System.unique_integer([:positive])}")
      File.mkdir_p!(Path.join(root, "docs/adrs"))
      Mix.shell(Mix.Shell.Process)

      on_exit(fn ->
        Mix.shell(Mix.Shell.IO)
        File.rm_rf!(root)
      end)

      %{root: root}
    end

    test "warnings are reported but pass; an error fails", %{root: root} do
      File.write!(Path.join(root, "docs/adrs/adr-001-short-number.md"), "# ADR\n")

      assert {:ok, %{status: :pass, violations: [_ | _] = warnings}} =
               File.cd!(root, fn -> Validate.validate() end)

      assert Enum.all?(warnings, &(&1.severity == "warning"))
      assert File.cd!(root, fn -> Validate.run([]) end) == :ok
      assert_received {:mix_shell, :error, [_]}

      File.write!(Path.join(root, "docs/adrs/not_an_adr.md"), "# ADR\n")

      assert {:ok, %{status: :fail, violations: violations}} =
               File.cd!(root, fn -> Validate.validate() end)

      assert Enum.any?(violations, &(&1.severity == "error"))
    end
  end
end
