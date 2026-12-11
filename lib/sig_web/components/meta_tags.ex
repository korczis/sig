defmodule SigWeb.Components.MetaTags do
  @moduledoc """
  Social media and SEO meta tags component for the Sig application.

  Provides comprehensive Open Graph, Twitter Card, and SEO meta tags
  for better social media sharing and search engine optimization.
  """

  use Phoenix.Component

  @doc """
  Renders comprehensive meta tags for SEO and social media sharing.
  """
  attr :title, :string, required: true
  attr :description, :string, required: true
  attr :url, :string, required: true
  attr :image, :string, default: nil
  attr :type, :string, default: "website"
  attr :site_name, :string, default: "Sig - Prismatic Phoenix Multi-Agent LLM System"
  attr :twitter_handle, :string, default: "@sig_framework"
  attr :keywords, :list, default: []
  attr :canonical_url, :string, default: nil

  def meta_tags(assigns) do
    assigns = assign_defaults(assigns)

    ~H"""
    <!-- Basic SEO Meta Tags -->
    <meta name="description" content={@description} />
    <meta name="keywords" content={Enum.join(@keywords, ", ")} />
    <meta name="author" content="Sig Framework" />
    <meta name="robots" content="index, follow" />
    <meta name="viewport" content="width=device-width, initial-scale=1.0" />

    <!-- Canonical URL -->
    <link :if={@canonical_url} rel="canonical" href={@canonical_url} />

    <!-- Open Graph Meta Tags -->
    <meta property="og:title" content={@title} />
    <meta property="og:description" content={@description} />
    <meta property="og:url" content={@url} />
    <meta property="og:type" content={@type} />
    <meta property="og:site_name" content={@site_name} />
    <meta :if={@image} property="og:image" content={@image} />
    <meta :if={@image} property="og:image:type" content="image/png" />
    <meta :if={@image} property="og:image:width" content="1200" />
    <meta :if={@image} property="og:image:height" content="630" />
    <meta property="og:locale" content="en_US" />

    <!-- Twitter Card Meta Tags -->
    <meta name="twitter:card" content={if @image, do: "summary_large_image", else: "summary"} />
    <meta name="twitter:site" content={@twitter_handle} />
    <meta name="twitter:creator" content={@twitter_handle} />
    <meta name="twitter:title" content={@title} />
    <meta name="twitter:description" content={@description} />
    <meta :if={@image} name="twitter:image" content={@image} />
    <meta name="twitter:url" content={@url} />

    <!-- Additional Meta Tags -->
    <meta name="theme-color" content="#4f46e5" />
    <meta name="msapplication-TileColor" content="#4f46e5" />
    <meta name="apple-mobile-web-app-capable" content="yes" />
    <meta name="apple-mobile-web-app-status-bar-style" content="default" />
    <meta name="apple-mobile-web-app-title" content="Sig Framework" />

    <!-- Schema.org JSON-LD -->
    <script type="application/ld+json">
      {
        "@context": "https://schema.org",
        "@type": "WebApplication",
        "name": "<%= @site_name %>",
        "description": "<%= @description %>",
        "url": "<%= @url %>",
        "applicationCategory": "DeveloperApplication",
        "operatingSystem": "Web",
        "offers": {
          "@type": "Offer",
          "price": "0",
          "priceCurrency": "USD"
        },
        "creator": {
          "@type": "Organization",
          "name": "Sig Framework",
          "url": "<%= @url %>"
        }
      }
    </script>
    """
  end

  defp assign_defaults(assigns) do
    base_url = get_base_url()
    default_image = "#{base_url}/images/og-default.png"

    default_keywords = [
      "elixir",
      "phoenix",
      "liveview",
      "ai",
      "llm",
      "chatgpt",
      "claude",
      "multi-agent",
      "framework",
      "real-time",
      "chat",
      "development"
    ]

    assigns
    |> Map.put_new(:image, default_image)
    |> Map.put_new(:keywords, default_keywords)
    |> Map.put_new(:canonical_url, assigns.url)
  end

  defp get_base_url do
    # In production, this should come from environment variables
    case Application.get_env(:sig, SigWeb.Endpoint)[:url] do
      nil -> "http://localhost:4000"
      url_config -> "#{url_config[:scheme] || "https"}://#{url_config[:host]}"
    end
  end

  @doc """
  Generates SEO-friendly page metadata for different routes.
  """
  def page_metadata(route, params \\ %{}) do
    case route do
      :landing ->
        %{
          title: "Sig - Prismatic Phoenix Multi-Agent LLM System",
          description:
            "Advanced multi-agent LLM framework built with Elixir and Phoenix LiveView. Featuring real-time chat, multiple AI backends (Claude, ChatGPT, Ollama), and sophisticated agent coordination.",
          keywords: [
            "elixir",
            "phoenix",
            "liveview",
            "ai",
            "llm",
            "framework",
            "multi-agent",
            "real-time"
          ],
          type: "website"
        }

      :dashboard ->
        %{
          title: "System Dashboard - Sig Framework",
          description:
            "Monitor and manage your Sig multi-agent LLM system. Real-time metrics, agent status, and system health monitoring.",
          keywords: ["dashboard", "monitoring", "metrics", "system-health", "llm-management"],
          type: "website"
        }

      :chat ->
        channel = Map.get(params, "channel", "general")

        %{
          title: "Multi-Agent Chat - ##{channel} - Sig Framework",
          description:
            "Real-time multi-agent chat in ##{channel}. Communicate with AI assistants including Claude, ChatGPT, Ollama, and LM Studio.",
          keywords: ["chat", "multi-agent", "real-time", "ai-chat", channel],
          type: "website"
        }

      :direct_messages ->
        recipient = Map.get(params, "recipient")

        if recipient do
          %{
            title: "Direct Message with #{format_recipient_name(recipient)} - Sig Framework",
            description:
              "Private conversation with #{format_recipient_name(recipient)}. Secure direct messaging with users and AI assistants.",
            keywords: ["direct-message", "private-chat", "ai-assistant", recipient],
            type: "website"
          }
        else
          %{
            title: "Direct Messages - Sig Framework",
            description:
              "Private conversations with users and AI assistants. Secure direct messaging with context-aware AI responses.",
            keywords: ["direct-messages", "private-chat", "ai-conversations"],
            type: "website"
          }
        end

      :llm_management ->
        %{
          title: "LLM Management - Sig Framework",
          description:
            "Manage and monitor your Large Language Model backends. Configure OpenAI, Anthropic, Ollama, and LM Studio integrations.",
          keywords: ["llm", "ai-management", "openai", "anthropic", "ollama", "lm-studio"],
          type: "website"
        }

      :blackboard ->
        %{
          title: "Blackboard System - Sig Framework",
          description:
            "Shared knowledge and coordination system for multi-agent communication. Real-time collaborative workspace.",
          keywords: ["blackboard", "knowledge-sharing", "collaboration", "multi-agent"],
          type: "website"
        }

      _ ->
        %{
          title: "Sig Framework - Multi-Agent LLM System",
          description:
            "Advanced multi-agent LLM framework built with Elixir and Phoenix LiveView.",
          keywords: ["elixir", "phoenix", "ai", "framework"],
          type: "website"
        }
    end
  end

  defp format_recipient_name(recipient) do
    if String.ends_with?(recipient, "-assistant") do
      recipient
      |> String.replace("-assistant", "")
      |> String.split("_")
      |> Enum.map(&String.capitalize/1)
      |> Enum.join(" ")
      |> Kernel.<>(" AI")
    else
      recipient
    end
  end
end
