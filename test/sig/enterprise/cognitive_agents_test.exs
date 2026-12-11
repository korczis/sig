Code.require_file("../compliance/support/trait_agents.exs", __DIR__)

defmodule Sig.Enterprise.CognitiveAgentsTest do
  use ExUnit.Case, async: false

  alias Sig.Enterprise.CognitiveAgents
  alias Sig.Test.TraitAgents

  @moduletag :capture_log

  @scenario :legal_contract_risk_assessment

  setup do
    TraitAgents.start_registries!([
      Sig.TraitRegistry,
      Sig.EnterpriseRegistry,
      Sig.ComplianceRegistry
    ])

    enterprise_id = TraitAgents.uid("ent")

    TraitAgents.start_engines!([
      "enterprise_agent_#{enterprise_id}",
      "compliance_agent_enterprise_compliance_#{enterprise_id}",
      "#{enterprise_id}_#{@scenario}_agent_1"
    ])

    pid = start_supervised!({CognitiveAgents, enterprise_id: enterprise_id, tier: :pilot})

    %{enterprise_id: enterprise_id, pid: pid}
  end

  test "keeps the trait agent id it initialized", %{enterprise_id: enterprise_id, pid: pid} do
    assert :sys.get_state(pid).enterprise_agent_id == "enterprise_agent_#{enterprise_id}"
  end

  test "enables every framework on its compliance monitor", %{
    enterprise_id: enterprise_id,
    pid: pid
  } do
    monitor_id = "enterprise_compliance_#{enterprise_id}"
    assert :sys.get_state(pid).compliance_monitor == monitor_id

    status = Sig.Compliance.AIMonitor.get_compliance_status(monitor_id)
    assert Enum.sort(status.enabled_frameworks) == [:gdpr, :hipaa, :pci_dss, :sox]
  end

  test "creates a contract on provisioned infrastructure", %{enterprise_id: enterprise_id} do
    assert {:ok, contract} =
             CognitiveAgents.create_enterprise_contract(
               enterprise_id,
               "Acme",
               :production,
               %{technical_contact: "cto@acme.test"},
               []
             )

    assert contract.status == :contract_active
    assert contract.infrastructure.status == :provisioned
    assert contract.infrastructure.infrastructure_id == "infra_#{enterprise_id}"

    assert {:error, :invalid_tier} =
             CognitiveAgents.create_enterprise_contract(enterprise_id, "Acme", :gold, %{}, [])
  end

  test "deploys a scenario with monitoring and its own trait agents", %{
    enterprise_id: enterprise_id,
    pid: pid
  } do
    assert {:ok, deployment} =
             CognitiveAgents.deploy_cognitive_scenario(enterprise_id, @scenario, %{agent_count: 1})

    assert deployment.status == :active
    assert deployment.monitoring.status == :active
    assert [agent] = deployment.agents.agents
    assert agent.agent_id == "#{enterprise_id}_#{@scenario}_agent_1"

    assert map_size(:sys.get_state(pid).active_scenarios) == 1

    assert {:error, :unknown_scenario} =
             CognitiveAgents.deploy_cognitive_scenario(enterprise_id, :astrology, %{})
  end

  test "reports quarterly analytics", %{enterprise_id: enterprise_id} do
    analytics = CognitiveAgents.get_enterprise_analytics(enterprise_id, :current_quarter)
    assert analytics.enterprise_id == enterprise_id
    assert Map.has_key?(analytics, :agent_efficiency)
    assert Enum.sort(analytics.compliance_status.frameworks) == [:gdpr, :hipaa, :pci_dss, :sox]
  end

  test "integrates enterprise systems", %{enterprise_id: enterprise_id, pid: pid} do
    assert {:ok, integration} =
             CognitiveAgents.integrate_enterprise_system(enterprise_id, :salesforce, %{
               auth_method: :oauth2
             })

    assert integration.system_type == :salesforce
    assert Map.has_key?(:sys.get_state(pid).integration_endpoints, :salesforce)
  end

  test "builds executive reports and distributes the weekly one", %{
    enterprise_id: enterprise_id,
    pid: pid
  } do
    assert {:ok, report} =
             CognitiveAgents.generate_executive_report(enterprise_id, :weekly_summary, [:ceo])

    assert Map.has_key?(report, :executive_summary)
    assert Map.has_key?(report, :strategic_insights)
    assert Map.has_key?(report, :risk_assessment)

    send(pid, :generate_weekly_executive_report)
    assert %{enterprise_id: ^enterprise_id} = :sys.get_state(pid)
  end

  test "scales capacity and updates the security configuration", %{
    enterprise_id: enterprise_id,
    pid: pid
  } do
    assert {:ok, scaled} =
             CognitiveAgents.scale_cognitive_capacity(enterprise_id, %{target_capacity: 4})

    assert scaled.target_capacity == 4
    assert scaled.cost_impact.additional_monthly_cost == 4 * 1000.0
    assert :sys.get_state(pid).security_config.enhanced_encryption
  end
end
