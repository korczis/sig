defmodule SigWeb.BlackboardLive.Index do
  @moduledoc """
  Real-time Blackboard system visualization and interaction interface.

  This LiveView provides a comprehensive web interface for the blackboard system,
  demonstrating the kill-list requirement: "One input, one item, one restart, one output."

  Features:
  - Real-time message posting and visualization
  - Live updates via Phoenix PubSub
  - System health monitoring
  - Agent coordination display
  - Persistence demonstration
  """

  use SigWeb, :live_view
  require Logger

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket) do
      # Subscribe to blackboard events
      Phoenix.PubSub.subscribe(Sig.PubSub, "blackboard:demo")
      Phoenix.PubSub.subscribe(Sig.PubSub, "blackboard:test")
      Phoenix.PubSub.subscribe(Sig.PubSub, "system_events")
      Phoenix.PubSub.subscribe(Sig.PubSub, "agent_coordination")
    end

    # Get initial blackboard data
    messages = get_recent_messages()
    stats = get_system_stats()

    socket =
      socket
      |> assign(:messages, messages)
      |> assign(:stats, stats)
      |> assign(:message_text, "")
      |> assign(:namespace, "demo")
      |> assign(:topic, "board")
      |> assign(:connected, connected?(socket))
      |> assign(:last_updated, DateTime.utc_now())

    {:ok, socket}
  end

  @impl true
  def handle_event("post_message", %{"message" => message_params}, socket) do
    %{
      "text" => text,
      "namespace" => namespace,
      "topic" => topic
    } = message_params

    case Blackboard.post_message(topic, %{text: text, sender: "ui_user"}, namespace: namespace) do
      {:ok, _message_info} ->
        Logger.info("[BlackboardLive] Posted message to #{namespace}/#{topic}: #{text}")

        socket =
          socket
          |> assign(:message_text, "")
          |> put_flash(:info, "Message posted successfully!")

        {:noreply, socket}

      {:error, reason} ->
        Logger.error("[BlackboardLive] Failed to post message: #{inspect(reason)}")

        socket = put_flash(socket, :error, "Failed to post message: #{inspect(reason)}")
        {:noreply, socket}
    end
  end

  def handle_event("clear_messages", _params, socket) do
    # This is a demo function - in production you might not want this
    Logger.info("[BlackboardLive] Clearing blackboard (demo only)")

    socket =
      socket
      |> assign(:messages, [])
      |> put_flash(:info, "Messages cleared (UI only - blackboard data preserved)")

    {:noreply, socket}
  end

  def handle_event("refresh_stats", _params, socket) do
    stats = get_system_stats()
    messages = get_recent_messages()

    socket =
      socket
      |> assign(:stats, stats)
      |> assign(:messages, messages)
      |> assign(:last_updated, DateTime.utc_now())
      |> put_flash(:info, "Stats refreshed")

    {:noreply, socket}
  end

  @impl true
  def handle_info({:blackboard_event, %{doc: doc}}, socket) do
    Logger.debug("[BlackboardLive] Received blackboard event: #{inspect(doc)}")

    # Add new message to the front of the list
    updated_messages = [doc | socket.assigns.messages] |> Enum.take(50)

    socket =
      socket
      |> assign(:messages, updated_messages)
      |> assign(:last_updated, DateTime.utc_now())

    {:noreply, socket}
  end

  def handle_info({:system_event, event}, socket) do
    Logger.debug("[BlackboardLive] System event: #{inspect(event)}")

    # Refresh stats on system events
    stats = get_system_stats()

    socket =
      socket
      |> assign(:stats, stats)
      |> assign(:last_updated, DateTime.utc_now())

    {:noreply, socket}
  end

  def handle_info(message, socket) do
    Logger.debug("[BlackboardLive] Unhandled message: #{inspect(message)}")
    {:noreply, socket}
  end

  # Private helper functions

  defp get_recent_messages do
    try do
      case Blackboard.find_messages([], limit: 20) do
        messages when is_list(messages) ->
          messages
          |> Enum.reverse()
          |> Enum.take(20)

        _ ->
          []
      end
    rescue
      error ->
        Logger.error("[BlackboardLive] Failed to get recent messages: #{inspect(error)}")
        []
    end
  end

  defp get_system_stats do
    try do
      blackboard_stats = Blackboard.stats()

      %{
        blackboard: blackboard_stats,
        system: %{
          processes: length(Process.list()),
          memory: :erlang.memory(:total),
          # Node uptime in milliseconds (system_info/1 has no :uptime item)
          uptime: :erlang.statistics(:wall_clock) |> elem(0)
        },
        timestamp: DateTime.utc_now()
      }
    rescue
      error ->
        Logger.error("[BlackboardLive] Failed to get system stats: #{inspect(error)}")

        %{
          blackboard: %{docs: 0, engine: "unknown", memory_bytes: 0},
          system: %{processes: 0, memory: 0, uptime: 0},
          timestamp: DateTime.utc_now()
        }
    end
  end

  defp format_bytes(bytes) when is_integer(bytes) do
    cond do
      bytes >= 1024 * 1024 * 1024 ->
        "#{Float.round(bytes / (1024 * 1024 * 1024), 1)} GB"

      bytes >= 1024 * 1024 ->
        "#{Float.round(bytes / (1024 * 1024), 1)} MB"

      bytes >= 1024 ->
        "#{Float.round(bytes / 1024, 1)} KB"

      true ->
        "#{bytes} B"
    end
  end

  defp format_bytes(_), do: "0 B"

  defp format_uptime(uptime_ms) when is_integer(uptime_ms) do
    uptime_seconds = div(uptime_ms, 1000)
    hours = div(uptime_seconds, 3600)
    minutes = div(rem(uptime_seconds, 3600), 60)
    seconds = rem(uptime_seconds, 60)

    "#{hours}h #{minutes}m #{seconds}s"
  end

  defp format_uptime(_), do: "0s"

  defp get_message_text(%{value: value}) when is_map(value) do
    case value do
      %{text: text} -> text
      %{message: message} -> message
      %{"text" => text} -> text
      %{"message" => message} -> message
      _ -> inspect(value)
    end
  end

  defp get_message_text(%{value: value}) when is_binary(value), do: value
  defp get_message_text(_), do: "Unknown message format"

  defp format_timestamp(timestamp) when is_binary(timestamp) do
    case DateTime.from_iso8601(timestamp) do
      {:ok, dt, _} -> Calendar.strftime(dt, "%H:%M:%S")
      _ -> timestamp
    end
  end

  defp format_timestamp(%DateTime{} = dt) do
    Calendar.strftime(dt, "%H:%M:%S")
  end

  defp format_timestamp(_), do: "Unknown"
end
