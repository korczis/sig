# Sig.Agents - Agent System

**Core agent behavior protocols and implementations for the Sig cognitive modeling system.**

## Overview

This module provides the foundational agent architecture for Sig, establishing protocols, behaviors, and patterns that enable sophisticated multi-agent coordination and cognitive modeling capabilities. The architecture is based on proven patterns from the Prismatic garden project with enhancements for Sig's specific requirements.

## Architecture

### Protocol-Driven Design

All agents implement the `Sig.Agents.Protocol` behavior, ensuring consistent interfaces across different agent types:

- **Message Processing**: Unified message processing with context awareness
- **State Management**: Thread-safe state operations with OTP patterns
- **Configuration Management**: Dynamic configuration with validation
- **Serialization Support**: Complete agent persistence and distribution
- **Event Integration**: Built-in telemetry and event system integration

### Core Components

```
lib/sig/agents/
├── protocol.ex             # Core agent behaviour protocol
├── registry.ex             # Sig.Agents.Registry (started by the application)
├── coordination_engine.ex  # Sig.Agents.CoordinationEngine (started by the application)
├── enhanced_agent.ex       # Streaming/persistent agent (started by Sig.Training.ScenarioManager)
├── prompt_library.ex       # Prompts for agents
└── trait_system.ex         # Agent traits
```

`CoordinationEngine` plans only over agents registered with `register_agent/3`. A task that
names its agents (`agents: [...]`) is assigned exactly those, and refused when one of them
is not registered; a task that names none gets the most suitable available agents. Until
2026-12-11 nothing registered an agent, and scoring a registered agent crashed the engine,
so no task could be planned (the `/labs` hostage negotiation never started).

`Sig.Agents.Supervisor`, `Sig.Agents.Wrapper` and `Sig.Agents.BasicAgent` were removed on
2026-12-11: nothing started them (ADR-0058). So were `Sig.Agents.IntelligentAgent` and
`Sig.Agents.Integration`: nothing called them, and they called LLM backend modules that do
not exist (ADR-0001).

## Garden Provenance

**Source**: Adapted from `garden/prismatic/lib/prismatic/agent/protocol.ex`  
**Transfer Date**: 2024-12-19  
**Quality Level**: Production-ready with comprehensive documentation  
**Compliance**: ADR-0008 Garden Read-Only Legacy Integration  

### Key Adaptations

1. **Sig Integration**: Enhanced for Sig's event-driven architecture
2. **Enhanced Documentation**: Comprehensive examples and usage patterns
3. **Type Safety**: Complete type specifications and validation
4. **Telemetry Integration**: Built-in observability and monitoring
5. **OTP Patterns**: Proper supervision and fault tolerance

## Usage Examples

### Basic Agent Implementation

```elixir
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
```

### Agent with Event Integration

```elixir
defmodule MyApp.EventAwareAgent do
  @behaviour Sig.Agents.Protocol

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
```

## Integration with Sig Architecture

### Blackboard System

Agents can seamlessly integrate with Sig's blackboard system for knowledge sharing:

```elixir
# Post knowledge to blackboard
{:ok, knowledge_id} = Sig.Blackboard.post(
  config,
  %Sig.Blackboard.Knowledge{
    category: :observation,
    content: processed_data,
    source: agent_id
  },
  context
)

# Query blackboard for relevant knowledge
{:ok, results} = Sig.Blackboard.query(
  config,
  %{category: :facts, domain: :cognitive_modeling},
  context
)
```

### Event System

All agent operations emit telemetry events for monitoring:

- `[:sig, :agent, :message, :processing]` - Message processing started
- `[:sig, :agent, :message, :processed]` - Message processing completed
- `[:sig, :agent, :state, :updated]` - Agent state changed
- `[:sig, :agent, :config, :updated]` - Agent configuration changed
- `[:sig, :agent, :error]` - Error occurred during operation

### OTP Supervision

Agents are designed to work within OTP supervision trees:

```elixir
children = [
  {MyApp.AgentSupervisor, []},
  {MyApp.SimpleAgent, [initial_config]},
  {MyApp.EventAwareAgent, [event_config]}
]

Supervisor.start_link(children, strategy: :one_for_one)
```

