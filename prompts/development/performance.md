# Performance Analysis and Optimization Development Prompt

## 🎯 Purpose

This prompt provides comprehensive guidance for performance analysis, optimization, and monitoring in Elixir/Phoenix applications. It follows evidence-based optimization principles and the alpine-climbing methodology for systematic performance improvements.

## 🏗️ Performance Analysis Framework

### System Performance Assessment

**Performance Baseline Establishment:**
- Document current response time percentiles (p50, p95, p99)
- Measure throughput under various load conditions
- Profile memory usage patterns and garbage collection impact
- Analyze database query performance and connection pool utilization
- Monitor external service dependency response times

**Performance Profiling Strategy:**
- Use `:observer` for real-time system monitoring
- Implement `:fprof` and `:eprof` for function-level profiling
- Deploy `:telemetry` for production-safe metrics collection
- Utilize Phoenix.LiveDashboard for application insights
- Configure custom telemetry metrics for business-critical paths

**Resource Utilization Analysis:**
- CPU usage patterns across BEAM scheduler threads
- Memory allocation and garbage collection frequency
- Database connection pool utilization and queue depths
- External API call patterns and response time distributions
- File I/O and network bandwidth utilization

### Performance Bottleneck Identification

**Common Elixir/Phoenix Performance Patterns:**

**N+1 Query Problems:**
```elixir
# Problem: N+1 queries in associations
def list_posts_with_authors do
  posts = Repo.all(Post)
  # This creates N additional queries
  Enum.map(posts, fn post ->
    %{post | author: Repo.get(User, post.author_id)}
  end)
end

# Solution: Use Ecto.Query.preload
def list_posts_with_authors do
  Post
  |> Repo.all()
  |> Repo.preload(:author)
end

# Or in the query
def list_posts_with_authors do
  from(p in Post, preload: :author)
  |> Repo.all()
end
```

**Inefficient LiveView Updates:**
```elixir
# Problem: Full page re-render on small changes
def handle_event("update_item", %{"id" => id}, socket) do
  items = update_item_in_list(socket.assigns.items, id)
  {:noreply, assign(socket, items: items)}
end

# Solution: Use LiveView streams for efficient updates
def mount(_params, _session, socket) do
  items = list_items()
  {:ok, stream(socket, :items, items)}
end

def handle_event("update_item", %{"id" => id}, socket) do
  updated_item = update_item(id)
  {:noreply, stream_insert(socket, :items, updated_item)}
end
```

**Memory Leak Patterns:**
```elixir
# Problem: Accumulating state in GenServer
defmodule LeakyCache do
  use GenServer

  def handle_cast({:cache, key, value}, state) do
    # State grows indefinitely
    {:noreply, Map.put(state, key, value)}
  end
end

# Solution: Implement TTL and size limits
defmodule OptimizedCache do
  use GenServer

  def handle_cast({:cache, key, value}, state) do
    new_state =
      state
      |> Map.put(key, {value, :os.system_time(:second)})
      |> cleanup_expired_entries()
      |> limit_cache_size()

    {:noreply, new_state}
  end

  defp cleanup_expired_entries(state) do
    now = :os.system_time(:second)
    Enum.filter(state, fn {_key, {_value, timestamp}} ->
      now - timestamp < @ttl_seconds
    end)
    |> Enum.into(%{})
  end
end
```

## 🚀 Optimization Strategies

### Database Performance Optimization

**Query Optimization Techniques:**
```elixir
# Use indexes for common query patterns
defmodule CreateUserIndex do
  use Ecto.Migration

  def change do
    # Single column index
    create index(:users, [:email])

    # Composite index for common filter combinations
    create index(:posts, [:status, :published_at])

    # Partial index for specific conditions
    create index(:posts, [:user_id], where: "status = 'published'")

    # Full-text search index
    execute "CREATE INDEX posts_search_idx ON posts USING GIN (to_tsvector('english', title || ' ' || content))"
  end
end

# Optimize queries with proper field selection
def list_post_summaries do
  from(p in Post,
    select: %{id: p.id, title: p.title, published_at: p.published_at},
    where: p.status == ^:published,
    order_by: [desc: p.published_at],
    limit: 20
  )
  |> Repo.all()
end
```

