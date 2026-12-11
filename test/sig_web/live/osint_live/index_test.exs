defmodule SigWeb.OsintLive.IndexTest do
  # Puts entries into the application's ProviderRegistry, so the tests run alone
  use SigWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Sig.OSINT.ProviderRegistry

  # A truthful stub: provider_info/0 says live: false, with atom values
  @stub %{
    id: :test_stub_registry,
    name: "Stub Registry",
    region: :central_europe,
    category: :business,
    authentication: :api_key,
    url: "https://stub.example",
    live: false
  }

  # Provider info without region, category, authentication or name
  @bare %{id: :test_bare_provider}

  setup do
    original = :sys.get_state(ProviderRegistry)

    :sys.replace_state(ProviderRegistry, fn state ->
      entries = Map.new([@stub, @bare], &{&1.id, entry(&1)})
      %{state | providers: Map.merge(state.providers, entries)}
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

  defp row(view, id),
    do: element(view, ~s([phx-click="select_provider"][phx-value-provider="#{id}"]))

  test "lists a stub and a provider missing metadata without crashing", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/osint")

    stub_row = view |> row(:test_stub_registry) |> render()
    assert stub_row =~ "Stub Registry"
    assert stub_row =~ "Not live"
    assert stub_row =~ "Central europe • Business"

    bare_row = view |> row(:test_bare_provider) |> render()
    assert bare_row =~ "test_bare_provider"
    assert bare_row =~ "Unknown • Unknown"
    refute bare_row =~ "Not live"
  end

  test "shows the stub's details with its not-live notice", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/osint")

    html = view |> row(:test_stub_registry) |> render_click()

    assert html =~ "Not backed by a live data source"
    assert html =~ "Api key"
    assert html =~ ~s(href="https://stub.example")
  end

  test "shows the details of a provider missing metadata", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/osint")

    html = view |> row(:test_bare_provider) |> render_click()

    assert html =~ "<strong>Region:</strong> Unknown"
    assert html =~ "<strong>Authentication:</strong> Unknown"
    refute html =~ "Not backed by a live data source"
    refute html =~ "<strong>Website:</strong>"
  end

  test "filters by region and category, missing values included", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/osint")

    assert view
           |> element(~s(select[name="region"] option[value="central_europe"]))
           |> has_element?()

    render_change(view, "filter_region", %{"region" => "central_europe"})
    assert has_element?(row(view, :test_stub_registry))
    refute has_element?(row(view, :test_bare_provider))

    render_change(view, "filter_region", %{"region" => "all"})
    render_change(view, "filter_category", %{"category" => "unknown"})
    assert has_element?(row(view, :test_bare_provider))
    refute has_element?(row(view, :test_stub_registry))
  end
end
