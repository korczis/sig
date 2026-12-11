defmodule SigWeb.Router do
  use SigWeb, :router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {SigWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  pipeline :api do
    plug :accepts, ["json"]
    plug OpenApiSpex.Plug.PutApiSpec, module: SigWeb.ApiSpec
  end

  # The blackboard API: optional bearer authentication, 100 requests a minute per client
  pipeline :api_rate_limited do
    plug SigWeb.Plugs.BearerAuth, required: false
    plug SigWeb.Plugs.RateLimit, limit: 100, window_ms: 60_000
  end

  # Liveness and readiness probes (JSON). Declared before the browser scope, whose
  # `/health/:tab` (HealthLive) would otherwise take these paths; `/health` itself is the
  # HealthLive dashboard and `/api/health` the JSON status.
  scope "/health", SigWeb do
    pipe_through :api

    get "/live", HealthController, :live
    get "/ready", HealthController, :ready
  end

  scope "/", SigWeb do
    pipe_through :browser

    get "/", PageController, :home

    # OSINT routes
    live "/osint", OsintLive.Index, :index
    live "/osint/search", OSINTLive.Search, :index

    # Labs routes
    live "/labs", LabsLive.Index, :index
    live "/labs/:category", LabsLive.Index, :category
    live "/labs/:category/:scenario", LabsLive.Index, :scenario

    # Blackboard routes
    live "/blackboard", BlackboardLive.Index, :index

    # Chat routes
    live "/chat", ChatLive, :index
    live "/chat/rooms/:channel", ChatLive, :room
    # Former channel URLs, redirected to the canonical /chat/rooms/:channel
    get "/chat/:channel", RedirectController, :chat_room
    get "/ai-chat/:channel", RedirectController, :chat_room

    # Direct message routes
    live "/dm", DirectMessageLive, :index
    live "/dm/:recipient", DirectMessageLive, :conversation
    live "/dm/:recipient/:backend", DirectMessageLive, :ai_conversation

    # Ideas routes
    live "/ideas", IdeasLive.Index, :index

    # Garden routes
    live "/garden", GardenLive.Index, :index

    # E2E Demo routes
    live "/demo", DemoLive.Index, :index

    # License routes
    live "/license", LicenseLive.Index, :index
    live "/license/:section", LicenseLive.Index, :section

    # Monitoring routes
    live "/monitoring", MonitoringLive.Index, :index
    live "/monitoring/:tab", MonitoringLive.Index, :tab

    # LLM management routes
    live "/llm", LLMManagementLive, :index
    live "/llm/:tab", LLMManagementLive, :index

    # System dashboard routes
    live "/dashboard", DashboardLive, :index
    live "/dashboard/:tab", DashboardLive, :index

    # New dashboard routes
    live "/health", HealthLive, :index
    live "/health/:tab", HealthLive, :index
    live "/coverage", CoverageLive, :index
    live "/coverage/:tab", CoverageLive, :index
    live "/revenue", RevenueLive, :index
    live "/revenue/:tab", RevenueLive, :index
    live "/traits", TraitsLive.Index, :index
    get "/swagger", SwaggerController, :index

    # Governance browsers
    live "/adrs", AdrsLive, :index
    live "/adrs/:id", AdrsLive, :show
    live "/requirements", RequirementsLive, :index
    live "/requirements/:id", RequirementsLive, :show

    # In-app documentation browser (`/docs` serves the static build, ADR-0052)
    live "/documentation", DocsLive, :index

    # Descriptive aliases of the routes above
    live "/system-dashboard", DashboardLive, :index
    live "/multi-agent-chat", ChatLive, :index
    live "/messages", DirectMessageLive, :index
    live "/messages/:recipient", DirectMessageLive, :conversation
    live "/ai-assistant/:recipient/:backend", DirectMessageLive, :ai_conversation
    live "/knowledge-base", BlackboardLive.Index, :index
    live "/projects", GardenLive.Index, :index
    live "/ai-management", LLMManagementLive, :index
    live "/llm-backends", LLMManagementLive, :index
  end

  # Static documentation routes (ADR-0052 implementation)
  scope "/docs", SigWeb do
    pipe_through :browser

    # Serve static documentation files
    get "/", DocumentationController, :docs_index
    get "/readme", DocumentationController, :readme
    get "/mvp", DocumentationController, :mvp
    get "/agents", DocumentationController, :agents
    get "/claude", DocumentationController, :claude

    # ADR routes
    get "/adrs", DocumentationController, :adrs_index
    get "/adrs/:adr_file", DocumentationController, :adr_file
  end

  # Other scopes may use custom stacks.
  scope "/api", SigWeb do
    pipe_through :api

    # Health check endpoints
    get "/health", HealthController, :index
    get "/health/live", HealthController, :live
    get "/health/ready", HealthController, :ready

    # Chat with an LLM backend
    post "/chat/:channel/message", ChatController, :create

    # OSINT API endpoints
    scope "/osint", API do
      # Provider management
      get "/providers", OSINTController, :list_providers
      get "/providers/:provider_id", OSINTController, :get_provider

      # Search functionality
      post "/search", OSINTController, :search

      # Entity operations
      get "/entity/:entity_id", OSINTController, :get_entity
      get "/entity/:entity_id/relationships", OSINTController, :get_entity_relationships
      get "/entity/:entity_id/documents", OSINTController, :get_entity_documents
    end

    # Blackboard API endpoints
    scope "/blackboard" do
      pipe_through :api_rate_limited

      post "/emit", BlackboardController, :emit
      get "/messages", BlackboardController, :messages
      get "/subscribe", BlackboardController, :subscribe
      get "/health", BlackboardController, :health
      get "/stats", BlackboardController, :stats
      get "/entries", BlackboardController, :entries
    end

    # Search API endpoints
    scope "/search" do
      get "/", Api.SearchController, :search
      get "/suggestions", Api.SearchController, :suggestions
      get "/stats", Api.SearchController, :stats
      get "/agents/:agent_id", Api.SearchController, :search_agent
      get "/llm", Api.SearchController, :search_llm
      get "/:index", Api.SearchController, :search_index
    end
  end

  # OpenAPI documentation: the specification derived from the routes and controller
  # operations (SigWeb.ApiSpec), and Swagger UI over it
  scope "/api" do
    pipe_through :api

    get "/openapi.json", OpenApiSpex.Plug.RenderSpec, []

    get "/swagger", OpenApiSpex.Plug.SwaggerUI,
      path: "/api/openapi.json",
      title: "Sig API - Blackboard & LLM Integration"
  end

  # Enable LiveDashboard in development
  if Application.compile_env(:sig, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: SigWeb.Telemetry
      live "/ide", SigWeb.IDELive.Workspace, :index
    end

    # Developer workflow: these run the mix tasks, git commands and code they are given, so
    # they exist only where dev_routes is set (development and test), never in production
    scope "/", SigWeb do
      pipe_through :browser

      live "/dev", DevLive, :index
      live "/dev/tools", DevToolsLive, :index
      live "/dev/tools/:tab", DevToolsLive, :index
      live "/dev/tasks/:task", DevTaskLive, :show
      live "/dev/tasks/:task/stream", DevTaskLive, :stream
      live "/developer-tools", DevLive, :index
      live "/development-tools", DevToolsLive, :index
    end
  end
end
