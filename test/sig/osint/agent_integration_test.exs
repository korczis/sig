defmodule Sig.OSINT.AgentIntegrationTest.StubProvider do
  @moduledoc false
  # A provider the agents search instead of the network
  def provider_info, do: %{id: :agent_stub, name: "Agent stub", data_types: [:entity]}
  def search(_query, _opts), do: {:ok, [%{id: "1", name: "Example Company"}]}
end

defmodule Sig.OSINT.AgentIntegrationTest do
  @moduledoc """
  Tests for `Sig.OSINT.AgentIntegration`: agent creation, coordinated investigations on the
  blackboard and agent-enhanced search. The process is registered under its module name
  and the blackboard is shared, so these tests run synchronously.
  """

  use ExUnit.Case, async: false

  alias Sig.OSINT.AgentIntegration
  alias Sig.OSINT.AgentIntegrationTest.StubProvider

  @all_roles [:intelligence_gatherer, :semantic_analyzer, :pattern_recognizer, :threat_analyst]

  # The application supervises the registered process: each test starts it from no agents
  # and no investigations and puts its state back afterwards
  # The info messages are built too, and captured
  @moduletag :capture_log

  setup do
    Logger.put_module_level(AgentIntegration, :info)
    on_exit(fn -> Logger.delete_module_level(AgentIntegration) end)

    original = :sys.get_state(AgentIntegration)
    :sys.replace_state(AgentIntegration, &%{&1 | active_agents: %{}, investigations: %{}})
    on_exit(fn -> :sys.replace_state(AgentIntegration, fn _ -> original end) end)
  end

  defp state, do: :sys.get_state(AgentIntegration)

  test "registers the platform's OSINT capabilities on start" do
    pid =
      start_supervised!(%{
        id: :unregistered_agent_integration,
        start: {GenServer, :start_link, [AgentIntegration, []]}
      })

    capabilities = :sys.get_state(pid).society_registrations.osint_platform

    assert :multi_source_intelligence in capabilities.intelligence_gathering
    assert is_list(capabilities.provider_integration)
    assert :sanctions_screening in capabilities.compliance_monitoring
  end

  describe "create_osint_agent/3" do
    test "creates an idle agent and registers it with its prompt" do
      assert {:ok, agent_id} =
               AgentIntegration.create_osint_agent(:semantic_analyzer, [:semantic_analysis],
                 investigation_type: :entity
               )

      assert {:ok, other_id} = AgentIntegration.create_osint_agent(:semantic_analyzer, [])
      assert agent_id != other_id

      agent = state().active_agents[agent_id]
      assert agent.role == :semantic_analyzer
      assert agent.coordination_state == :idle

      registration = state().society_registrations[agent_id]
      assert registration.type == :osint_specialist
      assert registration.integration_module == AgentIntegration
      assert registration.prompt
    end
  end

  describe "start_investigation/2" do
    test "assigns agents and posts the investigation and its knowledge base" do
      assert {:ok, investigation_id, coordination} =
               AgentIntegration.start_investigation(%{type: :entity_investigation, ico: "1"})

      assert coordination.status == :coordinating
      assert coordination.coordination_channel == "osint_coordination:#{investigation_id}"

      assert Enum.map(coordination.agents, &{&1.role, &1.status}) == [
               intelligence_gatherer: :created,
               semantic_analyzer: :created
             ]

      assert {:ok, posted} = Sig.Blackboard.read("investigation:#{investigation_id}")
      assert posted.coordination_channel == coordination.coordination_channel
      assert posted.agents == coordination.agents

      assert {:ok, %{coordination_log: []}} =
               Sig.Blackboard.read("investigation_kb:#{investigation_id}")
    end

    test "chooses the roles by investigation type" do
      for {type, roles} <- [
            comprehensive_investigation: @all_roles,
            threat_analysis: [:intelligence_gatherer, :threat_analyst, :pattern_recognizer],
            other: [:intelligence_gatherer]
          ] do
        {:ok, _id, coordination} = AgentIntegration.start_investigation(%{type: type})
        assert Enum.map(coordination.agents, & &1.role) == roles
      end
    end

    test "assigns an idle agent before creating a new one" do
      {:ok, agent_id} = AgentIntegration.create_osint_agent(:intelligence_gatherer, [])

      {:ok, _id, coordination} = AgentIntegration.start_investigation(%{type: :other})

      assert [%{agent_id: ^agent_id, status: :assigned}] = coordination.agents
      assert state().active_agents[agent_id].coordination_state == :investigating
    end

    test "returns the blackboard error when the investigation cannot be posted" do
      # The blackboard stores JSON payloads, and a pid has no JSON form
      assert {:error, message} = AgentIntegration.start_investigation(%{owner: self()})
      assert is_binary(message)
      assert state().investigations == %{}
    end
  end

  describe "get_investigation_status/1" do
    test "reports the agents and the coordination channel" do
      {:ok, investigation_id, coordination} =
        AgentIntegration.start_investigation(%{type: :entity_investigation})

      assert {:ok, status} = AgentIntegration.get_investigation_status(investigation_id)

      assert status.coordination == coordination.coordination_channel
      assert status.findings == 0
      assert Enum.all?(status.agents, &(&1.state == :investigating))
    end

    test "reports unknown coordination and agents it no longer has" do
      investigation = %{
        context: %{findings: [], start_time: DateTime.utc_now()},
        agents: [{"gone", :threat_analyst, :created}]
      }

      :sys.replace_state(AgentIntegration, &put_in(&1.investigations["inv_gone"], investigation))

      assert {:ok, status} = AgentIntegration.get_investigation_status("inv_gone")
      assert status.coordination == :unknown
      assert [%{agent_id: "gone", state: :unknown, performance: %{}}] = status.agents
    end

    test "returns :not_found for an unknown investigation" do
      assert {:error, :not_found} = AgentIntegration.get_investigation_status("inv_missing")
    end
  end

  describe "agent_enhanced_search/3" do
    test "every role analyses the results and the search is posted" do
      agent_ids =
        for role <- @all_roles do
          {:ok, agent_id} = AgentIntegration.create_osint_agent(role, [])
          agent_id
        end

      query = "agent search #{System.unique_integer([:positive])}"

      assert {:ok, results} =
               AgentIntegration.agent_enhanced_search(query, agent_ids,
                 providers: [StubProvider],
                 max_results: 5
               )

      assert results.enhancement_agents == agent_ids
      assert length(results.agent_results) == 4

      analyses = Map.new(results.agent_results, &{&1.role, &1.analysis})
      assert analyses.intelligence_gatherer.information_quality == 0.8
      assert analyses.semantic_analyzer.semantic_patterns == []
      assert analyses.pattern_recognizer.anomalies == []
      assert analyses.threat_analyst.threat_level == :low

      assert [%{results: %{providers: providers}} | _] = results.agent_results
      assert Map.keys(providers) == [StubProvider]

      for agent_id <- agent_ids,
          do: assert(state().active_agents[agent_id].performance_metrics.searches_conducted == 1)

      key = "search_results:#{:crypto.hash(:md5, query) |> Base.encode16()}"
      assert {:ok, %{query: ^query}} = Sig.Blackboard.read(key)
    end

    test "returns the results when they cannot be posted" do
      {:ok, agent_id} = AgentIntegration.create_osint_agent(:intelligence_gatherer, [])

      # A pid inside a structured query has no JSON form, so the post fails
      query = %{name: "Example", owner: self()}

      assert {:ok, %{query: ^query}} =
               AgentIntegration.agent_enhanced_search(query, [agent_id],
                 providers: [StubProvider]
               )

      # A structured query that can be posted is keyed by its term
      assert {:ok, _} =
               AgentIntegration.agent_enhanced_search(%{ico: "12345678"}, [agent_id],
                 providers: [StubProvider]
               )

      key = :crypto.hash(:md5, :erlang.term_to_binary(%{ico: "12345678"})) |> Base.encode16()
      assert {:ok, %{query: %{ico: "12345678"}}} = Sig.Blackboard.read("search_results:#{key}")
    end

    test "an agent whose role has no perspective of its own gets the general assessment" do
      {:ok, agent_id} = AgentIntegration.create_osint_agent(:crisis_negotiator, [])

      assert {:ok, %{agent_results: [agent_result]}} =
               AgentIntegration.agent_enhanced_search("negotiation", [agent_id],
                 providers: [StubProvider]
               )

      assert agent_result.role == :crisis_negotiator
      assert agent_result.analysis == %{information_quality: 0.8, completeness: 0.6}
    end

    test "an agent search that crashes is that agent's failure, not the process's" do
      {:ok, agent_id} = AgentIntegration.create_osint_agent(:intelligence_gatherer, [])
      pid = Process.whereis(AgentIntegration)

      # Options that are not a keyword list make the agent's search raise in its task
      {result, log} =
        ExUnit.CaptureLog.with_log(fn ->
          AgentIntegration.agent_enhanced_search("crash", [agent_id], %{providers: [:none]})
        end)

      assert result == {:error, :no_successful_searches}
      assert log =~ "Agent #{agent_id} search failed: an exception was raised"
      assert log =~ "FunctionClauseError"

      assert Process.whereis(AgentIntegration) == pid
      assert state().active_agents[agent_id].performance_metrics.accuracy_score == 0.9
    end

    test "fails when no agent search succeeds and lowers the agents' accuracy" do
      {:ok, agent_id} = AgentIntegration.create_osint_agent(:intelligence_gatherer, [])

      assert {:error, :no_successful_searches} =
               AgentIntegration.agent_enhanced_search(nil, [agent_id, "unknown_agent"])

      assert state().active_agents[agent_id].performance_metrics.accuracy_score == 0.9
    end
  end
end
