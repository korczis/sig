defmodule Sig.Repo.Migrations.CreateSocietyPersistenceTables do
  use Ecto.Migration

  def up do
    # Societies table
    create table(:societies, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :society_id, :string, null: false
      add :name, :string
      add :society_type, :string, null: false
      add :investigation_spec, :map, null: false
      add :coordination_state, :string
      add :semantic_context, :map
      add :status, :string, default: "active"
      add :created_by, :string
      add :metadata, :map, default: "{}"

      timestamps()
    end

    create unique_index(:societies, [:society_id])
    create index(:societies, [:society_type])
    create index(:societies, [:status])
    create index(:societies, [:created_by])

    # Society agents table
    create table(:society_agents, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :agent_id, :string, null: false
      add :society_id, :string, null: false
      add :agent_type, :string, null: false
      add :capabilities, {:array, :string}
      add :prompt_library, :map
      add :memory_context, :map
      add :conversation_history, :map
      add :semantic_embeddings, :map
      add :status, :string, default: "active"
      add :performance_metrics, :map, default: "{}"
      add :last_active_at, :utc_datetime

      timestamps()
    end

    create unique_index(:society_agents, [:agent_id])
    create index(:society_agents, [:society_id])
    create index(:society_agents, [:agent_type])
    create index(:society_agents, [:status])
    create index(:society_agents, [:last_active_at])

    # IRC channels table
    create table(:society_irc_channels, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :channel_name, :string, null: false
      add :society_id, :string
      add :purpose, :string
      add :participants, {:array, :string}
      add :settings, :map, default: "{}"
      add :message_count, :integer, default: 0
      add :last_activity, :utc_datetime
      add :semantic_logging_enabled, :boolean, default: true
      add :status, :string, default: "active"

      timestamps()
    end

    create unique_index(:society_irc_channels, [:channel_name])
    create index(:society_irc_channels, [:society_id])
    create index(:society_irc_channels, [:status])
    create index(:society_irc_channels, [:last_activity])

    # IRC messages table
    create table(:irc_messages, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :message_id, :string, null: false
      add :channel_name, :string, null: false
      add :sender_id, :string, null: false
      add :sender_type, :string, null: false
      add :content, :text, null: false
      add :message_type, :string, default: "chat"
      add :metadata, :map, default: "{}"
      add :semantic_embedding, {:array, :float}
      add :semantic_indexed, :boolean, default: false
      add :conversation_context, :map
      add :reply_to_message_id, :string
      add :timestamp, :utc_datetime, null: false

      timestamps()
    end

    create unique_index(:irc_messages, [:message_id])
    create index(:irc_messages, [:channel_name])
    create index(:irc_messages, [:sender_id])
    create index(:irc_messages, [:sender_type])
    create index(:irc_messages, [:message_type])
    create index(:irc_messages, [:timestamp])
    create index(:irc_messages, [:semantic_indexed])
    create index(:irc_messages, [:reply_to_message_id])

    # Society investigations table
    create table(:society_investigations, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :investigation_id, :string, null: false
      add :society_id, :string, null: false
      add :query, :text, null: false
      add :investigation_plan, :map
      add :current_phase, :string
      add :intelligence_results, :map
      add :semantic_analysis, :map
      add :agent_contributions, :map
      add :final_report, :map
      add :status, :string, default: "active"
      add :progress_percentage, :float, default: 0.0
      add :started_at, :utc_datetime
      add :completed_at, :utc_datetime

      timestamps()
    end

    create unique_index(:society_investigations, [:investigation_id])
    create index(:society_investigations, [:society_id])
    create index(:society_investigations, [:status])
    create index(:society_investigations, [:current_phase])
    create index(:society_investigations, [:started_at])
    create index(:society_investigations, [:completed_at])

    # Conversation contexts table
    create table(:conversation_contexts, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :context_id, :string, null: false
      add :society_id, :string
      add :channel_name, :string
      add :agent_id, :string
      add :context_type, :string, null: false
      add :context_data, :map
      add :semantic_summary, :map
      add :key_topics, {:array, :string}
      add :participant_ids, {:array, :string}
      add :message_ids, {:array, :string}
      add :context_embedding, {:array, :float}
      add :relevance_score, :float
      add :last_updated, :utc_datetime

      timestamps()
    end

    create unique_index(:conversation_contexts, [:context_id])
    create index(:conversation_contexts, [:society_id])
    create index(:conversation_contexts, [:channel_name])
    create index(:conversation_contexts, [:agent_id])
    create index(:conversation_contexts, [:context_type])
    create index(:conversation_contexts, [:relevance_score])
    create index(:conversation_contexts, [:last_updated])

    # Foreign key constraints
    alter table(:society_agents) do
      modify :society_id,
             references(:societies, column: :society_id, type: :string, on_delete: :delete_all)
    end

    alter table(:society_irc_channels) do
      modify :society_id,
             references(:societies, column: :society_id, type: :string, on_delete: :delete_all)
    end

    alter table(:irc_messages) do
      modify :channel_name,
             references(:society_irc_channels,
               column: :channel_name,
               type: :string,
               on_delete: :delete_all
             )
    end

    alter table(:society_investigations) do
      modify :society_id,
             references(:societies, column: :society_id, type: :string, on_delete: :delete_all)
    end
  end

  def down do
    drop table(:conversation_contexts)
    drop table(:society_investigations)
    drop table(:irc_messages)
    drop table(:society_irc_channels)
    drop table(:society_agents)
    drop table(:societies)
  end
end
