defmodule SigWeb.ChatLiveTest do
  # Sig.Chat is the application's process and its ETS tables are shared, so these tests
  # run alone
  use SigWeb.ConnCase

  import Phoenix.LiveViewTest
  alias Sig.Chat

  setup do
    :ets.delete_all_objects(:chat_messages)
    :ets.delete_all_objects(:chat_agents)

    Chat.agent_status("test-agent", :online)
    Chat.send_message("system", "Welcome to the chat!", "#general")

    :ok
  end

  describe "Chat LiveView" do
    test "mounts on #general", %{conn: conn} do
      {:ok, view, html} = live(conn, "/chat")

      assert html =~ "Multi-Agent Chat"
      assert html =~ "Welcome to the chat!"
      assert has_element?(view, "#channel-form option[selected]", "#general")
    end

    test "displays existing messages", %{conn: conn} do
      Chat.send_message("user1", "Hello everyone!", "#general")

      {:ok, _view, html} = live(conn, "/chat")

      assert html =~ "Hello everyone!"
      assert html =~ "user1"
    end

    test "counts and lists the agents online, leaving out the offline ones", %{conn: conn} do
      Chat.agent_status("agent1", :online)
      Chat.agent_status("agent2", :online)
      Chat.agent_status("agent3", :offline)

      {:ok, view, _html} = live(conn, "/chat")

      # test-agent, agent1, agent2 and the viewer itself
      assert view |> element("#online-count") |> render() =~ "4 agents online"
      assert has_element?(view, "#online-agents li", "agent1")
      assert has_element?(view, "#online-agents li", ~r/user-\d+/)
      refute has_element?(view, "#online-agents li", "agent3")
    end

    test "says agent, not agents, when the viewer is alone", %{conn: conn} do
      Chat.agent_status("test-agent", :offline)

      {:ok, view, _html} = live(conn, "/chat")

      assert view |> element("#online-count") |> render() =~ "1 agent online"
    end

    test "lists a joined channel in the channel selector", %{conn: conn} do
      on_exit(fn -> :ets.delete(:chat_channels, "#custom-channel") end)
      Chat.join_channel("user", "#custom-channel")

      {:ok, view, _html} = live(conn, "/chat")

      assert has_element?(view, "#channel-form option[value='custom-channel']")
    end

    test "sends a message under the viewer's name", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      view
      |> form("#message-form", message: "Test message")
      |> render_submit()

      {:ok, messages} = Chat.get_messages("#general")
      sent = List.last(messages)
      assert sent.content == "Test message"
      assert sent.sender =~ ~r/\Auser-\d+\z/

      html = render(view)
      assert html =~ "Test message"
      assert html =~ sent.sender
      # A plain message carries no type badge
      refute has_element?(view, "#messages-area span.rounded-full", "message")
    end

    test "sends nothing for a blank message", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      view
      |> form("#message-form", message: "   ")
      |> render_submit()

      assert {:ok, [%{content: "Welcome to the chat!"}]} = Chat.get_messages("#general")
    end

    test "switches channels with the selector", %{conn: conn} do
      Chat.send_message("user", "Debug message", "#debug")

      {:ok, view, _html} = live(conn, "/chat")

      view
      |> form("#channel-form", channel: "debug")
      |> render_change()

      assert_patch(view, "/chat/rooms/debug")
      html = render(view)
      assert html =~ "Debug message"
      refute html =~ "Welcome to the chat!"
    end

    test "handles IRC commands", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      view
      |> form("#message-form", message: "/help")
      |> render_submit()

      assert has_element?(view, "#irc-help", "Available IRC Commands")
    end
  end

  describe "Chat LiveView with specific channel" do
    test "loads specific channel messages", %{conn: conn} do
      Chat.send_message("user", "Agent message", "#agents")

      {:ok, view, html} = live(conn, "/chat/rooms/agents")

      assert html =~ "Agent message"
      assert has_element?(view, "#channel-form option[selected]", "#agents")
    end
  end

  describe "Real-time updates" do
    test "shows a message another process sends to the channel", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      Task.async(fn -> Chat.send_message("other-user", "Real-time message", "#general") end)
      |> Task.await()

      assert render(view) =~ "Real-time message"
    end

    test "leaves out a message sent to another channel", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      Chat.send_message("other-user", "Elsewhere", "#debug")

      refute render(view) =~ "Elsewhere"
    end

    test "shows a message heard twice once", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      {:ok, message} = Chat.send_message("other-user", "Only once", "#general")
      send(view.pid, {:chat_message, message})

      assert render(view) |> String.split("Only once") |> length() == 2
    end

    test "updates the count when an agent comes online", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")
      assert view |> element("#online-count") |> render() =~ "2 agents online"

      Chat.agent_status("new-agent", :online)
      # A call after the cast: Sig.Chat has broadcast the change by the time it answers
      Chat.list_agents()

      assert view |> element("#online-count") |> render() =~ "3 agents online"
      assert has_element?(view, "#online-agents li", "new-agent")
    end

    test "takes a viewer offline when its view goes away", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")
      {:ok, other, _html} = live(conn, "/chat")
      Chat.list_agents()
      assert view |> element("#online-count") |> render() =~ "3 agents online"

      GenServer.stop(other.pid)
      Chat.list_agents()

      assert view |> element("#online-count") |> render() =~ "2 agents online"
    end
  end

  describe "LLM replies" do
    @describetag :capture_log

    setup do
      config = Application.get_env(:sig, Sig.LLM.Client)
      on_exit(fn -> Application.put_env(:sig, Sig.LLM.Client, config) end)

      {:ok, llm_config: config}
    end

    defp anthropic_key(config, key) do
      Application.put_env(
        :sig,
        Sig.LLM.Client,
        put_in(config, [:backends, :anthropic, :api_key], key)
      )
    end

    test "#claude answers a message with the LLM's reply", %{conn: conn, llm_config: config} do
      anthropic_key(config, "sk-ant-test-" <> String.duplicate("0", 24))
      Sig.CircuitBreaker.reset(:llm_circuit_breaker_anthropic)

      Sig.LLMStub.respond(200, %{
        "id" => "msg_1",
        "type" => "message",
        "role" => "assistant",
        "model" => "claude-sonnet-5-5",
        "content" => [%{"type" => "text", "text" => "Hello from the stub"}],
        "stop_reason" => "end_turn",
        "usage" => %{"input_tokens" => 3, "output_tokens" => 4}
      })

      # Sig.Chat makes the request, so it may use this test's stub
      Req.Test.allow(Sig.LLM.HTTP, self(), Process.whereis(Chat))

      {:ok, view, _html} = live(conn, "/chat/rooms/claude")

      view
      |> form("#message-form", message: "Hello Claude")
      |> render_submit()

      render_async(view, 5_000)
      html = render(view)

      assert html =~ "Hello Claude"
      assert html =~ "Hello from the stub"
      assert html =~ "7 tokens"
      refute html =~ "The assistant could not answer"
      assert %{path: "/v1/messages"} = Sig.LLMStub.next_request()
    end

    test "#claude posts the LLM's failure and tells the viewer", %{
      conn: conn,
      llm_config: config
    } do
      anthropic_key(config, nil)

      {:ok, view, _html} = live(conn, "/chat/rooms/claude")

      view
      |> form("#message-form", message: "Hello Claude")
      |> render_submit()

      render_async(view, 5_000)
      html = render(view)

      assert html =~ "Hello Claude"
      assert html =~ "Sorry, I encountered an error"
      assert view |> element("#flash-error") |> render() =~ "The assistant could not answer"
    end

    test "Ask AI asks the chosen backend about the typed message", %{
      conn: conn,
      llm_config: config
    } do
      anthropic_key(config, nil)
      {:ok, view, _html} = live(conn, "/chat")

      view
      |> element("#message-form input[name='message']")
      |> render_change(%{"_target" => ["message"], "message" => "What is up?"})

      view
      |> element("button[phx-click='ask_llm'][phx-value-backend='anthropic']")
      |> render_click()

      render_async(view, 5_000)
      html = render(view)

      assert html =~ "What is up?"
      assert html =~ "Sorry, I encountered an error"
      assert view |> element("#message-form input[name='message']") |> render() =~ ~s(value="")
    end

    test "Ask AI asks nothing of a backend it does not offer", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/chat")

      render_click(view, "ask_llm", %{"backend" => "unknown", "message" => "What is up?"})

      assert {:ok, [%{content: "Welcome to the chat!"}]} = Chat.get_messages("#general")
    end
  end
end
