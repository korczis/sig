defmodule Mix.Tasks.Adr.ValidateMetadataTest do
  use ExUnit.Case, async: true

  # Both bold forms of a metadata field are read: `**Status:**` and `**Status**:` (the form
  # `mix adr.create` writes), so a generated ADR is not reported as missing its status
  test "the ADRs mix adr.create generates carry a status and a date for the validator" do
    {:ok, %{violations: violations}} = Mix.Tasks.Adr.Validate.validate([])

    adr_0058 = "docs/adrs/adr-0058-blackboard-storage-one-working-path.md"

    refute Enum.any?(
             violations,
             &(&1.file == adr_0058 and &1.type in ["missing_status", "missing_date"])
           )
  end
end
