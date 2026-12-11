defmodule SigWeb.OsintLive.Index do
  use SigWeb, :live_view

  alias Sig.OSINT.ProviderRegistry

  @impl true
  def mount(_params, _session, socket) do
    # Subscribe to OSINT activity broadcasts
    ProviderRegistry.subscribe_to_activities()

    socket =
      socket
      |> assign(:providers, [])
      |> assign(:selected_provider, nil)
      |> assign(:search_query, "")
      |> assign(:entity_id, "")
      |> assign(:search_results, [])
      |> assign(:entity_results, nil)
      |> assign(:provider_statistics, %{})
      |> assign(:activities, [])
      |> assign(:loading_search, false)
      |> assign(:loading_entity, false)
      |> assign(:loading_health, false)
      |> assign(:filter_region, "all")
      |> assign(:filter_category, "all")
      |> assign(:health_statuses, %{})

    {:ok, load_initial_data(socket)}
  end

  @impl true
  def handle_params(_params, _url, socket) do
    {:noreply, socket}
  end

  @impl true
  def handle_event("select_provider", %{"provider" => provider_id}, socket) do
    provider_atom = String.to_atom(provider_id)
    {:noreply, assign(socket, :selected_provider, provider_atom)}
  end

  @impl true
  def handle_event("search", %{"search_query" => query}, socket) do
    case socket.assigns.selected_provider do
      nil ->
        {:noreply, put_flash(socket, :error, "Please select a provider first")}

      provider_id when query != "" ->
        socket = assign(socket, :loading_search, true)

        Task.start(fn ->
          result = ProviderRegistry.execute_search(provider_id, query, broadcast: true)
          send(self(), {:search_completed, result})
        end)

        {:noreply, socket}

      _ ->
        {:noreply, put_flash(socket, :error, "Please enter a search query")}
    end
  end

  @impl true
  def handle_event("get_entity", %{"entity_id" => entity_id}, socket) do
    case socket.assigns.selected_provider do
      nil ->
        {:noreply, put_flash(socket, :error, "Please select a provider first")}

      provider_id when entity_id != "" ->
        socket = assign(socket, :loading_entity, true)

        Task.start(fn ->
          result = ProviderRegistry.execute_get_entity(provider_id, entity_id, broadcast: true)
          send(self(), {:entity_completed, result})
        end)

        {:noreply, socket}

      _ ->
        {:noreply, put_flash(socket, :error, "Please enter an entity ID")}
    end
  end

  @impl true
  def handle_event("health_check", %{"provider" => provider_id}, socket) do
    provider_atom = String.to_atom(provider_id)

    socket = assign(socket, :loading_health, true)

    Task.start(fn ->
      result = ProviderRegistry.check_provider_health(provider_atom)
      send(self(), {:health_check_completed, provider_atom, result})
    end)

    {:noreply, socket}
  end

  @impl true
  def handle_event("filter_region", %{"region" => region}, socket) do
    {:noreply, assign(socket, :filter_region, region) |> apply_filters()}
  end

  @impl true
  def handle_event("filter_category", %{"category" => category}, socket) do
    {:noreply, assign(socket, :filter_category, category) |> apply_filters()}
  end

  @impl true
  def handle_event("refresh_providers", _params, socket) do
    ProviderRegistry.refresh()
    {:noreply, load_initial_data(socket)}
  end

  @impl true
  def handle_info({:search_completed, result}, socket) do
    socket =
      socket
      |> assign(:loading_search, false)
      |> assign(:search_results, format_search_results(result))

    case result do
      {:ok, _} ->
        {:noreply, put_flash(socket, :info, "Search completed successfully")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Search failed: #{reason}")}
    end
  end

  @impl true
  def handle_info({:entity_completed, result}, socket) do
    socket =
      socket
      |> assign(:loading_entity, false)
      |> assign(:entity_results, format_entity_results(result))

    case result do
      {:ok, _} ->
        {:noreply, put_flash(socket, :info, "Entity lookup completed successfully")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, "Entity lookup failed: #{reason}")}
    end
  end

  @impl true
  def handle_info({:health_check_completed, provider_id, result}, socket) do
    health_statuses = Map.put(socket.assigns.health_statuses, provider_id, result)

    socket =
      socket
      |> assign(:loading_health, false)
      |> assign(:health_statuses, health_statuses)

    {:noreply, socket}
  end

  @impl true
  def handle_info({:osint_activity, activity}, socket) do
    # Add new activity to the top of the list, keep only last 50
    activities = [activity | socket.assigns.activities] |> Enum.take(50)
    {:noreply, assign(socket, :activities, activities)}
  end

  # Private Functions

  defp load_initial_data(socket) do
    providers = ProviderRegistry.list_providers()
    statistics = ProviderRegistry.get_statistics()

    socket
    |> assign(:providers, providers)
    |> assign(:provider_statistics, statistics)
    |> apply_filters()
  end

  defp apply_filters(socket) do
    filtered_providers =
      filter_providers(
        socket.assigns.providers,
        socket.assigns.filter_region,
        socket.assigns.filter_category
      )

    assign(socket, :filtered_providers, filtered_providers)
  end

  defp filter_providers(providers, region, category) do
    Enum.filter(providers, fn provider ->
      region in ["all", provider_value(provider, :region)] and
        category in ["all", provider_value(provider, :category)]
    end)
  end

  defp format_search_results({:ok, results}) when is_list(results), do: results
  defp format_search_results({:ok, result}), do: [result]
  defp format_search_results({:error, _}), do: []
  defp format_search_results(_), do: []

  defp format_entity_results({:ok, entity}), do: entity
  defp format_entity_results({:error, _}), do: nil
  defp format_entity_results(_), do: nil

  defp get_unique_regions(providers), do: unique_values(providers, :region)

  defp get_unique_categories(providers), do: unique_values(providers, :category)

  defp unique_values(providers, key) do
    providers
    |> Enum.map(&provider_value(&1, key))
    |> Enum.uniq()
    |> Enum.sort()
  end

  # The metadata is each provider's own provider_info/0: any field may be missing, and
  # values may be atoms
  defp metadata(provider, key), do: provider |> Map.get(:metadata, %{}) |> Map.get(key)

  defp provider_name(provider), do: metadata(provider, :name) || to_string(provider.id)

  defp provider_value(provider, key), do: to_string(metadata(provider, key) || "unknown")

  defp label(value), do: value |> String.replace("_", " ") |> String.capitalize()

  # A provider without a live data source says `live: false`; it is never shown as coverage
  defp live?(provider), do: metadata(provider, :live) != false

  defp website(provider), do: metadata(provider, :website) || metadata(provider, :url)

  defp format_activity_time(timestamp) do
    Calendar.strftime(timestamp, "%H:%M:%S")
  end

  defp health_status_class(:healthy), do: "text-green-600"
  defp health_status_class(:degraded), do: "text-yellow-600"
  defp health_status_class(:unhealthy), do: "text-red-600"
  defp health_status_class(_), do: "text-gray-600"

  defp health_status_icon(:healthy), do: "✅"
  defp health_status_icon(:degraded), do: "⚠️"
  defp health_status_icon(:unhealthy), do: "❌"
  defp health_status_icon(_), do: "❓"
end
