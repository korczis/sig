defmodule Sig.Marketplace.PersonaStore do
  @moduledoc """
  Persona Packs Store for monetization - Q2 launch target.

  Marketplace for pre-built personas, scenarios, and training content.
  80% probability of 250k €/year revenue with community-driven content.

  Features:
  - Individual persona packs (10-20 €)
  - Scenario bundles (50-100 €)
  - Community contributions (70/30 revenue share)
  - Licensing for enterprise use
  - Version control and updates
  - User ratings and reviews

  Monetization model:
  - Direct sales (B2C): 60% of revenue
  - Enterprise licensing (B2B): 30% of revenue
  - Community marketplace (C2C): 10% of revenue
  """

  use GenServer
  require Logger

  alias Sig.Streaming.MessageProducer

  defstruct [
    :catalog,
    :sales_analytics,
    :community_contributors,
    :enterprise_licenses
  ]

  # Default persona catalog for MVP launch
  @default_catalog %{
    # Negotiation personas
    "tough_negotiator" => %{
      id: "tough_negotiator",
      title: "Tough Business Negotiator",
      description: "Aggressive corporate negotiation style with focus on winning",
      category: :business,
      price_eur: 15,
      author: "sig_official",
      difficulty: :intermediate,
      personality_traits: %{
        aggression: 0.8,
        empathy: 0.2,
        persistence: 0.9,
        flexibility: 0.3
      },
      dialogue_patterns: [
        "That's not acceptable. Here's what I need...",
        "You'll have to do better than that.",
        "This is my final offer.",
        "Take it or leave it."
      ],
      use_cases: [:business_training, :negotiation_practice, :sales_training],
      downloads: 0,
      rating: 4.2
    },
    "diplomatic_mediator" => %{
      id: "diplomatic_mediator",
      title: "International Diplomatic Mediator",
      description: "Sophisticated diplomatic communication with cultural sensitivity",
      category: :diplomatic,
      price_eur: 25,
      author: "sig_official",
      difficulty: :advanced,
      personality_traits: %{
        aggression: 0.1,
        empathy: 0.9,
        persistence: 0.6,
        flexibility: 0.8
      },
      dialogue_patterns: [
        "Let's find common ground here...",
        "I understand your position, however...",
        "Perhaps we could explore alternatives...",
        "What would it take to reach consensus?"
      ],
      use_cases: [:diplomatic_training, :conflict_resolution, :international_relations],
      downloads: 0,
      rating: 4.7
    },
    "crisis_suspect" => %{
      id: "crisis_suspect",
      title: "Crisis Situation Suspect",
      description: "Realistic but controlled suspect behavior for training",
      category: :crisis,
      price_eur: 35,
      author: "sig_official",
      difficulty: :expert,
      personality_traits: %{
        aggression: 0.6,
        empathy: 0.4,
        persistence: 0.7,
        flexibility: 0.4,
        unpredictability: 0.5
      },
      dialogue_patterns: [
        "You don't understand what's happening here!",
        "I'm not talking to you anymore!",
        "This isn't what I wanted...",
        "Just leave me alone!"
      ],
      use_cases: [:police_training, :crisis_negotiation, :de_escalation],
      downloads: 0,
      rating: 4.1,
      # Requires verification for purchase
      restricted: true
    },

    # Bundle packages
    "negotiation_starter_pack" => %{
      id: "negotiation_starter_pack",
      title: "Negotiation Training Starter Pack",
      description: "Complete set of 5 negotiation personas + 3 scenarios",
      category: :bundle,
      price_eur: 75,
      author: "sig_official",
      difficulty: :beginner,
      contents: [
        "tough_negotiator",
        "diplomatic_mediator",
        "anxious_buyer",
        "expert_seller",
        "neutral_mediator"
      ],
      scenarios_included: [
        "salary_negotiation",
        "vendor_contract",
        "team_conflict_resolution"
      ],
      use_cases: [:complete_training, :team_development, :skill_building],
      downloads: 0,
      rating: 4.5,
      # 25% off individual purchases
      discount_percent: 25
    },

    # Community contributed (example)
    "shakespeare_character" => %{
      id: "shakespeare_character",
      title: "Shakespearean Noble Character",
      description: "Elizabethan-era character for historical roleplay",
      category: :creative,
      price_eur: 12,
      author: "community_creator_001",
      # 70% to creator, 30% to platform
      revenue_share: 0.70,
      difficulty: :intermediate,
      personality_traits: %{
        formality: 0.9,
        eloquence: 0.8,
        honor: 0.7,
        pride: 0.6
      },
      dialogue_patterns: [
        "Verily, thou speakest with great wisdom...",
        "By my troth, this matter requireth consideration...",
        "'Tis a matter of honor, good sir...",
        "Pray tell, what dost thou propose?"
      ],
      use_cases: [:education, :creative_writing, :language_learning],
      downloads: 0,
      rating: 3.9
    }
  }

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  # Public API for marketplace

  @doc "Browse available persona packs with filtering"
  def browse_catalog(filters \\ %{}) do
    GenServer.call(__MODULE__, {:browse_catalog, filters})
  end

  @doc "Purchase a persona pack"
  def purchase_pack(pack_id, buyer_info, payment_token) do
    GenServer.call(__MODULE__, {:purchase_pack, pack_id, buyer_info, payment_token})
  end

  @doc "Submit new persona pack for community marketplace"
  def submit_pack(pack_data, author_info) do
    GenServer.call(__MODULE__, {:submit_pack, pack_data, author_info})
  end

  @doc "Get sales analytics and revenue metrics"
  def get_sales_analytics(time_period \\ :monthly) do
    GenServer.call(__MODULE__, {:get_sales_analytics, time_period})
  end

  @doc "Get enterprise licensing options"
  def get_enterprise_pricing(pack_ids, organization_size) do
    GenServer.call(__MODULE__, {:enterprise_pricing, pack_ids, organization_size})
  end

  # GenServer callbacks

  @impl true
  def init(_opts) do
    Logger.info("[PersonaStore] Starting Persona Packs marketplace for Q2 monetization")

    state = %__MODULE__{
      catalog: @default_catalog,
      sales_analytics: %{
        total_revenue: 0,
        packs_sold: 0,
        unique_buyers: MapSet.new(),
        top_sellers: [],
        community_revenue: 0,
        enterprise_revenue: 0
      },
      community_contributors: %{},
      enterprise_licenses: %{}
    }

    {:ok, state}
  end

  @impl true
  def handle_call({:browse_catalog, filters}, _from, state) do
    filtered_catalog = filter_catalog(state.catalog, filters)

    catalog_with_metrics =
      Enum.map(filtered_catalog, fn {_id, pack} ->
        Map.merge(pack, %{
          popularity_score: calculate_popularity_score(pack),
          revenue_potential: estimate_revenue_potential(pack),
          last_updated: DateTime.utc_now()
        })
      end)

    {:reply, {:ok, catalog_with_metrics}, state}
  end

  @impl true
  def handle_call({:purchase_pack, pack_id, buyer_info, payment_token}, _from, state) do
    case Map.get(state.catalog, pack_id) do
      nil ->
        {:reply, {:error, :pack_not_found}, state}

      pack ->
        case validate_payment(payment_token, pack.price_eur) do
          :ok ->
            purchase_id = generate_purchase_id()

            # Process revenue sharing for community packs
            {platform_revenue, creator_revenue} = calculate_revenue_split(pack)

            purchase = %{
              id: purchase_id,
              pack_id: pack_id,
              buyer_info: sanitize_buyer_info(buyer_info),
              price_paid: pack.price_eur,
              platform_revenue: platform_revenue,
              creator_revenue: creator_revenue,
              purchased_at: DateTime.utc_now(),
              download_token: generate_download_token()
            }

            # Stream purchase event
            MessageProducer.queue_message(%{
              type: :persona_pack_purchased,
              pack_id: pack_id,
              revenue: platform_revenue,
              creator_revenue: creator_revenue,
              category: pack.category,
              timestamp: DateTime.utc_now()
            })

            # Update analytics
            new_analytics = update_sales_analytics(state.sales_analytics, purchase, pack)

            # Update pack download count
            updated_pack = Map.update!(pack, :downloads, &(&1 + 1))
            new_catalog = Map.put(state.catalog, pack_id, updated_pack)

            new_state = %{state | catalog: new_catalog, sales_analytics: new_analytics}

            {:reply, {:ok, %{purchase_id: purchase_id, download_token: purchase.download_token}},
             new_state}

          {:error, reason} ->
            {:reply, {:error, {:payment_failed, reason}}, state}
        end
    end
  end

  @impl true
  def handle_call({:submit_pack, pack_data, author_info}, _from, state) do
    # Community pack submission with moderation queue
    pack_id = "community_" <> generate_pack_id()

    community_pack =
      Map.merge(pack_data, %{
        id: pack_id,
        author: author_info.username,
        # Standard 70/30 split
        revenue_share: 0.70,
        status: :pending_review,
        submitted_at: DateTime.utc_now(),
        downloads: 0,
        rating: 0.0
      })

    # Add to pending review queue (in production, this would trigger moderation)
    Logger.info("[PersonaStore] Community pack submitted for review: #{pack_id}")

    # For MVP, auto-approve certain categories
    final_pack =
      if should_auto_approve?(pack_data) do
        Map.put(community_pack, :status, :approved)
      else
        community_pack
      end

    new_catalog =
      if final_pack.status == :approved do
        Map.put(state.catalog, pack_id, final_pack)
      else
        state.catalog
      end

    new_contributors =
      Map.put(state.community_contributors, author_info.username, %{
        total_submissions: 1,
        approved_packs: if(final_pack.status == :approved, do: 1, else: 0),
        total_earnings: 0
      })

    new_state = %{state | catalog: new_catalog, community_contributors: new_contributors}

    {:reply, {:ok, %{pack_id: pack_id, status: final_pack.status}}, new_state}
  end

  @impl true
  def handle_call({:get_sales_analytics, time_period}, _from, state) do
    analytics = enhance_analytics(state.sales_analytics, time_period)

    # Add revenue projections based on step-004.md success matrix
    projections = %{
      # 250k / 12 months
      monthly_target: 20_833,
      # 250k / 4 quarters
      quarterly_target: 62_500,
      # Success matrix target
      annual_target: 250_000,
      # Success matrix probability
      probability: 0.80,
      current_run_rate: calculate_current_run_rate(analytics),
      gap_to_target: calculate_gap_to_target(analytics)
    }

    enhanced_analytics =
      Map.merge(analytics, %{
        projections: projections,
        top_categories: get_top_categories(state.catalog),
        community_metrics: get_community_metrics(state.community_contributors)
      })

    {:reply, {:ok, enhanced_analytics}, state}
  end

  @impl true
  def handle_call({:enterprise_pricing, pack_ids, organization_size}, _from, state) do
    base_cost =
      Enum.sum(
        Enum.map(pack_ids, fn id ->
          Map.get(state.catalog, id, %{price_eur: 0}).price_eur
        end)
      )

    # Enterprise pricing with volume discounts
    enterprise_multiplier =
      case organization_size do
        # 10x for small enterprise
        size when size <= 50 -> 10
        # 15x for medium enterprise
        size when size <= 200 -> 15
        # 25x for large enterprise
        size when size <= 1000 -> 25
        # 40x for very large enterprise
        _ -> 40
      end

    enterprise_price = base_cost * enterprise_multiplier

    pricing = %{
      individual_cost: base_cost,
      enterprise_cost: enterprise_price,
      savings: enterprise_price - base_cost * organization_size,
      included_features: [
        "Unlimited organization-wide usage",
        "Custom branding options",
        "Priority support",
        "Training and onboarding",
        "Analytics and reporting",
        "Custom persona development (add-on)"
      ],
      license_term: "1 year",
      payment_terms: "Net 30"
    }

    {:reply, {:ok, pricing}, state}
  end

  # Private functions

  defp filter_catalog(catalog, filters) do
    catalog
    |> Enum.filter(fn {_id, pack} ->
      matches_filters?(pack, filters)
    end)
  end

  defp matches_filters?(pack, filters) do
    Enum.all?(filters, fn {key, value} ->
      case key do
        :category -> pack.category == value
        :max_price -> pack.price_eur <= value
        :difficulty -> pack.difficulty == value
        :author -> pack.author == value
        :min_rating -> (pack.rating || 0.0) >= value
        :use_case -> value in (pack.use_cases || [])
        _ -> true
      end
    end)
  end

  defp validate_payment(payment_token, amount_eur) do
    # Mock payment validation - integrate with Stripe in production
    case payment_token do
      "stripe_" <> _ when amount_eur > 0 -> :ok
      "paypal_" <> _ when amount_eur > 0 -> :ok
      _ -> {:error, :invalid_payment}
    end
  end

  defp calculate_revenue_split(pack) do
    if Map.has_key?(pack, :revenue_share) do
      creator_revenue = pack.price_eur * pack.revenue_share
      platform_revenue = pack.price_eur * (1 - pack.revenue_share)
      {platform_revenue, creator_revenue}
    else
      # Official packs = 100% platform revenue
      {pack.price_eur, 0}
    end
  end

  defp sanitize_buyer_info(buyer_info) do
    Map.take(buyer_info, [:username, :organization, :use_case])
  end

  defp update_sales_analytics(analytics, purchase, pack) do
    %{
      analytics
      | total_revenue: analytics.total_revenue + purchase.platform_revenue,
        packs_sold: analytics.packs_sold + 1,
        unique_buyers: MapSet.put(analytics.unique_buyers, purchase.buyer_info[:username]),
        community_revenue: analytics.community_revenue + purchase.creator_revenue,
        enterprise_revenue:
          analytics.enterprise_revenue +
            if(pack.category == :enterprise, do: purchase.platform_revenue, else: 0)
    }
  end

  defp calculate_popularity_score(pack) do
    # Simple popularity algorithm
    download_score = min(pack.downloads * 0.1, 10)
    rating_score = (pack.rating || 0) * 2
    # Mock recency score
    recency_score = 5

    download_score + rating_score + recency_score
  end

  defp estimate_revenue_potential(pack) do
    # Estimate monthly revenue potential
    # Assume 20 sales per month
    base_potential = pack.price_eur * 20

    category_multiplier =
      case pack.category do
        :business -> 2.0
        :crisis -> 1.5
        :diplomatic -> 1.2
        :bundle -> 3.0
        :creative -> 0.8
        _ -> 1.0
      end

    base_potential * category_multiplier
  end

  defp should_auto_approve?(pack_data) do
    # Auto-approve educational and creative content, review others
    pack_data.category in [:education, :creative, :language_learning]
  end

  defp enhance_analytics(analytics, _time_period) do
    %{
      total_revenue: analytics.total_revenue,
      packs_sold: analytics.packs_sold,
      unique_buyers: MapSet.size(analytics.unique_buyers),
      average_order_value:
        if(analytics.packs_sold > 0, do: analytics.total_revenue / analytics.packs_sold, else: 0),
      community_revenue: analytics.community_revenue,
      enterprise_revenue: analytics.enterprise_revenue,
      platform_revenue: analytics.total_revenue - analytics.community_revenue
    }
  end

  defp calculate_current_run_rate(analytics) do
    # Simple monthly run rate calculation
    # Assume current revenue is monthly
    analytics.total_revenue * 12
  end

  defp calculate_gap_to_target(analytics) do
    # Annual target from success matrix
    target = 250_000
    current_annual = calculate_current_run_rate(analytics)
    max(0, target - current_annual)
  end

  defp get_top_categories(catalog) do
    catalog
    |> Enum.group_by(fn {_id, pack} -> pack.category end)
    |> Enum.map(fn {category, packs} ->
      total_downloads = Enum.sum(Enum.map(packs, fn {_id, pack} -> pack.downloads end))
      {category, total_downloads}
    end)
    |> Enum.sort_by(&elem(&1, 1), :desc)
  end

  defp get_community_metrics(contributors) do
    %{
      total_contributors: map_size(contributors),
      total_community_packs:
        Enum.sum(Enum.map(contributors, fn {_name, data} -> data.approved_packs end)),
      total_community_earnings:
        Enum.sum(Enum.map(contributors, fn {_name, data} -> data.total_earnings end))
    }
  end

  defp generate_purchase_id do
    "purchase_" <> (:crypto.strong_rand_bytes(8) |> Base.url_encode64(padding: false))
  end

  defp generate_download_token do
    "download_" <> (:crypto.strong_rand_bytes(12) |> Base.url_encode64(padding: false))
  end

  defp generate_pack_id do
    :crypto.strong_rand_bytes(6) |> Base.url_encode64(padding: false)
  end
end
