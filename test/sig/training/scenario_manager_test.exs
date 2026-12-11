defmodule Sig.Training.ScenarioManagerTest do
  # ScenarioManager is registered under its module name
  use ExUnit.Case, async: false

  alias Sig.Training.ScenarioManager

  # Starting a session spawns scenario agents in the background; their logs are noise here
  @moduletag :capture_log

  setup do
    start_supervised!(ScenarioManager)
    :ok
  end

  test "lists scenarios with their estimated revenue" do
    assert {:ok, scenarios} = ScenarioManager.list_scenarios(%{difficulty: :beginner})

    assert Enum.map(scenarios, & &1.id) |> Enum.sort() == [
             "corporate_conflict",
             "negotiation_basic"
           ]

    assert Enum.all?(scenarios, &is_number(&1.estimated_revenue))
  end

  describe "start_customer_session/1" do
    test "opens a session the caller already billed" do
      assert {:ok, %{session_id: "training_" <> _ = session_id, scenario: scenario}} =
               ScenarioManager.start_customer_session(%{
                 customer_id: "customer_1",
                 scenario_type: "corporate_conflict",
                 billing_enabled: true
               })

      assert scenario.id == "corporate_conflict"

      %{active_sessions: sessions, analytics: analytics} = :sys.get_state(ScenarioManager)

      assert %{participants: ["customer_1"], payment_confirmed: true, revenue: 45} =
               sessions[session_id]

      assert analytics.scenario_popularity == %{"corporate_conflict" => 1}
    end

    test "rejects a scenario the catalog does not have" do
      assert {:error, :scenario_not_found} =
               ScenarioManager.start_customer_session(%{
                 customer_id: "customer_1",
                 scenario_type: "sales_training"
               })
    end
  end

  describe "start_scenario/3" do
    test "opens a session after a valid payment" do
      assert {:ok, %{session_id: session_id, scenario: %{id: "corporate_conflict"}}} =
               ScenarioManager.start_scenario("corporate_conflict", ["a", "b"], "valid_token")

      %{active_sessions: sessions} = :sys.get_state(ScenarioManager)
      assert %{participants: ["a", "b"], scenario_id: "corporate_conflict"} = sessions[session_id]
    end

    test "refuses an invalid payment or an unknown scenario" do
      assert {:error, {:payment_failed, :invalid_token}} =
               ScenarioManager.start_scenario("corporate_conflict", ["a"], "invalid_token")

      assert {:error, {:payment_failed, :payment_service_unavailable}} =
               ScenarioManager.start_scenario("corporate_conflict", ["a"], "other")

      assert {:error, :scenario_not_found} =
               ScenarioManager.start_scenario("nope", ["a"], "valid_x")

      assert :sys.get_state(ScenarioManager).active_sessions == %{}
    end
  end

  test "no longer exports join_session/2, which had no handler" do
    Code.ensure_loaded!(ScenarioManager)
    refute function_exported?(ScenarioManager, :join_session, 2)
  end
end
