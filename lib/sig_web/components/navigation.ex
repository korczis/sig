defmodule SigWeb.Components.Navigation do
  @moduledoc """
  Prismatic Sig Navigation Components

  Professional navigation system with Prismatic branding, feature access,
  and real-time status indicators. Implements the UI architecture from ADR-0016.
  """

  use Phoenix.Component
  alias Phoenix.LiveView.JS

  # The developer routes (/dev, /dev/tools) exist only with dev_routes (see the router)
  @dev_routes Application.compile_env(:sig, :dev_routes, false)
  defp dev_routes?, do: @dev_routes

  @doc """
  Renders the top navigation bar with Prismatic branding and feature access.
  """
  attr :current_page, :string, default: "dashboard"
  attr :user, :map, default: %{name: "Developer"}
  attr :system_status, :map, default: %{}

  def top_nav(assigns) do
    ~H"""
    <nav class="bg-gray-900 border-b border-gray-800 relative z-50">
      <div class="mx-auto max-w-full px-0">
        <div class="flex h-16 items-center justify-between px-4 sm:px-6 lg:px-8">
          <!-- Logo and Brand -->
          <div class="flex items-center">
            <.link navigate="/" class="flex items-center space-x-3 group relative overflow-hidden">
              <!-- Enhanced Logo Container -->
              <div class="relative">
                <!-- Animated background glow effect -->
                <div class="absolute inset-0 bg-gradient-to-br from-purple-500 via-indigo-600 to-blue-700 rounded-xl blur-sm opacity-20 group-hover:opacity-40 transition-all duration-500 animate-pulse">
                </div>
                
    <!-- Main logo container -->
                <div class="relative w-10 h-10 bg-gradient-to-br from-purple-500 via-indigo-600 to-blue-700 rounded-xl flex items-center justify-center shadow-lg group-hover:shadow-purple-500/25 group-hover:scale-110 transition-all duration-300 ease-out z-10 overflow-hidden">
                  <span class="text-white font-bold text-xl drop-shadow-sm group-hover:scale-110 transition-transform duration-300">
                    🌌
                  </span>
                </div>
                
    <!-- Enhanced status indicator -->
                <div class="absolute -top-0.5 -right-0.5 w-3 h-3 bg-green-500 rounded-full shadow-lg z-20">
                  <div class="w-full h-full bg-green-400 rounded-full animate-ping opacity-75"></div>
                </div>
                
    <!-- Subtle orbiting elements -->
                <div class="absolute inset-0 w-12 h-12 -m-1 pointer-events-none">
                  <div
                    class="absolute top-1 left-1/2 w-1 h-1 bg-purple-300 rounded-full opacity-60 animate-spin"
                    style="animation-duration: 8s; transform-origin: 0 20px;"
                  >
                  </div>
                  <div
                    class="absolute top-1 left-1/2 w-0.5 h-0.5 bg-indigo-300 rounded-full opacity-40 animate-spin"
                    style="animation-duration: 12s; animation-direction: reverse; transform-origin: 0 20px;"
                  >
                  </div>
                </div>
              </div>
              
    <!-- Enhanced Brand Text -->
              <div class="hidden sm:block relative">
                <!-- Main title with improved contrast and visibility -->
                <h1 class="text-xl lg:text-2xl font-bold text-white group-hover:text-purple-200 transition-colors duration-300 tracking-tight">
                  <span class="inline-block group-hover:translate-x-0.5 transition-transform duration-300">
                    Prismatic
                  </span>
                  <span class="inline-block ml-1 group-hover:-translate-x-0.5 transition-transform duration-300">
                    Sig
                  </span>
                </h1>
                
    <!-- Enhanced subtitle with better typography and spacing -->
                <div class="flex items-center space-x-1 mt-0.5">
                  <div class="w-1 h-1 bg-gray-400 rounded-full opacity-60"></div>
                  <p class="text-xs lg:text-sm text-gray-300 font-medium tracking-wide group-hover:text-gray-200 transition-colors duration-300 uppercase">
                    Multi-Agent Cognitive Architecture
                  </p>
                  <div class="w-1 h-1 bg-gray-400 rounded-full opacity-60"></div>
                </div>
                
    <!-- Subtle underline accent -->
                <div class="absolute bottom-0 left-0 h-px bg-gradient-to-r from-purple-500/0 via-purple-400/60 to-purple-500/0 w-0 group-hover:w-full transition-all duration-500 ease-out">
                </div>
              </div>
              
    <!-- Mobile-optimized brand text with consistent styling -->
              <div class="sm:hidden">
                <h1 class="text-lg font-bold text-white group-hover:text-purple-200 transition-colors duration-300">
                  Prismatic
                </h1>
                <p class="text-xs text-gray-300 font-medium mt-0.5 uppercase tracking-wider group-hover:text-gray-200 transition-colors duration-300">
                  Sig
                </p>
              </div>
            </.link>
          </div>
          
    <!-- Main Navigation -->
          <div class="hidden md:block">
            <div class="flex items-baseline space-x-4">
              <!-- Features Menu -->
              <div class="relative" phx-click-away={JS.hide(to: "#features-menu")}>
                <button
                  phx-click={JS.toggle(to: "#features-menu")}
                  class="flex items-center px-3 py-2 text-sm font-medium text-gray-300 hover:text-white hover:bg-gray-700 rounded-md transition-colors duration-200"
                >
                  <svg class="w-4 h-4 mr-2" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      stroke-width="2"
                      d="M19 11H5m14-4l-3 3.5M5 7l3 3.5M19 19l-3-3.5M5 19l3-3.5"
                    >
                    </path>
                  </svg>
                  Features
                  <svg class="w-4 h-4 ml-1" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      stroke-width="2"
                      d="M19 9l-7 7-7-7"
                    >
                    </path>
                  </svg>
                </button>

                <div
                  id="features-menu"
                  class="absolute right-0 mt-2 w-64 bg-gray-800 rounded-lg shadow-xl border border-gray-700 hidden"
                >
                  <div class="py-2">
                    <.nav_item
                      navigate="/dashboard"
                      icon="📊"
                      label="System Dashboard"
                      description="Overall system status and metrics"
                    />
                    <.nav_item
                      navigate="/chat"
                      icon="🧠"
                      label="Multi-Agent Chat"
                      description="IRC-style agent communication"
                    />
                    <.nav_item
                      navigate="/dm"
                      icon="💬"
                      label="Direct Messages"
                      description="Private chats with users and AI assistants"
                    />
                    <.nav_item
                      navigate="/blackboard"
                      icon="📋"
                      label="Blackboard System"
                      description="Multi-agent coordination hub"
                    />
                    <.nav_item
                      navigate="/garden"
                      icon="🌱"
                      label="Garden Projects"
                      description="Legacy project analysis"
                    />
                    <.nav_item
                      navigate="/ideas"
                      icon="💡"
                      label="Ideas System"
                      description="Innovation management"
                    />
                    <.nav_item
                      navigate="/demo"
                      icon="🚀"
                      label="E2E Demo"
                      description="Live demo of persistent blackboard system"
                    />
                    <.nav_item
                      navigate="/agents"
                      icon="⚙️"
                      label="Agent Management"
                      description="Agent configuration and monitoring"
                    />
                    <.nav_item
                      navigate="/traits"
                      icon="🧬"
                      label="Traits Engine"
                      description="256+ trait management system"
                    />
                    <.nav_item
                      navigate="/revenue"
                      icon="💰"
                      label="Revenue Engine"
                      description="Monetization dashboard and analytics"
                    />
                    <.nav_item
                      navigate="/health"
                      icon="💊"
                      label="System Health"
                      description="Real-time system monitoring"
                    />
                    <.nav_item
                      navigate="/coverage"
                      icon="📊"
                      label="Test Coverage"
                      description="Code coverage analysis"
                    />
                    <.nav_item
                      navigate="/llm"
                      icon="🤖"
                      label="LLM Management"
                      description="Monitor and manage LLM backends"
                    />
                  </div>
                </div>
              </div>
              
    <!-- Tools Menu -->
              <div class="relative" phx-click-away={JS.hide(to: "#tools-menu")}>
                <button
                  phx-click={JS.toggle(to: "#tools-menu")}
                  class="flex items-center px-3 py-2 text-sm font-medium text-gray-300 hover:text-white hover:bg-gray-700 rounded-md transition-colors duration-200"
                >
                  <svg class="w-4 h-4 mr-2" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      stroke-width="2"
                      d="M10.325 4.317c.426-1.756 2.924-1.756 3.35 0a1.724 1.724 0 002.573 1.066c1.543-.94 3.31.826 2.37 2.37a1.724 1.724 0 001.065 2.572c1.756.426 1.756 2.924 0 3.35a1.724 1.724 0 00-1.066 2.573c.94 1.543-.826 3.31-2.37 2.37a1.724 1.724 0 00-2.572 1.065c-.426 1.756-2.924 1.756-3.35 0a1.724 1.724 0 00-2.573-1.066c-1.543.94-3.31-.826-2.37-2.37a1.724 1.724 0 00-1.065-2.572c-1.756-.426-1.756-2.924 0-3.35a1.724 1.724 0 001.066-2.573c-.94-1.543.826-3.31 2.37-2.37.996.608 2.296.07 2.572-1.065z"
                    >
                    </path>
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      stroke-width="2"
                      d="M15 12a3 3 0 11-6 0 3 3 0 016 0z"
                    >
                    </path>
                  </svg>
                  Tools
                  <svg class="w-4 h-4 ml-1" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      stroke-width="2"
                      d="M19 9l-7 7-7-7"
                    >
                    </path>
                  </svg>
                </button>

                <div
                  id="tools-menu"
                  class="absolute right-0 mt-2 w-64 bg-gray-800 rounded-lg shadow-xl border border-gray-700 hidden"
                >
                  <div class="py-2">
                    <.nav_item
                      navigate="/docs"
                      icon="📚"
                      label="Documentation Hub"
                      description="System documentation and guides"
                    />
                    <.nav_item
                      href="/docs/api/index.html"
                      icon="🔧"
                      label="API Documentation"
                      description="Generated ExDocs API reference"
                    />
                    <.nav_item
                      navigate="/adrs"
                      icon="🏗️"
                      label="Architecture (ADRs)"
                      description="Architecture Decision Records"
                    />
                    <.nav_item
                      navigate="/ideas"
                      icon="💡"
                      label="Ideas & Concepts"
                      description="Browse system ideas and proposals"
                    />
                    <.nav_item
                      navigate="/requirements"
                      icon="📋"
                      label="Requirements"
                      description="System requirements documentation"
                    />
                    <.nav_item
                      :if={dev_routes?()}
                      navigate="/dev"
                      icon="🔧"
                      label="Developer Tools"
                      description="Development utilities and debugging"
                    />
                    <.nav_item
                      :if={dev_routes?()}
                      navigate="/dev/tools"
                      icon="⚡"
                      label="Git Workflow"
                      description="Automated git workflow and Mix tasks"
                    />
                    <.nav_item
                      navigate="/swagger"
                      icon="📖"
                      label="Swagger API"
                      description="Interactive API documentation"
                    />
                    <.nav_item
                      href="/api/openapi.json"
                      icon="🔧"
                      label="OpenAPI Spec"
                      description="API specification JSON"
                      external={true}
                    />
                    <.nav_item
                      href="https://gitlab.com/korczis/sig/-/pipelines"
                      icon="📈"
                      label="CI/CD Pipeline"
                      description="GitLab integration and build status"
                      external={true}
                    />
                    <.nav_item
                      navigate="/health"
                      icon="🔍"
                      label="Health Checks"
                      description="System health and diagnostics"
                    />
                  </div>
                </div>
              </div>
            </div>
          </div>
          
    <!-- System Status and User Menu -->
          <div class="flex items-center space-x-4">
            <!-- System Status -->
            <.status_indicators status={@system_status} />
            
    <!-- User Menu -->
            <div class="relative" phx-click-away={JS.hide(to: "#user-menu")}>
              <button
                phx-click={JS.toggle(to: "#user-menu")}
                class="flex items-center px-3 py-2 text-sm font-medium text-gray-300 hover:text-white hover:bg-gray-700 rounded-md transition-colors duration-200"
              >
                <div class="w-6 h-6 bg-gradient-to-br from-purple-500 to-indigo-600 rounded-full flex items-center justify-center mr-2">
                  <span class="text-white font-medium text-xs">D</span>
                </div>
                <span class="hidden sm:block">{if is_map(@user), do: @user.name, else: @user}</span>
                <svg class="w-4 h-4 ml-1" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                  <path
                    stroke-linecap="round"
                    stroke-linejoin="round"
                    stroke-width="2"
                    d="M19 9l-7 7-7-7"
                  >
                  </path>
                </svg>
              </button>

              <div
                id="user-menu"
                class="absolute right-0 mt-2 w-48 bg-gray-800 rounded-lg shadow-xl border border-gray-700 hidden"
              >
                <div class="py-1">
                  <.link
                    navigate="/profile"
                    class="block px-4 py-2 text-sm text-gray-300 hover:bg-gray-700 hover:text-white"
                  >
                    👤 Profile
                  </.link>
                  <.link
                    navigate="/settings"
                    class="block px-4 py-2 text-sm text-gray-300 hover:bg-gray-700 hover:text-white"
                  >
                    ⚙️ Settings
                  </.link>
                  <hr class="my-1 border-gray-700" />
                  <button class="w-full text-left px-4 py-2 text-sm text-gray-300 hover:bg-gray-700 hover:text-white">
                    🌙 Dark Mode
                  </button>
                </div>
              </div>
            </div>
            
    <!-- Mobile menu button -->
            <button
              phx-click={JS.toggle(to: "#mobile-menu")}
              class="md:hidden inline-flex items-center justify-center p-2 rounded-md text-gray-400 hover:text-white hover:bg-gray-700 transition-colors duration-200"
            >
              <svg class="w-6 h-6" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                <path
                  stroke-linecap="round"
                  stroke-linejoin="round"
                  stroke-width="2"
                  d="M4 6h16M4 12h16M4 18h16"
                >
                </path>
              </svg>
            </button>
          </div>
        </div>
      </div>
      
    <!-- Mobile menu -->
      <div id="mobile-menu" class="md:hidden bg-gray-800 border-t border-gray-700 hidden">
        <div class="px-2 pt-2 pb-3 space-y-1">
          <.mobile_nav_section title="Features">
            <.mobile_nav_item navigate="/dashboard" icon="📊" label="System Dashboard" />
            <.mobile_nav_item navigate="/chat" icon="🧠" label="Multi-Agent Chat" />
            <.mobile_nav_item navigate="/dm" icon="💬" label="Direct Messages" />
            <.mobile_nav_item navigate="/blackboard" icon="📋" label="Blackboard System" />
            <.mobile_nav_item navigate="/garden" icon="🌱" label="Garden Projects" />
            <.mobile_nav_item navigate="/ideas" icon="💡" label="Ideas System" />
            <.mobile_nav_item navigate="/demo" icon="🚀" label="E2E Demo" />
            <.mobile_nav_item navigate="/agents" icon="⚙️" label="Agent Management" />
            <.mobile_nav_item navigate="/traits" icon="🧬" label="Traits Engine" />
            <.mobile_nav_item navigate="/revenue" icon="💰" label="Revenue Engine" />
            <.mobile_nav_item navigate="/health" icon="💊" label="System Health" />
            <.mobile_nav_item navigate="/coverage" icon="📊" label="Test Coverage" />
            <.mobile_nav_item navigate="/llm" icon="🤖" label="LLM Management" />
          </.mobile_nav_section>

          <.mobile_nav_section title="Tools">
            <.mobile_nav_item navigate="/docs" icon="📚" label="Documentation" />
            <.mobile_nav_item navigate="/adrs" icon="🏗️" label="Architecture" />
            <.mobile_nav_item
              :if={dev_routes?()}
              navigate="/dev"
              icon="🔧"
              label="Developer Tools"
            />
            <.mobile_nav_item
              :if={dev_routes?()}
              navigate="/dev/tools"
              icon="⚡"
              label="Git Workflow"
            />
            <.mobile_nav_item navigate="/swagger" icon="📖" label="Swagger API" />
            <.mobile_nav_item navigate="/health" icon="🔍" label="Health Checks" />
          </.mobile_nav_section>
        </div>
      </div>
    </nav>
    """
  end

  @doc """
  Renders a navigation item in dropdown menus.
  """
  attr :navigate, :string, default: nil
  attr :href, :string, default: nil
  attr :icon, :string, required: true
  attr :label, :string, required: true
  attr :description, :string, required: true
  attr :external, :boolean, default: false

  def nav_item(assigns) do
    ~H"""
    <.link
      {if @navigate, do: [navigate: @navigate], else: [href: @href]}
      target={if @external, do: "_blank", else: nil}
      class="flex items-start px-4 py-3 text-sm text-gray-300 hover:bg-gray-700 hover:text-white transition-colors duration-200 group"
    >
      <span class="text-lg mr-3 group-hover:scale-110 transition-transform duration-200">
        {@icon}
      </span>
      <div class="flex-1">
        <div class="font-medium">{@label}</div>
        <div class="text-xs text-gray-400 group-hover:text-gray-300">{@description}</div>
      </div>
      <svg
        :if={@external}
        class="w-4 h-4 ml-2 opacity-60"
        fill="none"
        stroke="currentColor"
        viewBox="0 0 24 24"
      >
        <path
          stroke-linecap="round"
          stroke-linejoin="round"
          stroke-width="2"
          d="M10 6H6a2 2 0 00-2 2v10a2 2 0 002 2h10a2 2 0 002-2v-4M14 4h6m0 0v6m0-6L10 14"
        >
        </path>
      </svg>
    </.link>
    """
  end

  @doc """
  Renders system status indicators.
  """
  attr :status, :map, default: %{}

  def status_indicators(assigns) do
    ~H"""
    <div class="flex items-center space-x-2">
      <!-- Blackboard Status -->
      <div class="flex items-center space-x-1 px-2 py-1 bg-gray-800 rounded-full">
        <div class="w-2 h-2 bg-green-400 rounded-full animate-pulse"></div>
        <span class="text-xs text-gray-400 hidden sm:block">Blackboard</span>
      </div>
      
    <!-- Agents Count -->
      <div class="flex items-center space-x-1 px-2 py-1 bg-gray-800 rounded-full">
        <span class="text-xs text-green-400 font-mono">{Map.get(@status, :agents_count, 0)}</span>
        <span class="text-xs text-gray-400 hidden sm:block">Agents</span>
      </div>
      
    <!-- System Health -->
      <div class="flex items-center space-x-1 px-2 py-1 bg-gray-800 rounded-full">
        <div class="w-2 h-2 bg-blue-400 rounded-full"></div>
        <span class="text-xs text-gray-400 hidden lg:block">System</span>
      </div>
    </div>
    """
  end

  @doc """
  Renders mobile navigation sections.
  """
  attr :title, :string, required: true
  slot :inner_block, required: true

  def mobile_nav_section(assigns) do
    ~H"""
    <div class="mb-4">
      <h3 class="text-xs font-semibold text-gray-400 uppercase tracking-wider mb-2 px-3">{@title}</h3>
      <div class="space-y-1">
        {render_slot(@inner_block)}
      </div>
    </div>
    """
  end

  @doc """
  Renders mobile navigation items.
  """
  attr :navigate, :string, required: true
  attr :icon, :string, required: true
  attr :label, :string, required: true

  def mobile_nav_item(assigns) do
    ~H"""
    <.link
      navigate={@navigate}
      class="flex items-center px-3 py-2 text-base font-medium text-gray-300 hover:text-white hover:bg-gray-700 rounded-md transition-colors duration-200"
    >
      <span class="text-lg mr-3">{@icon}</span>
      {@label}
    </.link>
    """
  end

  @doc """
  Renders breadcrumb navigation.
  """
  attr :items, :list, default: []

  def breadcrumbs(assigns) do
    ~H"""
    <nav :if={@items != []} class="flex items-center space-x-2 text-sm text-gray-500 mb-4">
      <.link navigate="/" class="hover:text-gray-700 transition-colors duration-200">
        🏠 Home
      </.link>
      <span :for={item <- @items} class="flex items-center">
        <svg class="w-4 h-4 mx-1" fill="currentColor" viewBox="0 0 20 20">
          <path
            fill-rule="evenodd"
            d="M7.293 14.707a1 1 0 010-1.414L10.586 10 7.293 6.707a1 1 0 011.414-1.414l4 4a1 1 0 010 1.414l-4 4a1 1 0 01-1.414 0z"
            clip-rule="evenodd"
          >
          </path>
        </svg>
        <.link
          :if={item[:navigate]}
          navigate={item.navigate}
          class="hover:text-gray-700 transition-colors duration-200"
        >
          {item.label}
        </.link>
        <span :if={!item[:navigate]} class="text-gray-700 font-medium">{item.label}</span>
      </span>
    </nav>
    """
  end
end
