defmodule SigWeb.IDELive.WorkspaceTest do
  @moduledoc """
  The Smalltalk-like IDE at `/dev/ide` (`SigWeb.IDELive.Workspace`): tabs, code evaluation
  with kept bindings, live objects and the inspector (objects, modules, processes), the
  system browser, transcript, agents and blackboard panels.
  """

  use SigWeb.ConnCase, async: false
  import Phoenix.LiveViewTest

  @moduletag :ide
  @moduletag timeout: 30_000

  defp assigns(view), do: :sys.get_state(view.pid).socket.assigns

  defp open_tab(view, tab) do
    view |> element("button[phx-value-tab='#{tab}']") |> render_click()
    view
  end

  defp open_workspace(conn) do
    {:ok, view, _html} = live(conn, "/dev/ide")
    open_tab(view, "workspace")
  end

  defp type_code(view, code) do
    view |> form("form[phx-change='update_code']", %{code_input: code}) |> render_change()
  end

  defp evaluate(view, code) do
    type_code(view, code)
    view |> element("button", "Evaluate") |> render_click()
  end

  defp results(view), do: view |> element(".evaluation-results") |> render()

  # Inspects the newest live object and returns the inspector's HTML
  defp inspect_newest(view) do
    [%{id: id} | _] = assigns(view).live_objects
    render_click(view, "inspect_object", %{"object-id" => id})
    view |> element(".inspector-main") |> render()
  end

  describe "IDE Workspace LiveView" do
    test "mounts with the system browser open and an empty workspace", %{conn: conn} do
      {:ok, view, html} = live(conn, "/dev/ide")

      assert html =~ "Sig IDE"
      assert html =~ "System Browser"
      assert html =~ "Workspace"
      assert html =~ "Inspector"

      workspace = assigns(view).workspace
      assert "workspace_" <> _ = workspace.workspace_id
      assert workspace.evaluation_context == %{bindings: []}
      assert workspace.transcript_messages == []

      assert has_element?(view, "[phx-value-tab='system_browser'].text-green-300")
    end

    test "switches tabs correctly", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev/ide")

      open_tab(view, "workspace")
      assert has_element?(view, "[phx-value-tab='workspace'].text-green-300")
      assert view |> element(".workspace-main") |> render() =~ "Interactive Workspace"

      open_tab(view, "inspector")
      assert has_element?(view, "[phx-value-tab='inspector'].text-green-300")
      assert view |> element(".inspector-main") |> render() =~ "No Object Selected"
    end

    test "evaluates typed code and keeps the result as a live object", %{conn: conn} do
      view = open_workspace(conn)

      evaluate(view, "1 + 1")

      assert results(view) =~ "2"
      assert [%{name: "1 + 1", value: 2}] = assigns(view).live_objects
    end

    test "Ctrl+Enter evaluates the typed code, or the value sent with the key", %{conn: conn} do
      view = open_workspace(conn)
      textarea = element(view, "textarea[phx-keydown='handle_keydown']")

      type_code(view, "2 * 3")
      render_keydown(textarea, %{key: "Enter", ctrlKey: true})
      assert results(view) =~ "6"

      render_keydown(textarea, %{"key" => "Enter", "ctrlKey" => true, "value" => "7 * 6"})
      assert results(view) =~ "42"
    end

    test "clears the code and the result", %{conn: conn} do
      view = open_workspace(conn)
      evaluate(view, ":before_clear")

      view |> element("button", "Clear") |> render_click()

      refute view |> element("textarea") |> render() =~ "before_clear"
      refute has_element?(view, ".evaluation-results")
    end

    test "displays system metrics", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev/ide")

      assert html =~ "BEAM:"
      assert html =~ "Uptime:"
      assert html =~ ~r/Processes: \d+/
      assert html =~ ~r/Memory: \d+\.\d+ MB/
    end

    test "a recent object opens in the inspector", %{conn: conn} do
      view = open_workspace(conn)
      evaluate(view, "%{answer: 42}")
      open_tab(view, "system_browser")

      view |> element("[phx-click='inspect_object']", "%{answer: 42}") |> render_click()

      assert has_element?(view, "[phx-value-tab='inspector'].text-green-300")
      inspector = view |> element(".inspector-main") |> render()
      assert inspector =~ "Map"
      assert inspector =~ "answer: 42"
    end

    test "the inspector names the type of each value", %{conn: conn} do
      view = open_workspace(conn)

      for {code, type} <- [
            {"1", "Integer"},
            {"1.5", "Float"},
            {"true", "Boolean"},
            {":not_a_module", "Atom"},
            {~s("text"), "String"},
            {"[1, 2]", "List"},
            {"{:a, :b}", "Tuple"},
            {"fn -> :ok end", "Function"},
            {"self()", "PID"},
            {"make_ref()", "Term"}
          ] do
        evaluate(view, code)
        inspector = inspect_newest(view)
        assert inspector =~ ~r/<h4[^>]*>#{type}<\/h4>/, "#{code} should be shown as #{type}"
        refute inspector =~ "Functions"
        open_tab(view, "workspace")
      end
    end

    test "a struct or a module lists its exported functions", %{conn: conn} do
      view = open_workspace(conn)

      evaluate(view, ~s{URI.parse("https://example.com")})
      inspector = inspect_newest(view)
      assert inspector =~ "URI"
      assert inspector =~ "parse/1"

      open_tab(view, "workspace")
      evaluate(view, "Enum")
      assert inspect_newest(view) =~ "map/2"
    end

    test "an unknown object is reported, not inspected", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev/ide")

      render_click(view, "inspect_object", %{"object-id" => "non_existent"})

      assert render(view) =~ "No live object non_existent"
      assert assigns(view).inspector_target == nil
    end

    test "triggers garbage collection", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev/ide")

      view |> element("button", "GC") |> render_click()

      assert view |> element(".recent-messages") |> render() =~ "Garbage collection triggered"
    end
  end

  describe "PubSub Event Handling" do
    test "handles blackboard messages", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev/ide")

      send(view.pid, {:blackboard_message, %{sender: "test_agent", payload: %{c: 1}}})

      transcript = view |> element(".recent-messages") |> render()
      assert transcript =~ "Blackboard:"
      assert transcript =~ "test_agent"
    end

    test "events published on the workspace topic reach the transcript", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev/ide")
      topic = "ide:workspace:#{assigns(view).workspace.workspace_id}"

      Phoenix.PubSub.broadcast(
        Sig.PubSub,
        topic,
        {:agent_event, %{type: "status_change", data: %{status: "active"}}}
      )

      transcript = view |> element(".recent-messages") |> render()
      assert transcript =~ "Agent:"
      assert transcript =~ "status_change"
    end
  end

  describe "System Browser" do
    test "groups the application's modules by namespace", %{conn: conn} do
      {:ok, _view, html} = live(conn, "/dev/ide")

      assert html =~ "Sig.Orchestration"
      assert html =~ "Sig.Agents"
      assert html =~ "SigWeb.IDELive"
      assert html =~ "Recent Objects"
    end

    test "a category expands to its modules, and a module opens in the inspector",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev/ide")
      category = element(view, "button[phx-value-category='SigWeb.IDELive']")

      render_click(category)
      view |> element("[phx-value-module='SigWeb.IDELive.Workspace']") |> render_click()

      inspector = view |> element(".inspector-main") |> render()
      assert inspector =~ "Module"
      assert inspector =~ "mount/3"

      open_tab(view, "system_browser")
      render_click(category)
      refute has_element?(view, "[phx-value-module='SigWeb.IDELive.Workspace']")
    end

    test "a module outside the application is refused", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev/ide")

      render_click(view, "inspect_module", %{"module" => "Nope.Nothing"})

      assert render(view) =~ "No module Nope.Nothing in the application"
    end

    test "lists processes and inspects one", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev/ide")

      processes = view |> element(".active-processes") |> render()
      assert processes =~ "Active Processes"
      assert processes =~ ~r/#PID&lt;\d+\.\d+\.\d+&gt;/

      view |> element("[phx-click='inspect_process']:first-child") |> render_click()

      inspector = view |> element(".inspector-main") |> render()
      assert inspector =~ "Process"
      assert inspector =~ "current_function"
    end

    test "a dead or malformed process id is handled", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev/ide")
      pid = spawn(fn -> :ok end)
      ref = Process.monitor(pid)
      assert_receive {:DOWN, ^ref, :process, ^pid, _}

      render_click(view, "inspect_process", %{"pid" => inspect(pid)})
      assert view |> element(".inspector-main") |> render() =~ "not_alive"

      render_click(view, "inspect_process", %{"pid" => "#PID<bad>"})
      assert render(view) =~ "Not a process: #PID&lt;bad&gt;"

      render_click(view, "inspect_process", %{"pid" => "nonsense"})
      assert render(view) =~ "Not a process: nonsense"
    end
  end

  describe "Agents, Transcript and Blackboard tabs" do
    test "the agents tab lists the registered agents and the agent types", %{conn: conn} do
      agent_id = "ide_test_agent_#{System.unique_integer([:positive])}"
      :ok = Sig.Agents.Registry.register_agent(agent_id, %{type: :coordinator})
      {:ok, view, _html} = live(conn, "/dev/ide")

      agents = view |> open_tab("agents") |> element(".agents-browser") |> render()

      assert agents =~ "Agent Societies"
      assert agents =~ "Registered Agents"
      assert agents =~ agent_id
      assert agents =~ "coordinator"
      assert agents =~ "intelligence_gatherer"
      assert agents =~ "semantic_analyzer"
    end

    test "the transcript tab shows the workspace's history", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev/ide")

      assert view |> open_tab("transcript") |> element(".transcript-main") |> render() =~
               "Nothing has happened in this workspace yet."

      view |> element("button", "GC") |> render_click()

      assert view |> element(".transcript-main") |> render() =~ "Garbage collection triggered"
    end

    test "the blackboard tab renders a document written without post_message's fields",
         %{conn: conn} do
      id = "ide_kindless_#{System.unique_integer([:positive])}"
      :ok = Blackboard.Storage.Ets.upsert(%{id: id, value: id})
      {:ok, view, _html} = live(conn, "/dev/ide")

      assert view |> open_tab("blackboard") |> element(".blackboard-main") |> render() =~ id
    end

    test "the blackboard tab shows the latest documents and refreshes", %{conn: conn} do
      board = "ide_board_#{System.unique_integer([:positive])}"
      {:ok, _} = Blackboard.post_message(board, %{note: "first"}, kind: "ide_note")
      {:ok, view, _html} = live(conn, "/dev/ide")

      panel = view |> open_tab("blackboard") |> element(".blackboard-main") |> render()
      assert panel =~ board
      assert panel =~ "ide_note"

      {:ok, _} = Blackboard.post_message(board, %{note: "second"}, kind: "ide_note")
      view |> element("button", "Refresh") |> render_click()

      assert view |> element(".blackboard-main") |> render() =~ "second"
    end
  end

  describe "Code Evaluation Edge Cases" do
    test "a syntax error is shown as an error", %{conn: conn} do
      view = open_workspace(conn)
      evaluate(view, "1 +")
      assert results(view) =~ "Error:"
    end

    test "a runtime error is shown as an error", %{conn: conn} do
      view = open_workspace(conn)
      evaluate(view, "1 / 0")
      assert results(view) =~ "Error:"
      assert results(view) =~ "ArithmeticError"
    end

    test "a throw is shown as an error", %{conn: conn} do
      view = open_workspace(conn)
      evaluate(view, "throw(:ball)")
      assert results(view) =~ "Error: throw: :ball"
    end

    test "evaluates complex expressions", %{conn: conn} do
      view = open_workspace(conn)

      evaluate(view, """
      list = [1, 2, 3, 4, 5]
      list |> Enum.map(&(&1 * 2)) |> Enum.sum()
      """)

      assert results(view) =~ "30"
    end

    test "keeps the bindings between evaluations", %{conn: conn} do
      view = open_workspace(conn)

      evaluate(view, "x = 42")
      evaluate(view, "x * 2")

      assert results(view) =~ "84"
      assert render(view) =~ "Bindings: 1"
    end

    test "blank code is not evaluated", %{conn: conn} do
      view = open_workspace(conn)

      evaluate(view, "   ")

      refute has_element?(view, ".evaluation-results")
      assert assigns(view).workspace.transcript_messages == []
    end
  end

  describe "Performance and Resource Management" do
    test "handles multiple rapid tab switches", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev/ide")

      for _ <- 1..10, tab <- ["workspace", "inspector", "system_browser"], do: open_tab(view, tab)

      assert has_element?(view, ".ide-workspace")
    end

    test "the transcript keeps the latest 100 messages", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev/ide")

      for i <- 1..120 do
        send(view.pid, {:blackboard_message, %{sender: "agent_#{i}", payload: %{i: i}}})
      end

      render(view)
      messages = assigns(view).workspace.transcript_messages
      assert length(messages) == 100
      assert hd(messages).content =~ "agent_120"
    end
  end

  describe "Error Handling and Edge Cases" do
    test "handles invalid PubSub messages gracefully", %{conn: conn} do
      {:ok, view, _html} = live(conn, "/dev/ide")

      send(view.pid, {:invalid_message, nil})

      assert has_element?(view, ".ide-workspace")
    end

    test "ignores keys other than Ctrl+Enter", %{conn: conn} do
      view = open_workspace(conn)

      view
      |> element("textarea[phx-keydown='handle_keydown']")
      |> render_keydown(%{invalid: "data"})

      refute has_element?(view, ".evaluation-results")
    end
  end

  describe "Accessibility and UI Standards" do
    test "uses semantic HTML and labels the code input", %{conn: conn} do
      {:ok, view, html} = live(conn, "/dev/ide")

      assert html =~ ~r/<button[^>]*>/
      assert html =~ ~r/<div[^>]*class="[^"]*ide-/
      assert html =~ ~r/<h[1-6][^>]*>/

      workspace_html = view |> open_tab("workspace") |> render()
      assert workspace_html =~ ~r/<label[^>]*for="ide-code-input"/
      assert workspace_html =~ ~r/<textarea[^>]*id="ide-code-input"/
    end

    test "provides visual feedback for interactions", %{conn: conn} do
      view = open_workspace(conn)

      assert has_element?(view, ".text-green-300.border-green-500")
      assert view |> element(".quick-actions") |> render() =~ "hover:"
    end
  end
end
