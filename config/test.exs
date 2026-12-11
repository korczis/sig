import Config

# Configure Memento for blackboard persistence (using https://hexdocs.pm/memento/readme.html)
config :memento,
  dir: "./memento/test"

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :sig, Sig.Repo,
  username: "postgres",
  password: "postgres",
  hostname: System.get_env("DATABASE_HOST", "localhost"),
  database: "sig_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :sig, SigWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "Z2E6Co5FfoiZ0pw4NbhPv02lItGaTSfja/xDQiE93JpaUPXp77HiCpzQhTxqysDD",
  server: false

# In test we don't send emails
config :sig, Sig.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# OSINT HTTP never reaches the network in tests: requests go through `Sig.ReqStub`
# (test/support/req_stub.ex), which runs the test's `Req.Test` stub
# (`Req.Test.stub(Sig.OSINT.HTTPClient, fn conn -> ... end)`) and answers `econnrefused`
# when the test registered none. Set OSINT_NETWORK_TESTS=true to run the
# `:network_required` real-world tests against the live services instead.
unless System.get_env("OSINT_NETWORK_TESTS") == "true" do
  config :sig, Sig.OSINT.HTTPClient, req_options: [plug: {Sig.ReqStub, Sig.OSINT.HTTPClient}]

  config :sig, Sig.OSINT.Storage.MeiliSearch,
    req_options: [plug: {Sig.ReqStub, Sig.OSINT.Storage.MeiliSearch}]
end

# LLM providers are never called from tests, with no switch to turn that off: every
# backend request (`Sig.LLM.HTTP`) runs the test's `Req.Test.stub(Sig.LLM.HTTP, ...)`, and
# meets an unreachable provider (`econnrefused`) when the test registered none.
config :sig, Sig.LLM.HTTP, req_options: [plug: {Sig.ReqStub, Sig.LLM.HTTP}]

# The LLM backends of the tests, the same in every shell: fixed fake keys of the right format
# and the local servers' default URLs, never a value read from the environment (config.exs
# reads OPENAI_API_KEY, ANTHROPIC_API_KEY, OLLAMA_BASE_URL and LM_STUDIO_BASE_URL). A test
# that needs a missing key sets its own configuration. `backends` is a map, which Config
# replaces rather than merges, so every backend is listed here.
config :sig, Sig.LLM.Client,
  default_backend: :test,
  backends: %{
    openai: %{
      backend_type: :openai,
      model: "gpt-4",
      api_key: "sk-test-fake-openai-key-0123456789",
      timeout: 30_000,
      max_retries: 3
    },
    anthropic: %{
      backend_type: :anthropic,
      model: "claude-sonnet-5-5",
      api_key: "sk-ant-test-fake-anthropic-key-0123456789",
      timeout: 30_000,
      max_retries: 3
    },
    ollama: %{
      backend_type: :ollama,
      model: "llama3.1:8b",
      base_url: "http://localhost:11434",
      timeout: 120_000,
      max_retries: 3
    },
    lm_studio: %{
      backend_type: :lm_studio,
      model: "qwen/qwen3-8b",
      base_url: "http://localhost:1234",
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
  }

# Oban runs no queues, plugins or peers in tests: jobs are only inserted, and asserted
# with `Oban.Testing`. Its producers would otherwise poll the database outside the SQL
# sandbox, crash on ownership errors and take the Repo down with them.
config :sig, Oban, testing: :manual

# TelemetryUI flushes its write buffer into Postgres on a timer, outside the SQL sandbox.
# It is kept out of the test supervision tree (see `Sig.Application`).
config :sig, :telemetry_ui_enabled, false

# SigWeb.Telemetry's poller does not query the database in tests: under the shared SQL
# sandbox it would borrow a running test's connection, and a test that ends during the
# query takes that connection down ("owner exited").
config :sig, :telemetry_database_health, false

# Mount the development routes (`/dev/ide`, `/dev/dashboard`) so that tests reach them.
config :sig, dev_routes: true

# /docs (SigWeb.DocumentationController) reads the checkout; a release reads the
# priv/documentation its image fills
config :sig, :documentation_root, Path.expand("..", __DIR__)

# KuzuDB.initialize/0 creates its database directory outside the repository in tests
config :sig, :kuzu_db_path, Path.join(System.tmp_dir!(), "sig_kuzu_db_test")

# Server-sent event streams end after 100 ms without a message, so a test request returns
config :sig, SigWeb.SSE, heartbeat_interval: 50, timeout: 100
