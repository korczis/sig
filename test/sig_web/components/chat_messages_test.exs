defmodule SigWeb.Components.ChatMessagesTest do
  use SigWeb.ConnCase, async: true
  import Phoenix.LiveViewTest

  alias SigWeb.Components.ChatMessages

  describe "ChatMessages component" do
    test "renders messages correctly" do
      messages = [
        %{
          id: "msg-1",
          sender: "user-1",
          content: "Hello world",
          timestamp: ~N[2025-01-28 10:00:00],
          channel: "#general"
        },
        %{
          id: "msg-2",
          sender: "agent-1",
          content: "Hi there!",
          timestamp: ~N[2025-01-28 10:01:00],
          channel: "#general"
        }
      ]

      assigns = %{
        id: "test-messages",
        streams: %{chat_messages: Enum.map(messages, &{&1.id, &1})},
        loading: false
      }

      rendered = render_component(ChatMessages, assigns)

      assert rendered =~ "Hello world"
      assert rendered =~ "Hi there!"
      assert rendered =~ "user-1"
      assert rendered =~ "agent-1"
      assert rendered =~ "10:00"
      assert rendered =~ "10:01"
    end

    test "handles empty message list" do
      assigns = %{
        id: "test-messages",
        streams: %{chat_messages: []},
        loading: false
      }

      rendered = render_component(ChatMessages, assigns)
      assert rendered =~ "messages"
    end

    test "shows loading state" do
      assigns = %{
        id: "test-messages",
        streams: %{chat_messages: []},
        loading: true
      }

      rendered = render_component(ChatMessages, assigns)
      assert rendered =~ "animate-spin"
    end

    test "formats time correctly" do
      message = %{
        id: "msg-1",
        sender: "user-1",
        content: "Test",
        timestamp: ~N[2025-01-28 15:30:45],
        channel: "#general"
      }

      assigns = %{
        id: "test-messages",
        streams: %{chat_messages: [{message.id, message}]},
        loading: false
      }

      rendered = render_component(ChatMessages, assigns)
      assert rendered =~ "15:30"
    end
  end
end
