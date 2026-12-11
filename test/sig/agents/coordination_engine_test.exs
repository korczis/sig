defmodule Sig.Agents.CoordinationEngineTest do
  @moduledoc """
  Tests for the agent selection of `Sig.Agents.CoordinationEngine`: a task that names its
  agents is assigned exactly those, and only when they are registered.
  """

  # The engine is one named process of the application
  use ExUnit.Case, async: false

  alias Sig.Agents.CoordinationEngine

  defp unique_id(prefix), do: "#{prefix}_#{System.unique_integer([:positive])}"

  test "a task naming registered agents is assigned exactly those agents" do
    ids = for _ <- 1..2, do: unique_id("named_agent")

    for id <- ids do
      assert :ok = CoordinationEngine.register_agent(id, [:crisis_communication], %{})
    end

    assert {:ok, coordination_id} =
             CoordinationEngine.coordinate_multi_agent_task(%{
               type: :crisis_response,
               description: "named agents",
               agents: ids
             })

    %{agents: agents} =
      :sys.get_state(CoordinationEngine).active_coordinations |> Map.fetch!(coordination_id)

    assert agents |> Enum.map(& &1.id) |> Enum.sort() == Enum.sort(ids)
  end

  test "a task naming an agent the engine does not know is refused" do
    registered = unique_id("named_agent")
    unknown = unique_id("unknown_agent")
    :ok = CoordinationEngine.register_agent(registered, [:communication], %{})

    assert {:error, "Agents not registered with the coordination engine: " <> ^unknown} =
             CoordinationEngine.coordinate_multi_agent_task(%{
               type: :crisis_response,
               description: "one unknown agent",
               agents: [registered, unknown]
             })
  end
end
