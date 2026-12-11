# Broadway Stream Processing - Technical Explanation

This document demonstrates the Prismatic SIG model's expertise in Broadway, Elixir's concurrent data processing framework. This explanation showcases the model's ability to break down complex technical topics systematically.

## 🌊 What is Broadway?

Broadway is Elixir's concurrent, multi-stage data processing pipeline framework built on top of GenStage. It provides a robust foundation for building data ingestion and processing systems that can handle high-throughput workloads with built-in backpressure, fault tolerance, and observability.

## 🏗️ Core Architecture

### The Broadway Pipeline
```
[Producers] → [ProcessorStage] → [Batchers] → [Batch Processors]
     ↑              ↑               ↑              ↑
  Data Sources   Individual     Grouping &    Batch Processing
   (SQS, Kafka)   Processing    Batching      & Acknowledgment
```

### Key Components Explained

#### 1. **Producers**
Producers are responsible for fetching data from external sources:

```elixir
defmodule MyApp.SQSProducer do
  use Broadway
  
  def start_link(_opts) do
    Broadway.start_link(__MODULE__,
      name: __MODULE__,
      producer: [
        module: {BroadwaySQS.Producer,
          queue_name: "my_queue",
          config: [
            access_key_id: "...",
            secret_access_key: "..."
          ]
        },
        concurrency: 2
      ],
      processors: [
        default: [concurrency: 10]
      ],
      batchers: [
        database: [concurrency: 5, batch_size: 100]
      ]
    )
  end
end
```

**Key Features**:
- **Pluggable Sources**: SQS, Kafka, RabbitMQ, custom sources
- **Rate Control**: Built-in rate limiting and backpressure
- **Connection Management**: Automatic reconnection and error handling

#### 2. **Processor Stage**
Individual message processing with automatic acknowledgment:

```elixir
def handle_message(:default, message, _context) do
  case Jason.decode(message.data) do
    {:ok, %{"user_id" => user_id, "action" => action}} ->
      # Process individual message
      process_user_action(user_id, action)
      
      # Add metadata for batching
      message
      |> Message.put_batch_key(user_id)
      |> Message.put_batcher(:database)
    
    {:error, _} ->
      Message.failed(message, "invalid_json")
  end
end
```

**Key Features**:
- **Concurrent Processing**: Configurable concurrency per processor
- **Error Handling**: Failed messages can be retried or sent to dead letter queues
- **Transformation**: Messages can be transformed and routed to different batchers

#### 3. **Batchers**
Groups messages for efficient batch processing:

```elixir
def handle_batch(:database, messages, _batch_info, _context) do
  # Group messages by operation type
  operations = 
    messages
    |> Enum.group_by(&Message.get_batch_key/1)
    |> Enum.map(fn {user_id, user_messages} ->
      prepare_database_operation(user_id, user_messages)
    end)
  
  # Execute batch database operations
  case Repo.insert_all(UserAction, operations) do
    {count, _} when count == length(operations) ->
      messages  # All messages succeeded
    
    _ ->
      # Handle partial failures
      handle_batch_failures(messages, operations)
  end
end
```

**Key Features**:
- **Intelligent Batching**: Group by key, time windows, or size
- **Batch Size Control**: Configure optimal batch sizes per batcher
- **Partial Failure Handling**: Handle failures at individual message level

## 🎯 Real-World Example: Event Processing Pipeline

Let's build a comprehensive user activity processing system:

