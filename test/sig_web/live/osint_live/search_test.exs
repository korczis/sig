defmodule SigWeb.OSINTLive.SearchTest do
  @moduledoc """
  The OSINT search LiveView lists the registry's providers, reading each provider's fields
  from the entry's `:metadata` (see `Sig.OSINT.ProviderRegistry`).
  """

  # Replaces the entries of the application's ProviderRegistry, so the tests run alone
  use SigWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Sig.OSINT.ProviderRegistry

  @named %{id: :search_test_named, name: "Named Registry", category: :business, primary: true}
  # Provider info without a name or category
  @bare %{id: :search_test_bare}

  setup do
    original = :sys.get_state(ProviderRegistry)

    :sys.replace_state(ProviderRegistry, fn state ->
      %{state | providers: Map.new([@named, @bare], &{&1.id, entry(&1)})}
    end)

    on_exit(fn -> :sys.replace_state(ProviderRegistry, fn _ -> original end) end)
  end

  defp entry(metadata) do
    %{
      id: metadata.id,
      module: __MODULE__,
      adapted_provider: {:provider, __MODULE__},
      metadata: metadata,
      status: :active,
      health_status: :unknown,
      registered_at: DateTime.utc_now(),
      last_health_check: nil,
      total_searches: 0,
      total_entity_lookups: 0,
      average_response_time: 0.0,
      last_activity: nil
    }
  end

  test "lists each provider by its metadata name, or its id without one", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/osint/search")

    assert html =~ "Named Registry"
    assert html =~ "Business"
    assert html =~ ~s(id="provider-search_test_bare")
    assert html =~ "search_test_bare"
  end
end
