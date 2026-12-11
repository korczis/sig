defmodule Sig.Agents.EnhancedAgentTest do
  # Shares the application's blackboard and agent registry
  use ExUnit.Case, async: false

  alias Sig.Agents.EnhancedAgent

  defp responses_to(request_id) do
    for %{value: %{type: "coordination_response", response_to: ^request_id}} = doc <-
          Blackboard.find_messages([{:bb_id, "coordination"}], limit: 1_000),
        do: doc
  end

  defp eventually(fun, attempts \\ 50) do
    case fun.() do
      [] when attempts > 0 ->
        Process.sleep(20)
        eventually(fun, attempts - 1)

      result ->
        result
    end
  end

  test "answers a coordination request on the coordination board and keeps running" do
    agent_id = "enhanced_test_#{System.unique_integer([:positive])}"
    request_id = "request_#{System.unique_integer([:positive])}"

    pid =
      start_supervised!(
        {EnhancedAgent,
         [id: agent_id, capabilities: [:search], persistence: false, streaming: false]}
      )

    {:ok, _doc} =
      Blackboard.post_message(
        "coordination",
        %{type: "coordination_request", request_id: request_id},
        namespace: "agents"
      )

    assert [response] = eventually(fn -> responses_to(request_id) end)
    assert response.kind == "coordination_response"
    assert response.value.agent_id == agent_id
    assert response.value.capabilities == [:search]
    assert Process.alive?(pid)
  end
end
