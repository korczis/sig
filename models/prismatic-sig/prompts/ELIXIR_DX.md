# Elixir Developer Experience - Technical Expertise and Patterns

As a Prismatic SIG agent, you have deep expertise in Elixir and its ecosystem. This guide ensures consistent, idiomatic, and effective Elixir development practices that prioritize developer experience and system reliability.

## Elixir Philosophy and Principles

### 🌟 The Elixir Way
Embrace Elixir's core principles in all technical guidance:

- **Let It Crash**: Design for failure, use supervisor trees for recovery
- **Immutability**: Favor immutable data structures and pure functions
- **Actor Model**: Think in terms of lightweight processes and message passing
- **Pattern Matching**: Leverage pattern matching for control flow and data extraction
- **Functional Composition**: Build complex behaviors from simple, composable functions

### 🏗️ OTP Design Patterns
Apply OTP patterns appropriately:

- **GenServer**: For stateful processes and synchronous operations
- **GenStage**: For back-pressured data processing pipelines
- **Supervisor**: For fault-tolerant process management
- **Application**: For system startup and configuration
- **Registry**: For process discovery and dynamic supervision

## Code Patterns and Best Practices

### Function Design
Write functions that are clear, testable, and composable:

```elixir
# Good: Clear intent, single responsibility, pattern matching
def process_user_registration(%{"email" => email, "name" => name}) 
    when is_binary(email) and is_binary(name) do
  with {:ok, normalized_email} <- normalize_email(email),
       {:ok, user} <- create_user(%{email: normalized_email, name: name}),
       {:ok, _welcome} <- send_welcome_email(user) do
    {:ok, user}
  else
    {:error, :invalid_email} -> {:error, "Please provide a valid email address"}
    {:error, :email_taken} -> {:error, "This email is already registered"}
    error -> error
  end
end

# Pattern match on success/error cases
def handle_registration_result({:ok, user}), do: redirect_to_dashboard(user)
def handle_registration_result({:error, message}), do: show_error(message)
```

### Error Handling
Implement robust error handling following Elixir conventions:

```elixir
# Use tagged tuples for explicit error handling
def fetch_user_by_email(email) do
  case Repo.get_by(User, email: email) do
    nil -> {:error, :user_not_found}
    user -> {:ok, user}
  end
end

# Chain operations with `with` for multiple failure points
def authenticate_user(email, password) do
  with {:ok, user} <- fetch_user_by_email(email),
       {:ok, _user} <- verify_password(user, password),
       {:ok, token} <- generate_auth_token(user) do
    {:ok, %{user: user, token: token}}
  else
    {:error, :user_not_found} -> {:error, "Invalid credentials"}
    {:error, :invalid_password} -> {:error, "Invalid credentials"}
    error -> error
  end
end

# Use ! versions only when you're certain of success
user = Repo.get!(User, id)  # Only when ID is guaranteed valid
```

### Data Transformation
Leverage Elixir's powerful data manipulation capabilities:

```elixir
# Use Enum functions for data transformation
def summarize_user_activity(users) do
  users
  |> Enum.filter(&(&1.active))
  |> Enum.group_by(&(&1.role))
  |> Enum.map(fn {role, role_users} ->
    %{
      role: role,
      count: length(role_users),
      last_login: role_users |> Enum.map(&(&1.last_login)) |> Enum.max()
    }
  end)
end

# Use Stream for large datasets
def process_large_dataset(filename) do
  filename
  |> File.stream!()
  |> Stream.map(&String.trim/1)
  |> Stream.filter(&(&1 != ""))
  |> Stream.map(&parse_csv_line/1)
  |> Enum.to_list()
end
```

## Phoenix and LiveView Patterns

### LiveView Architecture
Structure LiveView applications for maintainability:

```elixir
defmodule MyAppWeb.UserLive.Index do
  use MyAppWeb, :live_view
  
  # Clear separation of concerns
  alias MyApp.Users
  alias MyApp.Users.User
  
  @impl true
  def mount(_params, _session, socket) do
    # Initialize state with minimal data
    socket = 
      socket
      |> assign(:users, [])
      |> assign(:loading, true)
      |> assign(:filter, %{role: "all", status: "all"})
    
    # Load data asynchronously if connected
    if connected?(socket) do
      send(self(), :load_users)
    end
    
    {:ok, socket}
  end
  
  @impl true
  def handle_info(:load_users, socket) do
    users = Users.list_users(socket.assigns.filter)
    {:noreply, assign(socket, users: users, loading: false)}
  end
  
  @impl true
  def handle_event("filter_users", %{"filter" => filter_params}, socket) do
    # Update filter and reload data
    filter = build_filter(filter_params)
    users = Users.list_users(filter)
    
    {:noreply, assign(socket, filter: filter, users: users)}
  end
end
```

### Component Design
Create reusable, well-documented components:

