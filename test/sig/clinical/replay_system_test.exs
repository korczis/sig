Code.require_file("../compliance/support/trait_agents.exs", __DIR__)

defmodule Sig.Clinical.ReplaySystemTest do
  use ExUnit.Case, async: false

  alias Sig.Clinical.ReplaySystem
  alias Sig.Test.TraitAgents

  @moduletag :capture_log

  @hipaa_info %{
    business_associate_agreement: true,
    privacy_officer_designated: true,
    staff_hipaa_training: true,
    technical_safeguards: true,
    administrative_safeguards: true,
    physical_safeguards: true,
    privacy_officer: "officer@example.edu"
  }

  @participants [%{id: "p1", level: :resident, specialty: :cardiology}]
  @instructor %{id: "dr1"}

  setup do
    TraitAgents.start_registries!([
      Sig.TraitRegistry,
      Sig.ClinicalRegistry,
      Sig.ComplianceRegistry
    ])

    system_id = TraitAgents.uid("clinical")

    TraitAgents.start_engines!([
      "clinical_agent_#{system_id}",
      "compliance_agent_clinical_compliance_#{system_id}",
      "instructor_dr1",
      "trainee_p1",
      "patient_patient_communication_1",
      "facilitator_patient_communication"
    ])

    pid = start_supervised!({ReplaySystem, system_id: system_id})

    %{system_id: system_id, pid: pid}
  end

  defp licensed_session(system_id) do
    assert {:ok, _} =
             ReplaySystem.setup_institutional_license(
               system_id,
               "inst1",
               :medical_school_basic,
               @hipaa_info
             )

    assert {:ok, session} =
             ReplaySystem.start_clinical_scenario(
               system_id,
               "inst1",
               :patient_communication,
               @participants,
               @instructor
             )

    session
  end

  test "keeps the trait agent id it initialized", %{system_id: system_id, pid: pid} do
    assert :sys.get_state(pid).clinical_agent_id == "clinical_agent_#{system_id}"
  end

  test "enables HIPAA on its compliance monitor", %{system_id: system_id, pid: pid} do
    monitor_id = "clinical_compliance_#{system_id}"
    assert :sys.get_state(pid).compliance_monitor == monitor_id

    status = Sig.Compliance.AIMonitor.get_compliance_status(monitor_id)
    assert :hipaa in status.enabled_frameworks
  end

  test "refuses a license without every HIPAA safeguard", %{system_id: system_id} do
    assert {:error, {:hipaa_compliance_incomplete, [:physical_safeguards]}} =
             ReplaySystem.setup_institutional_license(
               system_id,
               "inst1",
               :medical_school_basic,
               Map.put(@hipaa_info, :physical_safeguards, false)
             )
  end

  test "starts a scenario with instructor, trainee, patient and facilitator agents", %{
    system_id: system_id,
    pid: pid
  } do
    session = licensed_session(system_id)

    assert session.scenario_type == :patient_communication
    assert session.monitoring.hipaa_monitoring
    assert session.clinical_agents.instructor.agent_id == "instructor_dr1"
    assert [%{agent_id: "trainee_p1"}] = session.clinical_agents.participants
    assert [%{agent_id: "patient_patient_communication_1"}] = session.clinical_agents.patients

    assert session.clinical_agents.scenario_facilitator.agent_id ==
             "facilitator_patient_communication"

    assert map_size(:sys.get_state(pid).clinical_sessions) == 1
  end

  test "records, analyzes and exports a session", %{system_id: system_id, pid: pid} do
    session = licensed_session(system_id)

    assert {:ok, recording} =
             ReplaySystem.record_clinical_session(system_id, session.session_id, %{
               retention_days: 30
             })

    assert recording.recording_id == "rec_" <> session.session_id
    assert recording.retention_period == 30
    assert recording.access_controls.authorized_personnel == ["dr1"]

    assert {:ok, analysis} =
             ReplaySystem.analyze_session_replay(
               system_id,
               session.session_id,
               :communication_assessment
             )

    assert analysis.analysis_type == :communication_assessment

    assert {:ok, export} =
             ReplaySystem.export_clinical_data(system_id, "inst1", %{
               export_type: :research,
               date_range: :all,
               anonymization_level: :full
             })

    assert [%{session_type: :patient_communication, duration: 30}] = export.exported_sessions

    assert ReplaySystem.get_competency_assessment(
             system_id,
             "p1",
             [:patient_communication],
             :last_30_days
           )

    send(pid, :generate_clinical_report)
    assert %{system_id: ^system_id} = :sys.get_state(pid)
  end

  test "refuses to record an unknown session", %{system_id: system_id} do
    assert {:error, :recording_not_allowed} =
             ReplaySystem.record_clinical_session(system_id, "nope", %{})
  end
end