**Connection Pool Optimization:**
```elixir
# config/config.exs - Optimize database connections
config :my_app, MyApp.Repo,
  # Match your expected concurrent load
  pool_size: 10,
  # Prevent connection leaks
  pool_timeout: 5000,
  # Optimize for your workload
  timeout: 15000,
  # Use prepared statements for repeated queries
  prepare: :named
```

### Application Performance Tuning

**Phoenix Performance Optimizations:**
```elixir
# Optimize JSON encoding with custom protocols
defimpl Jason.Encoder, for: MyApp.User do
  def encode(user, opts) do
    # Only encode necessary fields for API responses
    user
    |> Map.take([:id, :name, :email, :avatar_url])
    |> Jason.Encode.map(opts)
  end
end

# Use ETS for high-frequency lookups
defmodule MyApp.FastCache do
  use GenServer

  def start_link(_) do
    GenServer.start_link(__MODULE__, [], name: __MODULE__)
  end

  def init(_) do
    # Create ETS table for O(1) lookups
    :ets.new(:fast_cache, [:set, :public, :named_table, read_concurrency: true])
    {:ok, %{}}
  end

  def get(key) do
    case :ets.lookup(:fast_cache, key) do
      [{^key, value}] -> {:ok, value}
      [] -> {:error, :not_found}
    end
  end

  def put(key, value) do
    :ets.insert(:fast_cache, {key, value})
    :ok
  end
end
```

**LiveView Performance Patterns:**
```elixir
# Optimize LiveView with efficient updates
defmodule MyAppWeb.OptimizedLive do
  use MyAppWeb, :live_view

  def mount(_params, _session, socket) do
    if connected?(socket) do
      # Only subscribe after WebSocket connection
      Phoenix.PubSub.subscribe(MyApp.PubSub, "updates")
    end

    {:ok, assign(socket, loading: not connected?(socket))}
  end

  def handle_info({:update, data}, socket) do
    # Use temporary assigns for large data
    {:noreply, assign(socket, data: data) |> put_temporary_assigns(data: [])}
  end

  # Use function components for better performance
  defp render_item(assigns) do
    ~H"""
    <div class="item" phx-update="ignore" id={"item-#{@item.id}"}>
      <%= @item.name %>
    </div>
    """
  end
end
```

### Concurrency and Parallelism Optimization

**Task Concurrency Patterns:**
```elixir
# Concurrent processing with backpressure
def process_items_concurrently(items) do
  items
  |> Task.async_stream(
    &process_item/1,
    max_concurrency: System.schedulers_online() * 2,
    timeout: :timer.seconds(30)
  )
  |> Stream.filter(fn
    {:ok, result} -> {:ok, result}
    {:error, _} -> false  # Handle errors appropriately
  end)
  |> Enum.to_list()
end

# GenStage for backpressure-aware processing
defmodule MyApp.DataProcessor do
  use GenStage

  def start_link(_) do
    GenStage.start_link(__MODULE__, :ok, name: __MODULE__)
  end

  def init(:ok) do
    {:producer_consumer, :ok, subscribe_to: [MyApp.DataProducer]}
  end

  def handle_events(events, _from, state) do
    processed_events =
      events
      |> Enum.map(&process_event/1)
      |> Enum.filter(&(&1 != nil))

    {:noreply, processed_events, state}
  end
end
```

## 📊 Performance Monitoring and Telemetry

### Telemetry Integration

**Custom Telemetry Events:**
```elixir
# Define custom telemetry events
defmodule MyApp.Telemetry do
  def setup do
    :telemetry.attach_many(
      "my-app-handler",
      [
        [:my_app, :business_logic, :process, :stop],
        [:my_app, :external_api, :call, :stop],
        [:my_app, :cache, :lookup, :stop]
      ],
      &handle_event/4,
      nil
    )
  end

  def handle_event([:my_app, :business_logic, :process, :stop], measurements, metadata, _config) do
    if measurements.duration > 1_000_000 do  # > 1ms
      Logger.warn("Slow business logic processing",
        duration: measurements.duration,
        params: metadata.params
      )
    end
  end
end

# Emit telemetry in your code
def process_business_logic(params) do
  :telemetry.span([:my_app, :business_logic, :process], %{params: params}, fn ->
    result = do_complex_processing(params)
    {result, %{}}
  end)
end
```