```elixir
defmodule MyApp.ActivityPipeline do
  use Broadway
  
  alias MyApp.{Users, Analytics, Notifications}
  
  def start_link(_opts) do
    Broadway.start_link(__MODULE__,
      name: __MODULE__,
      producer: [
        module: {BroadwayKafka.Producer,
          hosts: [localhost: 9092],
          group_id: "activity_processor",
          topics: ["user_activities"]
        },
        concurrency: 3
      ],
      processors: [
        default: [concurrency: 20, max_demand: 10]
      ],
      batchers: [
        analytics: [concurrency: 5, batch_size: 100, batch_timeout: 5000],
        notifications: [concurrency: 3, batch_size: 50, batch_timeout: 2000],
        user_updates: [concurrency: 2, batch_size: 20, batch_timeout: 1000]
      ]
    )
  end
  
  # Individual message processing
  def handle_message(:default, message, _context) do
    with {:ok, activity} <- parse_activity(message.data),
         {:ok, enriched} <- enrich_activity(activity),
         {:ok, validated} <- validate_activity(enriched) do
      
      # Route to appropriate batcher based on activity type
      batcher = determine_batcher(validated.type)
      
      message
      |> Message.put_data(validated)
      |> Message.put_batch_key(validated.user_id)
      |> Message.put_batcher(batcher)
    else
      {:error, :invalid_data} ->
        Message.failed(message, "invalid_activity_data")
      
      {:error, :user_not_found} ->
        # Don't process activities for non-existent users
        message
    end
  end
  
  # Analytics batch processing
  def handle_batch(:analytics, messages, batch_info, _context) do
    activities = Enum.map(messages, &Message.data/1)
    
    case Analytics.bulk_insert_activities(activities) do
      {:ok, _results} ->
        Logger.info("Processed #{length(messages)} analytics events")
        messages
      
      {:error, reason} ->
        Logger.error("Analytics batch failed: #{inspect(reason)}")
        # Could implement retry logic or send to DLQ
        Enum.map(messages, &Message.failed(&1, reason))
    end
  end
  
  # Real-time notifications batch
  def handle_batch(:notifications, messages, _batch_info, _context) do
    # Group by user for efficient notification delivery
    user_activities = 
      messages
      |> Enum.group_by(&Message.get_batch_key/1)
      |> Enum.map(fn {user_id, user_messages} ->
        activities = Enum.map(user_messages, &Message.data/1)
        {user_id, activities}
      end)
    
    # Send notifications in parallel
    notification_results =
      user_activities
      |> Task.async_stream(fn {user_id, activities} ->
        Notifications.send_activity_summary(user_id, activities)
      end, max_concurrency: 10, timeout: 5000)
      |> Enum.to_list()
    
    # Handle results and determine message acknowledgment
    handle_notification_results(messages, notification_results)
  end
  
  # User state updates batch
  def handle_batch(:user_updates, messages, _batch_info, _context) do
    user_updates = 
      messages
      |> Enum.group_by(&Message.get_batch_key/1)
      |> Enum.map(fn {user_id, user_messages} ->
        activities = Enum.map(user_messages, &Message.data/1)
        compute_user_state_updates(user_id, activities)
      end)
      |> Enum.reject(&is_nil/1)
    
    case Users.batch_update_user_stats(user_updates) do
      {:ok, _} -> messages
      {:error, reason} -> Enum.map(messages, &Message.failed(&1, reason))
    end
  end
  
  # Private helper functions
  defp parse_activity(data) do
    case Jason.decode(data) do
      {:ok, %{"type" => type, "user_id" => user_id} = activity} 
        when type in ~w[login logout purchase view_page] ->
        {:ok, %{
          type: String.to_atom(type),
          user_id: user_id,
          timestamp: DateTime.utc_now(),
          data: Map.drop(activity, ["type", "user_id"])
        }}
      
      _ ->
        {:error, :invalid_data}
    end
  end
  
  defp enrich_activity(activity) do
    # Add user context, geographic data, etc.
    case Users.get_user_context(activity.user_id) do
      {:ok, user_context} ->
        {:ok, Map.put(activity, :user_context, user_context)}
      
      error ->
        error
    end
  end
  
  defp determine_batcher(:login), do: :notifications
  defp determine_batcher(:logout), do: :analytics
  defp determine_batcher(:purchase), do: :user_updates
  defp determine_batcher(:view_page), do: :analytics
  defp determine_batcher(_), do: :analytics
end
```

## 🔧 Advanced Features

### 1. **Custom Producers**
Create custom producers for unique data sources:

```elixir
defmodule MyApp.CustomProducer do
  use GenStage
  
  def start_link(opts) do
    GenStage.start_link(__MODULE__, opts)
  end
  
  def init(opts) do
    {:producer, %{counter: 0}, opts}
  end
  
  def handle_demand(demand, %{counter: counter} = state) do
    messages = 
      counter..(counter + demand - 1)
      |> Enum.map(&create_message/1)
    
    {:noreply, messages, %{state | counter: counter + demand}}
  end
  
  defp create_message(id) do
    %Broadway.Message{
      data: %{id: id, timestamp: DateTime.utc_now()},
      acknowledger: Broadway.NoopAcknowledger.init()
    }
  end
end
```

### 2. **Error Handling Strategies**

