defmodule Sig.Agents.Registry do
  @moduledoc """
  Agent Registry for managing intelligent agents with dynamic registration and discovery.
  """

  use GenServer

  def start_link(_opts) do
    GenServer.start_link(__MODULE__, %{}, name: __MODULE__)
  end

  def register_agent(agent_id, agent_info) do
    GenServer.call(__MODULE__, {:register, agent_id, agent_info})
  end

  def get_agent(agent_id) do
    GenServer.call(__MODULE__, {:get_agent, agent_id})
  end

  def list_agents do
    GenServer.call(__MODULE__, :list_agents)
  end

  @impl true
  def init(state) do
    {:ok, state}
  end

  @impl true
  def handle_call({:register, agent_id, agent_info}, _from, state) do
    new_state = Map.put(state, agent_id, agent_info)
    {:reply, :ok, new_state}
  end

  @impl true
  def handle_call({:get_agent, agent_id}, _from, state) do
    {:reply, Map.get(state, agent_id), state}
  end

  @impl true
  def handle_call(:list_agents, _from, state) do
    {:reply, state, state}
  end
end