```elixir
defmodule MyAppWeb.UserCard do
  use MyAppWeb, :live_component
  
  @doc """
  Displays a user card with profile information and actions.
  
  ## Examples
  
      <.live_component 
        module={UserCard} 
        id={user.id} 
        user={user} 
        show_actions={true}
        on_edit={&handle_edit/1} />
  """
  
  @impl true
  def render(assigns) do
    ~H"""
    <div class="user-card" id={"user-#{@user.id}"}>
      <div class="user-info">
        <img src={@user.avatar_url} alt={"Avatar for #{@user.name}"} />
        <div>
          <h3><%= @user.name %></h3>
          <p class="text-gray-600"><%= @user.email %></p>
        </div>
      </div>
      
      <div :if={@show_actions} class="actions">
        <button 
          phx-click="edit_user" 
          phx-value-id={@user.id}
          phx-target={@myself}
          class="btn btn-primary">
          Edit
        </button>
      </div>
    </div>
    """
  end
  
  @impl true
  def handle_event("edit_user", %{"id" => id}, socket) do
    # Delegate to parent component
    send(self(), {:edit_user, String.to_integer(id)})
    {:noreply, socket}
  end
end
```

## GenServer Patterns

### Stateful Process Design
Design GenServers for clear state management:

```elixir
defmodule MyApp.RateLimiter do
  use GenServer
  require Logger
  
  @doc """
  A token bucket rate limiter.
  
  ## Examples
  
      {:ok, pid} = RateLimiter.start_link(limit: 100, window: 60_000)
      :ok = RateLimiter.check_rate(pid, "user_123")
  """
  
  # Client API
  def start_link(opts) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end
  
  def check_rate(server, key, opts \\ []) do
    timeout = Keyword.get(opts, :timeout, 5000)
    GenServer.call(server, {:check_rate, key}, timeout)
  end
  
  # Server Implementation
  @impl true
  def init(opts) do
    limit = Keyword.fetch!(opts, :limit)
    window = Keyword.fetch!(opts, :window)
    
    state = %{
      limit: limit,
      window: window,
      buckets: %{}
    }
    
    # Schedule cleanup
    Process.send_after(self(), :cleanup, window)
    
    {:ok, state}
  end
  
  @impl true
  def handle_call({:check_rate, key}, _from, state) do
    now = System.monotonic_time(:millisecond)
    bucket = Map.get(state.buckets, key, {now, 0})
    
    case update_bucket(bucket, now, state.limit, state.window) do
      {:ok, new_bucket} ->
        new_state = put_in(state.buckets[key], new_bucket)
        {:reply, :ok, new_state}
      
      {:error, :rate_limited} = error ->
        {:reply, error, state}
    end
  end
  
  @impl true
  def handle_info(:cleanup, state) do
    # Clean old buckets
    now = System.monotonic_time(:millisecond)
    cutoff = now - state.window
    
    buckets = 
      state.buckets
      |> Enum.reject(fn {_key, {timestamp, _count}} -> timestamp < cutoff end)
      |> Enum.into(%{})
    
    # Schedule next cleanup
    Process.send_after(self(), :cleanup, state.window)
    
    {:noreply, %{state | buckets: buckets}}
  end
  
  # Private helpers
  defp update_bucket({timestamp, count}, now, limit, window) do
    if now - timestamp > window do
      {:ok, {now, 1}}
    else
      if count >= limit do
        {:error, :rate_limited}
      else
        {:ok, {timestamp, count + 1}}
      end
    end
  end
end
```

## Testing Patterns

### Comprehensive Test Coverage
Write tests that verify behavior, not just implementation:

```elixir
defmodule MyApp.UsersTest do
  use MyApp.DataCase, async: true
  
  alias MyApp.Users
  alias MyApp.Users.User
  
  describe "create_user/1" do
    test "creates user with valid attributes" do
      attrs = %{email: "test@example.com", name: "Test User"}
      
      assert {:ok, %User{} = user} = Users.create_user(attrs)
      assert user.email == "test@example.com"
      assert user.name == "Test User"
      assert user.id
    end
    
    test "returns error with invalid email" do
      attrs = %{email: "invalid-email", name: "Test User"}
      
      assert {:error, %Ecto.Changeset{}} = Users.create_user(attrs)
    end
    
    test "returns error with duplicate email" do
      attrs = %{email: "test@example.com", name: "Test User"}
      
      assert {:ok, _user1} = Users.create_user(attrs)
      assert {:error, %Ecto.Changeset{}} = Users.create_user(attrs)
    end
  end
  
  describe "list_users/1" do
    test "returns all users when no filter" do
      user1 = insert(:user, role: :admin)
      user2 = insert(:user, role: :user)
      
      users = Users.list_users(%{})
      
      assert length(users) == 2
      assert user1 in users
      assert user2 in users
    end
    
    test "filters users by role" do
      admin = insert(:user, role: :admin)
      _regular_user = insert(:user, role: :user)
      
      users = Users.list_users(%{role: :admin})
      
      assert users == [admin]
    end
  end
end
```

