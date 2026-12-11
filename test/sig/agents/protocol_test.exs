defmodule Sig.Agents.ProtocolTest do
  @moduledoc """
  Tests for the Sig.Agents.Protocol behavior to verify successful garden transfer.

  These tests validate that the agent protocol transferred from the Prismatic
  garden project is working correctly and integrates properly with the Sig
  architecture.
  """

  use ExUnit.Case, async: true

  # Simple test agent implementation for protocol validation
  defmodule TestAgent do
    @behaviour Sig.Agents.Protocol

    defstruct [:config, :state, :metadata, :message_count]

    def new(config \\ %{}, initial_state \\ %{}) do
      %__MODULE__{
        config: config,
        state: initial_state,
        metadata: %{created_at: DateTime.utc_now()},
        message_count: 0
      }
    end

    @impl true
    def process_message(%__MODULE__{} = agent, message, _context) do
      case message do
        "error" ->
          {:error, :test_error}

        "hello" ->
          updated_agent = %{agent | message_count: agent.message_count + 1}
          response = "Hello! Message count: #{updated_agent.message_count}"
          {:ok, response, updated_agent}

        message when is_binary(message) ->
          updated_agent = %{
            agent
            | message_count: agent.message_count + 1,
              state: Map.put(agent.state, :last_message, message)
          }

          response = "Processed: #{message}"
          {:ok, response, updated_agent}

        _ ->
          {:error, :invalid_message_format}
      end
    end

    @impl true
    def get_state(%__MODULE__{state: state}) do
      {:ok, state}
    end

    @impl true
    def update_config(%__MODULE__{} = agent, new_config) when is_map(new_config) do
      updated_agent = %{agent | config: Map.merge(agent.config, new_config)}
      {:ok, updated_agent}
    end

    def update_config(_agent, _invalid_config) do
      {:error, :invalid_config}
    end

    @impl true
    def serialize(%__MODULE__{} = agent) do
      data = %{
        config: agent.config,
        state: agent.state,
        metadata: agent.metadata,
        message_count: agent.message_count
      }

      {:ok, :erlang.term_to_binary(data)}
    rescue
      error ->
        {:error, {:serialization_failed, error}}
    end
  end

  describe "Sig.Agents.Protocol" do
    test "protocol defines required callbacks" do
      # A behaviour module defines callbacks; it declares no @behaviour of its own
      callbacks = Sig.Agents.Protocol.behaviour_info(:callbacks)

      expected_callbacks = [
        {:process_message, 3},
        {:get_state, 1},
        {:update_config, 2},
        {:serialize, 1}
      ]

      for callback <- expected_callbacks do
        assert callback in callbacks, "Missing callback: #{inspect(callback)}"
      end
    end

    test "TestAgent implements all required callbacks" do
      behaviours = TestAgent.__info__(:attributes)[:behaviour] || []
      assert Sig.Agents.Protocol in behaviours
    end
  end

  describe "process_message/3" do
    test "processes simple text messages successfully" do
      agent = TestAgent.new()

      {:ok, response, updated_agent} =
        TestAgent.process_message(
          agent,
          "test message",
          %{}
        )

      assert response == "Processed: test message"
      assert updated_agent.message_count == 1
      assert updated_agent.state.last_message == "test message"
    end

    test "handles greeting messages with custom logic" do
      agent = TestAgent.new()

      {:ok, response, updated_agent} =
        TestAgent.process_message(
          agent,
          "hello",
          %{}
        )

      assert response == "Hello! Message count: 1"
      assert updated_agent.message_count == 1
    end

    test "maintains message count across multiple interactions" do
      agent = TestAgent.new()

      {:ok, _response1, agent} = TestAgent.process_message(agent, "first", %{})
      {:ok, _response2, agent} = TestAgent.process_message(agent, "second", %{})
      {:ok, response3, agent} = TestAgent.process_message(agent, "hello", %{})

      assert response3 == "Hello! Message count: 3"
      assert agent.message_count == 3
    end

    test "handles error conditions gracefully" do
      agent = TestAgent.new()

      {:error, :test_error} = TestAgent.process_message(agent, "error", %{})
    end

    test "rejects invalid message formats" do
      agent = TestAgent.new()

      {:error, :invalid_message_format} = TestAgent.process_message(agent, 123, %{})
      {:error, :invalid_message_format} = TestAgent.process_message(agent, nil, %{})
    end

    test "accepts context parameter" do
      agent = TestAgent.new()
      context = %{user_id: "test_user", priority: :high}

      {:ok, _response, _updated_agent} =
        TestAgent.process_message(
          agent,
          "test with context",
          context
        )

      # Test passes if no errors occur - context handling is implementation-specific
    end
  end

  describe "get_state/1" do
    test "returns current agent state" do
      initial_state = %{counter: 0, mode: :active}
      agent = TestAgent.new(%{}, initial_state)

      {:ok, state} = TestAgent.get_state(agent)

      assert state == initial_state
    end

    test "reflects state changes after message processing" do
      agent = TestAgent.new()

      {:ok, _response, updated_agent} =
        TestAgent.process_message(
          agent,
          "test message",
          %{}
        )

      {:ok, state} = TestAgent.get_state(updated_agent)
      assert state.last_message == "test message"
    end
  end

  describe "update_config/2" do
    test "updates agent configuration successfully" do
      agent = TestAgent.new(%{timeout: 5000})
      new_config = %{timeout: 10_000, retries: 3}

      {:ok, updated_agent} = TestAgent.update_config(agent, new_config)

      assert updated_agent.config.timeout == 10_000
      assert updated_agent.config.retries == 3
    end

    test "merges new config with existing config" do
      agent = TestAgent.new(%{timeout: 5000, debug: true})
      new_config = %{timeout: 8000}

      {:ok, updated_agent} = TestAgent.update_config(agent, new_config)

      assert updated_agent.config.timeout == 8000
      assert updated_agent.config.debug == true
    end

    test "handles invalid configuration gracefully" do
      agent = TestAgent.new()

      {:error, :invalid_config} = TestAgent.update_config(agent, "invalid")
      {:error, :invalid_config} = TestAgent.update_config(agent, nil)
    end
  end

  describe "serialize/1" do
    test "serializes agent to binary format" do
      agent = TestAgent.new(%{key: "value"}, %{data: "test"})

      {:ok, serialized} = TestAgent.serialize(agent)

      assert is_binary(serialized)
      assert byte_size(serialized) > 0

      # Verify we can deserialize the data
      deserialized = :erlang.binary_to_term(serialized)
      assert deserialized.config.key == "value"
      assert deserialized.state.data == "test"
    end

    test "includes all agent data in serialization" do
      agent = TestAgent.new(%{config_key: "config_value"}, %{state_key: "state_value"})
      agent = %{agent | message_count: 5}

      {:ok, serialized} = TestAgent.serialize(agent)
      deserialized = :erlang.binary_to_term(serialized)

      assert deserialized.config.config_key == "config_value"
      assert deserialized.state.state_key == "state_value"
      assert deserialized.message_count == 5
      assert Map.has_key?(deserialized.metadata, :created_at)
    end
  end

  describe "protocol type definitions" do
    test "protocol module defines comprehensive types" do
      # This test verifies the protocol module loads and compiles correctly
      # The actual type checking is done at compile time
      assert Code.ensure_loaded?(Sig.Agents.Protocol)

      # behaviour_info/1 is generated by the Erlang compiler, so __info__(:functions) omits it
      assert function_exported?(Sig.Agents.Protocol, :behaviour_info, 1)
    end
  end

  describe "integration scenarios" do
    test "complete agent lifecycle" do
      # Create agent
      agent = TestAgent.new(%{name: "test_agent"}, %{initialized: true})

      # Process some messages
      {:ok, _response1, agent} = TestAgent.process_message(agent, "hello", %{})
      {:ok, _response2, agent} = TestAgent.process_message(agent, "test", %{})

      # Check state
      {:ok, state} = TestAgent.get_state(agent)
      assert state.last_message == "test"
      assert agent.message_count == 2

      # Update configuration
      {:ok, agent} = TestAgent.update_config(agent, %{updated: true})
      assert agent.config.updated == true

      # Serialize for persistence
      {:ok, serialized} = TestAgent.serialize(agent)
      deserialized = :erlang.binary_to_term(serialized)

      assert deserialized.config.name == "test_agent"
      assert deserialized.config.updated == true
      assert deserialized.message_count == 2
      assert deserialized.state.initialized == true
    end

    test "error handling throughout lifecycle" do
      agent = TestAgent.new()

      # Processing error
      {:error, :test_error} = TestAgent.process_message(agent, "error", %{})

      # Config error
      {:error, :invalid_config} = TestAgent.update_config(agent, "invalid")

      # Agent should still be functional after errors
      {:ok, _response, _updated_agent} = TestAgent.process_message(agent, "hello", %{})
      {:ok, _state} = TestAgent.get_state(agent)
      {:ok, _serialized} = TestAgent.serialize(agent)
    end
  end
end
