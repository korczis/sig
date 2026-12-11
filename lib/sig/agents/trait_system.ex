defmodule Sig.Agents.TraitSystem do
  @moduledoc """
  Advanced Agent Trait System with dynamic personality management.

  This system provides:
  - Dynamic trait evolution based on interactions
  - Personality-driven behavior modification
  - Trait combinations and synergies
  - Behavioral prediction models
  - Agent archetype management
  """

  # alias Sig.Traits.Engine, as: TraitsEngine

  # @trait_categories [
  # :cognitive, :emotional, :social, :behavioral, :creative, :analytical,
  # :leadership, :communication, :learning, :adaptation, :ethical, :motivational,
  # :stress_response, :decision_making
  # ]

  @agent_archetypes %{
    "analyst" => %{
      description: "Analytical and methodical agent focused on data and logic",
      base_traits: %{
        analytical_rigor: 0.9,
        systematic_thinking: 0.85,
        attention_to_detail: 0.8,
        creativity: 0.3,
        empathy: 0.4
      }
    },
    "creative" => %{
      description: "Creative and innovative agent focused on ideation and problem-solving",
      base_traits: %{
        creativity: 0.9,
        openness_to_experience: 0.85,
        divergent_thinking: 0.8,
        analytical_rigor: 0.4,
        systematic_thinking: 0.3
      }
    },
    "facilitator" => %{
      description: "Social and empathetic agent focused on coordination and communication",
      base_traits: %{
        empathy: 0.9,
        communication_skills: 0.85,
        conflict_resolution: 0.8,
        leadership: 0.7,
        patience: 0.8
      }
    },
    "researcher" => %{
      description: "Curious and thorough agent focused on information gathering",
      base_traits: %{
        curiosity: 0.9,
        information_processing: 0.85,
        persistence: 0.8,
        attention_to_detail: 0.75,
        skepticism: 0.7
      }
    },
    "coordinator" => %{
      description: "Organized and strategic agent focused on planning and execution",
      base_traits: %{
        organizational_skills: 0.9,
        strategic_thinking: 0.85,
        leadership: 0.8,
        time_management: 0.8,
        decisiveness: 0.75
      }
    }
  }

  ## Public API

  def create_agent_personality(archetype, customizations \\ %{}) do
    case Map.get(@agent_archetypes, archetype) do
      nil ->
        {:error,
         "Unknown archetype: #{archetype}. Available: #{Map.keys(@agent_archetypes) |> Enum.join(", ")}"}

      archetype_config ->
        base_traits = archetype_config.base_traits
        custom_traits = Map.get(customizations, :traits, %{})

        # Merge and normalize traits
        final_traits =
          Map.merge(base_traits, custom_traits)
          |> normalize_traits()

        personality = %{
          archetype: archetype,
          description: archetype_config.description,
          name: Map.get(customizations, :name, generate_agent_name(archetype)),
          background: Map.get(customizations, :background, archetype_config.description),
          communication_style: determine_communication_style(final_traits),
          traits: final_traits,
          modalities: determine_modalities(final_traits),
          created_at: DateTime.utc_now(),
          evolution_count: 0
        }

        {:ok, personality}
    end
  end

  def evolve_personality(personality, experiences) when is_list(experiences) do
    evolved_traits =
      Enum.reduce(experiences, personality.traits, fn experience, acc_traits ->
        apply_experience_to_traits(experience, acc_traits)
      end)

    new_personality = %{
      personality
      | traits: normalize_traits(evolved_traits),
        evolution_count: personality.evolution_count + 1,
        communication_style: determine_communication_style(evolved_traits),
        modalities: determine_modalities(evolved_traits)
    }

    {:ok, new_personality}
  end

  def analyze_trait_synergies(traits) do
    synergies = []

    # Analytical + Systematic = Enhanced Problem Solving
    synergies =
      if traits[:analytical_rigor] > 0.7 and traits[:systematic_thinking] > 0.7 do
        [
          %{
            type: :cognitive_amplification,
            description:
              "Strong analytical and systematic traits create enhanced problem-solving capabilities",
            multiplier: 1.3
          }
          | synergies
        ]
      else
        synergies
      end

    # Creativity + Openness = Innovation Catalyst
    synergies =
      if traits[:creativity] > 0.7 and traits[:openness_to_experience] > 0.7 do
        [
          %{
            type: :innovation_catalyst,
            description:
              "High creativity and openness enable breakthrough thinking and novel solutions",
            multiplier: 1.4
          }
          | synergies
        ]
      else
        synergies
      end

    # Empathy + Communication = Social Facilitator
    synergies =
      if traits[:empathy] > 0.7 and traits[:communication_skills] > 0.7 do
        [
          %{
            type: :social_facilitator,
            description:
              "Strong empathy and communication create powerful social coordination abilities",
            multiplier: 1.25
          }
          | synergies
        ]
      else
        synergies
      end

    # Curiosity + Persistence = Research Excellence
    synergies =
      if traits[:curiosity] > 0.7 and traits[:persistence] > 0.7 do
        [
          %{
            type: :research_excellence,
            description:
              "High curiosity and persistence enable thorough investigation and discovery",
            multiplier: 1.35
          }
          | synergies
        ]
      else
        synergies
      end

    synergies
  end

  def predict_behaviors(personality) do
    traits = personality.traits
    archetype = personality.archetype

    base_behaviors = get_archetype_behaviors(archetype)

    # Modify behaviors based on specific traits
    enhanced_behaviors =
      Enum.map(base_behaviors, fn behavior ->
        strength = calculate_behavior_strength(behavior, traits)
        %{behavior | strength: strength}
      end)

    # Add dynamic behaviors based on trait combinations
    dynamic_behaviors = generate_dynamic_behaviors(traits)

    %{
      archetype_behaviors: enhanced_behaviors,
      dynamic_behaviors: dynamic_behaviors,
      predicted_responses: predict_response_patterns(traits),
      collaboration_style: determine_collaboration_style(traits),
      learning_preferences: determine_learning_preferences(traits)
    }
  end

  def get_compatible_archetypes(target_archetype) do
    target_traits = @agent_archetypes[target_archetype][:base_traits]

    @agent_archetypes
    |> Enum.filter(fn {archetype, _config} -> archetype != target_archetype end)
    |> Enum.map(fn {archetype, config} ->
      compatibility = calculate_compatibility(target_traits, config.base_traits)
      %{archetype: archetype, compatibility: compatibility, description: config.description}
    end)
    |> Enum.sort_by(& &1.compatibility, :desc)
  end

  def suggest_trait_improvements(personality, target_capabilities) do
    current_traits = personality.traits
    suggestions = []

    Enum.reduce(target_capabilities, suggestions, fn capability, acc ->
      case capability do
        :better_analysis ->
          if current_traits[:analytical_rigor] < 0.8 do
            [
              %{
                trait: :analytical_rigor,
                current: current_traits[:analytical_rigor],
                suggested: 0.8,
                reason: "Enhanced analytical capabilities for better problem decomposition"
              }
              | acc
            ]
          else
            acc
          end

        :improved_creativity ->
          if current_traits[:creativity] < 0.7 do
            [
              %{
                trait: :creativity,
                current: current_traits[:creativity],
                suggested: 0.7,
                reason: "Increased creativity for innovative solution generation"
              }
              | acc
            ]
          else
            acc
          end

        :better_communication ->
          if current_traits[:communication_skills] < 0.8 do
            [
              %{
                trait: :communication_skills,
                current: current_traits[:communication_skills],
                suggested: 0.8,
                reason: "Enhanced communication for better collaboration"
              }
              | acc
            ]
          else
            acc
          end

        _ ->
          acc
      end
    end)
  end

  ## Private Functions

  defp normalize_traits(traits) do
    # Ensure all trait values are between 0.0 and 1.0
    traits
    |> Enum.map(fn {key, value} ->
      normalized_value =
        value
        |> max(0.0)
        |> min(1.0)

      {key, normalized_value}
    end)
    |> Enum.into(%{})
  end

  defp apply_experience_to_traits(experience, traits) do
    case experience do
      %{type: :successful_analysis, domain: domain} ->
        # Boost analytical and domain-specific traits
        traits
        |> Map.update(:analytical_rigor, 0.5, &min(1.0, &1 + 0.05))
        |> Map.update(:systematic_thinking, 0.5, &min(1.0, &1 + 0.03))
        |> maybe_boost_domain_trait(domain, 0.04)

      %{type: :creative_breakthrough, impact: impact} ->
        boost = if impact == :high, do: 0.06, else: 0.04

        traits
        |> Map.update(:creativity, 0.5, &min(1.0, &1 + boost))
        |> Map.update(:divergent_thinking, 0.5, &min(1.0, &1 + boost * 0.8))

      %{type: :social_success, context: context} ->
        traits
        |> Map.update(:empathy, 0.5, &min(1.0, &1 + 0.03))
        |> Map.update(:communication_skills, 0.5, &min(1.0, &1 + 0.04))
        |> maybe_boost_social_context(context, 0.03)

      %{type: :learning_achievement, skill: skill} ->
        traits
        |> Map.update(:curiosity, 0.5, &min(1.0, &1 + 0.02))
        |> Map.update(:information_processing, 0.5, &min(1.0, &1 + 0.04))
        |> maybe_boost_skill_trait(skill, 0.03)

      %{type: :failure, recovery_method: method} ->
        # Failures can build resilience and specific recovery skills
        traits
        |> Map.update(:resilience, 0.5, &min(1.0, &1 + 0.05))
        |> maybe_boost_recovery_trait(method, 0.03)

      _ ->
        traits
    end
  end

  defp maybe_boost_domain_trait(traits, domain, boost) do
    case domain do
      "technical" -> Map.update(traits, :technical_expertise, 0.5, &min(1.0, &1 + boost))
      "business" -> Map.update(traits, :business_acumen, 0.5, &min(1.0, &1 + boost))
      "research" -> Map.update(traits, :research_skills, 0.5, &min(1.0, &1 + boost))
      _ -> traits
    end
  end

  defp maybe_boost_social_context(traits, context, boost) do
    case context do
      "negotiation" ->
        Map.update(traits, :negotiation_skills, 0.5, &min(1.0, &1 + boost))

      "team_leading" ->
        Map.update(traits, :leadership, 0.5, &min(1.0, &1 + boost))

      "conflict_resolution" ->
        Map.update(traits, :conflict_resolution, 0.5, &min(1.0, &1 + boost))

      _ ->
        traits
    end
  end

  defp maybe_boost_skill_trait(traits, skill, boost) do
    case skill do
      "programming" -> Map.update(traits, :technical_expertise, 0.5, &min(1.0, &1 + boost))
      "analysis" -> Map.update(traits, :analytical_rigor, 0.5, &min(1.0, &1 + boost))
      "communication" -> Map.update(traits, :communication_skills, 0.5, &min(1.0, &1 + boost))
      _ -> traits
    end
  end

  defp maybe_boost_recovery_trait(traits, method, boost) do
    case method do
      "systematic_debugging" ->
        Map.update(traits, :systematic_thinking, 0.5, &min(1.0, &1 + boost))

      "creative_workaround" ->
        Map.update(traits, :creativity, 0.5, &min(1.0, &1 + boost))

      "seeking_help" ->
        Map.update(traits, :collaboration, 0.5, &min(1.0, &1 + boost))

      _ ->
        traits
    end
  end

  defp generate_agent_name(archetype) do
    prefixes = %{
      "analyst" => ["Alex", "Morgan", "Taylor", "Jordan"],
      "creative" => ["Luna", "Phoenix", "River", "Sage"],
      "facilitator" => ["Harmony", "Bridge", "Unity", "Connect"],
      "researcher" => ["Quest", "Seek", "Discover", "Explore"],
      "coordinator" => ["Atlas", "Guide", "Plan", "Sync"]
    }

    prefix = Enum.random(Map.get(prefixes, archetype, ["Agent"]))
    suffix = :rand.uniform(999)
    "#{prefix}-#{suffix}"
  end

  defp determine_communication_style(traits) do
    empathy = Map.get(traits, :empathy, 0.5)
    assertiveness = Map.get(traits, :assertiveness, 0.5)
    formality = Map.get(traits, :formality, 0.5)

    cond do
      empathy > 0.8 -> "warm and supportive"
      assertiveness > 0.8 -> "direct and decisive"
      formality > 0.8 -> "professional and structured"
      traits[:creativity] > 0.8 -> "creative and expressive"
      traits[:analytical_rigor] > 0.8 -> "precise and logical"
      true -> "balanced and adaptable"
    end
  end

  defp determine_modalities(traits) do
    modalities = []

    # Add modalities based on strong traits
    modalities =
      if traits[:analytical_rigor] > 0.7, do: ["analytical" | modalities], else: modalities

    modalities = if traits[:creativity] > 0.7, do: ["creative" | modalities], else: modalities
    modalities = if traits[:empathy] > 0.7, do: ["social" | modalities], else: modalities

    modalities =
      if traits[:systematic_thinking] > 0.7, do: ["systematic" | modalities], else: modalities

    # Default modality if none are strong
    if Enum.empty?(modalities), do: ["balanced"], else: modalities
  end

  defp get_archetype_behaviors(archetype) do
    case archetype do
      "analyst" ->
        [
          %{behavior: "systematic_problem_breakdown", base_strength: 0.9},
          %{behavior: "data_driven_reasoning", base_strength: 0.85},
          %{behavior: "methodical_verification", base_strength: 0.8}
        ]

      "creative" ->
        [
          %{behavior: "idea_generation", base_strength: 0.9},
          %{behavior: "unconventional_approaches", base_strength: 0.85},
          %{behavior: "pattern_connection", base_strength: 0.8}
        ]

      "facilitator" ->
        [
          %{behavior: "conflict_mediation", base_strength: 0.9},
          %{behavior: "team_coordination", base_strength: 0.85},
          %{behavior: "consensus_building", base_strength: 0.8}
        ]

      "researcher" ->
        [
          %{behavior: "thorough_investigation", base_strength: 0.9},
          %{behavior: "source_validation", base_strength: 0.85},
          %{behavior: "knowledge_synthesis", base_strength: 0.8}
        ]

      "coordinator" ->
        [
          %{behavior: "strategic_planning", base_strength: 0.9},
          %{behavior: "resource_allocation", base_strength: 0.85},
          %{behavior: "progress_monitoring", base_strength: 0.8}
        ]

      _ ->
        []
    end
  end

  defp calculate_behavior_strength(behavior, traits) do
    base = behavior.base_strength

    # Modify based on relevant traits
    modifier =
      case behavior.behavior do
        "systematic_problem_breakdown" -> traits[:analytical_rigor] || 0.5
        "data_driven_reasoning" -> traits[:information_processing] || 0.5
        "idea_generation" -> traits[:creativity] || 0.5
        "conflict_mediation" -> traits[:empathy] || 0.5
        "thorough_investigation" -> traits[:persistence] || 0.5
        _ -> 0.5
      end

    # Combine base strength with trait modifier
    (base + modifier) / 2
  end

  defp generate_dynamic_behaviors(traits) do
    behaviors = []

    # High curiosity + high persistence = Deep Research Behavior
    behaviors =
      if traits[:curiosity] > 0.7 and traits[:persistence] > 0.7 do
        [
          %{
            behavior: "deep_research_drive",
            strength: (traits[:curiosity] + traits[:persistence]) / 2,
            description: "Tendency to pursue topics exhaustively until fully understood"
          }
          | behaviors
        ]
      else
        behaviors
      end

    # High creativity + high analytical = Innovative Problem Solving
    behaviors =
      if traits[:creativity] > 0.7 and traits[:analytical_rigor] > 0.7 do
        [
          %{
            behavior: "innovative_problem_solving",
            strength: (traits[:creativity] + traits[:analytical_rigor]) / 2,
            description: "Combines creative thinking with rigorous analysis for novel solutions"
          }
          | behaviors
        ]
      else
        behaviors
      end

    behaviors
  end

  defp predict_response_patterns(traits) do
    patterns = []

    patterns =
      if traits[:empathy] > 0.7 do
        [
          %{
            pattern: "empathetic_responses",
            likelihood: traits[:empathy],
            description: "Likely to acknowledge emotions and show understanding"
          }
          | patterns
        ]
      else
        patterns
      end

    patterns =
      if traits[:analytical_rigor] > 0.7 do
        [
          %{
            pattern: "structured_responses",
            likelihood: traits[:analytical_rigor],
            description: "Responses will be well-organized and logically structured"
          }
          | patterns
        ]
      else
        patterns
      end

    patterns
  end

  defp determine_collaboration_style(traits) do
    leadership = Map.get(traits, :leadership, 0.5)
    empathy = Map.get(traits, :empathy, 0.5)
    assertiveness = Map.get(traits, :assertiveness, 0.5)

    cond do
      leadership > 0.8 -> :leader
      empathy > 0.8 -> :supporter
      assertiveness > 0.8 -> :driver
      traits[:analytical_rigor] > 0.8 -> :analyst
      traits[:creativity] > 0.8 -> :innovator
      true -> :collaborator
    end
  end

  defp determine_learning_preferences(traits) do
    preferences = []

    preferences =
      if traits[:systematic_thinking] > 0.7 do
        [:structured_learning | preferences]
      else
        preferences
      end

    preferences =
      if traits[:creativity] > 0.7 do
        [:experiential_learning | preferences]
      else
        preferences
      end

    preferences =
      if traits[:social_intelligence] > 0.7 do
        [:collaborative_learning | preferences]
      else
        preferences
      end

    if Enum.empty?(preferences), do: [:balanced_learning], else: preferences
  end

  defp calculate_compatibility(traits1, traits2) when is_map(traits1) and is_map(traits2) do
    # Calculate compatibility based on trait similarities and complementarity
    all_traits = (Map.keys(traits1) ++ Map.keys(traits2)) |> Enum.uniq()

    compatibility_scores =
      Enum.map(all_traits, fn trait ->
        val1 = Map.get(traits1, trait, 0.5)
        val2 = Map.get(traits2, trait, 0.5)

        # Some traits work better when similar, others when complementary
        case trait do
          # Different leadership levels can be complementary
          :leadership -> abs(val1 - val2)
          # Similar creativity levels work well
          :creativity -> 1 - abs(val1 - val2)
          # Similar analytical approaches
          :analytical_rigor -> 1 - abs(val1 - val2)
          # Similar empathy levels
          :empathy -> 1 - abs(val1 - val2)
          # Default to similarity preference
          _ -> 1 - abs(val1 - val2)
        end
      end)

    # Average compatibility score
    Enum.sum(compatibility_scores) / length(compatibility_scores)
  end
end