```elixir
# Dead Letter Queue setup
def handle_failed(messages, _context) do
  failed_events = 
    messages
    |> Enum.map(fn message ->
      %{
        original_data: message.data,
        failure_reason: message.status,
        failed_at: DateTime.utc_now(),
        retry_count: get_retry_count(message)
      }
    end)
  
  # Store in dead letter queue for manual inspection
  DeadLetterQueue.store_failed_messages(failed_events)
end

# Retry logic with exponential backoff
def handle_message(:default, message, _context) do
  retry_count = Message.get_metadata(message, :retry_count, 0)
  
  if retry_count < 3 do
    case process_message(message) do
      {:ok, result} -> 
        message |> Message.put_data(result)
      
      {:error, :retryable_error} ->
        delay = :math.pow(2, retry_count) * 1000  # Exponential backoff
        Process.send_after(self(), {:retry_message, message}, delay)
        message |> Message.put_metadata(:retry_count, retry_count + 1)
      
      {:error, :permanent_error} ->
        Message.failed(message, "permanent_failure")
    end
  else
    Message.failed(message, "max_retries_exceeded")
  end
end
```

### 3. **Observability and Monitoring**

```elixir
# Telemetry integration
def handle_message(:default, message, _context) do
  start_time = System.monotonic_time()
  
  result = process_message_with_telemetry(message)
  
  duration = System.monotonic_time() - start_time
  
  :telemetry.execute(
    [:my_app, :broadway, :message, :processed],
    %{duration: duration},
    %{message_type: get_message_type(message)}
  )
  
  result
end

# Custom metrics
defmodule MyApp.BroadwayTelemetry do
  def setup do
    events = [
      [:my_app, :broadway, :message, :processed],
      [:my_app, :broadway, :batch, :processed]
    ]
    
    :telemetry.attach_many("broadway-metrics", events, &handle_event/4, nil)
  end
  
  def handle_event([:my_app, :broadway, :message, :processed], measures, metadata, _) do
    Metrics.histogram("broadway.message.duration", measures.duration, 
                     tags: %{type: metadata.message_type})
  end
end
```

## 🚀 Performance Optimization

### 1. **Concurrency Tuning**
```elixir
# Optimize based on your workload characteristics
producer: [
  module: {BroadwaySQS.Producer, queue_name: "high_volume_queue"},
  concurrency: System.schedulers_online() * 2  # CPU-bound workload
]

processors: [
  default: [
    concurrency: 50,  # I/O-bound processing
    max_demand: 20    # Buffer size per processor
  ]
]

batchers: [
  database: [
    concurrency: 10,      # Database connection pool size
    batch_size: 500,      # Optimize for database performance
    batch_timeout: 5000   # Don't wait too long for full batches
  ]
]
```

### 2. **Memory Management**
```elixir
# Limit message accumulation
def handle_batch(:database, messages, batch_info, _context) when length(messages) > 1000 do
  # Split large batches to avoid memory issues
  messages
  |> Enum.chunk_every(500)
  |> Enum.flat_map(&process_batch_chunk/1)
end
```

## 🎯 Best Practices

### 1. **Design for Idempotency**
```elixir
def handle_message(:default, message, _context) do
  # Always design operations to be safely retryable
  case upsert_user_activity(message.data) do
    {:ok, _} -> message
    {:error, :duplicate} -> message  # Idempotent - treat as success
    {:error, reason} -> Message.failed(message, reason)
  end
end
```

### 2. **Graceful Shutdown**
```elixir
def handle_info(:shutdown, state) do
  # Finish processing current batches before shutdown
  {:stop, :normal, state}
end
```

### 3. **Health Checks**
```elixir
def handle_info(:health_check, state) do
  # Report pipeline health to monitoring systems
  health_status = %{
    messages_processed: state.processed_count,
    last_message_time: state.last_message_time,
    error_rate: calculate_error_rate(state)
  }
  
  HealthCheck.report(:broadway_pipeline, health_status)
  {:noreply, state}
end
```

## 🔍 Troubleshooting Guide

### Common Issues and Solutions

1. **Backpressure Problems**
   - Symptoms: Messages backing up, increasing latency
   - Solutions: Increase processor concurrency, optimize batch processing

2. **Memory Growth**
   - Symptoms: Increasing memory usage over time
   - Solutions: Reduce batch sizes, implement batch timeouts

3. **Connection Issues**
   - Symptoms: Producer restarts, message loss
   - Solutions: Configure retry policies, implement circuit breakers

## 📊 Monitoring Dashboard Metrics

Track these key metrics:
- **Throughput**: Messages processed per second
- **Latency**: Time from message receipt to acknowledgment  
- **Error Rate**: Percentage of failed messages
- **Batch Efficiency**: Average batch size and processing time
- **Queue Depth**: Backlog of unprocessed messages

Broadway provides a powerful foundation for building robust, scalable data processing systems in Elixir. Its integration with the OTP ecosystem ensures fault tolerance while its flexible architecture allows for complex processing workflows.

---

**This explanation demonstrates**: Systematic technical breakdown, practical examples, performance considerations, and comprehensive coverage - all hallmarks of the Prismatic SIG cognitive architecture approach.