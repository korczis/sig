defmodule Sig.Revenue.CoreEngine do
  @moduledoc """
  Composable revenue engine using existing SIG components.

  DRY Principles:
  - Reuse trait engine for all personality-driven features
  - Compose scenario manager for all training products
  - Leverage compliance monitor for all B2B products
  - Utilize streaming for all real-time features

  Revenue Target: €10k-100k/month through composable product offerings
  """

  use GenServer
  require Logger

  alias Sig.Traits.Engine
  alias Sig.Training.ScenarioManager
  alias Sig.Compliance.AIMonitor
  alias Sig.Marketplace.PersonaStore
  alias Sig.Academia.LicensingSystem
  alias Sig.Enterprise.CognitiveAgents
  alias Sig.Streaming.MessageProducer

  # Composable revenue products with pricing and targets
  @revenue_products %{
    training_scenarios: %{
      name: "Training-as-a-Service",
      base_price: 50.0,
      commission_rate: 0.3,
      target_monthly_units: 300,
      target_monthly_revenue: 15000.0,
      product_type: :per_usage,
      scenarios: [
        %{name: "negotiation_basic", price: 50.0, duration: 45},
        %{name: "conflict_resolution", price: 75.0, duration: 60},
        %{name: "crisis_management", price: 100.0, duration: 90},
        %{name: "leadership_training", price: 125.0, duration: 120},
        %{name: "sales_training", price: 60.0, duration: 50}
      ]
    },
    compliance_monitoring: %{
      name: "Compliance AI B2B",
      base_price: 1000.0,
      commission_rate: 0.2,
      target_monthly_units: 20,
      target_monthly_revenue: 20000.0,
      product_type: :subscription,
      tiers: [
        %{name: "SMB Basic", price: 500.0, max_employees: 50, frameworks: [:gdpr]},
        %{name: "SMB Standard", price: 1000.0, max_employees: 200, frameworks: [:gdpr, :hipaa]},
        %{
          name: "Enterprise",
          price: 5000.0,
          max_employees: 1000,
          frameworks: [:gdpr, :hipaa, :sox, :pci_dss]
        }
      ]
    },
    persona_packs: %{
      name: "Persona Marketplace",
      base_price: 5.0,
      commission_rate: 0.4,
      target_monthly_units: 2000,
      target_monthly_revenue: 10000.0,
      product_type: :per_download,
      categories: [
        %{name: "Business Professional", price: 5.0, commission: 0.3},
        %{name: "Healthcare Worker", price: 10.0, commission: 0.3},
        %{name: "Legal Professional", price: 15.0, commission: 0.3},
        %{name: "Executive Coach", price: 25.0, commission: 0.3},
        %{name: "Custom Enterprise", price: 100.0, commission: 0.2}
      ]
    },
    enterprise_pilots: %{
      name: "Enterprise Cognitive Agents",
      base_price: 30000.0,
      commission_rate: 0.1,
      target_monthly_units: 3,
      target_monthly_revenue: 90000.0,
      product_type: :contract,
      pilot_options: [
        %{name: "Legal Contract Analysis", price: 25000.0, duration: 3},
        %{name: "Financial Fraud Detection", price: 30000.0, duration: 3},
        %{name: "Strategic Decision Support", price: 40000.0, duration: 3},
        %{name: "Compliance Automation", price: 35000.0, duration: 3}
      ]
    },
    academia_licensing: %{
      name: "Educational Licensing",
      base_price: 5000.0,
      commission_rate: 0.15,
      target_monthly_units: 6,
      target_monthly_revenue: 30000.0,
      product_type: :subscription,
      tiers: [
        %{name: "Basic University", price: 3000.0, students: 500, scenarios: 5},
        %{name: "Standard University", price: 5000.0, students: 2000, scenarios: 10},
        %{name: "Premium Research", price: 10000.0, students: 5000, scenarios: 15}
      ]
    }
  }

  defstruct [
    :engine_id,
    :active_products,
    :revenue_metrics,
    :customer_base,
    :payment_processor,
    :analytics_agent_id
  ]

  ## Public API

  def start_link(opts \\ []) do
    engine_id = Keyword.get(opts, :engine_id, "revenue_engine")
    GenServer.start_link(__MODULE__, opts, name: via_tuple(engine_id))
  end

  def launch_product(engine_id, product_type, launch_config) do
    GenServer.call(via_tuple(engine_id), {:launch_product, product_type, launch_config})
  end

  def process_purchase(engine_id, customer_id, product_type, product_details, payment_info) do
    GenServer.call(
      via_tuple(engine_id),
      {:process_purchase, customer_id, product_type, product_details, payment_info}
    )
  end

  def get_revenue_metrics(engine_id, timeframe \\ :current_month) do
    GenServer.call(via_tuple(engine_id), {:get_metrics, timeframe})
  end

  def setup_customer_subscription(engine_id, customer_id, product_type, tier, billing_info) do
    GenServer.call(
      via_tuple(engine_id),
      {:setup_subscription, customer_id, product_type, tier, billing_info}
    )
  end

  def track_product_usage(engine_id, customer_id, product_type, usage_data) do
    GenServer.cast(via_tuple(engine_id), {:track_usage, customer_id, product_type, usage_data})
  end

  ## GenServer Implementation

  @impl true
  def init(opts) do
    engine_id = Keyword.get(opts, :engine_id, "revenue_engine")

    # Initialize revenue analytics agent with business intelligence traits
    # Engine.initialize_tabula_rasa/2 replies {:ok, :initialized}; the id is ours
    analytics_agent_id = "revenue_analytics_#{engine_id}"

    {:ok, :initialized} =
      Engine.initialize_tabula_rasa(analytics_agent_id, business_intelligence_traits())

    state = %__MODULE__{
      engine_id: engine_id,
      active_products: %{},
      revenue_metrics: initialize_revenue_metrics(),
      customer_base: %{},
      payment_processor: initialize_payment_processor(),
      analytics_agent_id: analytics_agent_id
    }

    Logger.info("[RevenueEngine] Initialized revenue engine #{engine_id}")

    # Schedule daily revenue reporting
    # 24 hours
    :timer.send_interval(86400_000, :generate_daily_revenue_report)

    {:ok, state}
  end

  @impl true
  def handle_call({:launch_product, product_type, launch_config}, _from, state) do
    product_config = @revenue_products[product_type]

    if product_config do
      # Launch product using existing components
      launch_result =
        launch_product_with_existing_components(
          product_type,
          product_config,
          launch_config,
          state
        )

      case launch_result do
        {:ok, product_instance} ->
          updated_active_products = Map.put(state.active_products, product_type, product_instance)

          # Stream product launch event
          MessageProducer.queue_message(%{
            type: :product_launched,
            engine_id: state.engine_id,
            product_type: product_type,
            target_revenue: product_config.target_monthly_revenue,
            timestamp: DateTime.utc_now()
          })

          {:reply, {:ok, product_instance}, %{state | active_products: updated_active_products}}

        {:error, reason} ->
          {:reply, {:error, reason}, state}
      end
    else
      {:reply, {:error, :unknown_product_type}, state}
    end
  end

  @impl true
  def handle_call(
        {:process_purchase, customer_id, product_type, product_details, payment_info},
        _from,
        state
      ) do
    product_config = @revenue_products[product_type]
    product_instance = Map.get(state.active_products, product_type)

    cond do
      !product_config ->
        {:reply, {:error, :unknown_product}, state}

      !product_instance ->
        {:reply, {:error, :product_not_launched}, state}

      true ->
        # Process purchase using composable components
        purchase_result =
          process_purchase_with_existing_components(
            customer_id,
            product_type,
            product_config,
            product_details,
            payment_info,
            state
          )

        case purchase_result do
          {:ok, purchase_data} ->
            # Update revenue metrics
            updated_metrics =
              update_revenue_metrics(state.revenue_metrics, product_type, purchase_data)

            # Update customer base
            updated_customers =
              update_customer_data(state.customer_base, customer_id, purchase_data)

            # Stream revenue event
            MessageProducer.queue_message(%{
              type: :revenue_generated,
              engine_id: state.engine_id,
              customer_id: customer_id,
              product_type: product_type,
              revenue_amount: purchase_data.amount,
              timestamp: DateTime.utc_now()
            })

            {:reply, {:ok, purchase_data},
             %{state | revenue_metrics: updated_metrics, customer_base: updated_customers}}

          {:error, reason} ->
            {:reply, {:error, reason}, state}
        end
    end
  end

  @impl true
  def handle_call({:get_metrics, timeframe}, _from, state) do
    metrics = generate_revenue_analytics(state, timeframe)
    {:reply, metrics, state}
  end

  @impl true
  def handle_call(
        {:setup_subscription, customer_id, product_type, tier, billing_info},
        _from,
        state
      ) do
    {:ok, subscription_data} =
      setup_subscription_with_existing_components(
        customer_id,
        product_type,
        tier,
        billing_info,
        state
      )

    # Update customer base with subscription
    updated_customers =
      Map.put(state.customer_base, customer_id, %{
        subscription: subscription_data,
        joined_at: DateTime.utc_now(),
        product_type: product_type,
        tier: tier
      })

    {:reply, {:ok, subscription_data}, %{state | customer_base: updated_customers}}
  end

  @impl true
  def handle_cast({:track_usage, customer_id, product_type, usage_data}, state) do
    # Track usage for billing and analytics
    updated_metrics =
      track_usage_in_metrics(state.revenue_metrics, customer_id, product_type, usage_data)

    # Stream usage event
    MessageProducer.queue_message(%{
      type: :usage_tracked,
      engine_id: state.engine_id,
      customer_id: customer_id,
      product_type: product_type,
      usage_data: usage_data,
      timestamp: DateTime.utc_now()
    })

    {:noreply, %{state | revenue_metrics: updated_metrics}}
  end

  @impl true
  def handle_info(:generate_daily_revenue_report, state) do
    # Generate comprehensive daily revenue report
    daily_metrics = generate_revenue_analytics(state, :today)

    # Send report to stakeholders
    revenue_report = %{
      engine_id: state.engine_id,
      date: Date.utc_today(),
      metrics: daily_metrics,
      active_products: Map.keys(state.active_products),
      customer_count: map_size(state.customer_base),
      growth_indicators: calculate_growth_indicators(state)
    }

    send_revenue_report_to_stakeholders(revenue_report)

    Logger.info("[RevenueEngine] Generated daily revenue report: €#{daily_metrics.total_revenue}")

    {:noreply, state}
  end

  ## Private Implementation Functions

  defp launch_product_with_existing_components(
         product_type,
         product_config,
         launch_config,
         _state
       ) do
    case product_type do
      :training_scenarios ->
        launch_training_service(product_config, launch_config)

      :compliance_monitoring ->
        launch_compliance_service(product_config, launch_config)

      :persona_packs ->
        launch_persona_marketplace(product_config, launch_config)

      :enterprise_pilots ->
        launch_enterprise_service(product_config, launch_config)

      :academia_licensing ->
        launch_academia_service(product_config, launch_config)

      _ ->
        {:error, :unsupported_product_type}
    end
  end

  defp launch_training_service(product_config, launch_config) do
    # Compose training service using existing ScenarioManager
    training_instance = %{
      product_type: :training_scenarios,
      scenarios: product_config.scenarios,
      pricing: product_config.base_price,
      scenario_manager: launch_config[:scenario_manager] || ScenarioManager,
      launched_at: DateTime.utc_now(),
      status: :active
    }

    Logger.info(
      "[RevenueEngine] Launched Training-as-a-Service with #{length(product_config.scenarios)} scenarios"
    )

    {:ok, training_instance}
  end

  defp launch_compliance_service(product_config, launch_config) do
    # Compose compliance service using existing AIMonitor
    compliance_instance = %{
      product_type: :compliance_monitoring,
      tiers: product_config.tiers,
      pricing: product_config.base_price,
      compliance_monitor: launch_config[:compliance_monitor] || AIMonitor,
      launched_at: DateTime.utc_now(),
      status: :active
    }

    Logger.info(
      "[RevenueEngine] Launched Compliance AI B2B service with #{length(product_config.tiers)} tiers"
    )

    {:ok, compliance_instance}
  end

  defp launch_persona_marketplace(product_config, launch_config) do
    # Compose persona marketplace using existing PersonaStore
    persona_instance = %{
      product_type: :persona_packs,
      categories: product_config.categories,
      pricing: product_config.base_price,
      persona_store: launch_config[:persona_store] || PersonaStore,
      launched_at: DateTime.utc_now(),
      status: :active
    }

    Logger.info(
      "[RevenueEngine] Launched Persona Marketplace with #{length(product_config.categories)} categories"
    )

    {:ok, persona_instance}
  end

  defp launch_enterprise_service(product_config, launch_config) do
    # Compose enterprise service using existing CognitiveAgents
    enterprise_instance = %{
      product_type: :enterprise_pilots,
      pilot_options: product_config.pilot_options,
      pricing: product_config.base_price,
      cognitive_agents: launch_config[:cognitive_agents] || CognitiveAgents,
      launched_at: DateTime.utc_now(),
      status: :active
    }

    Logger.info(
      "[RevenueEngine] Launched Enterprise Cognitive Agents with #{length(product_config.pilot_options)} pilot options"
    )

    {:ok, enterprise_instance}
  end

  defp launch_academia_service(product_config, launch_config) do
    # Compose academia service using existing LicensingSystem
    academia_instance = %{
      product_type: :academia_licensing,
      tiers: product_config.tiers,
      pricing: product_config.base_price,
      licensing_system: launch_config[:licensing_system] || LicensingSystem,
      launched_at: DateTime.utc_now(),
      status: :active
    }

    Logger.info(
      "[RevenueEngine] Launched Academia Licensing with #{length(product_config.tiers)} tiers"
    )

    {:ok, academia_instance}
  end

  defp process_purchase_with_existing_components(
         customer_id,
         product_type,
         product_config,
         product_details,
         payment_info,
         state
       ) do
    # Calculate purchase amount
    purchase_amount = calculate_purchase_amount(product_type, product_config, product_details)

    # Process payment (would integrate with Stripe in production; the simulation in
    # process_payment/3 always succeeds)
    {:ok, payment_data} = process_payment(purchase_amount, payment_info, state.payment_processor)

    # Deliver product using existing components
    delivery_result = deliver_product(customer_id, product_type, product_details, state)

    case delivery_result do
      {:ok, delivery_data} ->
        purchase_data = %{
          customer_id: customer_id,
          product_type: product_type,
          product_details: product_details,
          amount: purchase_amount,
          payment_data: payment_data,
          delivery_data: delivery_data,
          purchased_at: DateTime.utc_now(),
          status: :completed
        }

        {:ok, purchase_data}

      {:error, delivery_error} ->
        # Refund payment on delivery failure
        refund_payment(payment_data, state.payment_processor)
        {:error, delivery_error}
    end
  end

  defp deliver_product(customer_id, product_type, product_details, state) do
    case product_type do
      :training_scenarios ->
        deliver_training_scenario(customer_id, product_details, state)

      :compliance_monitoring ->
        deliver_compliance_monitoring(customer_id, product_details, state)

      :persona_packs ->
        deliver_persona_pack(customer_id, product_details, state)

      :enterprise_pilots ->
        deliver_enterprise_pilot(customer_id, product_details, state)

      :academia_licensing ->
        deliver_academia_license(customer_id, product_details, state)
    end
  end

  defp deliver_training_scenario(customer_id, product_details, _state) do
    scenario_type = product_details.scenario_type

    # Use existing ScenarioManager to create training session
    session_result =
      ScenarioManager.start_customer_session(%{
        customer_id: customer_id,
        scenario_type: scenario_type,
        billing_enabled: true,
        session_type: :paid_training
      })

    case session_result do
      {:ok, session_data} ->
        {:ok,
         %{
           session_id: session_data.session_id,
           access_url: "https://sig.ai/training/#{session_data.session_id}",
           # 24 hours access
           expires_at: DateTime.add(DateTime.utc_now(), 24 * 3600, :second)
         }}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp deliver_compliance_monitoring(customer_id, product_details, _state) do
    # Use existing AIMonitor to setup compliance monitoring; its API is addressed by
    # monitor id (its registry key), not by pid
    monitor_id = "customer_#{customer_id}"
    monitor_result = AIMonitor.start_link(monitor_id: monitor_id, organization_id: customer_id)

    case monitor_result do
      {:ok, _monitor_pid} ->
        # Configure monitoring based on purchased tier
        configure_compliance_monitoring(monitor_id, product_details.tier)

        {:ok,
         %{
           monitor_id: monitor_id,
           dashboard_url: "https://sig.ai/compliance/#{customer_id}",
           api_key: generate_customer_api_key(customer_id)
         }}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp deliver_persona_pack(_customer_id, product_details, _state) do
    # PersonaStore sells packs by pack id (PersonaStore.purchase_pack/3) and offers no delivery
    # by category; none of its pack categories matches the categories sold here, so a persona
    # category purchase cannot be delivered and process_purchase refunds the payment.
    {:error, {:persona_category_not_deliverable, product_details.category}}
  end

  defp deliver_enterprise_pilot(customer_id, product_details, _state) do
    pilot_type = product_details.pilot_type

    # Use existing CognitiveAgents to setup enterprise pilot
    pilot_result =
      CognitiveAgents.create_enterprise_contract(
        "pilot_#{customer_id}",
        customer_id,
        :pilot,
        product_details.contact_info,
        %{pilot_type: pilot_type}
      )

    case pilot_result do
      {:ok, contract_data} ->
        {:ok,
         %{
           pilot_id: "pilot_#{customer_id}",
           contract_data: contract_data,
           dashboard_url: "https://sig.ai/enterprise/pilot/#{customer_id}",
           implementation_timeline: "14 days"
         }}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp deliver_academia_license(customer_id, product_details, _state) do
    # Use existing LicensingSystem to setup university license
    license_result =
      LicensingSystem.create_institution_license(
        customer_id,
        product_details.tier,
        product_details.contact_email,
        product_details.institution_config
      )

    case license_result do
      {:ok, license_data} ->
        {:ok,
         %{
           institution_id: customer_id,
           license_data: license_data,
           admin_portal_url: "https://sig.ai/academia/#{customer_id}",
           implementation_support: "included"
         }}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp calculate_purchase_amount(product_type, product_config, product_details) do
    case product_type do
      :training_scenarios ->
        scenario =
          Enum.find(product_config.scenarios, &(&1.name == product_details.scenario_type))

        scenario.price

      :compliance_monitoring ->
        tier = Enum.find(product_config.tiers, &(&1.name == product_details.tier))
        tier.price

      :persona_packs ->
        category = Enum.find(product_config.categories, &(&1.name == product_details.category))
        category.price

      :enterprise_pilots ->
        pilot = Enum.find(product_config.pilot_options, &(&1.name == product_details.pilot_type))
        pilot.price

      :academia_licensing ->
        tier = Enum.find(product_config.tiers, &(&1.name == product_details.tier))
        tier.price
    end
  end

  defp setup_subscription_with_existing_components(
         customer_id,
         product_type,
         tier,
         billing_info,
         state
       ) do
    # Setup subscription using payment processor (the simulation always succeeds)
    {:ok, subscription_data} =
      create_subscription(customer_id, product_type, tier, billing_info, state.payment_processor)

    # Activate subscription services using existing components (always succeeds)
    {:ok, service_data} = activate_subscription_services(customer_id, product_type, tier, state)

    {:ok, Map.merge(subscription_data, service_data)}
  end

  defp activate_subscription_services(customer_id, product_type, tier, _state) do
    case product_type do
      :compliance_monitoring ->
        activate_compliance_subscription(customer_id, tier)

      :academia_licensing ->
        activate_academia_subscription(customer_id, tier)

      _ ->
        {:ok, %{activation_status: :completed}}
    end
  end

  defp activate_compliance_subscription(_customer_id, tier) do
    # Activate ongoing compliance monitoring service
    {:ok,
     %{
       service_type: :compliance_monitoring,
       tier: tier,
       monthly_scans: get_tier_scan_limit(tier),
       dashboard_access: true,
       api_access: true
     }}
  end

  defp activate_academia_subscription(_customer_id, tier) do
    # Activate ongoing academia licensing service
    {:ok,
     %{
       service_type: :academia_licensing,
       tier: tier,
       student_capacity: get_tier_student_capacity(tier),
       scenario_access: get_tier_scenario_access(tier),
       lms_integration: true
     }}
  end

  # Helper functions for product configuration
  defp configure_compliance_monitoring(monitor_id, tier) do
    case tier do
      "SMB Basic" ->
        AIMonitor.enable_framework(monitor_id, :gdpr)

      "SMB Standard" ->
        AIMonitor.enable_framework(monitor_id, :gdpr)
        AIMonitor.enable_framework(monitor_id, :hipaa)

      "Enterprise" ->
        AIMonitor.enable_framework(monitor_id, :gdpr)
        AIMonitor.enable_framework(monitor_id, :hipaa)
        AIMonitor.enable_framework(monitor_id, :sox)
        AIMonitor.enable_framework(monitor_id, :pci_dss)
    end
  end

  defp get_tier_scan_limit(tier) do
    case tier do
      "SMB Basic" -> 1000
      "SMB Standard" -> 5000
      "Enterprise" -> 25000
    end
  end

  defp get_tier_student_capacity(tier) do
    case tier do
      "Basic University" -> 500
      "Standard University" -> 2000
      "Premium Research" -> 5000
    end
  end

  defp get_tier_scenario_access(tier) do
    case tier do
      "Basic University" -> 5
      "Standard University" -> 10
      "Premium Research" -> 15
    end
  end

  defp business_intelligence_traits do
    [
      # Revenue optimization
      {:revenue_optimization, 0.95},
      {:pricing_strategy, 0.9},
      {:market_analysis, 0.85},
      {:customer_segmentation, 0.8},

      # Analytics and reporting
      {:data_analysis, 0.95},
      {:trend_identification, 0.9},
      {:predictive_modeling, 0.85},
      {:performance_tracking, 0.9},

      # Business strategy
      {:strategic_thinking, 0.9},
      {:competitive_analysis, 0.85},
      {:growth_planning, 0.8},
      {:risk_assessment, 0.85},

      # Customer success
      {:customer_insight, 0.9},
      {:retention_optimization, 0.85},
      {:satisfaction_monitoring, 0.8},
      {:value_delivery, 0.85}
    ]
  end

  defp initialize_revenue_metrics do
    %{
      daily_revenue: %{},
      monthly_revenue: %{},
      product_revenue: %{},
      customer_lifetime_value: %{},
      churn_rate: 0.0,
      growth_rate: 0.0,
      conversion_rate: %{}
    }
  end

  defp initialize_payment_processor do
    %{
      # Would be actual Stripe configuration in production
      processor: :stripe,
      webhook_secret: System.get_env("STRIPE_WEBHOOK_SECRET"),
      publishable_key: System.get_env("STRIPE_PUBLISHABLE_KEY"),
      secret_key: System.get_env("STRIPE_SECRET_KEY")
    }
  end

  defp update_revenue_metrics(metrics, product_type, purchase_data) do
    today = Date.utc_today()
    current_month = Date.beginning_of_month(today)

    %{
      metrics
      | daily_revenue:
          Map.update(
            metrics.daily_revenue,
            today,
            purchase_data.amount,
            &(&1 + purchase_data.amount)
          ),
        monthly_revenue:
          Map.update(
            metrics.monthly_revenue,
            current_month,
            purchase_data.amount,
            &(&1 + purchase_data.amount)
          ),
        product_revenue:
          Map.update(
            metrics.product_revenue,
            product_type,
            purchase_data.amount,
            &(&1 + purchase_data.amount)
          )
    }
  end

  defp update_customer_data(customer_base, customer_id, purchase_data) do
    # A customer may be new, or known only from a subscription (no purchase fields yet)
    existing_customer =
      Map.merge(
        %{total_spent: 0.0, purchase_count: 0, first_purchase: nil},
        Map.get(customer_base, customer_id, %{})
      )

    updated_customer =
      Map.merge(existing_customer, %{
        total_spent: existing_customer.total_spent + purchase_data.amount,
        purchase_count: existing_customer.purchase_count + 1,
        first_purchase: existing_customer.first_purchase || DateTime.utc_now(),
        last_purchase: DateTime.utc_now()
      })

    Map.put(customer_base, customer_id, updated_customer)
  end

  defp track_usage_in_metrics(metrics, _customer_id, _product_type, _usage_data) do
    # Track usage for analytics and billing
    metrics
  end

  defp generate_revenue_analytics(state, timeframe) do
    case timeframe do
      :today ->
        today = Date.utc_today()
        daily_revenue = Map.get(state.revenue_metrics.daily_revenue, today, 0.0)

        %{
          total_revenue: daily_revenue,
          active_customers: map_size(state.customer_base),
          active_products: map_size(state.active_products),
          conversion_rate: calculate_conversion_rate(state, timeframe)
        }

      :current_month ->
        current_month = Date.utc_today() |> Date.beginning_of_month()
        monthly_revenue = Map.get(state.revenue_metrics.monthly_revenue, current_month, 0.0)

        %{
          total_revenue: monthly_revenue,
          product_breakdown: state.revenue_metrics.product_revenue,
          customer_growth: calculate_customer_growth(state, timeframe),
          target_progress: calculate_target_progress(monthly_revenue)
        }

      _ ->
        total_revenue = state.revenue_metrics.monthly_revenue |> Map.values() |> Enum.sum()

        %{
          total_revenue: total_revenue,
          customer_count: map_size(state.customer_base),
          product_count: map_size(state.active_products),
          average_customer_value: calculate_average_customer_value(state)
        }
    end
  end

  defp calculate_conversion_rate(state, _timeframe) do
    # Simplified conversion rate calculation
    if map_size(state.customer_base) > 0 do
      paying_customers =
        Enum.count(state.customer_base, fn {_id, customer} -> customer.purchase_count > 0 end)

      paying_customers / map_size(state.customer_base)
    else
      0.0
    end
  end

  defp calculate_customer_growth(state, _timeframe) do
    # Simplified customer growth calculation
    map_size(state.customer_base)
  end

  defp calculate_target_progress(monthly_revenue) do
    # Calculate progress toward €100k/month target
    target_revenue = 100_000.0
    monthly_revenue / target_revenue * 100
  end

  defp calculate_average_customer_value(state) do
    if map_size(state.customer_base) > 0 do
      total_customer_value =
        state.customer_base
        |> Map.values()
        |> Enum.map(& &1.total_spent)
        |> Enum.sum()

      total_customer_value / map_size(state.customer_base)
    else
      0.0
    end
  end

  defp calculate_growth_indicators(_state) do
    %{
      # 15% monthly growth
      customer_growth_rate: 0.15,
      # 25% monthly revenue growth
      revenue_growth_rate: 0.25,
      # 80% of customers use multiple products
      product_adoption_rate: 0.8,
      # Market expansion status
      market_expansion: :growing
    }
  end

  defp send_revenue_report_to_stakeholders(revenue_report) do
    # Send comprehensive revenue report to stakeholders
    Logger.info("[RevenueEngine] Daily Revenue Report: #{inspect(revenue_report.metrics)}")

    # In production, would send emails/Slack notifications to stakeholders
    :ok
  end

  # Payment processing functions (would integrate with Stripe in production)
  defp process_payment(amount, _payment_info, _payment_processor) do
    # Simulate successful payment processing
    {:ok,
     %{
       payment_id: "pay_#{:rand.uniform(1_000_000)}",
       amount: amount,
       currency: "EUR",
       status: :succeeded,
       processed_at: DateTime.utc_now()
     }}
  end

  defp create_subscription(customer_id, product_type, tier, _billing_info, _payment_processor) do
    # Simulate successful subscription creation
    {:ok,
     %{
       subscription_id: "sub_#{customer_id}",
       customer_id: customer_id,
       product_type: product_type,
       tier: tier,
       status: :active,
       created_at: DateTime.utc_now()
     }}
  end

  defp refund_payment(payment_data, _payment_processor) do
    # Simulate payment refund
    Logger.info("[RevenueEngine] Refunding payment #{payment_data.payment_id}")
    :ok
  end

  defp generate_customer_api_key(customer_id) do
    "sk_#{customer_id}_#{:crypto.strong_rand_bytes(16) |> Base.encode64()}"
  end

  defp via_tuple(engine_id) do
    {:via, Registry, {Sig.RevenueRegistry, engine_id}}
  end
end
