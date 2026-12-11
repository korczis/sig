defmodule SigWeb.Components.ChatHeaderTest do
  use SigWeb.ConnCase, async: true
  import Phoenix.LiveViewTest

  alias SigWeb.Components.ChatHeader

  describe "ChatHeader component" do
    test "renders channel name correctly" do
      assigns = %{
        current_channel: "#general",
        online_agents_count: 3
      }

      rendered = render_component(ChatHeader, assigns)

      assert rendered =~ "general"
      assert rendered =~ "Multi-Agent Communication Hub"
    end

    test "displays agent count" do
      assigns = %{
        current_channel: "#debug",
        online_agents_count: 5
      }

      rendered = render_component(ChatHeader, assigns)

      assert rendered =~ "5 agents online"
    end

    test "includes toggle sidebar button" do
      assigns = %{
        current_channel: "#test",
        online_agents_count: 0
      }

      rendered = render_component(ChatHeader, assigns)

      assert rendered =~ "toggle_sidebar"
      assert rendered =~ "hero-bars-3"
    end

    test "handles zero agents" do
      assigns = %{
        current_channel: "#empty",
        online_agents_count: 0
      }

      rendered = render_component(ChatHeader, assigns)

      assert rendered =~ "0 agents online"
    end
  end
end
