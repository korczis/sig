defmodule SigWeb.Components.ModalRouterTest do
  use SigWeb.ConnCase, async: true
  import Phoenix.LiveViewTest

  alias SigWeb.Components.ModalRouter

  describe "ModalRouter component" do
    test "does not render when show_modal is false" do
      assigns = %{
        id: "test-modal",
        show_modal: false,
        modal_type: :default,
        modal_title: "Test Modal",
        modal_data: %{}
      }

      rendered = render_component(ModalRouter, assigns)
      refute rendered =~ "modal-backdrop"
    end

    test "renders modal when show_modal is true" do
      assigns = %{
        id: "test-modal",
        show_modal: true,
        modal_type: :default,
        modal_title: "Test Modal",
        modal_data: %{}
      }

      rendered = render_component(ModalRouter, assigns)
      assert rendered =~ "modal-backdrop"
      assert rendered =~ "Test Modal"
      assert rendered =~ "hero-x-mark"
    end

    test "renders user profile modal" do
      assigns = %{
        id: "test-modal",
        show_modal: true,
        modal_type: :user_profile,
        modal_title: "User Profile",
        modal_data: %{
          name: "test-user",
          message_count: 42,
          joined_at: "2025-01-28"
        }
      }

      rendered = render_component(ModalRouter, assigns)
      assert rendered =~ "test-user"
      assert rendered =~ "42"
      assert rendered =~ "2025-01-28"
      assert rendered =~ "Send Message"
    end

    test "renders channel info modal" do
      assigns = %{
        id: "test-modal",
        show_modal: true,
        modal_type: :channel_info,
        modal_title: "Channel Info",
        modal_data: %{
          channel: "#general",
          description: "General chat",
          members: ["user1", "user2", "agent1"],
          message_count: 156
        }
      }

      rendered = render_component(ModalRouter, assigns)
      assert rendered =~ "#general"
      assert rendered =~ "General chat"
      assert rendered =~ "user1"
      assert rendered =~ "agent1"
      assert rendered =~ "156"
    end

    test "renders settings modal" do
      assigns = %{
        id: "test-modal",
        show_modal: true,
        modal_type: :settings,
        modal_title: "Settings",
        modal_data: %{
          user_name: "current-user",
          notifications: true
        }
      }

      rendered = render_component(ModalRouter, assigns)
      assert rendered =~ "Display Name"
      assert rendered =~ "current-user"
      assert rendered =~ "Theme"
      assert rendered =~ "Enable notifications"
      assert rendered =~ "Save Settings"
    end

    test "renders agent details modal" do
      assigns = %{
        id: "test-modal",
        show_modal: true,
        modal_type: :agent_details,
        modal_title: "Agent Details",
        modal_data: %{
          name: "assistant-ai",
          status: "Active",
          type: "Assistant",
          message_count: 89,
          uptime: "2h 15m",
          capabilities: ["Chat", "Analysis", "Code Review"]
        }
      }

      rendered = render_component(ModalRouter, assigns)
      assert rendered =~ "assistant-ai"
      assert rendered =~ "Active"
      assert rendered =~ "Assistant"
      assert rendered =~ "89"
      assert rendered =~ "2h 15m"
      assert rendered =~ "Chat"
      assert rendered =~ "Analysis"
      assert rendered =~ "Code Review"
    end

    test "handles unknown modal type" do
      assigns = %{
        id: "test-modal",
        show_modal: true,
        modal_type: :unknown_type,
        modal_title: "Unknown",
        modal_data: %{}
      }

      rendered = render_component(ModalRouter, assigns)
      assert rendered =~ "Unknown modal type"
    end
  end
end
