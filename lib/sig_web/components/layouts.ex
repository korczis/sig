defmodule SigWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use SigWeb, :html

  alias SigWeb.Components.MetaTags

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={show(".phx-client-error #client-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={show(".phx-server-error #server-error") |> JS.remove_attribute("hidden")}
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Provides dark vs light theme toggle based on themes defined in app.css.

  See <head> in root.html.heex which applies the theme before page load.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div class="card relative flex flex-row items-center border-2 border-base-300 bg-base-300 rounded-full">
      <div class="absolute w-1/3 h-full rounded-full border-1 border-base-200 bg-base-100 brightness-200 left-0 [[data-theme=light]_&]:left-1/3 [[data-theme=dark]_&]:left-2/3 transition-[left]" />

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
      >
        <.icon name="hero-computer-desktop-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
      >
        <.icon name="hero-sun-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
      >
        <.icon name="hero-moon-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>
    </div>
    """
  end

  # Meta tag helper functions

  def get_meta_title(assigns) do
    base_title = assigns[:page_title] || "Sig Framework"

    if String.contains?(base_title, " - Sig"),
      do: base_title,
      else: "#{base_title} - Sig Framework"
  end

  def get_meta_description(assigns) do
    route = get_route_from_assigns(assigns)
    metadata = MetaTags.page_metadata(route, assigns[:params] || %{})
    metadata.description
  end

  def get_meta_keywords(assigns) do
    route = get_route_from_assigns(assigns)
    metadata = MetaTags.page_metadata(route, assigns[:params] || %{})
    metadata.keywords
  end

  def get_meta_type(assigns) do
    route = get_route_from_assigns(assigns)
    metadata = MetaTags.page_metadata(route, assigns[:params] || %{})
    metadata.type
  end

  def get_current_url(assigns) do
    case assigns[:request_path] || assigns[:socket] do
      %Phoenix.LiveView.Socket{} = socket ->
        uri = socket.host_uri
        # Use assigns.request_path from socket assigns or default to "/"
        path = socket.assigns[:request_path] || "/"
        "#{uri}#{path}"

      path when is_binary(path) ->
        get_base_url() <> path

      _ ->
        get_base_url() <> "/"
    end
  end

  # The landing page (`/`) is PageController.home, rendered without a LiveView
  defp get_route_from_assigns(%{
         conn: %Plug.Conn{
           private: %{phoenix_controller: SigWeb.PageController, phoenix_action: :home}
         }
       }),
       do: :landing

  defp get_route_from_assigns(assigns) do
    case assigns[:live_module] do
      SigWeb.DashboardLive -> :dashboard
      SigWeb.ChatLive -> :chat
      SigWeb.DirectMessageLive -> :direct_messages
      SigWeb.LLMManagementLive -> :llm_management
      SigWeb.BlackboardLive -> :blackboard
      _ -> :default
    end
  end

  defp get_base_url do
    case Application.get_env(:sig, SigWeb.Endpoint)[:url] do
      nil -> "http://localhost:4000"
      url_config -> "#{url_config[:scheme] || "https"}://#{url_config[:host]}"
    end
  end
end
