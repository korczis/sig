defmodule Sig.Persistence.SocietyPersistence do
  @moduledoc """
  Comprehensive persistence layer for agent societies, IRC channels, conversations, and context.

  Provides:
  - Society state persistence and restoration
  - IRC server channels, users, and conversations
  - Agent memory and context preservation
  - Investigation history and continuity
  - Blackboard message history and indexing
  - Semantic context and embeddings storage
  """

  use Ecto.Schema
  import Ecto.Query
  require Logger

  alias Sig.Chat
  alias Sig.Repo

  @blackboard_restore_limit 1_000

  # Schema definitions for persistence
  defmodule Society do
    @moduledoc "A persisted agent society, keyed by its `society_id`."
    use Ecto.Schema
    import Ecto.Changeset

    @primary_key {:id, :binary_id, autogenerate: true}
    schema "societies" do
      field :society_id, :string
      field :name, :string
      field :society_type, :string
      field :investigation_spec, :map
      field :coordination_state, :string
      field :semantic_context, :map
      field :status, :string, default: "active"
      field :created_by, :string
      field :metadata, :map, default: %{}

      has_many :agents, Sig.Persistence.SocietyPersistence.Agent,
        foreign_key: :society_id,
        references: :society_id

      has_many :irc_channels, Sig.Persistence.SocietyPersistence.IRCChannel,
        foreign_key: :society_id,
        references: :society_id

      has_many :investigations, Sig.Persistence.SocietyPersistence.Investigation,
        foreign_key: :society_id,
        references: :society_id

      timestamps()
    end

    def changeset(society, attrs) do
      society
      |> cast(attrs, [
        :society_id,
        :name,
        :society_type,
        :investigation_spec,
        :coordination_state,
        :semantic_context,
        :status,
        :created_by,
        :metadata
      ])
      |> validate_required([:society_id, :society_type])
      |> unique_constraint(:society_id)
    end
  end

  defmodule Agent do
    @moduledoc "A persisted agent of a society, with its memory and conversation context."
    use Ecto.Schema
    import Ecto.Changeset

    @primary_key {:id, :binary_id, autogenerate: true}
    schema "society_agents" do
      field :agent_id, :string
      field :society_id, :string
      field :agent_type, :string
      field :capabilities, {:array, :string}
      field :prompt_library, :map
      field :memory_context, :map
      field :conversation_history, :map
      field :semantic_embeddings, :map
      field :status, :string, default: "active"
      field :performance_metrics, :map, default: %{}
      field :last_active_at, :utc_datetime

      belongs_to :society, Sig.Persistence.SocietyPersistence.Society,
        foreign_key: :society_id,
        references: :society_id,
        define_field: false

      timestamps()
    end

    def changeset(agent, attrs) do
      agent
      |> cast(attrs, [
        :agent_id,
        :society_id,
        :agent_type,
        :capabilities,
        :prompt_library,
        :memory_context,
        :conversation_history,
        :semantic_embeddings,
        :status,
        :performance_metrics,
        :last_active_at
      ])
      |> validate_required([:agent_id, :society_id, :agent_type])
      |> unique_constraint(:agent_id)
    end
  end

  defmodule IRCChannel do
    @moduledoc "A persisted IRC channel of a society; its messages reference it by name."
    use Ecto.Schema
    import Ecto.Changeset

    @primary_key {:id, :binary_id, autogenerate: true}
    schema "society_irc_channels" do
      field :channel_name, :string
      field :society_id, :string
      field :purpose, :string
      field :participants, {:array, :string}
      field :settings, :map, default: %{}
      field :message_count, :integer, default: 0
      field :last_activity, :utc_datetime
      field :semantic_logging_enabled, :boolean, default: true
      field :status, :string, default: "active"

      has_many :messages, Sig.Persistence.SocietyPersistence.IRCMessage,
        foreign_key: :channel_name,
        references: :channel_name

      timestamps()
    end

    def changeset(channel, attrs) do
      channel
      |> cast(attrs, [
        :channel_name,
        :society_id,
        :purpose,
        :participants,
        :settings,
        :message_count,
        :last_activity,
        :semantic_logging_enabled,
        :status
      ])
      |> validate_required([:channel_name])
      |> unique_constraint(:channel_name)
    end
  end

  defmodule IRCMessage do
    @moduledoc "A recorded IRC message, with its semantic embedding and conversation thread."
    use Ecto.Schema
    import Ecto.Changeset

    @primary_key {:id, :binary_id, autogenerate: true}
    schema "irc_messages" do
      field :message_id, :string
      field :channel_name, :string
      field :sender_id, :string
      # "agent", "human", "system"
      field :sender_type, :string
      field :content, :string
      # "chat", "command", "system", "coordination"
      field :message_type, :string
      field :metadata, :map, default: %{}
      field :semantic_embedding, {:array, :float}
      field :semantic_indexed, :boolean, default: false
      field :conversation_context, :map
      field :reply_to_message_id, :string
      field :timestamp, :utc_datetime

      belongs_to :irc_channel, Sig.Persistence.SocietyPersistence.IRCChannel,
        foreign_key: :channel_name,
        references: :channel_name,
        define_field: false

      timestamps()
    end

    def changeset(message, attrs) do
      message
      |> cast(attrs, [
        :message_id,
        :channel_name,
        :sender_id,
        :sender_type,
        :content,
        :message_type,
        :metadata,
        :semantic_embedding,
        :semantic_indexed,
        :conversation_context,
        :reply_to_message_id,
        :timestamp
      ])
      |> validate_required([:message_id, :channel_name, :sender_id, :content])
      |> unique_constraint(:message_id)
      |> foreign_key_constraint(:channel_name)
    end
  end

  defmodule Investigation do
    @moduledoc "A persisted investigation of a society, with its results and report."
    use Ecto.Schema
    import Ecto.Changeset

    @primary_key {:id, :binary_id, autogenerate: true}
    schema "society_investigations" do
      field :investigation_id, :string
      field :society_id, :string
      field :query, :string
      field :investigation_plan, :map
      field :current_phase, :string
      field :intelligence_results, :map
      field :semantic_analysis, :map
      field :agent_contributions, :map
      field :final_report, :map
      field :status, :string, default: "active"
      field :progress_percentage, :float, default: 0.0
      field :started_at, :utc_datetime
      field :completed_at, :utc_datetime

      belongs_to :society, Sig.Persistence.SocietyPersistence.Society,
        foreign_key: :society_id,
        references: :society_id,
        define_field: false

      timestamps()
    end

    def changeset(investigation, attrs) do
      investigation
      |> cast(attrs, [
        :investigation_id,
        :society_id,
        :query,
        :investigation_plan,
        :current_phase,
        :intelligence_results,
        :semantic_analysis,
        :agent_contributions,
        :final_report,
        :status,
        :progress_percentage,
        :started_at,
        :completed_at
      ])
      |> validate_required([:investigation_id, :society_id, :query])
      |> unique_constraint(:investigation_id)
    end
  end

  defmodule ConversationContext do
    @moduledoc "A summarised conversation context, with its topics and embedding."
    use Ecto.Schema
    import Ecto.Changeset

    @primary_key {:id, :binary_id, autogenerate: true}
    schema "conversation_contexts" do
      field :context_id, :string
      field :society_id, :string
      field :channel_name, :string
      field :agent_id, :string
      # "conversation", "investigation", "coordination", "analysis"
      field :context_type, :string
      field :context_data, :map
      field :semantic_summary, :map
      field :key_topics, {:array, :string}
      field :participant_ids, {:array, :string}
      field :message_ids, {:array, :string}
      field :context_embedding, {:array, :float}
      field :relevance_score, :float
      field :last_updated, :utc_datetime

      timestamps()
    end

    def changeset(context, attrs) do
      context
      |> cast(attrs, [
        :context_id,
        :society_id,
        :channel_name,
        :agent_id,
        :context_type,
        :context_data,
        :semantic_summary,
        :key_topics,
        :participant_ids,
        :message_ids,
        :context_embedding,
        :relevance_score,
        :last_updated
      ])
      |> validate_required([:context_id, :context_type])
      |> unique_constraint(:context_id)
    end
  end

  ## Public API

  @doc """
  Persists a complete society state including agents, IRC channels, and investigations.

  Returns `{:ok, %{society: ..., agents: [...], irc_channels: [...], investigations: [...]}}`,
  or `{:error, changeset}` for the first record that could not be written, after rolling the
  whole transaction back.

  Agents may carry their `agent_type` and `capabilities` as atoms, as
  `Sig.Orchestration.AgentSocietyCoordinator` builds them; they are stored as strings. A
  society's channels must be persisted before `persist_irc_message/4` can record messages on
  them.
  """
  def persist_society(society_data) do
    Repo.transaction(fn ->
      with {:ok, society} <- create_or_update_society(society_data),
           {:ok, agents} <- persist_society_agents(society_data.agents, society.society_id),
           {:ok, channels} <- persist_irc_channels(society_data.irc_channels, society.society_id),
           {:ok, investigations} <-
             persist_investigations(society_data.investigations || [], society.society_id) do
        Logger.info("Successfully persisted society: #{society.society_id}")

        # Index society for semantic search
        index_society_semantically(society, agents, channels)

        # Repo.transaction/1 wraps the function's result in {:ok, result}
        %{
          society: society,
          agents: agents,
          irc_channels: channels,
          investigations: investigations
        }
      else
        {:error, reason} ->
          Logger.error("Failed to persist society: #{inspect(reason)}")
          Repo.rollback(reason)
      end
    end)
  end

  @doc """
  Restores a complete society state from persistence.

  The map columns (`investigation_spec`, `semantic_context`, agent memory, ...) are stored as
  JSON, so they come back with string keys.
  """
  def restore_society(society_id) do
    case get_society_with_associations(society_id) do
      nil ->
        {:error, "Society not found: #{society_id}"}

      society ->
        restored_society = %{
          society_id: society.society_id,
          name: society.name,
          society_type: society.society_type,
          investigation_spec: society.investigation_spec,
          coordination_state: society.coordination_state,
          semantic_context: society.semantic_context,
          status: society.status,
          agents: restore_agents(society.agents),
          irc_channels: restore_irc_channels(society.irc_channels),
          investigations: restore_investigations(society.investigations),
          blackboard_context: restore_blackboard_context(society_id),
          conversation_history: restore_conversation_history(society_id),
          created_at: society.inserted_at,
          updated_at: society.updated_at
        }

        # Reactivate IRC channels and blackboard
        reactivate_society_infrastructure(restored_society)

        Logger.info("Successfully restored society: #{society_id}")
        {:ok, restored_society}
    end
  end

  @doc """
  Persists IRC message with semantic indexing and conversation context.
  """
  def persist_irc_message(channel_name, sender_id, content, opts \\ []) do
    message_id = generate_message_id()
    sender_type = Keyword.get(opts, :sender_type, "human")
    message_type = Keyword.get(opts, :message_type, "chat")
    timestamp = Keyword.get(opts, :timestamp, DateTime.utc_now())
    reply_to = Keyword.get(opts, :reply_to)

    # Generate semantic embedding for message
    embedding = generate_message_embedding(content)

    # Extract conversation context
    conversation_context =
      extract_conversation_context(channel_name, sender_id, content, reply_to)

    message_attrs = %{
      message_id: message_id,
      channel_name: channel_name,
      sender_id: sender_id,
      sender_type: sender_type,
      content: content,
      message_type: message_type,
      metadata: Keyword.get(opts, :metadata, %{}),
      semantic_embedding: embedding,
      semantic_indexed: false,
      conversation_context: conversation_context,
      reply_to_message_id: reply_to,
      timestamp: timestamp
    }

    case %IRCMessage{} |> IRCMessage.changeset(message_attrs) |> Repo.insert() do
      {:ok, message} ->
        # Update channel message count
        update_channel_activity(channel_name, timestamp)

        # Index message semantically in background
        Task.start(fn -> index_message_semantically(message) end)

        # Update conversation context
        update_conversation_context(channel_name, message)

        {:ok, message}

      error ->
        Logger.error("Failed to persist IRC message: #{inspect(error)}")
        error
    end
  end

  @doc """
  Retrieves conversation history with semantic context for agent memory restoration.
  """
  def get_conversation_history(society_id, opts \\ []) do
    limit = Keyword.get(opts, :limit, 100)
    channel_filter = Keyword.get(opts, :channel)
    agent_filter = Keyword.get(opts, :agent_id)

    query =
      from m in IRCMessage,
        join: c in IRCChannel,
        on: m.channel_name == c.channel_name,
        where: c.society_id == ^society_id,
        order_by: [desc: m.timestamp],
        limit: ^limit,
        preload: [:irc_channel]

    query =
      if channel_filter do
        where(query, [m], m.channel_name == ^channel_filter)
      else
        query
      end

    query =
      if agent_filter do
        # metadata is jsonb: "mentions the agent" is containment, not an array membership test
        mention = %{"mentioned_agents" => [agent_filter]}

        where(
          query,
          [m],
          m.sender_id == ^agent_filter or fragment("? @> ?", m.metadata, type(^mention, :map))
        )
      else
        query
      end

    messages = Repo.all(query)

    # Group messages by conversation context
    conversation_threads = group_messages_by_context(messages)

    # Build conversation memory with semantic summaries
    conversation_memory = build_conversation_memory(conversation_threads, society_id)

    {:ok, conversation_memory}
  end

  @doc """
  Performs semantic search across all persisted conversations.

  Ranks the persisted IRC messages by the cosine similarity of their stored
  `semantic_embedding` to `query_embedding`. Returns `{:ok, [%{message: message,
  similarity: float}]}`, most similar first.

  Options: `:society_id` and `:channel_name` restrict the messages searched,
  `:similarity_threshold` (default `0.7`) drops weaker matches, `:limit` (default `20`).
  """
  def semantic_search_conversations(query_embedding, opts \\ []) do
    society_filter = Keyword.get(opts, :society_id)
    channel_filter = Keyword.get(opts, :channel_name)
    similarity_threshold = Keyword.get(opts, :similarity_threshold, 0.7)
    limit = Keyword.get(opts, :limit, 20)

    # Messages are stored with their embeddings (persist_irc_message/4); the MeiliSearch
    # index holds OSINT entities, not conversations, so the search runs over the messages.
    query = from(m in IRCMessage, where: not is_nil(m.semantic_embedding))

    query =
      if society_filter do
        from(m in query,
          join: c in IRCChannel,
          on: c.channel_name == m.channel_name,
          where: c.society_id == ^society_filter
        )
      else
        query
      end

    query =
      if channel_filter do
        where(query, [m], m.channel_name == ^channel_filter)
      else
        query
      end

    results =
      query
      |> Repo.all()
      |> Enum.map(fn message ->
        %{
          message: message,
          similarity: cosine_similarity(query_embedding, message.semantic_embedding)
        }
      end)
      |> Enum.filter(&(&1.similarity >= similarity_threshold))
      |> Enum.sort_by(& &1.similarity, :desc)
      |> Enum.take(limit)

    {:ok, results}
  end

  @doc """
  Updates agent memory context with new information.

  The update is deep-merged into the stored memory: nested maps merge, any other value
  replaces the stored one. Memory is stored as JSON, so keys come back as strings; an
  update that cannot be encoded as JSON returns `{:error, reason}`.
  """
  def update_agent_memory(agent_id, memory_update) do
    case normalize_memory_update(memory_update) do
      {:ok, normalized_update} -> apply_memory_update(agent_id, normalized_update)
      {:error, reason} -> {:error, reason}
    end
  end

  defp apply_memory_update(agent_id, memory_update) do
    case get_agent_by_agent_id(agent_id) do
      nil ->
        {:error, "Agent not found: #{agent_id}"}

      agent ->
        current_memory = agent.memory_context || %{}
        updated_memory = deep_merge_memory_context(current_memory, memory_update)

        # Update agent with new memory
        changeset =
          Agent.changeset(agent, %{
            memory_context: updated_memory,
            last_active_at: DateTime.utc_now()
          })

        with {:ok, updated_agent} <- Repo.update(changeset) do
          # Index updated memory for semantic search
          index_agent_memory_semantically(updated_agent)
          {:ok, updated_agent}
        end
    end
  end

  @doc """
  Gets agents that should be notified about a message based on semantic similarity and context.
  """
  def get_relevant_agents_for_message(message, society_id) do
    message_embedding = message.semantic_embedding || generate_message_embedding(message.content)

    # Find agents with similar memory contexts or relevant capabilities
    society_agents = get_society_agents(society_id)

    relevant_agents =
      Enum.filter(society_agents, fn agent ->
        agent_relevance = calculate_agent_relevance_for_message(agent, message, message_embedding)
        # Relevance threshold
        agent_relevance > 0.6
      end)

    # Sort by relevance score
    Enum.sort_by(
      relevant_agents,
      fn agent ->
        calculate_agent_relevance_for_message(agent, message, message_embedding)
      end,
      :desc
    )
  end

  ## Private Implementation Functions

  defp create_or_update_society(society_data),
    do: insert_or_update(Society, :society_id, society_data)

  defp persist_society_agents(agents, society_id) do
    persist_each(agents, fn agent_data ->
      # Agents carry their type and capabilities as atoms; the columns hold strings
      agent_attrs =
        Map.merge(agent_data, %{
          society_id: society_id,
          agent_type: stringify(agent_data[:agent_type]),
          capabilities: stringify_capabilities(agent_data[:capabilities])
        })

      insert_or_update(Agent, :agent_id, agent_attrs)
    end)
  end

  defp persist_irc_channels(channels, society_id) do
    persist_each(channels, fn channel_data ->
      insert_or_update(IRCChannel, :channel_name, Map.put(channel_data, :society_id, society_id))
    end)
  end

  defp persist_investigations(investigations, society_id) do
    persist_each(investigations, fn investigation_data ->
      investigation_attrs = Map.put(investigation_data, :society_id, society_id)
      insert_or_update(Investigation, :investigation_id, investigation_attrs)
    end)
  end

  # Updates the record whose `key` matches `attrs`, or inserts a new one. Without a key
  # there is nothing to look up, and the changeset rejects the insert.
  defp insert_or_update(schema, key, attrs) do
    existing = attrs[key] && Repo.get_by(schema, [{key, attrs[key]}])

    (existing || struct(schema))
    |> schema.changeset(attrs)
    |> Repo.insert_or_update()
  end

  # Writes the records in order and stops at the first failure: after a failed write
  # Postgres refuses every further statement in the transaction.
  defp persist_each(items, write) do
    items
    |> Enum.reduce_while({:ok, []}, fn item, {:ok, written} ->
      case write.(item) do
        {:ok, record} -> {:cont, {:ok, [record | written]}}
        {:error, changeset} -> {:halt, {:error, changeset}}
      end
    end)
    |> case do
      {:ok, written} -> {:ok, Enum.reverse(written)}
      {:error, changeset} -> {:error, changeset}
    end
  end

  defp get_society_with_associations(society_id) do
    from(s in Society,
      where: s.society_id == ^society_id,
      preload: [:agents, :irc_channels, :investigations]
    )
    |> Repo.one()
  end

  defp restore_agents(agent_records) do
    Enum.map(agent_records, fn agent ->
      %{
        agent_id: agent.agent_id,
        agent_type: agent.agent_type,
        capabilities: agent.capabilities,
        prompt_library: agent.prompt_library,
        memory_context: agent.memory_context,
        conversation_history: agent.conversation_history,
        semantic_embeddings: agent.semantic_embeddings,
        performance_metrics: agent.performance_metrics,
        status: agent.status,
        last_active_at: agent.last_active_at
      }
    end)
  end

  defp restore_irc_channels(channel_records) do
    Enum.map(channel_records, fn channel ->
      %{
        channel_name: channel.channel_name,
        purpose: channel.purpose,
        participants: channel.participants,
        settings: channel.settings,
        message_count: channel.message_count,
        last_activity: channel.last_activity,
        semantic_logging_enabled: channel.semantic_logging_enabled,
        status: channel.status
      }
    end)
  end

  defp restore_investigations(investigation_records) do
    Enum.map(investigation_records, fn investigation ->
      %{
        investigation_id: investigation.investigation_id,
        query: investigation.query,
        investigation_plan: investigation.investigation_plan,
        current_phase: investigation.current_phase,
        intelligence_results: investigation.intelligence_results,
        semantic_analysis: investigation.semantic_analysis,
        agent_contributions: investigation.agent_contributions,
        final_report: investigation.final_report,
        status: investigation.status,
        progress_percentage: investigation.progress_percentage,
        started_at: investigation.started_at,
        completed_at: investigation.completed_at
      }
    end)
  end

  @doc """
  Returns the messages on the society's blackboard, oldest first (by the millisecond they
  were stored, then by their sequence on the board).

  A society's blackboard is named by its `society_id`
  (`Sig.Orchestration.AgentSocietyCoordinator` sets `blackboard_id: society_id`); the
  storage files a board's messages under it as their topic, in whatever namespace they were
  posted. At most #{@blackboard_restore_limit} messages are returned; `[]` when the
  blackboard cannot be read.
  """
  def restore_blackboard_context(society_id) do
    # Restore blackboard messages and state
    # find_messages/2 answers with an enumerable of documents, or {:error, code, context}
    case Blackboard.find_messages([{:topic, society_id}], limit: @blackboard_restore_limit) do
      messages when not is_tuple(messages) -> Enum.sort_by(messages, &{&1.inserted_at, &1.seq})
      _ -> []
    end
  end

  defp restore_conversation_history(society_id) do
    case get_conversation_history(society_id, limit: 1000) do
      {:ok, history} -> history
      _ -> %{}
    end
  end

  defp reactivate_society_infrastructure(restored_society) do
    # Reactivate IRC channels (simplified - just join channels)
    Enum.each(restored_society.irc_channels, fn channel ->
      # Note: Chat.ensure_channel_exists is not available, using join_channel instead
      # In a real implementation, this would need proper channel creation
      try do
        Chat.join_channel("system", channel.channel_name)
      rescue
        _ -> :ok
      end
    end)

    # Reactivate blackboard (simplified - post a restoration message)
    try do
      Blackboard.post_message(restored_society.society_id, %{
        type: "system",
        message: "Society infrastructure reactivated",
        timestamp: DateTime.utc_now()
      })
    rescue
      _ -> :ok
    end

    :ok
  end

  # Helper functions
  # Monotonic, so message ids increase in the order the messages are recorded
  defp generate_message_id, do: "msg_#{System.unique_integer([:positive, :monotonic])}"

  defp generate_message_embedding(content) do
    # Mock embedding generation - in production, use actual model
    content
    |> String.codepoints()
    |> Enum.take(768)
    |> Enum.map(&(String.to_charlist(&1) |> hd() |> :math.sin()))
    |> Enum.concat(List.duplicate(0.1, 768 - min(String.length(content), 768)))
    |> Enum.take(768)
  end

  # A reply joins the thread of the message it answers; any other message opens a thread
  defp extract_conversation_context(_channel_name, _sender_id, _content, reply_to) do
    %{
      thread_id: reply_thread_id(reply_to) || "thread_#{System.unique_integer([:positive])}",
      topic: "general_conversation",
      participants: [],
      context_summary: "Ongoing conversation"
    }
  end

  defp reply_thread_id(nil), do: nil

  defp reply_thread_id(message_id) do
    from(m in IRCMessage,
      where: m.message_id == ^message_id,
      select: m.conversation_context["thread_id"]
    )
    |> Repo.one()
  end

  defp stringify(value) when is_atom(value) and not is_nil(value), do: Atom.to_string(value)
  defp stringify(value), do: value

  defp stringify_capabilities(nil), do: nil
  defp stringify_capabilities(capabilities), do: Enum.map(capabilities, &to_string/1)

  # Memory is stored as JSON: normalise the update the way the database will (string keys,
  # atoms and dates as strings), so the merge and the returned agent match what is stored
  defp normalize_memory_update(memory_update) do
    case Jason.encode(memory_update) do
      {:ok, json} ->
        {:ok, Jason.decode!(json)}

      {:error, error} ->
        {:error, "Memory update is not JSON-serializable: #{Exception.message(error)}"}
    end
  end

  defp cosine_similarity(a, b) do
    {dot, norm_a, norm_b} =
      Enum.zip_reduce(a, b, {0.0, 0.0, 0.0}, fn x, y, {dot, norm_a, norm_b} ->
        {dot + x * y, norm_a + x * x, norm_b + y * y}
      end)

    if norm_a == 0.0 or norm_b == 0.0 do
      0.0
    else
      dot / (:math.sqrt(norm_a) * :math.sqrt(norm_b))
    end
  end

  defp update_channel_activity(channel_name, timestamp) do
    from(c in IRCChannel, where: c.channel_name == ^channel_name)
    |> Repo.update_all(inc: [message_count: 1], set: [last_activity: timestamp])
  end

  defp index_message_semantically(_message), do: :ok
  defp update_conversation_context(_channel_name, _message), do: :ok

  defp group_messages_by_context(messages),
    do: Enum.group_by(messages, & &1.conversation_context["thread_id"])

  defp build_conversation_memory(threads, _society_id), do: threads
  defp get_agent_by_agent_id(agent_id), do: Repo.get_by(Agent, agent_id: agent_id)

  defp deep_merge_memory_context(current, update) do
    Map.merge(current, update, fn
      _key, %{} = current_value, %{} = update_value ->
        deep_merge_memory_context(current_value, update_value)

      _key, _current_value, update_value ->
        update_value
    end)
  end

  defp index_agent_memory_semantically(_agent), do: :ok

  defp get_society_agents(society_id),
    do: Repo.all(from a in Agent, where: a.society_id == ^society_id)

  defp calculate_agent_relevance_for_message(_agent, _message, _embedding), do: 0.8

  defp index_society_semantically(_society, _agents, _channels), do: :ok
end