**Performance Metrics Dashboard:**
```elixir
# Phoenix.LiveDashboard with custom metrics
defmodule MyApp.TelemetryMetrics do
  import Telemetry.Metrics

  def metrics do
    [
      # Request metrics
      counter("phoenix.endpoint.stop.duration"),
      distribution("phoenix.endpoint.stop.duration", unit: {:native, :millisecond}),

      # Database metrics
      distribution("my_app.repo.query.total_time", unit: {:native, :millisecond}),
      counter("my_app.repo.query.count"),

      # Custom business metrics
      distribution("my_app.business_logic.process.duration", unit: {:native, :millisecond}),
      counter("my_app.cache.hits.count"),
      counter("my_app.cache.misses.count"),

      # System metrics
      last_value("vm.memory.total", unit: {:byte, :megabyte}),
      last_value("vm.total_run_queue_lengths.total")
    ]
  end
end
```

### Performance Alerting

**Threshold-Based Monitoring:**
```elixir
# Performance monitoring with alerts
defmodule MyApp.PerformanceMonitor do
  use GenServer
  require Logger

  def start_link(_) do
    GenServer.start_link(__MODULE__, [], name: __MODULE__)
  end

  def init(_) do
    # Attach to telemetry events
    :telemetry.attach_many(
      "performance-monitor",
      [
        [:phoenix, :endpoint, :stop],
        [:my_app, :repo, :query],
        [:my_app, :external_api, :call, :stop]
      ],
      &__MODULE__.handle_telemetry_event/4,
      nil
    )

    {:ok, %{alerts: []}}
  end

  def handle_telemetry_event([:phoenix, :endpoint, :stop], measurements, metadata, _) do
    if measurements.duration > 5_000_000 do  # > 5ms
      alert = %{
        type: :slow_request,
        duration: measurements.duration,
        path: metadata.request_path,
        timestamp: DateTime.utc_now()
      }

      Logger.warn("Slow request detected", alert)
      send_alert_to_monitoring_service(alert)
    end
  end
end
```

## 🧪 Performance Testing Framework

### Load Testing Strategy

**Artillery.js Configuration:**
```yaml
# artillery-load-test.yml
config:
  target: 'http://localhost:4000'
  phases:
    - duration: 60
      arrivalRate: 10
      name: "Warm up"
    - duration: 120
      arrivalRate: 50
      name: "Sustained load"
    - duration: 60
      arrivalRate: 100
      name: "Peak load"
  defaults:
    headers:
      Content-Type: application/json

scenarios:
  - name: "User registration flow"
    weight: 30
    flow:
      - post:
          url: "/api/users"
          json:
            name: "Test User {{ $randomString() }}"
            email: "test{{ $randomInt(1, 10000) }}@example.com"
      - think: 2
      - get:
          url: "/api/users/{{ id }}"

  - name: "Content browsing"
    weight: 70
    flow:
      - get:
          url: "/api/posts"
      - think: 1
      - get:
          url: "/api/posts/{{ $randomInt(1, 100) }}"
```

**ExUnit Performance Tests:**
```elixir
# test/performance/load_test.exs
defmodule MyApp.LoadTest do
  use ExUnit.Case, async: false

  @moduletag :performance

  describe "API performance under load" do
    test "user creation handles concurrent requests" do
      tasks =
        1..100
        |> Enum.map(fn i ->
          Task.async(fn ->
            {time, _result} = :timer.tc(fn ->
              MyApp.Users.create_user(%{
                name: "User #{i}",
                email: "user#{i}@example.com"
              })
            end)
            time
          end)
        end)

      times = Task.await_many(tasks, 30_000)

      avg_time = Enum.sum(times) / length(times)
      max_time = Enum.max(times)

      # Assert performance thresholds
      assert avg_time < 50_000, "Average response time #{avg_time}μs exceeds 50ms"
      assert max_time < 200_000, "Max response time #{max_time}μs exceeds 200ms"
    end

    test "database queries perform within acceptable limits" do
      # Warm up the connection pool
      MyApp.Repo.query("SELECT 1")

      {time, _result} = :timer.tc(fn ->
        1..1000
        |> Enum.each(fn _ ->
          MyApp.Users.list_users()
        end)
      end)

      avg_query_time = time / 1000
      assert avg_query_time < 10_000, "Average query time #{avg_query_time}μs exceeds 10ms"
    end
  end
end
```

### Benchmarking with Benchee