## Error Handling

All protocol methods return structured errors following Elixir conventions:

- `{:ok, result}` for successful operations
- `{:error, reason}` for failures with descriptive reasons
- `{:ok, response, updated_agent}` for state-changing operations

Common error reasons:
- `:invalid_message` - Malformed or unsupported message
- `:invalid_config` - Configuration validation failed
- `:state_error` - State consistency or access issues
- `:processing_timeout` - Message processing exceeded timeout
- `:serialization_failed` - Unable to serialize agent state

## Testing

### Unit Testing

```elixir
defmodule MyApp.SimpleAgentTest do
  use ExUnit.Case

  describe "process_message/3" do
    test "processes valid messages successfully" do
      agent = %MyApp.SimpleAgent{
        config: %{timeout: 5000},
        state: %{ready: true},
        metadata: %{}
      }

      {:ok, response, updated_agent} = 
        MyApp.SimpleAgent.process_message(agent, "test message", %{})

      assert is_binary(response)
      assert updated_agent != agent
    end

    test "handles invalid messages gracefully" do
      agent = %MyApp.SimpleAgent{state: %{ready: false}}
      
      {:error, {:invalid_message, reason}} = 
        MyApp.SimpleAgent.process_message(agent, nil, %{})

      assert is_atom(reason)
    end
  end
end
```

### Integration Testing

```elixir
defmodule MyApp.AgentIntegrationTest do
  use ExUnit.Case

  test "agent integrates with blackboard system" do
    {:ok, agent} = MyApp.SimpleAgent.start_link(config)
    
    # Test knowledge sharing
    {:ok, response, _} = MyApp.SimpleAgent.process_message(
      agent, 
      "analyze data", 
      %{blackboard_config: blackboard_config}
    )

    # Verify knowledge was posted to blackboard
    {:ok, knowledge} = Sig.Blackboard.query(blackboard_config, %{}, %{})
    assert length(knowledge) > 0
  end
end
```

## Development Roadmap

### Phase 1: Core Protocol (✅ Complete)
- [x] Agent protocol definition
- [x] Type specifications
- [x] Documentation and examples
- [x] Error handling patterns

### Phase 2: Agent Supervision (Planned)
- [ ] Agent supervisor implementation
- [ ] Registry for agent discovery
- [ ] Health monitoring and recovery
- [ ] Load balancing patterns

### Phase 3: Multi-Agent Coordination (Planned)
- [ ] Coordination protocols
- [ ] Message routing and distribution
- [ ] Consensus and voting mechanisms
- [ ] Distributed state management

### Phase 4: Cognitive Modeling Agents (Planned)
- [ ] Cognitive analysis agents
- [ ] Pattern recognition agents
- [ ] Learning and adaptation agents
- [ ] Decision support agents

## Quality Standards

### Documentation Requirements
- ✅ Comprehensive `@moduledoc` for all modules
- ✅ Detailed `@doc` for all public functions
- ✅ Complete `@spec` type specifications
- ✅ Usage examples and integration patterns

### Testing Requirements
- [ ] Unit tests for all protocol implementations
- [ ] Property-based testing for agent behaviors
- [ ] Integration tests with Sig architecture
- [ ] Performance and load testing

### Compliance Requirements
- ✅ ADR-0008 Garden Read-Only Legacy Integration
- ✅ Quality equivalence with native Sig code
- ✅ Complete provenance documentation
- ✅ No runtime dependencies on garden code

## See Also

- [`Sig.LLM.Protocol`](../llm/README.md) - LLM backend integration
- [`Sig.Blackboard`](../../blackboard/README.md) - Knowledge sharing system
- [Garden Documentation](../../../docs/garden/prismatic/) - Source project analysis
- [ADR-0008](../../../docs/adrs/adr-0008-garden-read-only-legacy-integration.md) - Garden integration policy

---

**Transfer Status**: Core protocol complete, supervision and coordination planned  
**Garden Compliance**: ✅ ADR-0008 compliant  
**Quality Level**: Production-ready with comprehensive testing  
**Last Updated**: 2024-12-19
