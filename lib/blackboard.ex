defmodule Blackboard do
  @moduledoc """
  Main Blackboard API for multi-agent coordination and knowledge sharing.

  This module provides a simplified interface to the Blackboard system for use
  in multi-agent scenarios. It wraps the lower-level Blackboard.Core and provides
  convenient functions for common patterns like agent coordination, task sharing,
  and real-time messaging.

  ## Architecture Decision Record (ADR) Foundation

  This module implements the Blackboard architecture established in:

  - [`ADR-0001`](../docs/adrs/adr-0001-core-system-instructions.md) — Core System Instructions
  - [`ADR-0010`](../docs/adrs/adr-0010-blackboard-system-architecture.md) — Blackboard System Architecture

  ## Usage Examples

  ### Basic Message Posting

      # Post a message to a blackboard
      {:ok, message} = Blackboard.post_message("agent_coordination", %{
        text: "Task completed successfully",
        agent_id: "worker_1",
        status: :completed
      })

  ### Agent Coordination

      # Agents can coordinate through shared blackboards
      {:ok, task} = Blackboard.post_task("task_board", %{
        type: :data_processing,
        input: "/path/to/data.csv",
        assigned_to: nil
      })

      # Another agent can claim the task
      {:ok, claimed_task} = Blackboard.claim_task(task.id, agent_id: "worker_2")

  ### Real-time Subscriptions

      # Subscribe to blackboard changes
      :ok = Blackboard.subscribe("agent_coordination")

      # Handle incoming events
      def handle_info({:blackboard_event, event}, state) do
        case event do
          %{op: :upsert, doc: %{kind: "message"}} -> handle_new_message(event)
          %{op: :upsert, doc: %{kind: "task"}} -> handle_new_task(event)
          _ -> :ok
        end
        {:noreply, state}
      end

  ## Key Features

  - **Multi-Agent Coordination**: Agents can share knowledge and coordinate tasks
  - **Real-time Updates**: Phoenix PubSub integration for live updates
  - **Hierarchical Organization**: Messages organized by blackboard and namespace
  - **Pattern Matching**: Flexible querying and filtering capabilities
  - **Persistence**: ETS-based storage with optional durability via WAL
  - **Fault Tolerance**: OTP supervision with graceful recovery
  """

  alias Blackboard.Core.Ets
  alias Phoenix.PubSub

  @pubsub_name Sig.PubSub
  @default_blackboard "agent_coordination"

  # -- High-level API for multi-agent scenarios --

  @doc """
  Post a message to a blackboard.

  ## Parameters

  - `blackboard` - Blackboard identifier (default: "agent_coordination")
  - `message` - Message content (map)
  - `opts` - Optional parameters:
    - `:namespace` (default `"default"`) and `:kind` (default `"message"`), both
      filterable with `find_messages/2` (`{:ns, ns}`, `{:kind, kind}`)
    - `:tags` (list, filter `{:tags_in, tags}`) and `:indexes` (map, filters
      `{:index, key, value}` and `{:index_in, key, values}`)
    - `:ttl`, an absolute expiry (Unix seconds or `DateTime`); expired messages are
      neither read nor matched
    - `:actor`, recorded in the message's provenance

  Returns `{:ok, document}`; the document carries its `id`, `seq` (within namespace and
  blackboard) and `inserted_at` (Unix ms).

  ## Examples

      {:ok, message} = Blackboard.post_message("chat", %{
        text: "Hello agents!",
        sender: "human_operator"
      })

      {:ok, status} = Blackboard.post_message("system", %{
        component: "database",
        status: :healthy,
        metrics: %{connections: 10, cpu: 45}
      }, namespace: "monitoring")
  """
  def post_message(blackboard \\ @default_blackboard, content, opts \\ []) do
    doc = %{
      bb_id: blackboard,
      ns: Keyword.get(opts, :namespace, "default"),
      kind: Keyword.get(opts, :kind, "message"),
      value: content,
      indexes: Keyword.get(opts, :indexes, %{}),
      meta: build_meta(opts)
    }

    with {:ok, state} <- get_blackboard_state(),
         {:ok, result} <- Ets.put(doc, %{__core__: state}) do
      {:ok, result}
    end
  end

  # -- Keyed values --

  @doc """
  Stores `value` under `key`. The store is append-only: the latest value written under
  a key is its current value. Returns `:ok` or `{:error, message}`.

  Delegates to `Sig.Blackboard.post/2`.
  """
  defdelegate write(key, value), to: Sig.Blackboard, as: :post

  @doc """
  Reads the current value of `key`: `{:ok, value}` or `{:error, :not_found}`.

  Delegates to `Sig.Blackboard.read/1`.
  """
  defdelegate read(key), to: Sig.Blackboard

  @doc """
  Deletes `key`, after which `read/1` returns `{:error, :not_found}`.

  Delegates to `Sig.Blackboard.delete/1`.
  """
  defdelegate delete(key), to: Sig.Blackboard

  @doc """
  Post a task that agents can claim and work on.

  ## Examples

      {:ok, task} = Blackboard.post_task("work_queue", %{
        type: :file_processing,
        input_path: "/data/input.json",
        priority: :high
      })
  """
  def post_task(blackboard \\ @default_blackboard, task_data, opts \\ []) do
    task_content =
      Map.merge(task_data, %{
        status: :pending,
        assigned_to: nil,
        created_at: DateTime.utc_now()
      })

    post_message(blackboard, task_content, Keyword.put(opts, :kind, "task"))
  end

  @doc """
  Claim a task by updating it with agent assignment.

  ## Examples

      {:ok, task} = Blackboard.claim_task(task_id, agent_id: "worker_1")
  """
  def claim_task(task_id, opts \\ []) do
    agent_id = Keyword.get(opts, :agent_id, "unknown_agent")

    patch = %{
      value: %{
        status: :in_progress,
        assigned_to: agent_id,
        claimed_at: DateTime.utc_now()
      }
    }

    with {:ok, state} <- get_blackboard_state(),
         {:ok, result} <- Ets.update(task_id, patch, %{__core__: state}) do
      {:ok, result}
    end
  end

  @doc """
  Get a message or document by ID.

  ## Examples

      {:ok, message} = Blackboard.get_message(message_id)
      :not_found = Blackboard.get_message("nonexistent_id")
  """
  def get_message(message_id, opts \\ []) do
    with {:ok, state} <- get_blackboard_state() do
      opts_map = if is_map(opts), do: opts, else: Enum.into(opts, %{})
      Ets.get(message_id, Map.put(opts_map, :__core__, state))
    end
  end

  @doc """
  Find messages matching specific criteria.

  Returns the matching documents as a list, oldest first (the latest `:limit`, default
  100; with `{:since_seq, n}` the first `:limit` after `n`), or `{:error, code, ctx}`.
  Filters, all of which must hold: `{:ns, ns}`, `{:kind, kind}`, `{:bb_id, id}` (alias
  `{:topic, id}`), `{:tags_in, tags}`, `{:index, key, value}`, `{:index_in, key, values}`
  and `{:since_seq, n}`.

  ## Examples

      # Find all tasks assigned to a specific agent
      tasks = Blackboard.find_messages([
        {:kind, "task"},
        {:index, "assigned_to", "worker_1"}
      ])

      # Find recent messages in a namespace
      messages = Blackboard.find_messages([
        {:ns, "chat"},
        {:kind, "message"}
      ], limit: 50)
  """
  def find_messages(filters \\ [], opts \\ []) do
    with {:ok, state} <- get_blackboard_state() do
      opts_map = if is_map(opts), do: opts, else: Enum.into(opts, %{})

      case Ets.match(filters, Map.merge(opts_map, %{__core__: state})) do
        {:error, _code, _ctx} = error -> error
        docs -> Enum.to_list(docs)
      end
    end
  end

  @doc """
  Subscribe to real-time updates from a blackboard.

  Messages will be sent to the calling process in the format:
  `{:blackboard_event, %{op: :upsert | :delete, doc: document, topic: topic}}`

  ## Examples

      :ok = Blackboard.subscribe("agent_coordination")
      :ok = Blackboard.subscribe("task_queue")
  """
  def subscribe(blackboard \\ @default_blackboard, opts \\ []) do
    with {:ok, state} <- get_blackboard_state() do
      opts_map = if is_map(opts), do: opts, else: Enum.into(opts, %{})

      case Ets.subscribe(blackboard, Map.put(opts_map, :__core__, state)) do
        {:ok, _ref} -> :ok
        error -> error
      end
    end
  end

  @doc """
  Update agent status on the blackboard.

  ## Examples

      :ok = Blackboard.update_agent_status("worker_1", %{
        status: :active,
        current_task: task_id,
        last_heartbeat: DateTime.utc_now()
      })
  """
  def update_agent_status(agent_id, status_data, opts \\ []) do
    doc = %{
      id: "agent_status_#{agent_id}",
      bb_id: Keyword.get(opts, :blackboard, "system"),
      ns: "agent_status",
      kind: "agent_status",
      value: Map.merge(status_data, %{agent_id: agent_id}),
      meta: build_meta(opts)
    }

    with {:ok, state} <- get_blackboard_state(),
         {:ok, result} <- Ets.put(doc, %{__core__: state}) do
      {:ok, result}
    end
  end

  @doc """
  Get status of all active agents.

  ## Examples

      active_agents = Blackboard.get_active_agents()
      # => [%{agent_id: "worker_1", status: :active, ...}, ...]
  """
  def get_active_agents(opts \\ []) do
    filters = [
      {:ns, "agent_status"},
      {:kind, "agent_status"}
    ]

    case find_messages(filters, opts) do
      {:ok, results} when is_list(results) -> Enum.map(results, & &1.value)
      {:error, _, _} -> []
      results when is_list(results) -> Enum.map(results, & &1.value)
    end
  end

  @doc """
  Initialize the Blackboard system.

  This should be called during application startup to ensure the blackboard
  is properly configured and ready for use.
  """
  def start_link(opts \\ []) do
    adapters = %{
      wal: opts[:wal] || Blackboard.Wal.Memory,
      storage: opts[:storage] || Blackboard.Storage.Ets,
      bus:
        opts[:bus] ||
          %{
            subscribe: fn topic, _opts ->
              PubSub.subscribe(@pubsub_name, "blackboard:#{topic}")
            end,
            broadcast: fn topic, payload, _opts ->
              PubSub.broadcast(@pubsub_name, "blackboard:#{topic}", {:blackboard_event, payload})
            end,
            topic_for: fn scope -> scope end
          },
      policy: opts[:policy],
      schema: opts[:schema]
    }

    case Ets.init(%{adapters: adapters, name: __MODULE__}) do
      {:ok, state} ->
        # Store state in process dictionary for easy access
        Process.put(:blackboard_state, state)
        {:ok, state}

      error ->
        error
    end
  end

  @doc """
  Get statistics about the blackboard system.

  ## Examples

      stats = Blackboard.stats()
      # => %{docs: 1250, memory_bytes: 45678, engine: "ets"}
  """
  def stats do
    case get_blackboard_state() do
      {:ok, state} ->
        base_stats = state.adapters.storage.stats()

        Map.merge(base_stats, %{
          module_versions: get_module_versions(),
          hot_swap_history: get_hot_swap_history()
        })

      _ ->
        %{docs: 0, memory_bytes: 0, engine: "unknown"}
    end
  end

  @doc """
  Perform hot code swap for critical blackboard modules.

  Uses the 80/20 rule to identify and swap the most critical modules
  that provide maximum impact for system functionality.

  ## Examples

      # Hot swap critical modules with version tracking
      {:ok, results} = Blackboard.hot_swap([
        {Blackboard.Core.Ets, "2.1.0"},
        {Blackboard.Storage.Ets, "1.5.3"}
      ])

      # Auto-detect and swap all outdated modules
      {:ok, swapped} = Blackboard.auto_hot_swap()
  """
  def hot_swap(modules, opts \\ []) do
    results =
      Enum.map(modules, fn {module, version} ->
        perform_hot_swap(module, version, opts)
      end)

    # Log the hot swap event
    post_message(
      "system",
      %{
        event: "hot_code_swap",
        modules: modules,
        results: results,
        timestamp: DateTime.utc_now()
      },
      namespace: "system",
      kind: "system_event"
    )

    {:ok, results}
  end

  @doc """
  Auto-detect and perform hot swaps for critical modules.

  Identifies the 20% of modules that provide 80% of the functionality
  and performs intelligent hot swapping based on version differences.
  """
  def auto_hot_swap(opts \\ []) do
    critical_modules = get_critical_modules()

    outdated_modules =
      critical_modules
      |> Enum.filter(&module_needs_update?/1)
      |> Enum.map(fn module ->
        {module, detect_latest_version(module)}
      end)

    if Enum.empty?(outdated_modules) do
      {:ok, :no_updates_needed}
    else
      hot_swap(outdated_modules, opts)
    end
  end

  @doc """
  Get version information for all loaded modules.
  """
  def get_module_versions do
    critical_modules = get_critical_modules()

    critical_modules
    |> Enum.map(fn module ->
      {module,
       %{
         version: get_module_version(module),
         loaded_at: get_module_load_time(module),
         beam_file: :code.which(module),
         md5: get_module_md5(module)
       }}
    end)
    |> Map.new()
  end

  @doc """
  Get history of hot code swaps performed.
  """
  def get_hot_swap_history do
    filters = [
      {:ns, "system"},
      {:kind, "system_event"},
      {:index, "event", "hot_code_swap"}
    ]

    case find_messages(filters, limit: 50, sort: [desc: :timestamp]) do
      {:ok, events} when is_list(events) ->
        Enum.map(events, fn event -> event.value end)

      results when is_list(results) ->
        Enum.map(results, fn event -> event.value end)

      _ ->
        []
    end
  end

  @doc """
  Register a module version when it's loaded/updated.
  """
  def register_module_version(module, version, opts \\ []) do
    post_message(
      "system",
      %{
        event: "module_loaded",
        module: module,
        version: version,
        load_time: DateTime.utc_now(),
        metadata: Keyword.get(opts, :metadata, %{})
      },
      namespace: "modules",
      kind: "module_event"
    )
  end

  @doc """
  Check if a module can be safely hot-swapped.

  Implements safety checks to prevent system instability.
  """
  def can_hot_swap?(module, opts \\ []) do
    checks = [
      check_module_exists(module),
      check_no_critical_processes(module),
      check_version_compatibility(module, opts[:target_version]),
      check_dependencies(module)
    ]

    case Enum.find(checks, fn {status, _} -> status == :error end) do
      nil -> {:ok, :safe_to_swap}
      {_, reason} -> {:error, reason}
    end
  end

  # -- Private functions --

  defp get_blackboard_state do
    case Blackboard.Server.get_state() do
      {:ok, state} -> {:ok, state}
      error -> error
    end
  rescue
    _ -> {:error, :not_initialized, %{reason: "Blackboard system not started or crashed"}}
  end

  defp build_meta(opts) do
    %{
      ttl: Keyword.get(opts, :ttl),
      tags: Keyword.get(opts, :tags, []),
      provenance: %{
        origin: "blackboard_api",
        actor: Keyword.get(opts, :actor, "system"),
        timestamp: DateTime.utc_now()
      }
    }
  end

  # Hot code swap implementation functions

  defp perform_hot_swap(module, version, opts) do
    with {:ok, :safe_to_swap} <- can_hot_swap?(module, target_version: version),
         {:ok, beam_code} <- load_new_version(module, version, opts),
         {:ok, old_version} <- get_current_version(module),
         :ok <- :code.purge(module),
         {:module, ^module} <- :code.load_binary(module, to_charlist("#{module}.beam"), beam_code) do
      register_module_version(module, version,
        metadata: %{
          previous_version: old_version,
          swap_method: "hot_code_swap",
          safe_checks_passed: true
        }
      )

      {:ok,
       %{
         module: module,
         old_version: old_version,
         new_version: version,
         status: :success
       }}
    else
      {:error, reason} ->
        {:error, %{module: module, reason: reason}}

      error ->
        {:error, %{module: module, reason: inspect(error)}}
    end
  end

  defp get_critical_modules do
    # 80/20 rule: Focus on the 20% of modules that provide 80% of functionality
    [
      Blackboard,
      Blackboard.Core.Ets,
      Blackboard.Storage.Ets,
      Blackboard.Server,
      Sig.OSINT.ProviderRegistry,
      Sig.OSINT.Coordinator,
      SigWeb.Live.BlackboardLive,
      Phoenix.PubSub,
      GenServer
    ]
  end

  defp module_needs_update?(module) do
    current_version = get_module_version(module)
    latest_version = detect_latest_version(module)

    case Version.compare(current_version || "0.0.0", latest_version || "0.0.0") do
      :lt -> true
      _ -> false
    end
  rescue
    _ -> false
  end

  defp get_module_version(module) do
    case :application.get_key(get_app_for_module(module), :vsn) do
      {:ok, version} -> to_string(version)
      :undefined -> get_version_from_attributes(module)
    end
  end

  defp get_version_from_attributes(module) do
    case module.module_info(:attributes) do
      attrs when is_list(attrs) ->
        case Keyword.get(attrs, :vsn) do
          [version] when is_binary(version) -> version
          [version] when is_list(version) -> to_string(version)
          _ -> "unknown"
        end

      _ ->
        "unknown"
    end
  rescue
    _ -> "unknown"
  end

  defp get_app_for_module(module) do
    case :application.get_application(module) do
      {:ok, app} -> app
      :undefined -> :sig
    end
  end

  defp detect_latest_version(module) do
    # In a real implementation, this would check:
    # - Git tags for the repository
    # - Hex package versions
    # - Internal version registry
    # For now, return a placeholder
    current = get_module_version(module)

    case current do
      "unknown" -> "1.0.0"
      version -> bump_version(version)
    end
  end

  defp bump_version(version_string) do
    case Version.parse(version_string) do
      {:ok, %Version{major: major, minor: minor, patch: patch}} ->
        "#{major}.#{minor}.#{patch + 1}"

      :error ->
        "1.0.1"
    end
  end

  defp get_module_load_time(module) do
    case :code.which(module) do
      beam_file when is_list(beam_file) ->
        case File.stat(beam_file) do
          {:ok, %File.Stat{mtime: mtime}} ->
            mtime |> NaiveDateTime.from_erl!() |> DateTime.from_naive!("Etc/UTC")

          _ ->
            DateTime.utc_now()
        end

      _ ->
        DateTime.utc_now()
    end
  rescue
    _ -> DateTime.utc_now()
  end

  defp get_module_md5(module) do
    case :code.which(module) do
      beam_file when is_list(beam_file) ->
        case File.read(beam_file) do
          {:ok, binary} -> :crypto.hash(:md5, binary) |> Base.encode16(case: :lower)
          _ -> "unknown"
        end

      _ ->
        "unknown"
    end
  rescue
    _ -> "unknown"
  end

  defp load_new_version(_module, _version, _opts) do
    # In a real implementation, this would:
    # - Download the new version from a repository
    # - Compile the source code
    # - Validate the BEAM file
    # For now, return an error as we don't have the infrastructure
    {:error, :not_implemented}
  end

  defp get_current_version(module) do
    {:ok, get_module_version(module)}
  end

  defp check_module_exists(module) do
    case :code.which(module) do
      non_existing when non_existing == :non_existing or non_existing == :preloaded ->
        {:error, :module_not_found}

      _ ->
        {:ok, :module_exists}
    end
  end

  defp check_no_critical_processes(module) do
    processes = Process.list()

    critical_processes =
      Enum.filter(processes, fn pid ->
        case Process.info(pid, :current_function) do
          {:current_function, {^module, _, _}} -> true
          _ -> false
        end
      end)

    case critical_processes do
      [] -> {:ok, :no_critical_processes}
      pids -> {:error, {:critical_processes_found, length(pids)}}
    end
  end

  defp check_version_compatibility(_module, nil), do: {:ok, :version_compatible}

  defp check_version_compatibility(_module, _target_version) do
    # In a real implementation, check API compatibility
    {:ok, :version_compatible}
  end

  defp check_dependencies(_module) do
    # In a real implementation, check if dependent modules are compatible
    {:ok, :dependencies_compatible}
  end
end
