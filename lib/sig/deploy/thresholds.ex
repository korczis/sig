defmodule Sig.Deploy.Thresholds do
  @moduledoc """
  Provides configuration and management of performance thresholds for API endpoints.

  This module centralizes the definition and management of performance thresholds
  used by validators to determine acceptable response times for different types of endpoints.

  It supports:
  - Default thresholds by endpoint category
  - Environment-specific threshold overrides
  - Per-endpoint custom thresholds
  - Loading from configuration files
  - Fallback to environment variables
  - Threshold validation

  ## Usage

  ```elixir
  # Get threshold for a specific endpoint
  threshold = Sig.Deploy.Thresholds.get_for_endpoint("/api/openapi.json")

  # Get threshold for an endpoint with category override
  threshold = Sig.Deploy.Thresholds.get_for_endpoint("/api/custom", :documentation)

  # Check if response time exceeds threshold
  exceeded = Sig.Deploy.Thresholds.exceeds?(response_time, threshold)
  ```
  """

  require Logger

  # Define default threshold categories (in milliseconds)
  @default_thresholds %{
    # Critical endpoints have strict performance requirements
    critical: 1000,
    # Health check endpoints should be very fast
    health: 500,
    # Documentation endpoints can be slightly slower
    documentation: 2000,
    # Regular API endpoints
    api: 1500,
    # Static content endpoints
    static: 3000,
    # Default for any uncategorized endpoint
    default: 5000
  }

  # Endpoint category mapping by pattern
  defp endpoint_categories do
    [
      {~r{^/api/openapi\.json$}, :critical},
      {~r{^/api/swagger}, :documentation},
      {~r{^/api/health(?:/.*)?$}, :health},
      {~r{^/api/blackboard/.*$}, :api},
      {~r{^/api/.*$}, :api},
      {~r{^/assets/.*$}, :static},
      {~r{^/.*\.(?:js|css|png|jpg|jpeg|gif|ico|svg)$}, :static}
    ]
  end

  @doc """
  Retrieves the configured threshold for a specific endpoint.

  ## Parameters

  - `endpoint` - The endpoint path (e.g., "/api/health")
  - `category_override` - Optional category override (e.g., :critical, :api)
  - `options` - Additional options:
    - `:env` - Environment name (e.g., "dev", "staging", "prod")
    - `:config_path` - Path to configuration file
    - `:default_only` - If true, only use default thresholds, ignoring custom configuration

  ## Returns

  Returns the threshold value in milliseconds.
  """
  def get_for_endpoint(endpoint, category_override \\ nil, options \\ []) do
    env = options[:env] || System.get_env("MIX_ENV") || "dev"
    config_path = options[:config_path]
    default_only = options[:default_only] || false

    # Determine endpoint category
    category =
      if category_override do
        category_override
      else
        determine_category(endpoint)
      end

    # Get default threshold for category
    default_threshold =
      Map.get(@default_thresholds, category, Map.get(@default_thresholds, :default))

    if default_only do
      default_threshold
    else
      # Load custom thresholds from configuration
      custom_thresholds = load_custom_thresholds(env, config_path)

      # Check for endpoint-specific threshold
      endpoint_threshold = get_endpoint_specific_threshold(endpoint, custom_thresholds)

      # Check for category override
      category_threshold = get_category_threshold(category, custom_thresholds)

      # Use most specific threshold available
      cond do
        endpoint_threshold != nil -> endpoint_threshold
        category_threshold != nil -> category_threshold
        true -> default_threshold
      end
    end
  end

  @doc """
  Determines if a response time exceeds the specified threshold.

  ## Parameters

  - `response_time` - Measured response time in milliseconds
  - `threshold` - Threshold value in milliseconds

  ## Returns

  Returns a boolean indicating whether the threshold was exceeded.
  """
  def exceeds?(response_time, threshold) when is_number(response_time) and is_number(threshold) do
    response_time > threshold
  end

  def exceeds?(nil, _threshold), do: true
  def exceeds?(_response_time, nil), do: false

  @doc """
  Validates that a threshold value is within acceptable ranges.

  ## Parameters

  - `threshold` - Threshold value to validate
  - `options` - Validation options:
    - `:min` - Minimum acceptable value (default: 10ms)
    - `:max` - Maximum acceptable value (default: 60000ms / 60s)

  ## Returns

  Returns `{:ok, threshold}` if valid, or `{:error, reason}` if invalid.
  """
  def validate_threshold(threshold, options \\ []) do
    min = options[:min] || 10
    max = options[:max] || 60_000

    cond do
      not is_number(threshold) ->
        {:error, "Threshold must be a number"}

      threshold < min ->
        {:error, "Threshold must be at least #{min}ms"}

      threshold > max ->
        {:error, "Threshold must be at most #{max}ms"}

      true ->
        {:ok, threshold}
    end
  end

  @doc """
  Loads all threshold configurations for a specific environment.

  ## Parameters

  - `env` - Environment name (e.g., "dev", "staging", "prod")
  - `config_path` - Optional path to configuration file

  ## Returns

  Returns a map with all threshold configurations.
  """
  def load_all_thresholds(env \\ nil, config_path \\ nil) do
    env = env || System.get_env("MIX_ENV") || "dev"

    # Load custom thresholds
    custom_thresholds = load_custom_thresholds(env, config_path)

    # Merge with default thresholds
    Map.merge(@default_thresholds, custom_thresholds)
  end

  # Private functions

  # Determines the category of an endpoint based on its path
  defp determine_category(endpoint) do
    # Find the first matching pattern
    case Enum.find(endpoint_categories(), fn {pattern, _category} ->
           Regex.match?(pattern, endpoint)
         end) do
      {_pattern, category} -> category
      nil -> :default
    end
  end

  # Get endpoint-specific threshold from configuration
  defp get_endpoint_specific_threshold(endpoint, custom_thresholds) do
    # Check for exact match
    endpoint_thresholds = Map.get(custom_thresholds, :endpoints, %{})
    Map.get(endpoint_thresholds, endpoint)
  end

  # Get category-specific threshold from configuration
  defp get_category_threshold(category, custom_thresholds) do
    # Check for category override
    category_thresholds = Map.get(custom_thresholds, :categories, %{})
    Map.get(category_thresholds, category)
  end

  # Load custom thresholds from configuration
  defp load_custom_thresholds(env, config_path) do
    # Try to load from file if provided
    file_thresholds =
      if config_path do
        load_from_file(config_path, env)
      else
        %{}
      end

    # Try to load from application configuration
    app_thresholds =
      case Application.get_env(:sig, :deploy_thresholds) do
        nil -> %{}
        thresholds -> get_env_thresholds(thresholds, env)
      end

    # Try to load from environment variables
    env_thresholds = load_from_env_vars(env)

    # Merge configurations with precedence: file > app > env > defaults
    env_thresholds
    |> Map.merge(app_thresholds)
    |> Map.merge(file_thresholds)
  end

  # Load thresholds from configuration file
  defp load_from_file(path, env) do
    if File.exists?(path) do
      case File.read(path) do
        {:ok, content} ->
          case Jason.decode(content) do
            {:ok, json} ->
              # Extract environment-specific thresholds
              Map.get(json, env, %{})
              |> atomize_keys()

            {:error, reason} ->
              Logger.warning("Failed to parse thresholds configuration file: #{inspect(reason)}")
              %{}
          end

        {:error, reason} ->
          Logger.warning("Failed to read thresholds configuration file: #{inspect(reason)}")
          %{}
      end
    else
      Logger.debug("Thresholds configuration file not found: #{path}")
      %{}
    end
  end

  # Extract environment-specific thresholds from application configuration
  defp get_env_thresholds(thresholds, env) do
    atom_env = String.to_atom(env)
    Map.get(thresholds, atom_env, %{})
  end

  # Load thresholds from environment variables
  defp load_from_env_vars(env) do
    prefix = "SIG_THRESHOLD_#{String.upcase(env)}"

    # Categories
    categories =
      collect_env_vars("#{prefix}_CATEGORY_")
      |> Enum.map(fn {key, value} ->
        {String.downcase(key) |> String.to_atom(), parse_int(value)}
      end)
      |> Enum.into(%{})

    # Endpoints
    endpoints =
      collect_env_vars("#{prefix}_ENDPOINT_")
      |> Enum.map(fn {key, value} ->
        {"/#{String.replace(String.downcase(key), "_", "/")}", parse_int(value)}
      end)
      |> Enum.into(%{})

    %{
      categories: categories,
      endpoints: endpoints
    }
  end

  # Collect environment variables with a specific prefix
  defp collect_env_vars(prefix) do
    System.get_env()
    |> Enum.filter(fn {key, _value} -> String.starts_with?(key, prefix) end)
    |> Enum.map(fn {key, value} ->
      suffix = String.replace_prefix(key, prefix, "")
      {suffix, value}
    end)
  end

  # Parse string to integer
  defp parse_int(value) when is_binary(value) do
    case Integer.parse(value) do
      {int, _} -> int
      :error -> nil
    end
  end

  defp parse_int(value), do: value

  # Convert string keys to atoms in a map (safely)
  defp atomize_keys(map) when is_map(map) do
    map
    |> Enum.map(fn {k, v} ->
      key = if is_binary(k), do: String.to_atom(k), else: k
      value = if is_map(v), do: atomize_keys(v), else: v
      {key, value}
    end)
    |> Enum.into(%{})
  end

  defp atomize_keys(value), do: value
end