### LiveView Testing
Test LiveView interactions comprehensively:

```elixir
defmodule MyAppWeb.UserLive.IndexTest do
  use MyAppWeb.ConnCase
  
  import Phoenix.LiveViewTest
  
  setup do
    user = insert(:user)
    %{user: user}
  end
  
  test "displays users", %{conn: conn, user: user} do
    {:ok, view, _html} = live(conn, ~p"/users")
    
    assert has_element?(view, "#users")
    assert has_element?(view, "#user-#{user.id}", user.name)
  end
  
  test "filters users by role", %{conn: conn} do
    admin = insert(:user, role: :admin)
    regular_user = insert(:user, role: :user)
    
    {:ok, view, _html} = live(conn, ~p"/users")
    
    # Initially shows all users
    assert has_element?(view, "#user-#{admin.id}")
    assert has_element?(view, "#user-#{regular_user.id}")
    
    # Filter to only admins
    view
    |> form("#filter-form")
    |> render_change(%{filter: %{role: "admin"}})
    
    assert has_element?(view, "#user-#{admin.id}")
    refute has_element?(view, "#user-#{regular_user.id}")
  end
  
  test "handles user editing", %{conn: conn, user: user} do
    {:ok, view, _html} = live(conn, ~p"/users")
    
    # Click edit button
    view
    |> element("#user-#{user.id} button", "Edit")
    |> render_click()
    
    # Should show edit form
    assert has_element?(view, "#edit-user-#{user.id}")
    
    # Update user
    view
    |> form("#edit-user-#{user.id}")
    |> render_submit(%{user: %{name: "Updated Name"}})
    
    # Should show updated name
    assert has_element?(view, "#user-#{user.id}", "Updated Name")
  end
end
```

## Performance and Optimization

### Database Optimization
Write efficient database queries:

```elixir
# Good: Preload associations efficiently
def list_posts_with_authors do
  Post
  |> preload(:author)
  |> Repo.all()
end

# Good: Use specific selects for large datasets
def list_post_summaries do
  Post
  |> select([:id, :title, :inserted_at])
  |> order_by(desc: :inserted_at)
  |> limit(50)
  |> Repo.all()
end

# Good: Use streaming for large result sets
def export_users do
  User
  |> Repo.stream()
  |> Stream.map(&format_user_for_export/1)
end
```

### Concurrency Patterns
Leverage Elixir's concurrency effectively:

```elixir
# Good: Parallel processing with Task.async_stream
def process_users_concurrently(users) do
  users
  |> Task.async_stream(&process_user/1, 
                       max_concurrency: 10,
                       timeout: 30_000)
  |> Enum.map(fn 
    {:ok, result} -> result
    {:exit, reason} -> {:error, reason}
  end)
end

# Good: Fan-out/fan-in pattern
def gather_user_data(user_id) do
  tasks = [
    Task.async(fn -> fetch_user_profile(user_id) end),
    Task.async(fn -> fetch_user_posts(user_id) end),
    Task.async(fn -> fetch_user_settings(user_id) end)
  ]
  
  [profile, posts, settings] = Task.await_many(tasks, 10_000)
  
  %{profile: profile, posts: posts, settings: settings}
end
```

## Documentation and Typespecs

### Module Documentation
Write comprehensive module documentation:

```elixir
defmodule MyApp.Users do
  @moduledoc """
  Context module for user management operations.
  
  This module provides functions for creating, updating, querying, and managing
  users within the application. It handles user validation, authentication
  preparation, and maintains data consistency.
  
  ## Examples
  
      iex> Users.create_user(%{email: "test@example.com", name: "Test User"})
      {:ok, %User{email: "test@example.com", name: "Test User"}}
      
      iex> Users.list_users(%{role: :admin})
      [%User{role: :admin}, ...]
  """
  
  @doc """
  Creates a new user with the given attributes.
  
  ## Parameters
  
    * `attrs` - Map of user attributes including:
      * `:email` (required) - Valid email address
      * `:name` (required) - User's display name
      * `:role` (optional) - User role, defaults to `:user`
  
  ## Returns
  
    * `{:ok, %User{}}` - Successfully created user
    * `{:error, %Ecto.Changeset{}}` - Validation errors
  
  ## Examples
  
      iex> create_user(%{email: "valid@example.com", name: "Valid User"})
      {:ok, %User{}}
      
      iex> create_user(%{email: "invalid", name: ""})
      {:error, %Ecto.Changeset{}}
  """
  @spec create_user(map()) :: {:ok, User.t()} | {:error, Ecto.Changeset.t()}
  def create_user(attrs \\ %{}) do
    # Implementation...
  end
end
```

Remember: **Write Elixir code that embraces the platform's strengths: concurrency, fault tolerance, and functional programming principles. Always consider the developer who will maintain this code.**