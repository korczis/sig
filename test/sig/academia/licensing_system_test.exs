Code.require_file("../compliance/support/trait_agents.exs", __DIR__)

defmodule Sig.Academia.LicensingSystemTest do
  use ExUnit.Case, async: false

  alias Sig.Academia.LicensingSystem
  alias Sig.Test.TraitAgents

  @moduletag :capture_log

  setup do
    TraitAgents.start_registries!([Sig.TraitRegistry, Sig.AcademiaRegistry])
    institution_id = TraitAgents.uid("edu")
    TraitAgents.start_engines!("edu_agent_#{institution_id}")

    pid =
      start_supervised!({LicensingSystem, institution_id: institution_id, license_type: :basic})

    %{institution_id: institution_id, pid: pid}
  end

  test "keeps the trait agent id it initialized", %{institution_id: institution_id, pid: pid} do
    assert :sys.get_state(pid).licensing_agent_id == "edu_agent_#{institution_id}"
  end

  test "owns the educational sessions it starts", %{institution_id: institution_id, pid: pid} do
    TraitAgents.start_engines!(["instructor_prof", "student_s1", "student_s2"])

    assert {:ok, session} =
             LicensingSystem.start_educational_scenario(
               institution_id,
               :business_negotiation,
               "prof",
               ["s1", "s2"]
             )

    assert "edu_session_" <> _ = session.session_id
    assert session.scenario_type == :business_negotiation
    assert session.institution_id == institution_id
    assert session.status == :active
    assert session.participants.instructor.agent_id == "instructor_prof"
    assert Enum.map(session.participants.students, & &1.agent_id) == ["student_s1", "student_s2"]

    %{active_scenarios: active} = :sys.get_state(pid)
    assert %{session_data: ^session, student_ids: ["s1", "s2"]} = active[session.session_id]
  end

  test "refuses unknown scenarios and too many students", %{institution_id: institution_id} do
    assert {:error, :unknown_scenario} =
             LicensingSystem.start_educational_scenario(institution_id, :astrology, "p", [])

    students = for n <- 1..51, do: "s#{n}"

    assert {:error, :user_limit_exceeded} =
             LicensingSystem.start_educational_scenario(
               institution_id,
               :business_negotiation,
               "p",
               students
             )
  end
end
