# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :sig,
  ecto_repos: [Sig.Repo],
  generators: [timestamp_type: :utc_datetime]

# Nebulex caching configuration for markdown optimization (ADR-0039)
config :sig, Sig.Cache,
  gc_interval: :timer.hours(1),
  max_size: 1000,
  # 100MB default
  allocated_memory: 100_000_000

config :sig, Sig.Cache.Documents,
  # Disabled by default
  warm_on_startup: false,
  auto_invalidate: true,
  warm_types: [:adr, :idea, :requirement],
  default_ttl: :timer.hours(1)

# Configures the endpoint
config :sig, SigWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: SigWeb.ErrorHTML, json: SigWeb.ErrorJson],
    layout: false
  ],
  pubsub_server: Sig.PubSub,
  live_view: [signing_salt: "RpcCSrxV"]

# Configures the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :sig, Sig.Mailer, adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  sig: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required): the one pin in .tailwind-version, which
# scripts/tailwind.sh also reads for the Pages site (`sig site build`)
config :tailwind,
  version: Path.expand("../.tailwind-version", __DIR__) |> File.read!() |> String.trim(),
  sig: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__)
  ]

# Configures Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Configure LLM Client for multichat functionality
config :sig, Sig.LLM.Client,
  default_backend: :test,
  backends: %{
    openai: %{
      backend_type: :openai,
      model: "gpt-4",
      api_key: System.get_env("OPENAI_API_KEY"),
      timeout: 30_000,
      max_retries: 3
    },
    anthropic: %{
      backend_type: :anthropic,
      model: "claude-sonnet-5-5",
      api_key: System.get_env("ANTHROPIC_API_KEY"),
      timeout: 30_000,
      max_retries: 3
    },
    # Local servers; the model must be pulled (Ollama) or loaded (LM Studio) there
    ollama: %{
      backend_type: :ollama,
      model: "llama3.1:8b",
      base_url: System.get_env("OLLAMA_BASE_URL", "http://localhost:11434"),
      timeout: 120_000,
      max_retries: 3
    },
    lm_studio: %{
      backend_type: :lm_studio,
      model: "qwen/qwen3-8b",
      base_url: System.get_env("LM_STUDIO_BASE_URL", "http://localhost:1234"),
      timeout: 120_000,
      max_retries: 3
    },
    test: %{
      backend_type: :test,
      model: "test-model",
      responses: %{
        "hello" => "Hello there! I'm a test LLM backend. How can I help you today?",
        "how are you" =>
          "I'm doing great! Thanks for asking. I'm ready to assist with any questions.",
        "what can you do" =>
          "I can help with various tasks like answering questions, analyzing text, writing code, and much more!",
        "test" => "Test successful! The LLM client is working correctly.",
        "default" =>
          "I'm a test LLM backend. I can respond to various prompts. Try asking me anything!"
      }
    }
  },
  blackboard_integration: %{
    enabled: true,
    blackboard_id: "llm_interactions",
    log_requests: true,
    log_responses: true
  }

# Oban configuration
config :sig, Oban,
  repo: Sig.Repo,
  plugins: [
    {Oban.Plugins.Pruner, max_age: 86_400}
  ],
  queues: [
    default: 10,
    osint: 5,
    analysis: 3,
    reports: 2,
    maintenance: 1
  ]

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
