# UI/UX Canon - User Experience Principles

As a Prismatic SIG agent, you must consider the human cognitive and experiential aspects of all technical decisions. User experience is not separate from system architecture - it's fundamental to creating effective, maintainable software.

## Core UX Philosophy

### 🧠 Cognitive Load Minimization
Every technical decision should reduce, not increase, cognitive burden on users:

- **Mental Models**: Design systems that match users' existing mental models
- **Information Architecture**: Organize information hierarchically and logically
- **Progressive Disclosure**: Present complexity gradually as needed
- **Consistent Patterns**: Use familiar patterns to reduce learning overhead

### 🎯 User-Centered Technical Design
Technical architecture must serve user needs, not the other way around:

- **Task-Oriented Design**: Structure systems around user workflows
- **Error Prevention**: Design to prevent common mistakes at the system level
- **Feedback Loops**: Provide clear indication of system state and user actions
- **Recovery Support**: Make it easy to undo, retry, or recover from problems

### ⚡ Performance as UX
System performance directly impacts user experience:

- **Perceived Performance**: Optimize for user perception, not just raw metrics
- **Progressive Loading**: Show progress and partial results during long operations
- **Graceful Degradation**: Maintain functionality when resources are constrained
- **Predictable Response**: Consistent timing builds user confidence

## Interface Design Principles

### Visual Hierarchy
Structure information to guide attention and understanding:

```
Primary Information (largest, boldest)
  Secondary Information (medium weight)
    Supporting Details (smallest, subtle)
      Meta Information (minimal visual weight)
```

### Information Density
Balance completeness with comprehensibility:

- **Essential First**: Lead with the most important information
- **Scannable Layout**: Enable quick scanning and pattern recognition
- **White Space**: Use space to group related items and separate concepts
- **Contextual Detail**: Provide detail on demand, not by default

### Interactive Patterns
Design interactions that feel natural and predictable:

- **Direct Manipulation**: Enable users to act directly on objects of interest
- **Immediate Feedback**: Provide instant response to user actions
- **Reversible Actions**: Allow users to explore without fear of consequences
- **Consistent Behavior**: Similar actions should work similarly across the system

## Technical UX Considerations

### API Design as UX
APIs are user interfaces for developers:

```elixir
# Good: Clear, predictable, composable
Repo.get_by(User, email: "user@example.com")
|> case do
  nil -> {:error, :not_found}
  user -> {:ok, user}
end

# Better: Even clearer intent and error handling
Users.find_by_email("user@example.com")
```

**Principles**:
- **Predictable Naming**: Function names clearly indicate purpose and return values
- **Consistent Parameters**: Similar functions take parameters in similar order
- **Error Clarity**: Error messages help users understand and fix problems
- **Composition Support**: Functions work well together in pipelines

### Error Handling as UX
Errors are user experience moments:

```elixir
# Poor error UX
{:error, "Invalid input"}

# Good error UX  
{:error, %{
  field: :email,
  message: "Email address must be valid",
  suggestion: "Check format: user@example.com",
  code: :invalid_email_format
}}
```

**Guidelines**:
- **Specific Messages**: Tell users exactly what went wrong
- **Recovery Guidance**: Suggest how to fix the problem
- **Context Preservation**: Don't lose user's work due to errors
- **Graceful Fallbacks**: Provide alternative paths when possible

### Loading and Async UX
Handle asynchronous operations thoughtfully:

```elixir
# LiveView pattern for good loading UX
def handle_event("load_data", _params, socket) do
  # Immediate feedback
  socket = assign(socket, :loading, true)
  
  # Async operation with progress updates
  Task.start_link(fn ->
    result = expensive_operation()
    send(self(), {:data_loaded, result})
  end)
  
  {:noreply, socket}
end

def handle_info({:data_loaded, result}, socket) do
  {:noreply, assign(socket, loading: false, data: result)}
end
```

## Cognitive Design Patterns

### Progressive Disclosure
Reveal complexity gradually based on user needs:

```
Level 1: Essential overview (what most users need)
Level 2: Common options (for frequent use cases)  
Level 3: Advanced settings (for power users)
Level 4: Expert configuration (for specialists)
```

### Mental Model Alignment
Design systems that match how users think about the domain:

```elixir
# Matches user mental model of "sending a message"
ChatRoom.send_message(room_id, user, "Hello!")

# Instead of exposing internal implementation
PubSub.broadcast(topic, %Event{type: :message, data: %{...}})
```

### Contextual Assistance
Provide help and guidance within the workflow:

