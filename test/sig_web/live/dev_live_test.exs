defmodule SigWeb.DevLiveTest do
  @moduledoc """
  Integration tests for the DevLive chat functionality.

  Tests the complete chat workflow including:
  - Page rendering
  - Backend selection
  - Message sending
  - Response handling
  - Error handling
  """

  use SigWeb.ConnCase
  import Phoenix.LiveViewTest

  describe "DevLive chat functionality" do
    test "renders chat interface correctly", %{conn: conn} do
      {:ok, view, html} = live(conn, "/dev")

      # Check that the page renders with chat interface
      assert html =~ "LLM Multichat"
      assert html =~ "Test different LLM backends"
      assert html =~ "🧪 Test"
      assert html =~ "🤖 OpenAI"
      assert html =~ "🧠 Anthropic"

      # Check that form elements are present
      assert has_element?(view, "form[phx-submit='send_message']")
      assert has_element?(view, "select[name='backend']")
      assert has_element?(view, "input[name='message']")
      assert has_element?(view, "button[type='submit']")
    end

    test "backend selection maintains state", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev")

      # Initial state should have test backend selected
      assert has_element?(view, "option[value='test'][selected]")

      # Change to OpenAI backend
      view
      |> element("select[name='backend']")
      |> render_change(%{backend: "openai"})

      # Verify OpenAI is now selected
      assert has_element?(view, "option[value='openai'][selected]")

      # Type in message input - backend should stay selected
      view
      |> element("input[name='message']")
      |> render_change(%{message: "test message"})

      # Backend should still be OpenAI
      assert has_element?(view, "option[value='openai'][selected]")
    end

    test "sends message with test backend", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev")

      # Ensure test backend is selected (default)
      assert has_element?(view, "option[value='test'][selected]")

      # Send a message
      view
      |> form("form[phx-submit='send_message']", %{message: "Who are you?"})
      |> render_submit()

      # The test backend answers at once; the loading indicator is gone with the answer
      render_async(view)
      html = render(view)

      assert html =~ "Who are you?"
      assert html =~ "Quick test response!"
      refute has_element?(view, "#chat-loading")
    end

    test "handles empty message gracefully", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev")

      # Try to send empty message
      view
      |> form("form[phx-submit='send_message']", %{message: ""})
      |> render_submit()

      # Should not trigger loading or add to chat history: the empty chat's prompt stays
      refute has_element?(view, "#chat-loading")
      assert render(view) =~ "Start a conversation with an LLM backend"
    end

    test "takes only a backend the selector offers", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev")

      view
      |> element("select[name='backend']")
      |> render_change(%{backend: "not_a_backend"})

      assert has_element?(view, "option[value='test'][selected]")
    end

    test "clears chat history", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev")

      # Send a message first
      view
      |> form("form[phx-submit='send_message']", %{message: "Hello"})
      |> render_submit()

      # Wait for the test backend's answer, so nothing is pending when the chat is cleared
      render_async(view)
      refute has_element?(view, "#chat-loading")

      # Clear chat
      view
      |> element("button[phx-click='clear_chat']")
      |> render_click()

      # Check that chat is cleared
      html = render(view)
      assert html =~ "Start a conversation with an LLM backend"
      refute html =~ "Hello"
    end

    # The OpenAI request fails (no stub answers it) and the client logs that at warning level
    @tag :capture_log
    test "shows different backends in chat history", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev")

      # Send message with test backend
      view
      |> form("form[phx-submit='send_message']", %{message: "Hello test"})
      |> render_submit()

      # Wait for test response
      assert_eventually(fn ->
        html = render(view)
        html =~ "Hello test" and html =~ "test"
      end)

      # Change to OpenAI backend
      view
      |> element("select[name='backend']")
      |> render_change(%{backend: "openai"})

      # Send message with OpenAI backend
      view
      |> form("form[phx-submit='send_message']", %{message: "Hello OpenAI"})
      |> render_submit()

      # Wait for OpenAI response (might be error due to test environment)
      assert_eventually(fn ->
        html = render(view)
        html =~ "Hello OpenAI" and html =~ "openai"
      end)

      # Verify both messages in history with correct backend labels
      html = render(view)
      assert html =~ "Hello test"
      assert html =~ "Hello OpenAI"
    end

    test "handles LLM backend errors gracefully", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev")

      # Select OpenAI backend (likely to fail in test environment)
      view
      |> element("select[name='backend']")
      |> render_change(%{backend: "openai"})

      # Send a message; the failed request is logged at warning level
      log =
        ExUnit.CaptureLog.capture_log(fn ->
          view
          |> form("form[phx-submit='send_message']", %{message: "Test error handling"})
          |> render_submit()

          # Wait for error response
          assert_eventually(fn ->
            html = render(view)

            html =~ "Test error handling" and
              (html =~ "Error:" or html =~ "⚠️ Error")
          end)
        end)

      assert log =~ "LLM request failed"

      # Check that error is displayed properly
      html = render(view)
      assert html =~ "⚠️ Error"
    end

    test "shows typing indicators", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev")

      # Check typing indicator functionality (if enabled)
      # This tests the infrastructure even if not actively used
      send(view.pid, {:agent_typing, "test-agent"})

      html = render(view)
      assert html =~ "test-agent is typing..."

      # Typing indicator should clear after timeout
      # Wait for clear timeout
      :timer.sleep(1600)
      html = render(view)
      refute html =~ "test-agent is typing..."
    end
  end

  describe "DevLive system status" do
    test "displays system information", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev")

      # Check system status cards
      assert html =~ "System Status"
      assert html =~ "Elixir"
      assert html =~ "OTP"
      assert html =~ "Environment"
      assert html =~ "LLM Status"
    end

    test "shows mix tasks section", %{conn: conn} do
      {:ok, view, html} = live(conn, "/dev")

      # Check mix tasks section
      assert html =~ "Mix Tasks"
      assert html =~ "mix precommit"
      assert html =~ "mix test"
      assert html =~ "mix compile"
      assert html =~ "mix docs.sync"

      # Test that mix task buttons are clickable
      assert has_element?(view, "button[phx-click='run_mix_task']")
    end

    test "toggles development guidelines", %{conn: conn} do
      {:ok, view, html} = live(conn, "/dev")

      # Guidelines should be collapsed by default
      refute html =~ "Required: mix precommit"

      # Click to expand guidelines
      view
      |> element("button[phx-click='toggle_guidelines']")
      |> render_click()

      html = render(view)
      assert html =~ "Required: mix precommit"
      assert html =~ "ADR Compliance"
      assert html =~ "Alpine Workflow"

      # Click to collapse again
      view
      |> element("button[phx-click='toggle_guidelines']")
      |> render_click()

      html = render(view)
      refute html =~ "Required: mix precommit"
    end
  end

  # Helper function for waiting on async operations
  describe "DevLive chat while the LLM answers" do
    @describetag :capture_log

    setup %{conn: conn} do
      config = Application.get_env(:sig, Sig.LLM.Client)
      on_exit(fn -> Application.put_env(:sig, Sig.LLM.Client, config) end)

      key = "sk-ant-test-" <> String.duplicate("0", 24)

      Application.put_env(
        :sig,
        Sig.LLM.Client,
        put_in(config, [:backends, :anthropic, :api_key], key)
      )

      Sig.CircuitBreaker.reset(:llm_circuit_breaker_anthropic)

      # The request waits until the test sends :release to the process the stub runs in; the
      # view's task finds this test's stub through $callers
      test_pid = self()

      Sig.LLMStub.stub(fn _request ->
        send(test_pid, {:llm_blocked, self()})

        receive do
          :release ->
            {200,
             %{
               "id" => "msg_1",
               "type" => "message",
               "role" => "assistant",
               "model" => "claude-sonnet-5-5",
               "content" => [%{"type" => "text", "text" => "Hello from the stub"}],
               "stop_reason" => "end_turn",
               "usage" => %{"input_tokens" => 3, "output_tokens" => 4}
             }}
        end
      end)

      {:ok, view, _html} = live(conn, "/dev")
      view |> element("select[name='backend']") |> render_change(%{backend: "anthropic"})

      view
      |> form("form[phx-submit='send_message']", %{message: "Hello"})
      |> render_submit()

      assert_receive {:llm_blocked, request_pid}, 5_000

      {:ok, view: view, request_pid: request_pid}
    end

    test "shows the loading indicator until the answer comes", %{view: view, request_pid: pid} do
      assert has_element?(view, "#chat-loading", "Generating response...")

      send(pid, :release)
      render_async(view, 5_000)

      assert render(view) =~ "Hello from the stub"
      refute has_element?(view, "#chat-loading")
    end

    test "clearing stops the pending request", %{view: view, request_pid: pid} do
      request = Process.monitor(pid)

      view |> element("button[phx-click='clear_chat']") |> render_click()

      # The request is stopped, not left to answer into the cleared chat
      assert_receive {:DOWN, ^request, :process, ^pid, _reason}, 1_000

      refute has_element?(view, "#chat-loading")
      assert render(view) =~ "Start a conversation with an LLM backend"

      render_async(view, 5_000)

      html = render(view)
      refute html =~ "Hello from the stub"
      assert html =~ "Start a conversation with an LLM backend"
    end
  end

  defp assert_eventually(assertion_fn, timeout \\ 5000) do
    assert_eventually(assertion_fn, timeout, 50)
  end

  defp assert_eventually(assertion_fn, timeout, interval) when timeout > 0 do
    if assertion_fn.() do
      :ok
    else
      :timer.sleep(interval)
      assert_eventually(assertion_fn, timeout - interval, interval)
    end
  end

  defp assert_eventually(_assertion_fn, _timeout, _interval) do
    flunk("Assertion failed within timeout")
  end
end
