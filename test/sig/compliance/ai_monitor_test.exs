Code.require_file("support/trait_agents.exs", __DIR__)
Code.require_file("../deploy/support/http_stub.exs", __DIR__)

defmodule Sig.Compliance.AIMonitorTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Sig.Compliance.AIMonitor
  alias Sig.Test.{HTTPStub, TraitAgents}

  setup do
    TraitAgents.start_registries!([Sig.TraitRegistry, Sig.ComplianceRegistry])
    monitor_id = TraitAgents.uid("monitor")
    TraitAgents.start_engines!("compliance_agent_#{monitor_id}")

    capture_log(fn ->
      start_supervised!({AIMonitor, monitor_id: monitor_id, organization_id: "org"})
    end)

    %{monitor_id: monitor_id}
  end

  defp only(monitor_id, framework) do
    AIMonitor.enable_framework(monitor_id, framework)
    AIMonitor.disable_framework(monitor_id, :gdpr)
  end

  test "keeps the trait agent id it initialized", %{monitor_id: monitor_id} do
    status = AIMonitor.get_compliance_status(monitor_id)
    assert status.compliance_agent_id == "compliance_agent_#{monitor_id}"
    assert status.enabled_frameworks == [:gdpr]
  end

  describe "PCI DSS scanning" do
    test "flags cardholder data under :pci_dss", %{monitor_id: monitor_id} do
      only(monitor_id, :pci_dss)

      result = AIMonitor.scan_message(monitor_id, "Please send the cardholder data and the CVV")

      assert result.triggered_frameworks == [:pci_dss]
      patterns = Enum.map(result.violations, & &1.pattern)
      assert "cardholder.*data" in patterns
      assert "cvv" in patterns
      assert Enum.all?(result.violations, &(&1.framework == :pci_dss))
    end

    test "no longer matches words that merely contain \"pan\"", %{monitor_id: monitor_id} do
      only(monitor_id, :pci_dss)

      result = AIMonitor.scan_message(monitor_id, "Our company opened a panel in Japan")

      assert result.violations == []
      assert result.triggered_frameworks == []
    end
  end

  test "adds the long-message insight", %{monitor_id: monitor_id} do
    long = "personal data " <> String.duplicate("x", 1_000)

    result = AIMonitor.scan_message(monitor_id, long, %{channel: "#general"})

    assert result.context_analysis =~ "Long message detected"
    assert result.context_analysis =~ "GDPR compliance required"

    short = AIMonitor.scan_message(monitor_id, "personal data", %{channel: "#general"})
    refute short.context_analysis =~ "Long message detected"
  end

  test "posts alerts to Slack, Teams and webhook channels through Req", %{monitor_id: monitor_id} do
    url = HTTPStub.start_recorder!()
    AIMonitor.set_alert_channel(monitor_id, :slack, url <> "/slack")
    AIMonitor.set_alert_channel(monitor_id, :teams, url <> "/teams")
    AIMonitor.set_alert_channel(monitor_id, :webhook, url <> "/webhook")
    only(monitor_id, :pci_dss)

    result =
      AIMonitor.scan_message(monitor_id, "my credit card is 4111 1111 1111 1111", %{
        channel: "#public",
        message: "my credit card"
      })

    assert result.risk_score >= 0.7

    bodies =
      for _ <- 1..3, into: %{} do
        assert_receive {:http_request, "POST", path, headers, _query, body}, 2_000
        assert {"content-type", "application/json"} in headers
        {path, Jason.decode!(body)}
      end

    assert bodies["/slack"]["text"] =~ "Compliance Violation Detected"
    assert bodies["/teams"]["@type"] == "MessageCard"
    assert bodies["/webhook"]["type"] == "compliance_violation"
    assert bodies["/webhook"]["frameworks"] == ["pci_dss"]

    report = AIMonitor.get_violation_report(monitor_id)
    assert "Review payment processing security measures" in report.recommendations
  end
end
