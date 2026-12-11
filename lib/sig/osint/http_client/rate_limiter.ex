defmodule Sig.OSINT.HTTPClient.RateLimiter do
  @moduledoc """
  Rate limiter for HTTP requests to prevent overwhelming external services.

  Implements a token bucket algorithm with per-domain rate limiting.

  ## Features

  * Per-domain rate limiting
  * Token bucket algorithm
  * Configurable request rates
  * Automatic rate limit detection and backoff
  * Monitoring and metrics

  ## Configuration

      config :sig, Sig.OSINT.HTTPClient.RateLimiter,
        default_rate: 10,  # requests per second
        burst_size: 50,    # maximum burst requests
        cleanup_interval: 60_000  # cleanup every minute

  ## Examples

      # Wait for rate limit slot
      RateLimiter.wait_for_slot("ares.gov.cz")

      # Check if request is allowed
      RateLimiter.allow_request?("justice.cz")

  """

  use GenServer
  require Logger

  @default_config %{
    # requests per second
    default_rate: 10,
    # maximum burst requests
    burst_size: 50,
    # milliseconds between refills
    refill_rate: 1000,
    # cleanup every minute
    cleanup_interval: 60_000
  }

  @type domain :: binary()
  @type rate_info :: %{
          tokens: non_neg_integer(),
          last_refill: integer(),
          rate: non_neg_integer(),
          burst_size: non_neg_integer()
        }

  # Public API

  @doc """
  Start the rate limiter GenServer.
  """
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Wait for a request slot for the given domain.

  This function will block until a request slot is available.

  ## Parameters

  * `domain` - Domain name to check rate limit for
  * `opts` - Options including custom rate limits

  ## Examples

      iex> RateLimiter.wait_for_slot("ares.gov.cz")
      :ok

      iex> RateLimiter.wait_for_slot("justice.cz", rate: 5)
      :ok

  """
  @spec wait_for_slot(domain(), keyword()) :: :ok
  def wait_for_slot(domain, opts \\ []) do
    GenServer.call(__MODULE__, {:wait_for_slot, domain, opts}, :infinity)
  end

  @doc """
  Check if a request is allowed for the given domain.

  ## Parameters

  * `domain` - Domain name to check
  * `opts` - Options including custom rate limits

  ## Returns

  * `{:ok, :allowed}` - Request is allowed
  * `{:error, {:rate_limited, delay_ms}}` - Request should be delayed

  ## Examples

      iex> RateLimiter.allow_request?("ares.gov.cz")
      {:ok, :allowed}

      iex> RateLimiter.allow_request?("overloaded.service.gov")
      {:error, {:rate_limited, 1500}}

  """
  @spec allow_request?(domain(), keyword()) ::
          {:ok, :allowed} | {:error, {:rate_limited, non_neg_integer()}}
  def allow_request?(domain, opts \\ []) do
    GenServer.call(__MODULE__, {:allow_request, domain, opts})
  end

  @doc """
  Get rate limit statistics for a domain.

  ## Returns

  * Map with current rate limit status including tokens available,
    request rate, and historical statistics

  ## Examples

      iex> RateLimiter.get_stats("ares.gov.cz")
      %{
        tokens: 45,
        rate: 10,
        burst_size: 50,
        requests_today: 234,
        last_request: ~U[2024-01-10 15:30:45.123Z]
      }

  """
  @spec get_stats(domain()) :: map()
  def get_stats(domain) do
    GenServer.call(__MODULE__, {:get_stats, domain})
  end

  @doc """
  Report a rate limit error from an external service.

  This allows the rate limiter to automatically adjust limits
  based on 429 responses or other rate limit indicators.

  ## Parameters

  * `domain` - Domain that returned rate limit error
  * `retry_after` - Optional retry-after header value in seconds

  ## Examples

      iex> RateLimiter.report_rate_limit("overused.api.gov", 60)
      :ok

  """
  @spec report_rate_limit(domain(), non_neg_integer() | nil) :: :ok
  def report_rate_limit(domain, retry_after \\ nil) do
    GenServer.cast(__MODULE__, {:rate_limit_reported, domain, retry_after})
  end

  # GenServer callbacks

  @impl true
  def init(opts) do
    config = Map.merge(@default_config, Enum.into(opts, %{}))

    # Schedule periodic cleanup
    schedule_cleanup(config.cleanup_interval)

    state = %{
      config: config,
      domains: %{},
      stats: %{}
    }

    Logger.info("Rate limiter started with config: #{inspect(config)}")
    {:ok, state}
  end

  @impl true
  def handle_call({:wait_for_slot, domain, opts}, from, state) do
    case check_and_consume_token(domain, opts, state) do
      {:ok, new_state} ->
        {:reply, :ok, new_state}

      {:error, {:rate_limited, delay_ms}, new_state} ->
        # Schedule a delayed reply
        Process.send_after(self(), {:delayed_reply, from, domain, opts}, delay_ms)
        {:noreply, new_state}
    end
  end

  @impl true
  def handle_call({:allow_request, domain, opts}, _from, state) do
    case check_and_consume_token(domain, opts, state) do
      {:ok, new_state} ->
        {:reply, {:ok, :allowed}, new_state}

      {:error, {:rate_limited, delay_ms}, new_state} ->
        {:reply, {:error, {:rate_limited, delay_ms}}, new_state}
    end
  end

  @impl true
  def handle_call({:get_stats, domain}, _from, state) do
    domain_info = Map.get(state.domains, domain, get_default_domain_info(state.config))
    domain_stats = Map.get(state.stats, domain, %{})

    stats = Map.merge(domain_info, domain_stats)
    {:reply, stats, state}
  end

  @impl true
  def handle_cast({:rate_limit_reported, domain, retry_after}, state) do
    Logger.warning(
      "Rate limit reported for domain: #{domain}, retry_after: #{inspect(retry_after)}"
    )

    # Reduce rate for this domain temporarily
    new_state = adjust_domain_rate(domain, retry_after, state)
    {:noreply, new_state}
  end

  @impl true
  def handle_info({:delayed_reply, from, domain, opts}, state) do
    case check_and_consume_token(domain, opts, state) do
      {:ok, new_state} ->
        GenServer.reply(from, :ok)
        {:noreply, new_state}

      {:error, {:rate_limited, delay_ms}, new_state} ->
        # Still rate limited, schedule another retry
        Process.send_after(self(), {:delayed_reply, from, domain, opts}, delay_ms)
        {:noreply, new_state}
    end
  end

  @impl true
  def handle_info(:cleanup, state) do
    new_state = cleanup_old_domains(state)
    schedule_cleanup(state.config.cleanup_interval)
    {:noreply, new_state}
  end

  # Private functions

  defp check_and_consume_token(domain, opts, state) do
    domain_info = get_domain_info(domain, opts, state)
    now = System.monotonic_time(:millisecond)

    # Refill tokens based on time elapsed
    refilled_info = refill_tokens(domain_info, now)

    if refilled_info.tokens > 0 do
      # Consume token and update state
      new_info = %{refilled_info | tokens: refilled_info.tokens - 1}
      new_domains = Map.put(state.domains, domain, new_info)
      new_stats = update_stats(state.stats, domain, now)

      new_state = %{state | domains: new_domains, stats: new_stats}
      {:ok, new_state}
    else
      # Calculate delay until next token is available
      delay_ms = calculate_delay(refilled_info)
      new_domains = Map.put(state.domains, domain, refilled_info)
      new_state = %{state | domains: new_domains}

      {:error, {:rate_limited, delay_ms}, new_state}
    end
  end

  defp get_domain_info(domain, opts, state) do
    custom_rate = Keyword.get(opts, :rate)
    custom_burst = Keyword.get(opts, :burst_size)

    case Map.get(state.domains, domain) do
      nil ->
        get_default_domain_info(state.config, custom_rate, custom_burst)

      existing_info when not is_nil(custom_rate) or not is_nil(custom_burst) ->
        # Update with custom values if provided
        existing_info
        |> Map.put(:rate, custom_rate || existing_info.rate)
        |> Map.put(:burst_size, custom_burst || existing_info.burst_size)

      existing_info ->
        existing_info
    end
  end

  defp get_default_domain_info(config, custom_rate \\ nil, custom_burst \\ nil) do
    now = System.monotonic_time(:millisecond)
    rate = custom_rate || config.default_rate
    burst_size = custom_burst || config.burst_size

    %{
      tokens: burst_size,
      last_refill: now,
      rate: rate,
      burst_size: burst_size,
      # For temporary rate adjustments
      adjusted_rate: nil,
      adjustment_until: nil
    }
  end

  defp refill_tokens(domain_info, now) do
    time_elapsed = now - domain_info.last_refill

    # Check if we need to restore normal rate after temporary adjustment
    current_rate =
      if domain_info.adjustment_until && now > domain_info.adjustment_until do
        # Restore normal rate
        domain_info.rate
      else
        domain_info.adjusted_rate || domain_info.rate
      end

    # Refill every second
    if time_elapsed >= 1000 do
      # Calculate tokens to add based on rate
      seconds_elapsed = div(time_elapsed, 1000)
      tokens_to_add = seconds_elapsed * current_rate

      new_tokens = min(domain_info.tokens + tokens_to_add, domain_info.burst_size)

      %{
        domain_info
        | tokens: new_tokens,
          last_refill: now,
          adjusted_rate:
            if(now > (domain_info.adjustment_until || 0),
              do: nil,
              else: domain_info.adjusted_rate
            ),
          adjustment_until:
            if(now > (domain_info.adjustment_until || 0),
              do: nil,
              else: domain_info.adjustment_until
            )
      }
    else
      domain_info
    end
  end

  defp calculate_delay(domain_info) do
    # Calculate milliseconds until next token refill
    current_rate = domain_info.adjusted_rate || domain_info.rate

    max(
      1000 - (System.monotonic_time(:millisecond) - domain_info.last_refill),
      trunc(1000 / current_rate)
    )
  end

  defp update_stats(stats, domain, now) do
    domain_stats =
      Map.get(stats, domain, %{
        requests_today: 0,
        total_requests: 0,
        first_request: now,
        last_request: now
      })

    # Reset daily counter if it's a new day
    last_request_date =
      DateTime.from_unix!(domain_stats.last_request, :millisecond) |> DateTime.to_date()

    current_date = DateTime.from_unix!(now, :millisecond) |> DateTime.to_date()

    requests_today =
      if current_date != last_request_date do
        # New day, reset counter
        1
      else
        domain_stats.requests_today + 1
      end

    new_stats = %{
      domain_stats
      | requests_today: requests_today,
        total_requests: domain_stats.total_requests + 1,
        last_request: now
    }

    Map.put(stats, domain, new_stats)
  end

  defp adjust_domain_rate(domain, retry_after, state) do
    domain_info = get_domain_info(domain, [], state)

    # Reduce rate by 50% or use retry_after if provided
    # Convert to milliseconds
    adjustment_duration = (retry_after || 60) * 1000
    adjusted_rate = max(1, div(domain_info.rate, 2))
    adjustment_until = System.monotonic_time(:millisecond) + adjustment_duration

    new_info = %{domain_info | adjusted_rate: adjusted_rate, adjustment_until: adjustment_until}

    new_domains = Map.put(state.domains, domain, new_info)
    %{state | domains: new_domains}
  end

  defp cleanup_old_domains(state) do
    now = System.monotonic_time(:millisecond)
    # 24 hours ago
    cutoff = now - 24 * 60 * 60 * 1000

    # Remove domains that haven't been used in 24 hours
    active_domains =
      state.domains
      |> Enum.filter(fn {_domain, info} ->
        info.last_refill > cutoff
      end)
      |> Enum.into(%{})

    active_stats =
      state.stats
      |> Enum.filter(fn {_domain, stats} ->
        stats.last_request > cutoff
      end)
      |> Enum.into(%{})

    removed_count = map_size(state.domains) - map_size(active_domains)

    if removed_count > 0 do
      Logger.info("Cleaned up #{removed_count} inactive domains from rate limiter")
    end

    %{state | domains: active_domains, stats: active_stats}
  end

  defp schedule_cleanup(interval) do
    Process.send_after(self(), :cleanup, interval)
  end
end
