defmodule Sig.OSINT.ProviderRegistry do
  @moduledoc """
  Dynamic registry for OSINT providers with discovery and management capabilities.

  This module provides a centralized registry for all OSINT providers,
  allowing for dynamic discovery, registration, and querying of available
  providers across the system. It integrates with the blackboard system
  for broadcasting provider activities and status updates.

  ## Features

  * Automatic discovery of all providers in the providers directory
  * Provider metadata and capability tracking
  * Support for provider filtering and querying
  * Health checks and provider status monitoring
  * Statistics and usage tracking
  * Blackboard integration for broadcasting activities
  * Real-time status updates via Phoenix PubSub

  ## Usage

      # Start the registry
      {:ok, _pid} = Sig.OSINT.ProviderRegistry.start_link()

      # List all providers
      providers = Sig.OSINT.ProviderRegistry.list_providers()

      # Find providers by region
      czech_providers = Sig.OSINT.ProviderRegistry.find_providers_by_region("czech_republic")

      # Get provider info
      {:ok, info} = Sig.OSINT.ProviderRegistry.get_provider_info(:ares)

      # Execute provider search with blackboard broadcast
      {:ok, results} = Sig.OSINT.ProviderRegistry.execute_search(:ares, "test query", %{broadcast: true})

  ## Discovery

  The registry registers the application's modules under `Sig.OSINT.Providers` that declare
  `Sig.OSINT.Provider` or `Sig.OSINT.Behaviour` (`Application.spec(:sig, :modules)`), so
  what it finds does not depend on which modules happen to be loaded. `init/1` accepts
  `modules: [...]` to register a fixed list instead.

  ## Entries

  Every reader gets an `t:entry/0`: the registry's own fields at the top level and the
  provider's own fields (name, country, region, category, features, `live`, ...) under
  `:metadata`, as `Sig.OSINT.ProviderAdapter.get_provider_info/1` returns them. Read a
  provider field with `Map.get(entry.metadata, key)`, never from the entry itself.
  """

  use GenServer
  require Logger
  alias Sig.OSINT.ProviderAdapter

  @registry_name __MODULE__

  @typedoc """
  A registered provider. `metadata` holds the provider's own fields; `health_status` is
  `:unknown` until checked, then `:healthy`, `:degraded`, `:unhealthy` or, for a provider
  whose metadata says `live: false`, `:stub`.
  """
  @type entry :: %{
          id: atom(),
          module: module(),
          adapted_provider: {:provider | :behaviour, module()},
          metadata: map(),
          status: :active,
          health_status: :unknown | :healthy | :degraded | :unhealthy | :stub,
          registered_at: DateTime.t(),
          last_health_check: DateTime.t() | nil,
          total_searches: non_neg_integer(),
          total_entity_lookups: non_neg_integer(),
          average_response_time: float(),
          last_activity: DateTime.t() | nil
        }

  # Client API

  @doc """
  Starts the provider registry GenServer.
  """
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: @registry_name)
  end

  @doc """
  Lists all registered providers with their metadata and status.
  """
  @spec list_providers() :: [entry()]
  def list_providers do
    GenServer.call(@registry_name, :list_providers)
  end

  @doc """
  Gets detailed information about a specific provider.
  """
  @spec get_provider_info(atom()) :: {:ok, entry()} | {:error, :not_found}
  def get_provider_info(provider_id) do
    GenServer.call(@registry_name, {:get_provider_info, provider_id})
  end

  @doc """
  Finds providers by region (`metadata.region`).
  """
  @spec find_providers_by_region(term()) :: [entry()]
  def find_providers_by_region(region) do
    GenServer.call(@registry_name, {:find_providers_by_region, region})
  end

  @doc """
  Finds providers by category (`metadata.category`).
  """
  @spec find_providers_by_category(term()) :: [entry()]
  def find_providers_by_category(category) do
    GenServer.call(@registry_name, {:find_providers_by_category, category})
  end

  @doc """
  Executes a search on a specific provider and broadcasts to blackboard.
  """
  def execute_search(provider_id, query, opts \\ []) do
    GenServer.call(@registry_name, {:execute_search, provider_id, query, opts}, 30_000)
  end

  @doc """
  Executes get_entity on a specific provider and broadcasts to blackboard.
  """
  def execute_get_entity(provider_id, entity_id, opts \\ []) do
    GenServer.call(@registry_name, {:execute_get_entity, provider_id, entity_id, opts}, 30_000)
  end

  @doc """
  Checks the health status of a provider.
  """
  def check_provider_health(provider_id) do
    GenServer.call(@registry_name, {:check_provider_health, provider_id}, 15_000)
  end

  @doc """
  Gets statistics about all providers.
  """
  def get_statistics do
    GenServer.call(@registry_name, :get_statistics)
  end

  @doc """
  Gets health status of all providers.
  """
  def get_health_status do
    GenServer.call(@registry_name, :get_health_status)
  end

  @doc """
  Refreshes the provider registry by re-scanning for providers.
  """
  def refresh do
    GenServer.call(@registry_name, :refresh)
  end

  @doc """
  Subscribes to provider activity broadcasts.
  """
  def subscribe_to_activities do
    Phoenix.PubSub.subscribe(Sig.PubSub, "osint_activities")
  end

  # Server Implementation

  # `opts[:modules]` replaces discovery with a fixed list of provider modules (tests use it)
  @impl true
  def init(opts) do
    state = %{
      modules: Keyword.get(opts, :modules),
      providers: %{},
      statistics: %{
        total_providers: 0,
        providers_by_region: %{},
        providers_by_category: %{},
        last_refresh: DateTime.utc_now(),
        total_searches: 0,
        total_entity_lookups: 0,
        average_response_time: 0.0
      }
    }

    # Discover and register all providers on startup
    {:ok, discover_and_register_providers(state)}
  end

  @impl true
  def handle_call(:list_providers, _from, state) do
    providers = Map.values(state.providers)
    {:reply, providers, state}
  end

  @impl true
  def handle_call({:get_provider_info, provider_id}, _from, state) do
    case Map.get(state.providers, provider_id) do
      nil -> {:reply, {:error, :not_found}, state}
      provider -> {:reply, {:ok, provider}, state}
    end
  end

  @impl true
  def handle_call({:find_providers_by_region, region}, _from, state) do
    providers =
      state.providers
      |> Map.values()
      |> Enum.filter(fn provider ->
        Map.get(provider.metadata, :region) == region
      end)

    {:reply, providers, state}
  end

  @impl true
  def handle_call({:find_providers_by_category, category}, _from, state) do
    providers =
      state.providers
      |> Map.values()
      |> Enum.filter(fn provider ->
        Map.get(provider.metadata, :category) == category
      end)

    {:reply, providers, state}
  end

  @impl true
  def handle_call({:execute_search, provider_id, query, opts}, _from, state) do
    case Map.get(state.providers, provider_id) do
      nil ->
        {:reply, {:error, :provider_not_found}, state}

      provider ->
        start_time = System.monotonic_time(:microsecond)

        # Broadcast start to blackboard
        if Keyword.get(opts, :broadcast, true) do
          broadcast_activity(%{
            type: :search_started,
            provider: provider_id,
            query: query,
            timestamp: DateTime.utc_now()
          })
        end

        try do
          # Execute the actual search using the adapter
          result = ProviderAdapter.search(provider.adapted_provider, query, opts)

          end_time = System.monotonic_time(:microsecond)
          duration_ms = (end_time - start_time) / 1000

          # Update statistics
          new_stats = update_search_statistics(state.statistics, duration_ms)

          # Broadcast result to blackboard
          if Keyword.get(opts, :broadcast, true) do
            broadcast_activity(%{
              type: :search_completed,
              provider: provider_id,
              query: query,
              result_count: count_results(result),
              duration_ms: duration_ms,
              status: elem(result, 0),
              timestamp: DateTime.utc_now()
            })
          end

          {:reply, result, %{state | statistics: new_stats}}
        rescue
          error ->
            # Broadcast error to blackboard
            if Keyword.get(opts, :broadcast, true) do
              broadcast_activity(%{
                type: :search_error,
                provider: provider_id,
                query: query,
                error: inspect(error),
                timestamp: DateTime.utc_now()
              })
            end

            {:reply, {:error, "Search failed: #{inspect(error)}"}, state}
        end
    end
  end

  @impl true
  def handle_call({:execute_get_entity, provider_id, entity_id, opts}, _from, state) do
    case Map.get(state.providers, provider_id) do
      nil ->
        {:reply, {:error, :provider_not_found}, state}

      provider ->
        start_time = System.monotonic_time(:microsecond)

        # Broadcast start to blackboard
        if Keyword.get(opts, :broadcast, true) do
          broadcast_activity(%{
            type: :entity_lookup_started,
            provider: provider_id,
            entity_id: entity_id,
            timestamp: DateTime.utc_now()
          })
        end

        try do
          # Execute the actual entity lookup using the adapter
          result = ProviderAdapter.get_entity(provider.adapted_provider, entity_id, opts)

          end_time = System.monotonic_time(:microsecond)
          duration_ms = (end_time - start_time) / 1000

          # Update statistics
          new_stats = update_entity_statistics(state.statistics, duration_ms)

          # Broadcast result to blackboard
          if Keyword.get(opts, :broadcast, true) do
            broadcast_activity(%{
              type: :entity_lookup_completed,
              provider: provider_id,
              entity_id: entity_id,
              duration_ms: duration_ms,
              status: elem(result, 0),
              timestamp: DateTime.utc_now()
            })
          end

          {:reply, result, %{state | statistics: new_stats}}
        rescue
          error ->
            # Broadcast error to blackboard
            if Keyword.get(opts, :broadcast, true) do
              broadcast_activity(%{
                type: :entity_lookup_error,
                provider: provider_id,
                entity_id: entity_id,
                error: inspect(error),
                timestamp: DateTime.utc_now()
              })
            end

            {:reply, {:error, "Entity lookup failed: #{inspect(error)}"}, state}
        end
    end
  end

  @impl true
  def handle_call({:check_provider_health, provider_id}, _from, state) do
    case Map.get(state.providers, provider_id) do
      nil ->
        {:reply, {:error, :provider_not_found}, state}

      provider ->
        health_status = perform_health_check(provider)

        # Update provider status
        updated_provider = Map.put(provider, :last_health_check, DateTime.utc_now())
        updated_provider = Map.put(updated_provider, :health_status, health_status.status)
        updated_providers = Map.put(state.providers, provider_id, updated_provider)

        # Broadcast health status to blackboard
        broadcast_activity(%{
          type: :health_check,
          provider: provider_id,
          health_status: health_status,
          timestamp: DateTime.utc_now()
        })

        {:reply, health_status, %{state | providers: updated_providers}}
    end
  end

  @impl true
  def handle_call(:get_statistics, _from, state) do
    {:reply, state.statistics, state}
  end

  @impl true
  def handle_call(:get_health_status, _from, state) do
    health_status =
      state.providers
      |> Enum.map(fn {provider_id, provider} ->
        {provider_id,
         %{
           status: provider.health_status || :unknown,
           last_check: provider.last_health_check,
           response_time: provider.average_response_time
         }}
      end)
      |> Enum.into(%{})

    {:reply, health_status, state}
  end

  @impl true
  def handle_call(:refresh, _from, state) do
    Logger.info("Refreshing OSINT provider registry...")
    new_state = discover_and_register_providers(state)

    broadcast_activity(%{
      type: :registry_refreshed,
      provider_count: map_size(new_state.providers),
      timestamp: DateTime.utc_now()
    })

    {:reply, :ok, new_state}
  end

  # Private Functions

  defp discover_and_register_providers(state) do
    Logger.info("Discovering OSINT providers...")

    # Find all provider modules
    provider_modules = discover_provider_modules(state.modules)

    Logger.info("Found #{length(provider_modules)} provider modules")

    # Register each provider
    final_state =
      Enum.reduce(provider_modules, state, fn module, acc_state ->
        case register_provider_module(module, acc_state) do
          {:ok, new_state} ->
            new_state

          {:error, reason} ->
            Logger.warning("Failed to register provider #{inspect(module)}: #{inspect(reason)}")
            acc_state
        end
      end)

    # Update statistics
    update_statistics(final_state)
  end

  # The application's modules under Sig.OSINT.Providers that declare a provider behaviour.
  # Reading the application spec, not the loaded modules, keeps discovery independent of
  # what happens to be loaded (modules load lazily outside a release).
  defp discover_provider_modules(nil) do
    :sig
    |> Application.spec(:modules)
    |> Enum.filter(&String.starts_with?(Atom.to_string(&1), "Elixir.Sig.OSINT.Providers."))
    |> Enum.filter(&declares_provider_behaviour?/1)
    |> Enum.filter(&is_valid_provider_module/1)
  end

  defp discover_provider_modules(modules), do: Enum.filter(modules, &is_valid_provider_module/1)

  defp declares_provider_behaviour?(module) do
    Code.ensure_loaded?(module) and
      module.module_info(:attributes)
      |> Keyword.get_values(:behaviour)
      |> List.flatten()
      |> Enum.any?(&(&1 in [Sig.OSINT.Provider, Sig.OSINT.Behaviour]))
  end

  defp is_valid_provider_module(module) do
    # Use ProviderAdapter to check if module implements any supported interface
    case ProviderAdapter.adapt_provider(module) do
      {:ok, _adapted_provider} -> true
      {:error, _reason} -> false
    end
  end

  defp register_provider_module(module, state) do
    try do
      # Use ProviderAdapter to get unified provider info
      case ProviderAdapter.adapt_provider(module) do
        {:ok, adapted_provider} ->
          provider_info = ProviderAdapter.get_provider_info(adapted_provider)
          provider_id = provider_info.id

          provider = %{
            id: provider_id,
            module: module,
            adapted_provider: adapted_provider,
            metadata: provider_info,
            status: :active,
            health_status: :unknown,
            registered_at: DateTime.utc_now(),
            last_health_check: nil,
            total_searches: 0,
            total_entity_lookups: 0,
            average_response_time: 0.0,
            last_activity: nil
          }

          new_providers = Map.put(state.providers, provider_id, provider)
          {:ok, %{state | providers: new_providers}}

        {:error, reason} ->
          {:error, "Failed to adapt provider: #{reason}"}
      end
    rescue
      error ->
        {:error, "Failed to register provider: #{inspect(error)}"}
    end
  end

  # A provider without a live data source has no health to measure
  defp perform_health_check(%{metadata: %{live: false}}) do
    %{
      status: :stub,
      response_time_ms: nil,
      last_checked: DateTime.utc_now(),
      message: "Provider has no live data source"
    }
  end

  defp perform_health_check(provider) do
    start_time = System.monotonic_time(:microsecond)

    try do
      # Try a simple search to test the provider using the adapter
      result = ProviderAdapter.search(provider.adapted_provider, "test", timeout: 5000)

      end_time = System.monotonic_time(:microsecond)
      response_time = (end_time - start_time) / 1000

      case result do
        {:ok, _} ->
          %{
            status: :healthy,
            response_time_ms: response_time,
            last_checked: DateTime.utc_now(),
            message: "Provider responding normally"
          }

        {:error, reason} ->
          %{
            status: :degraded,
            response_time_ms: response_time,
            last_checked: DateTime.utc_now(),
            message: "Provider returned error: #{inspect(reason)}"
          }
      end
    rescue
      error ->
        end_time = System.monotonic_time(:microsecond)
        response_time = (end_time - start_time) / 1000

        %{
          status: :unhealthy,
          response_time_ms: response_time,
          last_checked: DateTime.utc_now(),
          message: "Provider health check failed: #{inspect(error)}"
        }
    end
  end

  defp count_results({:ok, results}) when is_list(results), do: length(results)
  defp count_results({:ok, _}), do: 1
  defp count_results({:error, _}), do: 0
  defp count_results(_), do: 0

  defp update_search_statistics(stats, duration_ms) do
    new_total = stats.total_searches + 1
    new_avg = (stats.average_response_time * stats.total_searches + duration_ms) / new_total

    %{stats | total_searches: new_total, average_response_time: new_avg}
  end

  defp update_entity_statistics(stats, duration_ms) do
    total_operations = stats.total_searches + stats.total_entity_lookups
    new_total_lookups = stats.total_entity_lookups + 1
    new_total_operations = total_operations + 1

    new_avg =
      (stats.average_response_time * total_operations + duration_ms) / new_total_operations

    %{stats | total_entity_lookups: new_total_lookups, average_response_time: new_avg}
  end

  defp update_statistics(state) do
    providers = Map.values(state.providers)

    # Count by region and by category; a provider that declares neither counts as :unknown
    by_region = Enum.frequencies_by(providers, &Map.get(&1.metadata, :region, :unknown))
    by_category = Enum.frequencies_by(providers, &Map.get(&1.metadata, :category, :unknown))

    statistics =
      Map.merge(state.statistics, %{
        total_providers: length(providers),
        providers_by_region: by_region,
        providers_by_category: by_category,
        last_refresh: DateTime.utc_now()
      })

    %{state | statistics: statistics}
  end

  defp broadcast_activity(activity) do
    # Broadcast to Phoenix PubSub for real-time UI updates
    Phoenix.PubSub.broadcast(Sig.PubSub, "osint_activities", {:osint_activity, activity})
  end
end
