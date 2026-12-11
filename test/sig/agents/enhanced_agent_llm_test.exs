defmodule Sig.Agents.EnhancedAgentLLMTest do
  @moduledoc """
  The model an enhanced agent's LLM interaction names when its caller names none: the
  default LLM backend's configured model, not a hard-coded id.

  Not async: it sets the LLM client's configuration and shares the agent registry.
  """

  use ExUnit.Case, async: false

  alias Sig.Agents.EnhancedAgent

  setup do
    original = Application.get_env(:sig, Sig.LLM.Client)

    Application.put_env(
      :sig,
      Sig.LLM.Client,
      Keyword.merge(original,
        default_backend: :anthropic,
        backends: %{anthropic: %{backend_type: :anthropic, model: "claude-sonnet-5-5"}}
      )
    )

    on_exit(fn -> Application.put_env(:sig, Sig.LLM.Client, original) end)

    agent_id = "enhanced_llm_test_#{System.unique_integer([:positive])}"
    start_supervised!({EnhancedAgent, [id: agent_id, persistence: false, streaming: false]})

    {:ok, agent_id: agent_id}
  end

  test "uses the default backend's configured model", %{agent_id: agent_id} do
    assert {:ok, %{model: "claude-sonnet-5-5"}} =
             EnhancedAgent.llm_interaction(agent_id, "Summarise the filing")
  end

  test "uses the model its caller names", %{agent_id: agent_id} do
    assert {:ok, %{model: "claude-haiku-5-5"}} =
             EnhancedAgent.llm_interaction(agent_id, "Summarise the filing", "claude-haiku-5-5")
  end

  test "answers a Fibonacci question with a correct Fibonacci number", %{agent_id: agent_id} do
    assert {:ok, %{response: response}} =
             EnhancedAgent.llm_interaction(agent_id, "What is the next Fibonacci number?")

    assert [_, n, value] = Regex.run(~r/fibonacci\((\d+)\) = (\d+)/, response)
    assert String.to_integer(value) == fibonacci(String.to_integer(n))
  end

  defp fibonacci(n), do: elem(Enum.reduce(1..n//1, {0, 1}, fn _, {a, b} -> {b, a + b} end), 0)
end
