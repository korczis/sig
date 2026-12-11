Code.require_file("../compliance/support/trait_agents.exs", __DIR__)

defmodule Sig.Revenue.CoreEngineTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  require Logger

  alias Sig.Revenue.CoreEngine
  alias Sig.Test.TraitAgents

  @moduletag :capture_log

  setup do
    TraitAgents.start_registries!([
      Sig.TraitRegistry,
      Sig.RevenueRegistry,
      Sig.ComplianceRegistry,
      Sig.EnterpriseRegistry,
      Sig.AcademiaRegistry
    ])

    engine_id = TraitAgents.uid("revenue")
    TraitAgents.start_engines!("revenue_analytics_#{engine_id}")
    start_supervised!(Sig.Training.ScenarioManager)
    pid = start_supervised!({CoreEngine, engine_id: engine_id})

    %{engine_id: engine_id, pid: pid}
  end

  defp context_pid(engine_id) do
    [{pid, _}] = Registry.lookup(Sig.RevenueRegistry, engine_id)
    pid
  end

  defp launch(engine_id, product_type) do
    assert {:ok, _instance} = CoreEngine.launch_product(engine_id, product_type, %{})
  end

  test "keeps the trait agent id it initialized", %{engine_id: engine_id, pid: pid} do
    assert :sys.get_state(pid).analytics_agent_id == "revenue_analytics_#{engine_id}"
  end

  describe "process_purchase/5" do
    test "refunds a persona category purchase that cannot be delivered", %{engine_id: engine_id} do
      launch(engine_id, :persona_packs)

      # refund_payment/2 logs at :info, below the test configuration's :warning
      level = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: level) end)

      log =
        capture_log([level: :info], fn ->
          assert {:error, {:persona_category_not_deliverable, "Business Professional"}} =
                   CoreEngine.process_purchase(
                     engine_id,
                     "customer_1",
                     :persona_packs,
                     %{category: "Business Professional"},
                     %{card: "tok"}
                   )
        end)

      assert log =~ "Refunding payment pay_"
    end

    test "delivers a training scenario through ScenarioManager", %{engine_id: engine_id} do
      launch(engine_id, :training_scenarios)

      assert {:ok, purchase} =
               CoreEngine.process_purchase(
                 engine_id,
                 "customer_1",
                 :training_scenarios,
                 %{scenario_type: "negotiation_basic"},
                 %{}
               )

      assert purchase.status == :completed
      assert purchase.amount == 50.0
      assert purchase.payment_data.status == :succeeded
      assert "https://sig.ai/training/" <> session_id = purchase.delivery_data.access_url
      assert purchase.delivery_data.session_id == session_id

      customer = :sys.get_state(context_pid(engine_id)).customer_base["customer_1"]
      assert %{total_spent: 50.0, purchase_count: 1, last_purchase: %DateTime{}} = customer

      assert %{^session_id => %{participants: ["customer_1"]}} =
               :sys.get_state(Sig.Training.ScenarioManager).active_sessions
    end

    test "refunds a training scenario ScenarioManager does not offer", %{engine_id: engine_id} do
      launch(engine_id, :training_scenarios)

      assert {:error, :scenario_not_found} =
               CoreEngine.process_purchase(
                 engine_id,
                 "customer_1",
                 :training_scenarios,
                 %{scenario_type: "sales_training"},
                 %{}
               )
    end

    test "starts compliance monitoring with the tier's frameworks", %{engine_id: engine_id} do
      launch(engine_id, :compliance_monitoring)

      expected = %{
        "SMB Basic" => [:gdpr],
        "SMB Standard" => [:gdpr, :hipaa],
        "Enterprise" => [:gdpr, :hipaa, :pci_dss, :sox]
      }

      for {{tier, frameworks}, n} <- Enum.with_index(expected) do
        customer_id = "cm#{n}"
        TraitAgents.start_engines!("compliance_agent_customer_#{customer_id}")

        assert {:ok, %{delivery_data: delivery}} =
                 CoreEngine.process_purchase(
                   engine_id,
                   customer_id,
                   :compliance_monitoring,
                   %{tier: tier},
                   %{}
                 )

        assert delivery.monitor_id == "customer_#{customer_id}"
        assert String.starts_with?(delivery.api_key, "sk_#{customer_id}_")

        # The monitor is addressed by its id, so the tier's frameworks were enabled
        status = Sig.Compliance.AIMonitor.get_compliance_status(delivery.monitor_id)
        assert Enum.sort(status.enabled_frameworks) == frameworks
      end
    end

    test "creates an enterprise pilot contract", %{engine_id: engine_id} do
      launch(engine_id, :enterprise_pilots)
      enterprise_id = "pilot_c3"

      TraitAgents.start_engines!([
        "enterprise_agent_#{enterprise_id}",
        "compliance_agent_enterprise_compliance_#{enterprise_id}"
      ])

      start_supervised!({Sig.Enterprise.CognitiveAgents, enterprise_id: enterprise_id})

      assert {:ok, %{delivery_data: delivery}} =
               CoreEngine.process_purchase(
                 engine_id,
                 "c3",
                 :enterprise_pilots,
                 %{pilot_type: "Legal Contract Analysis", contact_info: %{}},
                 %{}
               )

      assert delivery.pilot_id == enterprise_id
      assert delivery.contract_data.status == :contract_active
    end

    test "refunds an academia license the licensing system rejects", %{engine_id: engine_id} do
      launch(engine_id, :academia_licensing)
      TraitAgents.start_engines!("edu_agent_c4")
      start_supervised!({Sig.Academia.LicensingSystem, institution_id: "c4"})

      assert {:error, :invalid_license_type} =
               CoreEngine.process_purchase(
                 engine_id,
                 "c4",
                 :academia_licensing,
                 %{
                   tier: "Basic University",
                   contact_email: "dean@example.edu",
                   institution_config: []
                 },
                 %{}
               )
    end
  end

  test "a purchase by a subscribed customer extends the subscription record", %{
    engine_id: engine_id
  } do
    launch(engine_id, :training_scenarios)

    assert {:ok, _} =
             CoreEngine.setup_customer_subscription(engine_id, "c9", :persona_packs, "x", %{})

    assert {:ok, _} =
             CoreEngine.process_purchase(
               engine_id,
               "c9",
               :training_scenarios,
               %{scenario_type: "negotiation_basic"},
               %{}
             )

    customer = :sys.get_state(context_pid(engine_id)).customer_base["c9"]
    assert %{subscription: %{}, total_spent: 50.0, purchase_count: 1} = customer
  end

  describe "setup_customer_subscription/5" do
    test "activates compliance, academia and other subscriptions", %{engine_id: engine_id} do
      assert {:ok, compliance} =
               CoreEngine.setup_customer_subscription(
                 engine_id,
                 "c5",
                 :compliance_monitoring,
                 "SMB Basic",
                 %{}
               )

      assert %{subscription_id: "sub_c5", service_type: :compliance_monitoring} = compliance
      assert compliance.monthly_scans == 1000

      assert {:ok, academia} =
               CoreEngine.setup_customer_subscription(
                 engine_id,
                 "c6",
                 :academia_licensing,
                 "Basic University",
                 %{}
               )

      assert %{student_capacity: 500, scenario_access: 5} = academia

      assert {:ok, %{activation_status: :completed}} =
               CoreEngine.setup_customer_subscription(engine_id, "c7", :persona_packs, "x", %{})
    end
  end

  test "tracks usage and reports growth indicators", %{engine_id: engine_id, pid: pid} do
    assert :ok = CoreEngine.track_product_usage(engine_id, "c8", :training_scenarios, %{n: 1})
    send(pid, :generate_daily_revenue_report)
    assert is_map(CoreEngine.get_revenue_metrics(engine_id, :today))
  end
end
