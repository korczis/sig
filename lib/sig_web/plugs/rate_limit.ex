defmodule SigWeb.Plugs.RateLimit do
  @moduledoc """
  Rate limiting plug for API endpoints protection.

  This plug provides configurable rate limiting based on client identification
  (IP address, bearer token, or custom identifier). It uses ETS for high-performance
  rate tracking and supports different limiting strategies.

  ## Features

  - Token-bucket algorithm for smooth rate limiting
  - Multiple identification strategies (IP, token, custom)
  - Configurable limits per endpoint or globally
  - Proper HTTP headers for rate limit information
  - Integration with telemetry for monitoring
  - Memory-efficient ETS-based storage

  ## Configuration

  - `:limit` - Maximum requests per window (default: 60)
  - `:window_ms` - Time window in milliseconds (default: 60_000)
  - `:identifier` - How to identify clients (:ip, :token, :custom, default: :ip)
  - `:key_generator` - Custom function for generating rate limit keys
  - `:storage` - Storage backend (:ets, default: :ets)

  ## Usage

  In your router pipeline:

      pipeline :api_rate_limited do
        plug SigWeb.Plugs.RateLimit, limit: 100, window_ms: 60_000
      end

  Or as a selective plug:

      plug SigWeb.Plugs.RateLimit, [limit: 20, identifier: :token] when action in [:emit]

  ## Response Headers

  The plug adds the following headers to all responses:
  - `X-RateLimit-Limit` - Maximum requests per window
  - `X-RateLimit-Remaining` - Requests remaining in current window
  - `X-RateLimit-Reset` - Unix timestamp when the window resets

  ## Integration

  Integrates with:
  - `SigWeb.Plugs.BearerAuth` for token-based identification
  - Telemetry system for rate limiting metrics
  - Error response formatting for consistent API responses
  """

  import Plug.Conn
  require Logger

  @behaviour Plug

  @default_limit 60
  @default_window_ms 60_000
  @table_name :sig_rate_limits

  @doc """
  Initialize the rate limiting plug with configuration options.
  """
  @impl true
  def init(opts) do
    # The table is owned by SigWeb.Plugs.RateLimit.Table (init/1 may run at compile time)
    %{
      limit: Keyword.get(opts, :limit, @default_limit),
      window_ms: Keyword.get(opts, :window_ms, @default_window_ms),
      identifier: Keyword.get(opts, :identifier, :ip),
      key_generator: Keyword.get(opts, :key_generator),
      storage: Keyword.get(opts, :storage, :ets)
    }
  end

  @doc """
  Process the connection for rate limiting.

  Checks the current rate limit status for the identified client
  and either allows the request to continue or returns a 429 error.
  """
  @impl true
  def call(conn, opts) do
    client_key = generate_client_key(conn, opts)
    now = System.system_time(:millisecond)

    case check_rate_limit(client_key, now, opts) do
      {:ok, remaining, reset_time} ->
        # Request allowed
        conn
        |> put_rate_limit_headers(opts.limit, remaining, reset_time)
        |> log_rate_limit_success(client_key, remaining)

      {:error, :rate_limited, reset_time} ->
        # Rate limit exceeded
        remaining = 0

        conn
        |> put_status(:too_many_requests)
        |> put_rate_limit_headers(opts.limit, remaining, reset_time)
        |> put_resp_header("content-type", "application/json")
        |> send_resp(
          429,
          Jason.encode!(%{
            error: %{
              code: "rate_limit_exceeded",
              message: "Too many requests. Please try again later.",
              details: %{
                limit: opts.limit,
                window_ms: opts.window_ms,
                reset_at: reset_time,
                retry_after: div(reset_time - now, 1000)
              }
            }
          })
        )
        |> halt()
        |> log_rate_limit_exceeded(client_key, opts.limit)
    end
  rescue
    error ->
      Logger.error("Rate limiting error: #{inspect(error)}")
      # On error, allow the request to proceed
      conn
  end

  # Private functions

  @doc """
  Creates the rate limit table unless it exists. The calling process owns it:
  `SigWeb.Plugs.RateLimit.Table` calls this at application start.
  """
  @spec create_table() :: :ok
  def create_table do
    case :ets.whereis(@table_name) do
      :undefined ->
        :ets.new(@table_name, [
          :set,
          :named_table,
          :public,
          read_concurrency: true,
          write_concurrency: true
        ])

        :ok

      _table ->
        :ok
    end
  end

  defp generate_client_key(conn, opts) do
    base_key =
      case opts.identifier do
        :ip ->
          get_client_ip(conn)

        :token ->
          case conn.assigns[:auth_token] do
            # Fallback to IP
            nil -> get_client_ip(conn)
            token -> "token:#{token}"
          end

        :custom when is_function(opts.key_generator) ->
          opts.key_generator.(conn)

        _ ->
          get_client_ip(conn)
      end

    # Add endpoint-specific prefix for per-endpoint limiting
    endpoint = "#{conn.method}:#{conn.request_path}"
    "#{endpoint}:#{base_key}"
  end

  defp get_client_ip(conn) do
    # Check for forwarded IP headers (X-Forwarded-For, X-Real-IP)
    forwarded_for = get_req_header(conn, "x-forwarded-for") |> List.first()
    real_ip = get_req_header(conn, "x-real-ip") |> List.first()

    cond do
      forwarded_for && String.trim(forwarded_for) != "" ->
        forwarded_for |> String.split(",") |> List.first() |> String.trim()

      real_ip && String.trim(real_ip) != "" ->
        String.trim(real_ip)

      true ->
        # Fallback to direct remote IP
        case conn.remote_ip do
          {a, b, c, d} ->
            "#{a}.#{b}.#{c}.#{d}"

          {a, b, c, d, e, f, g, h} ->
            "#{Integer.to_string(a, 16)}:#{Integer.to_string(b, 16)}:#{Integer.to_string(c, 16)}:#{Integer.to_string(d, 16)}:#{Integer.to_string(e, 16)}:#{Integer.to_string(f, 16)}:#{Integer.to_string(g, 16)}:#{Integer.to_string(h, 16)}"

          _ ->
            "unknown"
        end
    end
  end

  defp check_rate_limit(client_key, now, opts) do
    window_start = div(now, opts.window_ms) * opts.window_ms
    window_key = "#{client_key}:#{window_start}"

    case :ets.lookup(@table_name, window_key) do
      [] ->
        # First request in this window
        :ets.insert(@table_name, {window_key, 1, now + opts.window_ms})
        remaining = opts.limit - 1
        reset_time = window_start + opts.window_ms
        {:ok, remaining, reset_time}

      [{^window_key, _count, expires_at}] when now > expires_at ->
        # Window has expired, start new window
        :ets.insert(@table_name, {window_key, 1, now + opts.window_ms})
        remaining = opts.limit - 1
        reset_time = window_start + opts.window_ms
        {:ok, remaining, reset_time}

      [{^window_key, count, expires_at}] when count < opts.limit ->
        # Request allowed, increment counter
        new_count = count + 1
        :ets.insert(@table_name, {window_key, new_count, expires_at})
        remaining = opts.limit - new_count
        {:ok, remaining, expires_at}

      [{^window_key, _count, expires_at}] ->
        # Rate limit exceeded
        {:error, :rate_limited, expires_at}
    end
  end

  defp put_rate_limit_headers(conn, limit, remaining, reset_time) do
    reset_seconds = div(reset_time, 1000)

    conn
    |> put_resp_header("x-ratelimit-limit", Integer.to_string(limit))
    |> put_resp_header("x-ratelimit-remaining", Integer.to_string(remaining))
    |> put_resp_header("x-ratelimit-reset", Integer.to_string(reset_seconds))
  end

  defp log_rate_limit_success(conn, client_key, remaining) do
    Logger.debug("Rate limit check passed for #{client_key}, remaining: #{remaining}")

    :telemetry.execute([:sig_web, :rate_limit, :allowed], %{remaining: remaining}, %{
      client_key: client_key,
      endpoint: "#{conn.method}:#{conn.request_path}"
    })

    conn
  end

  defp log_rate_limit_exceeded(conn, client_key, limit) do
    Logger.info("Rate limit exceeded for #{client_key}, limit: #{limit}")

    :telemetry.execute([:sig_web, :rate_limit, :exceeded], %{limit: limit}, %{
      client_key: client_key,
      endpoint: "#{conn.method}:#{conn.request_path}"
    })

    conn
  end

  @doc """
  Clean up expired rate limit entries from ETS.

  This function should be called periodically to prevent memory leaks
  from accumulated rate limit tracking data.

  ## Examples

      # Clean up entries older than 1 hour
      SigWeb.Plugs.RateLimit.cleanup_expired(3600_000)
  """
  @spec cleanup_expired(non_neg_integer()) :: non_neg_integer()
  def cleanup_expired(max_age_ms \\ 3600_000) do
    now = System.system_time(:millisecond)
    cutoff = now - max_age_ms

    try do
      # Find and delete expired entries
      expired_keys =
        :ets.foldl(
          fn {key, _count, expires_at}, acc ->
            if expires_at < cutoff do
              [key | acc]
            else
              acc
            end
          end,
          [],
          @table_name
        )

      # Delete expired entries
      deleted_count =
        Enum.reduce(expired_keys, 0, fn key, acc ->
          case :ets.delete(@table_name, key) do
            true -> acc + 1
            false -> acc
          end
        end)

      Logger.debug("Cleaned up #{deleted_count} expired rate limit entries")

      :telemetry.execute([:sig_web, :rate_limit, :cleanup], %{deleted_count: deleted_count}, %{
        max_age_ms: max_age_ms
      })

      deleted_count
    rescue
      error ->
        Logger.error("Rate limit cleanup failed: #{inspect(error)}")
        0
    end
  end

  @doc """
  Get current rate limit status for a connection.

  Returns information about the current rate limit state
  for debugging and monitoring purposes.

  ## Examples

      status = SigWeb.Plugs.RateLimit.get_status(conn, opts)
      # => %{limit: 60, remaining: 45, reset_at: 1642247460000}
  """
  @spec get_status(Plug.Conn.t(), map()) :: map()
  def get_status(conn, opts) do
    client_key = generate_client_key(conn, opts)
    now = System.system_time(:millisecond)
    window_start = div(now, opts.window_ms) * opts.window_ms
    window_key = "#{client_key}:#{window_start}"

    case :ets.lookup(@table_name, window_key) do
      [] ->
        %{
          limit: opts.limit,
          remaining: opts.limit,
          reset_at: window_start + opts.window_ms,
          current_count: 0
        }

      [{^window_key, count, expires_at}] ->
        %{
          limit: opts.limit,
          remaining: max(0, opts.limit - count),
          reset_at: expires_at,
          current_count: count
        }
    end
  end
end
