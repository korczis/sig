defmodule Sig.Agents.Protocol do
  @moduledoc """
  Core agent behavior protocol for the Sig cognitive modeling system.

  This protocol defines the essential interface that all agent implementations
  must support within the Sig framework. It provides a unified contract for
  agent message processing, state management, configuration updates, and
  system integration.

  ## Architecture

  The protocol follows Sig's event-driven architecture with:

  - **Behavior-Driven Design**: All agents implement consistent interfaces
  - **Event Integration**: Built-in support for Sig's event system
  - **Configuration Management**: Dynamic configuration with validation
  - **State Consistency**: Thread-safe state operations with OTP patterns
  - **Error Resilience**: Comprehensive error handling and recovery

  ## Agent Lifecycle

  All agents follow a standard lifecycle:

  1. **Initialization** - Agent created with initial configuration
  2. **Processing** - Handle messages and events with context
  3. **State Management** - Maintain consistent internal state
  4. **Configuration Updates** - Dynamic reconfiguration support
  5. **Serialization** - Support for persistence and distribution

  ## Implementation Requirements

  When implementing this protocol, agents MUST ensure:

  - **Thread Safety**: All operations must be safe for concurrent access
  - **Error Handling**: Proper error recovery and circuit breaker patterns
  - **State Consistency**: Atomic state updates with proper isolation
  - **Telemetry Integration**: Emit events for monitoring and observability
  - **Configuration Validation**: Validate all configuration changes

  ## Usage Examples

  ### Basic Agent Implementation

      defmodule MyApp.SimpleAgent do
        @behaviour Sig.Agents.Protocol

        defstruct [:config, :state, :metadata]

        @impl true
        def process_message(%__MODULE__{} = agent, message, context) do
          # Process the message based on agent's current state
          case validate_message(message, agent.state) do
            {:ok, processed_message} ->
              updated_agent = update_state(agent, processed_message, context)
              response = generate_response(processed_message, updated_agent.state)
              {:ok, response, updated_agent}

            {:error, reason} ->
              {:error, {:invalid_message, reason}}
          end
        end

        @impl true
        def get_state(%__MODULE__{state: state}) do
          {:ok, state}
        end

        @impl true
        def update_config(%__MODULE__{} = agent, new_config) do
          case validate_config(new_config) do
            :ok ->
              updated_agent = %{agent | config: new_config}
              {:ok, updated_agent}
            {:error, reason} ->
              {:error, {:invalid_config, reason}}
          end
        end

        @impl true
        def serialize(%__MODULE__{} = agent) do
          data = %{
            config: agent.config,
            state: agent.state,
            metadata: agent.metadata
          }
          {:ok, :erlang.term_to_binary(data)}
        end

        # Private implementation functions...
      end

  ### Agent with Event Integration

      defmodule MyApp.EventAwareAgent do
        @behaviour Sig.Agents.Protocol

        # Implementation that integrates with Sig's event system
        @impl true
        def process_message(agent, message, context) do
          # Emit telemetry event
          :telemetry.execute(
            [:sig, :agent, :message, :processing],
            %{timestamp: System.monotonic_time()},
            %{agent_type: __MODULE__, message_type: message.type}
          )

          # Process with event context
          result = do_process_message(agent, message, context)

          # Emit completion event
          :telemetry.execute(
            [:sig, :agent, :message, :processed],
            %{duration: System.monotonic_time() - start_time},
            %{agent_type: __MODULE__, result: elem(result, 0)}
          )

          result
        end
      end

  ## Error Handling

  All protocol methods should return structured errors following Elixir conventions:

  - `{:ok, result}` for successful operations
  - `{:error, reason}` for failures with descriptive reasons
  - `{:ok, response, updated_agent}` for state-changing operations

  Common error reasons include:
  - `:invalid_message` - Malformed or unsupported message
  - `:invalid_config` - Configuration validation failed
  - `:state_error` - State consistency or access issues
  - `:processing_timeout` - Message processing exceeded timeout
  - `:serialization_failed` - Unable to serialize agent state

  ## Telemetry Events

  Agents should emit telemetry events for observability:

  - `[:sig, :agent, :message, :processing]` - Message processing started
  - `[:sig, :agent, :message, :processed]` - Message processing completed
  - `[:sig, :agent, :state, :updated]` - Agent state changed
  - `[:sig, :agent, :config, :updated]` - Agent configuration changed
  - `[:sig, :agent, :error]` - Error occurred during operation

  ## Integration with Sig Architecture

  This protocol integrates seamlessly with:

  - **Blackboard System**: Agents can post and query knowledge
  - **Event System**: Built-in telemetry and event emission
  - **OTP Supervision**: Agents work within supervision trees
  - **Configuration Management**: Dynamic configuration updates
  - **Persistence Layer**: Serialization for state persistence

  ## See Also

  - `Sig.Blackboard` - Knowledge sharing and coordination
  - `Sig.Events` - Event system integration
  - `Sig.LLM.Protocol` - LLM provider integration
  - `Sig.Config` - Configuration management

  ---

  **Garden Provenance**: Adapted from Prismatic.Agent.Protocol
  **Quality Level**: Production-ready with comprehensive documentation
  **Testing**: Requires comprehensive behavior validation tests
  """

  @typedoc """
  Agent instance implementing this protocol.

  Can be any struct or term that maintains agent state and configuration.
  Implementations typically use structs with fields for config, state, and metadata.
  """
  @type agent :: term()

  @typedoc """
  Input message to be processed by the agent.

  Messages can be strings, structured data, or complex message types depending
  on the agent implementation. Common patterns include:
  - Simple text messages for conversational agents
  - Structured commands for task-oriented agents
  - Event objects for event-driven agents
  """
  @type message :: term()

  @typedoc """
  Context map containing additional information for message processing.

  Context provides environmental and situational information that may affect
  how messages are processed. Common context keys include:
  - `:user_id` - Identifier for the user/session
  - `:timestamp` - When the message was received
  - `:priority` - Message processing priority
  - `:source` - Origin of the message
  - `:trace_id` - Distributed tracing identifier
  """
  @type context :: %{
          optional(:user_id) => String.t(),
          optional(:timestamp) => DateTime.t(),
          optional(:priority) => :low | :normal | :high | :critical,
          optional(:source) => atom(),
          optional(:trace_id) => String.t(),
          optional(atom()) => term()
        }

  @typedoc """
  Agent response to a processed message.

  The response represents the agent's output after processing a message.
  This could be text responses, structured data, actions to take, or
  any other form of agent output relevant to the specific implementation.
  """
  @type response :: term()

  @typedoc """
  Agent configuration map.

  Configuration contains parameters that control agent behavior and can be
  updated dynamically. Common configuration includes:
  - Model parameters and settings
  - Behavioral constraints and rules
  - Integration endpoints and credentials
  - Performance and resource limits
  """
  @type config :: map()

  @typedoc """
  Agent internal state.

  State represents the agent's current internal state including memory,
  learned patterns, conversation history, or any other stateful information
  the agent maintains across interactions.
  """
  @type state :: term()

  @typedoc """
  Serialized agent data for persistence or transmission.

  Binary representation of the agent that can be stored, transmitted, or
  used to reconstruct the agent instance later. Should include all necessary
  data to restore agent state, configuration, and behavior.
  """
  @type serialized_data :: binary()

  @doc """
  Process a message with the given context and return response with updated agent.

  This is the core method for agent interaction. It takes a message and context,
  processes them according to the agent's logic and current state, and returns
  both a response and an updated agent instance.

  The method MUST be implemented to:
  - Validate the input message format and content
  - Apply agent logic based on current state and configuration
  - Generate an appropriate response
  - Update agent state if necessary
  - Handle errors gracefully with descriptive error messages

  ## Parameters

  - `agent` - The current agent instance
  - `message` - The message to process (format depends on agent type)
  - `context` - Additional context information for processing

  ## Returns

  - `{:ok, response, updated_agent}` - Successful processing with response and updated state
  - `{:error, reason}` - Processing failed with descriptive reason

  ## Examples

      iex> agent = MyAgent.new(%{})
      iex> {:ok, response, updated_agent} = MyAgent.process_message(agent, "Hello", %{})
      iex> is_binary(response)
      true
      iex> updated_agent != agent
      true

  """
  @callback process_message(agent(), message(), context()) ::
              {:ok, response(), agent()} | {:error, term()}

  @doc """
  Get the current internal state of the agent.

  This method provides read-only access to the agent's internal state.
  The returned state should be suitable for inspection, debugging, or
  persistence operations.

  The state should not include sensitive information like API keys or
  credentials, which should be stored separately in configuration.

  ## Parameters

  - `agent` - The agent instance to inspect

  ## Returns

  - `{:ok, state}` - Current agent state
  - `{:error, reason}` - Failed to retrieve state

  ## Examples

      iex> agent = MyAgent.new(%{initial: "state"})
      iex> {:ok, state} = MyAgent.get_state(agent)
      iex> is_map(state) or is_list(state)
      true

  """
  @callback get_state(agent()) :: {:ok, state()} | {:error, term()}

  @doc """
  Update the agent's configuration with new settings.

  This method allows dynamic reconfiguration of agent behavior without
  requiring agent restart. The new configuration is validated before
  application, and the method returns an updated agent instance.

  Configuration updates MUST:
  - Validate all configuration parameters
  - Maintain agent state consistency
  - Handle configuration conflicts gracefully
  - Preserve existing configuration for unspecified keys

  ## Parameters

  - `agent` - The current agent instance
  - `new_config` - New configuration map to apply

  ## Returns

  - `{:ok, updated_agent}` - Agent with updated configuration
  - `{:error, reason}` - Configuration update failed

  ## Examples

      iex> agent = MyAgent.new(%{timeout: 5000})
      iex> {:ok, updated_agent} = MyAgent.update_config(agent, %{timeout: 10000})
      iex> {:ok, state} = MyAgent.get_state(updated_agent)
      iex> # Agent now uses new timeout setting

  """
  @callback update_config(agent(), config()) :: {:ok, agent()} | {:error, term()}

  @doc """
  Serialize the agent instance for persistence or transmission.

  This method converts the agent into a binary format that can be stored
  in databases, files, or transmitted over networks. The serialized data
  should include all information necessary to reconstruct the agent instance.

  Serialization MUST:
  - Include agent state, configuration, and metadata
  - Exclude sensitive information like API keys
  - Use a format compatible with deserialization
  - Handle serialization errors gracefully

  ## Parameters

  - `agent` - The agent instance to serialize

  ## Returns

  - `{:ok, serialized_data}` - Binary serialized agent data
  - `{:error, reason}` - Serialization failed

  ## Examples

      iex> agent = MyAgent.new(%{data: "important"})
      iex> {:ok, serialized} = MyAgent.serialize(agent)
      iex> is_binary(serialized)
      true
      iex> byte_size(serialized) > 0
      true

  """
  @callback serialize(agent()) :: {:ok, serialized_data()} | {:error, term()}
end
