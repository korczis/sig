defmodule SigWeb.DirectMessageLiveTest do
  use SigWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Sig.Chat

  describe "routes" do
    test "/dm lists conversations", %{conn: conn} do
      {:ok, view, html} = live(conn, ~p"/dm")

      assert html =~ "Direct Messages"
      assert :sys.get_state(view.pid).socket.assigns.conversation_type == :list
    end

    test "/dm/:recipient opens a conversation with a user", %{conn: conn} do
      {:ok, view, html} = live(conn, ~p"/dm/alice")

      assert html =~ "alice"
      assigns = :sys.get_state(view.pid).socket.assigns
      assert assigns.conversation_type == :user_conversation
      assert assigns.recipient == "alice"
    end

    test "/dm/:recipient/:backend opens a conversation with an assistant", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/dm/claude/anthropic")

      assigns = :sys.get_state(view.pid).socket.assigns
      assert assigns.conversation_type == :ai_conversation
      assert assigns.backend == :anthropic
    end

    test "the descriptive aliases serve the same views", %{conn: conn} do
      assert {:ok, _view, _html} = live(conn, ~p"/messages")
      assert {:ok, _view, _html} = live(conn, ~p"/messages/alice")
      assert {:ok, _view, _html} = live(conn, ~p"/ai-assistant/claude/anthropic")
    end
  end

  describe "Sig.Chat.list_dm_conversations/1" do
    test "replies {:ok, conversations} with the user's direct messages" do
      sender = "dm-sender-#{System.unique_integer([:positive])}"

      assert {:ok, []} = Chat.list_dm_conversations(sender)

      Chat.send_direct_message(sender, "bob", "hello bob")

      assert {:ok, [conversation]} = Chat.list_dm_conversations(sender)
      assert conversation.other_participant == "bob"
      assert conversation.message_count == 1
    end
  end
end
