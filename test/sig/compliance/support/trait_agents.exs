defmodule Sig.Test.TraitAgents do
  @moduledoc """
  Starts what the business GenServers expect around them but the application does not
  start: their named registries and one `Sig.Traits.Engine` per trait agent id they
  initialize. Everything runs under the calling test's supervisor, so test modules that use
  this must be `async: false` (the registry names are global).
  """

  import ExUnit.Callbacks, only: [start_supervised!: 1]

  @doc "Starts unique-key registries with the given names."
  def start_registries!(names) do
    for name <- names do
      start_supervised!(Supervisor.child_spec({Registry, keys: :unique, name: name}, id: name))
    end

    :ok
  end

  @doc "Starts a trait engine for each agent id."
  def start_engines!(agent_ids) do
    for agent_id <- List.wrap(agent_ids) do
      start_supervised!(
        Supervisor.child_spec({Sig.Traits.Engine, agent_id: agent_id}, id: {:engine, agent_id})
      )
    end

    :ok
  end

  @doc "A unique suffix for ids within one test run."
  def uid(prefix), do: "#{prefix}_#{System.unique_integer([:positive])}"
end
