defmodule SigWeb.LLMManagementLiveTest do
  @moduledoc """
  The LLM management page (`/llm`) as a user sees it: each backend's health, circuit
  breaker and response time, the tabs, refreshing, listing models, testing a backend and
  the monitoring view.

  Not async: each test sets the LLM client's configuration and restores it afterwards.
  Provider backends answer from `Sig.LLMStub`.
  """

  use SigWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Sig.LLM.Client
  alias Sig.LLMStub

  @moduletag :capture_log

  @test_prompt "Hello! This is a test message. Please respond briefly."
  @long_answer String.duplicate("All systems nominal. ", 9)

  @backends %{
    test: %{
      backend_type: :test,
      model: "test-model-v1",
      responses: %{@test_prompt => @long_answer}
    },
    openai: %{backend_type: :openai, model: "gpt-4", api_key: "sk-test-0123456789abcdefghij"},
    anthropic: %{
      backend_type: :anthropic,
      model: "claude-sonnet-5-5",
      api_key: "sk-ant-api03-test-0123456789"
    },
    lm_studio: %{backend_type: :lm_studio, model: "qwen/qwen3-8b"}
  }

  setup do
    original = Application.get_env(:sig, Client)

    Application.put_env(:sig, Client,
      default_backend: :test,
      backends: @backends,
      blackboard_integration: %{enabled: false}
    )

    on_exit(fn -> Application.put_env(:sig, Client, original) end)

    # The page shows each backend's breaker, and a breaker another test opened answers
    # `:circuit_breaker_open` instead of the backend's own error
    Sig.DataCase.close_circuit_breakers()

    stub_providers(openai: 200)
    :ok
  end

  # OpenAI answers `openai_status` on its models list; Anthropic is rate limited; LM Studio
  # fails; Ollama is not configured at all
  defp stub_providers(openai: openai_status) do
    models = Enum.map(1..8, &%{"id" => "gpt-model-#{&1}"})

    LLMStub.stub(fn
      %{headers: %{"x-api-key" => _}} ->
        {429, %{"type" => "error", "error" => %{"type" => "rate_limit_error"}}}

      %{headers: %{"authorization" => _}} ->
        {openai_status, %{"data" => models, "error" => %{"message" => "status #{openai_status}"}}}

      _lm_studio ->
        {500, %{"error" => "model crashed"}}
    end)
  end

  # The backend's card on the overview
  defp card(view, name) do
    view
    |> render()
    |> Floki.parse_document!()
    |> Floki.find("div.overflow-hidden")
    |> Enum.find(&(&1 |> Floki.find("h3") |> Floki.text() |> String.trim() == name))
    |> Floki.raw_html()
  end

  defp eventually(view, text, attempts \\ 50) do
    html = render(view)

    cond do
      html =~ text -> html
      attempts == 0 -> flunk("#{inspect(text)} never appeared")
      true -> Process.sleep(20) && eventually(view, text, attempts - 1)
    end
  end

  describe "overview" do
    test "shows every backend with its health, circuit breaker and response time", %{conn: conn} do
      {:ok, view, html} = live(conn, "/llm")

      assert html =~ "LLM Management"

      for tab <- ["Overview", "Backends", "Testing", "Monitoring"] do
        assert has_element?(view, "button[phx-click='switch_tab']", tab)
      end

      for name <- ["Test Backend", "OpenAI", "Anthropic", "Ollama", "LM Studio"] do
        assert has_element?(view, "h3", name)
      end

      assert html =~ "Claude Opus, Sonnet and Haiku models"
      refute html =~ "Claude 3"

      test_card = card(view, "Test Backend")
      assert test_card =~ "Healthy"
      assert test_card =~ "Closed"
      assert test_card =~ ~r/\d+ms/
      assert test_card =~ "Last Checked"

      assert card(view, "OpenAI") =~ "Healthy"
      assert card(view, "Anthropic") =~ "Degraded"

      ollama = card(view, "Ollama")
      assert ollama =~ "Unhealthy"
      assert ollama =~ "{:unknown_backend, :ollama}"

      lm_studio = card(view, "LM Studio")
      assert lm_studio =~ "Unhealthy"
      assert lm_studio =~ ":lm_studio_not_running"
    end

    test "Refresh All checks every backend again", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/llm")
      assert card(view, "OpenAI") =~ "Healthy"

      stub_providers(openai: 401)
      view |> element("button[phx-click='refresh_status']") |> render_click()

      openai = card(view, "OpenAI")
      assert openai =~ "Unhealthy"
      assert openai =~ ":authentication_failed"
    end

    test "refreshes one backend, and the periodic refresh checks them all", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/llm")

      stub_providers(openai: 503)

      view
      |> element("button[phx-click='refresh_backend'][phx-value-backend='openai']")
      |> render_click()

      assert card(view, "OpenAI") =~ "Degraded"

      stub_providers(openai: 200)
      send(view.pid, :refresh_status)
      assert card(view, "OpenAI") =~ "Healthy"
    end

    test "ignores a backend it does not know, without making an atom of it", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/llm")
      name = "backend_#{System.unique_integer([:positive])}"

      for event <- ["refresh_backend", "test_backend", "list_models"] do
        assert render_click(view, event, %{"backend" => name}) =~ "LLM Management"
      end

      assert_raise ArgumentError, fn -> String.to_existing_atom(name) end

      send(view.pid, :an_unrelated_message)
      assert card(view, "Test Backend") =~ "Healthy"
    end
  end

  describe "tabs" do
    test "switch with a patch, by URL too, and fall back to the overview", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/llm")

      view |> element("button[phx-click='switch_tab']", "Backends") |> render_click()
      assert_patch(view, "/llm?tab=backends")
      assert render(view) =~ "No models loaded"

      render_click(view, "switch_tab", %{"tab" => "bogus"})
      assert_patch(view, "/llm?tab=overview")

      {:ok, _view, html} = live(conn, "/llm/monitoring")
      assert html =~ "Backend Health Status"

      {:ok, _view, html} = live(conn, "/llm?tab=bogus")
      assert html =~ "Last Checked"
      refute html =~ "Backend Health Status"
    end
  end

  describe "backends tab" do
    test "lists a backend's models", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/llm?tab=backends")

      html =
        view
        |> element("button[phx-click='list_models'][phx-value-backend='test']")
        |> render_click()

      assert html =~ "Available Models (2)"
      assert html =~ "test-model-v1"
      assert html =~ "test-model-v2"
      assert html =~ "4,096 tokens"
      assert html =~ "8,192 tokens"
      assert html =~ "function_calling"
    end

    test "shows six models and counts the rest", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/llm?tab=backends")

      html = render_click(view, "list_models", %{"backend" => "openai"})

      assert html =~ "Available Models (8)"
      assert html =~ "gpt-model-6"
      refute html =~ "gpt-model-7"
      assert html =~ "and 2 more models"
    end

    test "says why it could not list a backend's models, until it can", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/llm?tab=backends")

      html = render_click(view, "list_models", %{"backend" => "ollama"})
      assert html =~ "Could not list models: {:unknown_backend, :ollama}"

      html = render_click(view, "list_models", %{"backend" => "lm_studio"})
      assert html =~ "Could not list models: :service_unavailable"

      stub_providers(openai: 500)
      html = render_click(view, "list_models", %{"backend" => "openai"})
      assert length(String.split(html, "Could not list models: :service_unavailable")) == 3

      # OpenAI's error goes once its models are listed; LM Studio's stays
      stub_providers(openai: 200)
      html = render_click(view, "list_models", %{"backend" => "openai"})
      assert html =~ "Available Models (8)"
      assert length(String.split(html, "Could not list models: :service_unavailable")) == 2
    end
  end

  describe "testing tab" do
    test "tests a backend with a prompt and shows its answer", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/llm?tab=testing")
      assert render(view) =~ "No test results yet"

      html =
        view
        |> element("button[phx-click='test_backend'][phx-value-backend='test']")
        |> render_click()

      assert html =~ "Testing..." or html =~ "Success"

      html = eventually(view, "Success")
      assert html =~ "test-model-v1"
      # the answer, cut at 150 characters
      assert html =~ String.slice(@long_answer, 0, 150) <> "..."
      # 13 prompt tokens and 47 answer tokens
      assert html =~ ~r/Tokens<\/span>\s*<span[^>]*>\s*60\s*</
    end

    test "shows why a backend failed its test", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/llm?tab=testing")

      render_click(view, "test_backend", %{"backend" => "anthropic"})

      html = eventually(view, "Failed")
      assert html =~ ":rate_limit_exceeded"
    end
  end

  describe "monitoring tab" do
    test "shows each backend's health and circuit breaker", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/llm?tab=monitoring")

      assert html =~ "Real-time Monitoring"
      assert html =~ "Backend Health Status"
      assert html =~ "Circuit Breaker Status"

      for name <- ["Test Backend", "OpenAI", "Anthropic", "Ollama", "LM Studio"] do
        assert html =~ name
      end

      assert html =~ "Degraded"
      assert html =~ "Unhealthy"
      assert html =~ "Closed"
    end
  end
end
