defmodule Sig.Marketplace.PersonaStoreTest do
  # PersonaStore is registered under its module name
  use ExUnit.Case, async: false

  alias Sig.Marketplace.PersonaStore

  @moduletag :capture_log

  setup do
    start_supervised!(PersonaStore)
    :ok
  end

  test "browses the catalog with metrics" do
    assert {:ok, packs} = PersonaStore.browse_catalog()
    assert length(packs) == 5
    assert Enum.all?(packs, &(is_number(&1.popularity_score) and is_number(&1.revenue_potential)))
  end

  test "no longer exports download_pack/2 and rate_pack/4, which had no handlers" do
    Code.ensure_loaded!(PersonaStore)
    refute function_exported?(PersonaStore, :download_pack, 2)
    refute function_exported?(PersonaStore, :rate_pack, 4)
  end
end
