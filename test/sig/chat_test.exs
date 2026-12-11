defmodule Sig.ChatTest do
  # Sig.Chat is the application's process and its ETS tables are shared, so these tests
  # run alone
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Sig.Chat

  require Logger

  setup do
    assert Process.whereis(Chat), "Sig.Chat is started by Sig.Application"

    :ets.delete_all_objects(:chat_messages)
    :ets.delete_all_objects(:chat_agents)

    :ok
  end

  describe "send_message/3" do
    test "sends a message successfully" do
      assert {:ok, message} = Chat.send_message("user", "Hello world", "#general")

      assert message.sender == "user"
      assert message.content == "Hello world"
      assert message.channel == "#general"
      assert message.type == :message
      assert is_binary(message.id)
      assert %DateTime{} = message.timestamp
    end

    test "stores message in ETS" do
      {:ok, message} = Chat.send_message("user", "Test message", "#test")

      # The stored row is the message returned, keyed by its id
      assert :ets.tab2list(:chat_messages) == [{message.id, message}]
      assert message.content == "Test message"
      assert message.channel == "#test"
    end

    test "broadcasts message to PubSub" do
      # Subscribe to messages
      Phoenix.PubSub.subscribe(Sig.PubSub, "chat:messages")

      {:ok, message} = Chat.send_message("user", "Broadcast test", "#general")

      assert_receive {:chat_message, ^message}
    end
  end

  describe "get_messages/2" do
    test "returns messages for a channel" do
      # Send some messages
      Chat.send_message("user1", "Message 1", "#general")
      Chat.send_message("user2", "Message 2", "#general")
      Chat.send_message("user3", "Message 3", "#other")

      {:ok, messages} = Chat.get_messages("#general")

      assert length(messages) == 2
      assert Enum.all?(messages, &(&1.channel == "#general"))
    end

    test "respects limit parameter" do
      # Send 5 messages
      for i <- 1..5 do
        Chat.send_message("user", "Message #{i}", "#general")
      end

      {:ok, messages} = Chat.get_messages("#general", 3)

      assert length(messages) == 3
    end

    test "returns messages in chronological order" do
      Chat.send_message("user", "First message", "#general")
      # Ensure different timestamps
      Process.sleep(10)
      Chat.send_message("user", "Second message", "#general")

      {:ok, messages} = Chat.get_messages("#general")

      [first, second] = messages
      assert DateTime.compare(first.timestamp, second.timestamp) == :lt
    end
  end

  describe "agent_status/2" do
    test "sets agent online" do
      assert :ok = Chat.agent_status("test-agent", :online, %{role: "tester"})

      # The call is served after the cast, so it sees the update
      assert {:ok, [agent]} = Chat.get_online_agents()
      assert agent.name == "test-agent"
      assert agent.status == :online
      assert agent.meta == %{role: "tester"}
    end

    test "sets agent offline" do
      # Set online first
      Chat.agent_status("test-agent", :online)

      # Set offline
      assert :ok = Chat.agent_status("test-agent", :offline)

      # The agent stays known but is no longer online
      assert {:ok, []} = Chat.get_online_agents()
      assert [{"test-agent", %{status: :offline}}] = :ets.lookup(:chat_agents, "test-agent")
    end

    test "broadcasts agent status change" do
      Phoenix.PubSub.subscribe(Sig.PubSub, "agents:status")

      Chat.agent_status("test-agent", :online)

      assert_receive {:agent_status, "test-agent", :online}
    end
  end

  describe "get_online_agents/0" do
    test "returns list of online agents" do
      Chat.agent_status("agent1", :online)
      Chat.agent_status("agent2", :online)
      Chat.agent_status("agent3", :offline)

      {:ok, agents} = Chat.get_online_agents()

      assert Enum.map(agents, & &1.name) == ["agent1", "agent2"]
    end

    test "returns empty list when no agents online" do
      {:ok, agents} = Chat.get_online_agents()
      assert agents == []
    end

    test "returns agents in sorted order" do
      Chat.agent_status("zebra-agent", :online)
      Chat.agent_status("alpha-agent", :online)

      {:ok, agents} = Chat.get_online_agents()

      assert Enum.map(agents, & &1.name) == ["alpha-agent", "zebra-agent"]
    end
  end

  describe "agent_status/3 with a pid" do
    defp waiting_process, do: spawn(fn -> receive(do: (:stop -> :ok)) end)

    test "takes the agent offline when the process exits; the pid stays out of meta" do
      pid = waiting_process()
      Chat.agent_status("tied-agent", :online, %{pid: pid, role: :viewer})

      assert {:ok, [%{name: "tied-agent", meta: %{role: :viewer} = meta}]} =
               Chat.get_online_agents()

      refute Map.has_key?(meta, :pid)

      Phoenix.PubSub.subscribe(Sig.PubSub, "agents:status")
      send(pid, :stop)

      assert_receive {:agent_status, "tied-agent", :offline}
      assert {:ok, []} = Chat.get_online_agents()
    end

    test "moving the tie to a new name takes the previous name offline" do
      pid = waiting_process()
      Chat.agent_status("demo-agent", :online, %{pid: pid})
      Phoenix.PubSub.subscribe(Sig.PubSub, "agents:status")

      Chat.agent_status("demo-agent2", :online, %{pid: pid})

      assert_receive {:agent_status, "demo-agent2", :online}
      assert_receive {:agent_status, "demo-agent", :offline}
      assert {:ok, [%{name: "demo-agent2"}]} = Chat.get_online_agents()

      # The same name again is no move
      Chat.agent_status("demo-agent2", :busy, %{pid: pid})
      assert_receive {:agent_status, "demo-agent2", :busy}
      refute_received {:agent_status, "demo-agent", :offline}

      send(pid, :stop)

      # One tie per process: only the name it holds now is reported
      assert_receive {:agent_status, "demo-agent2", :offline}
      refute_received {:agent_status, "demo-agent", :offline}
      assert {:ok, []} = Chat.get_online_agents()
    end
  end

  describe "list_channels/0" do
    test "lists the default channels in sorted order" do
      {:ok, channels} = Chat.list_channels()

      assert "#general" in channels
      assert "#agents" in channels
      assert channels == Enum.sort(channels)
    end

    test "lists a joined channel; sending a message alone creates none" do
      on_exit(fn -> :ets.delete(:chat_channels, "#chat-test-joined") end)

      Chat.send_message("user", "Message", "#chat-test-unjoined")
      Chat.join_channel("user", "#chat-test-joined")

      {:ok, channels} = Chat.list_channels()

      assert "#chat-test-joined" in channels
      refute "#chat-test-unjoined" in channels
    end

    test "joining an existing channel leaves it as it was" do
      [{"#general", created_at}] = :ets.lookup(:chat_channels, "#general")

      Chat.join_channel("user", "#general")
      Chat.list_channels()

      assert :ets.lookup(:chat_channels, "#general") == [{"#general", created_at}]
    end
  end

  describe "subscribe/0" do
    test "allows subscription to chat messages" do
      assert :ok = Chat.subscribe()

      # Send a message after subscribing
      {:ok, message} = Chat.send_message("user", "Test", "#general")

      assert_receive {:chat_message, ^message}
    end
  end

  describe "chat_with_llm/4 and dm_with_llm/4" do
    @describetag :capture_log

    setup do
      config = Application.get_env(:sig, Sig.LLM.Client)
      on_exit(fn -> Application.put_env(:sig, Sig.LLM.Client, config) end)

      key = "sk-ant-test-" <> String.duplicate("0", 24)
      put_anthropic_key(config, key)
      Sig.CircuitBreaker.reset(:llm_circuit_breaker_anthropic)

      {:ok, llm_config: config}
    end

    defp put_anthropic_key(config, key) do
      Application.put_env(
        :sig,
        Sig.LLM.Client,
        put_in(config, [:backends, :anthropic, :api_key], key)
      )
    end

    # The request leaves from a task Sig.Chat starts, so Sig.Chat (and through $callers its
    # tasks) may use this test's stub; an allowance needs the stub registered first
    defp stub_llm(responder) do
      Sig.LLMStub.stub(responder)
      Req.Test.allow(Sig.LLM.HTTP, self(), Process.whereis(Chat))
    end

    defp anthropic_reply(text) do
      {200,
       %{
         "id" => "msg_1",
         "type" => "message",
         "role" => "assistant",
         "model" => "claude-sonnet-5-5",
         "content" => [%{"type" => "text", "text" => text}],
         "stop_reason" => "end_turn",
         "usage" => %{"input_tokens" => 3, "output_tokens" => 4}
       }}
    end

    # The request waits until the test sends :release to the process the stub runs in
    defp blocking_stub do
      test_pid = self()

      stub_llm(fn _request ->
        # The request runs in the breaker's task; its caller is the task Sig.Chat started
        send(test_pid, {:llm_blocked, self(), hd(Process.get(:"$callers"))})

        receive do
          :release -> anthropic_reply("Hello from the stub")
        end
      end)
    end

    test "another user's message is not held up by an LLM request" do
      blocking_stub()
      llm = Task.async(fn -> Chat.chat_with_llm("Hello", "#claude", :anthropic, "alice") end)
      assert_receive {:llm_blocked, request_pid, _chat_task}, 5_000

      meanwhile = Task.async(fn -> Chat.send_message("bob", "Meanwhile", "#general") end)
      assert {:ok, {:ok, %{content: "Meanwhile"}}} = Task.yield(meanwhile, 1_000)
      assert Task.yield(llm, 0) == nil

      send(request_pid, :release)

      assert {:ok, reply} = Task.await(llm, 5_000)
      assert %{sender: "anthropic-assistant", content: "Hello from the stub"} = reply
      assert %{type: :llm_response, metadata: %{tokens_used: 7}} = reply

      {:ok, messages} = Chat.get_messages("#claude")

      assert Enum.map(messages, &{&1.sender, &1.content}) == [
               {"alice", "Hello"},
               {"anthropic-assistant", "Hello from the stub"}
             ]
    end

    test "a failed LLM request is posted to the channel", %{llm_config: config} do
      put_anthropic_key(config, nil)
      Chat.subscribe()

      assert {:error, reason} = Chat.chat_with_llm("Hello", "#claude", :anthropic, "alice")

      assert_receive {:chat_message, %{sender: "anthropic-assistant", type: :error} = posted}
      assert posted.content == "Sorry, I encountered an error: #{inspect(reason)}"
    end

    test "an LLM request that is killed is posted to the channel as an error" do
      blocking_stub()
      llm = Task.async(fn -> Chat.chat_with_llm("Hello", "#claude", :anthropic, "alice") end)
      assert_receive {:llm_blocked, request_pid, _chat_task}, 5_000

      Process.exit(request_pid, :kill)

      assert {:error, {:exit, :killed}} = Task.await(llm, 5_000)
      {:ok, messages} = Chat.get_messages("#claude")

      assert %{type: :error, content: "Sorry, I encountered an error: {:exit, :killed}"} =
               List.last(messages)
    end

    test "an LLM task that dies is posted to the channel and answered" do
      blocking_stub()
      llm = Task.async(fn -> Chat.chat_with_llm("Hello", "#claude", :anthropic, "alice") end)
      assert_receive {:llm_blocked, _request_pid, chat_task}, 5_000

      Process.exit(chat_task, :kill)

      assert {:error, {:llm_call_failed, :killed}} = Task.await(llm, 5_000)
      {:ok, messages} = Chat.get_messages("#claude")
      assert %{type: :error, content: content} = List.last(messages)
      assert content =~ "llm_call_failed"
    end

    test "dm_with_llm answers in the direct message channel" do
      stub_llm(fn _request -> anthropic_reply("Hello in private") end)
      Logger.put_module_level(Chat, :info)
      on_exit(fn -> Logger.delete_module_level(Chat) end)

      {result, log} = with_log(fn -> Chat.dm_with_llm("Hi", "alice", :anthropic) end)

      assert {:ok, reply} = result
      assert log =~ "LLM response generated by anthropic for dm:alice:anthropic-assistant"
      assert log =~ "7 tokens"

      assert %{channel: "dm:alice:anthropic-assistant", content: "Hello in private"} = reply
      assert reply.type == :direct_message_llm_response

      {:ok, messages} = Chat.get_direct_messages("alice", "anthropic-assistant")
      assert Enum.map(messages, & &1.type) == [:direct_message, :direct_message_llm_response]
    end

    test "dm_with_llm posts a failure to the direct message channel", %{llm_config: config} do
      put_anthropic_key(config, nil)

      assert {:error, _reason} = Chat.dm_with_llm("Hi", "alice", :anthropic)

      {:ok, messages} = Chat.get_direct_messages("alice", "anthropic-assistant")
      assert Enum.map(messages, & &1.type) == [:direct_message, :direct_message_error]
    end
  end

  describe "unexpected messages" do
    test "are ignored" do
      chat = Process.whereis(Chat)

      send(chat, :unexpected)

      assert {:ok, _channels} = Chat.list_channels()
      assert Process.whereis(Chat) == chat
    end
  end
end