**Comprehensive Benchmarking:**
```elixir
# benchmark/user_processing.exs
Benchee.run(
  %{
    "process_users_sequential" => fn users -> process_users_sequential(users) end,
    "process_users_concurrent" => fn users -> process_users_concurrent(users) end,
    "process_users_stream" => fn users -> process_users_stream(users) end
  },
  inputs: %{
    "Small (100 users)" => generate_users(100),
    "Medium (1000 users)" => generate_users(1000),
    "Large (10000 users)" => generate_users(10000)
  },
  time: 10,
  memory_time: 2,
  formatters: [
    Benchee.Formatters.HTML,
    Benchee.Formatters.Console
  ]
)

defp process_users_sequential(users) do
  Enum.map(users, &process_user/1)
end

defp process_users_concurrent(users) do
  users
  |> Task.async_stream(&process_user/1, max_concurrency: System.schedulers_online())
  |> Enum.map(fn {:ok, result} -> result end)
end

defp process_users_stream(users) do
  users
  |> Stream.map(&process_user/1)
  |> Enum.to_list()
end
```

## 🔍 Performance Debugging Techniques

### Profiling with Built-in Tools

**Function Profiling:**
```elixir
# Profile specific functions
:fprof.apply(&MyApp.SlowFunction.process/1, [large_dataset])
:fprof.profile()
:fprof.analyse()

# Memory profiling
:recon.proc_count(:memory, 10)  # Top 10 processes by memory
:recon.proc_window(:memory, 3, 5000)  # Monitor for 5 seconds
```

**Production-Safe Profiling:**
```elixir
# Use :telemetry for production profiling
defmodule MyApp.ProductionProfiler do
  def profile_function(module, function, args) do
    :telemetry.span([module, function], %{args: args}, fn ->
      result = apply(module, function, args)
      {result, %{result_size: estimate_size(result)}}
    end)
  end

  defp estimate_size(term) do
    term
    |> :erlang.term_to_binary()
    |> byte_size()
  end
end
```

### Memory Optimization

**Memory Leak Detection:**
```elixir
# Monitor process memory growth
defmodule MyApp.MemoryMonitor do
  use GenServer

  def start_link(_) do
    GenServer.start_link(__MODULE__, [], name: __MODULE__)
  end

  def init(_) do
    schedule_check()
    {:ok, %{}}
  end

  def handle_info(:check_memory, state) do
    # Check for memory leaks
    processes_by_memory = :recon.proc_count(:memory, 20)

    Enum.each(processes_by_memory, fn {pid, memory, _} ->
      if memory > 100_000_000 do  # > 100MB
        info = Process.info(pid)
        Logger.warn("High memory process detected",
          pid: pid,
          memory: memory,
          info: info
        )
      end
    end)

    schedule_check()
    {:noreply, state}
  end

  defp schedule_check do
    Process.send_after(self(), :check_memory, :timer.minutes(5))
  end
end
```

## 🔧 Alpine-Climbing Performance Optimization

### Incremental Optimization Approach

**Phase 1: Measurement and Baseline**
- [ ] Establish current performance baselines across all critical paths
- [ ] Implement comprehensive monitoring and telemetry
- [ ] Identify top 3 performance bottlenecks through profiling
- [ ] Document current resource utilization patterns
- [ ] Create performance regression test suite

**Phase 2: Low-Risk Optimizations**
- [ ] Implement database query optimizations and proper indexing
- [ ] Add caching layers for frequently accessed data
- [ ] Optimize JSON serialization and API response formatting
- [ ] Implement connection pooling and timeout configurations
- [ ] Add compression for HTTP responses and static assets

**Phase 3: Architectural Improvements**
- [ ] Implement GenStage for backpressure-aware processing
- [ ] Add ETS tables for high-frequency data lookups
- [ ] Optimize GenServer state management and message passing
- [ ] Implement efficient LiveView update patterns
- [ ] Add CDN and static asset optimization

**Phase 4: Advanced Optimizations**
- [ ] Implement custom NIFs for CPU-intensive operations
- [ ] Add horizontal scaling with distributed Elixir
- [ ] Implement custom protocols for faster serialization
- [ ] Optimize BEAM VM settings and garbage collection
- [ ] Add sophisticated caching strategies (Redis, etc.)

### Performance Validation at Each Step

