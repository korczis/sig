defmodule SigWeb.LabsLiveTest do
  use SigWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  defp assigns(view), do: :sys.get_state(view.pid).socket.assigns

  defp select(view, category, scenario) do
    view |> element("button[phx-value-category='#{category}']") |> render_click()
    assert_patch(view, "/labs/#{category}")

    view
    |> element("[phx-click='select_scenario'][phx-value-scenario='#{scenario}']")
    |> render_click()

    assert_patch(view, "/labs/#{category}/#{scenario}")
  end

  defp start(view, scenario) do
    view
    |> element("button[phx-click='start_lab'][phx-value-scenario='#{scenario}']")
    |> render_click()

    # The category component forwards the click to the LiveView as a message
    render(view)
  end

  test "the OSINT provider card counts the registered providers", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/labs")
    registered = length(Sig.OSINT.ProviderRegistry.list_providers())

    summary = view |> element("#osint-providers-summary") |> render()
    assert summary =~ "#{registered} registered"
    refute render(view) =~ "Checking..."
  end

  test "the OSINT provider summary derives the card state from the health map" do
    alias SigWeb.LabsLive.Index

    assert %{status: :unchecked, registered: 2, healthy: 0, unhealthy: 0} =
             Index.osint_provider_summary(%{a: %{status: :unknown}, b: %{status: :stub}})

    assert %{status: :healthy, healthy: 1} =
             Index.osint_provider_summary(%{a: %{status: :healthy}, b: %{status: :degraded}})

    assert %{status: :unhealthy, healthy: 1, unhealthy: 1} =
             Index.osint_provider_summary(%{a: %{status: :healthy}, b: %{status: :unhealthy}})

    assert %{status: :unchecked, registered: 0} = Index.osint_provider_summary(%{})
  end

  test "mounts the lab categories", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/labs")

    assert html =~ "Crisis Negotiation"
  end

  test "a scenario selected in the category view shows its details", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/labs")

    select(view, "crisis_negotiation", "hostage_negotiation")

    assert assigns(view).active_scenario == :hostage_negotiation
    assert assigns(view).scenario_details.title
  end

  test "a lab is started from the category view and stopped", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/labs")

    select(view, "business_simulation", "merger_acquisition_simulation")
    start(view, "merger_acquisition_simulation")

    assert [lab_id] = Map.keys(assigns(view).running_labs)
    assert assigns(view).flash["info"] =~ "started successfully"
    assert {:ok, %{status: :active, agents: []}} = Sig.Blackboard.read("lab:#{lab_id}")

    view
    |> element("button[phx-click='stop_lab'][phx-value-lab_id='#{lab_id}']")
    |> render_click()

    assert assigns(view).running_labs == %{}
    assert assigns(view).flash["info"] == "Lab scenario stopped"
    assert Sig.Blackboard.read("lab:#{lab_id}") == {:error, :not_found}
  end

  test "a crisis lab registers its agents and the coordination engine plans over them",
       %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/labs")

    select(view, "crisis_negotiation", "hostage_negotiation")
    start(view, "hostage_negotiation")

    assert [lab_id] = Map.keys(assigns(view).running_labs)
    assert assigns(view).flash["info"] =~ "started successfully"
    assert {:ok, %{agents: [_, _, _, _] = agent_ids}} = Sig.Blackboard.read("lab:#{lab_id}")

    engine = :sys.get_state(Sig.Agents.CoordinationEngine)
    assert Enum.all?(agent_ids, &Map.has_key?(engine.agent_pool, &1))

    assert [coordination] =
             engine.active_coordinations
             |> Map.values()
             |> Enum.filter(&(&1.task[:blackboard_context] == "lab:#{lab_id}"))

    assert coordination.agents |> Enum.map(& &1.id) |> Enum.sort() == Enum.sort(agent_ids)
  end

  test "stopping a lab that is not running is reported", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/labs")

    render_click(view, "stop_lab", %{"lab_id" => "lab_missing"})

    assert assigns(view).flash["error"] == "Failed to stop lab: Lab context not found"
  end
end