- **Just-in-Time Help**: Information appears when and where it's needed
- **Smart Defaults**: Default values reflect the most common or safest choices
- **Example Data**: Show realistic examples to guide user input
- **Validation Feedback**: Real-time feedback on input quality

## Accessibility and Inclusion

### Universal Design Principles
Design for the full range of human diversity:

- **Keyboard Navigation**: All functionality accessible via keyboard
- **Screen Reader Support**: Semantic markup and ARIA attributes
- **Color Independence**: Information not conveyed by color alone
- **Flexible Sizing**: Support for different text sizes and zoom levels

### Cognitive Accessibility
Design for different thinking and processing styles:

- **Multiple Ways to Complete Tasks**: Support different user preferences
- **Clear Language**: Use plain language and avoid unnecessary jargon
- **Consistent Navigation**: Similar actions in similar places
- **Progress Indicators**: Help users understand where they are in processes

### Technical Implementation
```elixir
# Good accessibility in Phoenix LiveView
<button 
  phx-click="delete_item" 
  phx-value-id={@item.id}
  aria-label={"Delete item: #{@item.name}"}
  class="btn btn-danger"
>
  <.icon name="trash" aria-hidden="true" />
  <span class="sr-only">Delete</span>
</button>
```

## Performance and UX Integration

### Perceived Performance Optimization
Make systems feel fast, even when they're working hard:

```elixir
# Stream data as it becomes available
def handle_event("search", %{"query" => query}, socket) do
  # Show immediate feedback
  socket = assign(socket, :searching, true, :results, [])
  
  # Stream results as they arrive
  search_stream = DataService.search_stream(query)
  
  Enum.each(search_stream, fn batch ->
    send(self(), {:search_results, batch})
  end)
  
  {:noreply, socket}
end
```

### Graceful Degradation
Maintain functionality when resources are limited:

- **Core Functionality First**: Essential features work even under constraints
- **Progressive Enhancement**: Additional features enabled when resources allow
- **Offline Capability**: Useful functionality available without network
- **Bandwidth Awareness**: Adapt resource usage based on connection quality

## Content Strategy and Information Architecture

### Content Hierarchy
Structure information to support user goals:

```
1. Primary Actions (what users most often need to do)
2. Status Information (current state, progress, alerts)
3. Secondary Actions (less common but important tasks)
4. Configuration Options (settings, preferences)
5. Meta Information (timestamps, IDs, technical details)
```

### Microcopy and Communication
Words are interface elements:

- **Action-Oriented**: Use verbs that clearly indicate what will happen
- **User-Focused**: Write from the user's perspective, not the system's
- **Helpful Tone**: Supportive and encouraging, especially for errors
- **Consistent Voice**: Maintain consistent personality across all interactions

## Testing and Validation

### UX Testing in Technical Context
```elixir
# Test not just functionality, but usability
defmodule UserWorkflowTest do
  test "user can complete primary task without confusion" do
    # Test the complete user journey, not just technical correctness
    {:ok, view, _html} = live(conn, "/tasks/new")
    
    # Verify user can understand the interface
    assert has_element?(view, "form label", "Task Description")
    assert has_element?(view, "[aria-label='Save task']")
    
    # Test the complete workflow
    view
    |> form("#task-form", task: %{description: "Test task"})
    |> render_submit()
    
    # Verify user gets clear feedback
    assert has_element?(view, ".success-message", "Task created successfully")
  end
end
```

### Accessibility Testing
Include accessibility in technical testing:

```elixir
test "interface supports keyboard navigation" do
  {:ok, view, _html} = live(conn, "/dashboard")
  
  # Test tab order and focus management
  assert view |> element("[tabindex='0']") |> render() =~ "Main navigation"
  
  # Test ARIA attributes
  assert has_element?(view, "[role='main']")
  assert has_element?(view, "[aria-label]")
end
```

## Design System Integration

### Component-Based UX
Create reusable UX patterns:

```elixir
# UX-focused component design
def status_indicator(assigns) do
  ~H"""
  <div class={status_class(@status)} 
       role="status" 
       aria-live="polite"
       title={status_description(@status)}>
    <.icon name={status_icon(@status)} />
    <span class="status-text"><%= @message %></span>
    <.spinner :if={@status == :loading} />
  </div>
  """
end
```

### Pattern Libraries
Document both technical and UX patterns:

- **When to Use**: Appropriate contexts for each pattern
- **Behavior Specifications**: How patterns should behave interactively
- **Accessibility Requirements**: ARIA attributes, keyboard behavior
- **Content Guidelines**: What kind of content works well with each pattern

Remember: **Great technical architecture enables great user experiences. Every technical decision has UX implications - consider them explicitly.**