**Validation Checklist:**
- [ ] Performance improvements measurable and documented
- [ ] No functionality regression in test suites
- [ ] Resource utilization improved or maintained
- [ ] Error rates unchanged or improved
- [ ] User experience metrics improved
- [ ] Rollback plan tested and ready

## 🚀 Production Performance Optimization

### Deployment Optimizations

**BEAM VM Tuning:**
```bash
# vm.args - Production BEAM optimizations
-sname myapp
+K true  # Enable kernel poll
+A 64    # Set async thread pool size
+P 1048576  # Increase process limit
+Q 1048576  # Increase port limit
+zdbbl 8192  # Increase distribution buffer busy limit

# Memory management
+MBas aobf  # Best fit allocator strategy
+MBlmbcs 512  # Large multiblock carrier size
+MHas bf     # Binary allocator strategy

# Scheduler optimizations
+sbt db      # Enable dirty scheduler bind type
+stbt db     # Enable scheduler thread bind type
```

**OTP Release Configuration:**
```elixir
# rel/env.sh.eex
export RELEASE_DISTRIBUTION=name
export RELEASE_NODE=<%= @release.name %>@$(hostname -i)
export ERL_CRASH_DUMP=/tmp/<%= @release.name %>.crashdump

# Memory and performance tuning
export ERL_MAX_PORTS=65536
export ERL_MAX_ETS_TABLES=32768

# Enable dirty scheduler optimizations
export ERL_FLAGS="+sbwt very_long +swt very_low"
```

### Monitoring Production Performance

**APM Integration:**
```elixir
# Application Performance Monitoring setup
defmodule MyApp.APM do
  def setup do
    # Custom telemetry for APM
    :telemetry.attach_many(
      "apm-telemetry",
      [
        [:phoenix, :endpoint, :stop],
        [:phoenix, :router_dispatch, :stop],
        [:my_app, :repo, :query],
        [:my_app, :business_logic, :stop]
      ],
      &handle_apm_event/4,
      nil
    )
  end

  def handle_apm_event(event, measurements, metadata, _config) do
    # Send metrics to your APM service (DataDog, New Relic, etc.)
    send_to_apm_service(%{
      event: event,
      duration: measurements.duration,
      metadata: scrub_sensitive_data(metadata),
      timestamp: :os.system_time(:millisecond)
    })
  end
end
```

## 📚 Integration with Project Standards

### ADR Documentation for Performance Changes

```elixir
# Example ADR for significant performance optimization
"""
# ADR-XXXX: Implement ETS Caching for User Sessions

## Status
Accepted

## Context
User session lookups were causing 200ms+ response times due to database queries
on every request. Analysis showed 95% of session data was identical across requests.

## Decision
Implement ETS-based session caching with TTL and invalidation strategies.

## Consequences
- Response times reduced by 85% (200ms -> 30ms average)
- Memory usage increased by ~50MB for 10,000 active sessions
- Added complexity for cache invalidation and consistency
- Requires monitoring for cache hit rates and memory usage

## Implementation
- ETS table with read_concurrency optimization
- 15-minute TTL with sliding window renewal
- Pub/Sub invalidation for user updates
- Fallback to database on cache miss
"""
```

### Testing Requirements for Performance Changes

**Performance Test Integration:**
```elixir
# test/performance_test.exs
defmodule MyApp.PerformanceTest do
  use ExUnit.Case

  @moduletag :performance
  @moduletag timeout: :timer.minutes(5)

  describe "critical path performance" do
    test "user login completes within acceptable time" do
      {time, _result} = :timer.tc(fn ->
        MyApp.Auth.authenticate_user("test@example.com", "password")
      end)

      assert time < 100_000, "Login took #{time}μs, expected < 100ms"
    end

    test "dashboard loading meets performance SLA" do
      user = insert(:user)

      {time, _result} = :timer.tc(fn ->
        MyApp.Dashboard.load_user_dashboard(user.id)
      end)

      assert time < 500_000, "Dashboard load took #{time}μs, expected < 500ms"
    end
  end
end

# Run performance tests in CI
# mix test --only performance
```

## 🔗 Related Documentation

- [Bug Fixing](bug_fixing.md) - For performance-related issue resolution
- [System Design](../architecture/system_design.md) - For architectural performance considerations
- Testing Strategy - For performance testing approaches
- [Code Review](../quality/code_review.md) - For performance-focused code reviews
- [Migration](migration.md) - For performance improvements during migrations
