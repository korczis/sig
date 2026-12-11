defmodule Mix.Tasks.RoutesTestCoverageTest.Router do
  @moduledoc false
  # The routes the fixtures are judged against
  use Phoenix.Router

  get "/items", SigWeb.PageController, :home
  get "/items/:id", SigWeb.PageController, :home
  post "/items", SigWeb.PageController, :home
  get "/assets/css-:md5", SigWeb.PageController, :home
  get "/files/*path", SigWeb.PageController, :home
end

defmodule Mix.Tasks.RoutesTestCoverageTest do
  # Changes the Mix shell, so not async
  use ExUnit.Case, async: false

  alias Mix.Tasks.Routes.TestCoverage

  @router "Mix.Tasks.RoutesTestCoverageTest.Router"

  # The coverage measured when the gate was introduced (2026-12-11); the threshold may
  # only rise from here
  @first_measurement 74.7

  setup do
    root = Path.join(System.tmp_dir!(), "routes_coverage_#{System.unique_integer([:positive])}")
    File.mkdir_p!(root)
    Mix.shell(Mix.Shell.Process)

    on_exit(fn ->
      Mix.shell(Mix.Shell.IO)
      File.rm_rf!(root)
    end)

    %{root: root}
  end

  defp write_test(root, name, source) do
    path = Path.join([root, "sig_web", name])
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, source)
  end

  defp output do
    receive_lines([])
  end

  defp receive_lines(lines) do
    receive do
      {:mix_shell, :info, [line]} -> receive_lines([line | lines])
    after
      0 -> lines |> Enum.reverse() |> Enum.join("\n")
    end
  end

  defp run_task(root, args),
    do: TestCoverage.run(["--router", @router, "--test-dir", root | args])

  describe "requests_in_source/1" do
    test "takes the verb of a request call and :any for other paths" do
      source = ~S"""
      conn = get(conn, "/items")
      conn |> post("/items", %{name: "x"})
      {:ok, _view, _html} = live(build_conn(), ~p"/items/#{item.id}?tab=main")
      delete(conn, "/items/1#top")
      @routes [%{path: "/files/a/b"}]
      Map.get(params, "/not-a-request")
      get(conn, "relative")
      """

      assert TestCoverage.requests_in_source(source) == [
               {:get, "/items"},
               {:post, "/items"},
               {:get, "/items/\u0000"},
               {:delete, "/items/1"},
               {:any, "/files/a/b"},
               {:any, "/not-a-request"}
             ]
    end
  end

  describe "matches?/2" do
    test "matches parameters, globs, partial-segment parameters and interpolations" do
      assert TestCoverage.matches?("/items/:id", "/items/42")
      assert TestCoverage.matches?("/items/:id", "/items/\u0000")
      assert TestCoverage.matches?("/assets/css-:md5", "/assets/css-abc123")
      assert TestCoverage.matches?("/files/*path", "/files/a/b/c")
      assert TestCoverage.matches?("/", "/")

      refute TestCoverage.matches?("/items/:id", "/items")
      refute TestCoverage.matches?("/items", "/items/42")
      refute TestCoverage.matches?("/assets/css-:md5", "/assets/js-abc123")
      refute TestCoverage.matches?("/items/:id", "/other/42")
    end
  end

  describe "the gate" do
    test "refuses a test tree below the threshold and names the routes no test requests",
         %{root: root} do
      write_test(root, "items_test.exs", ~S"""
      test "lists items", %{conn: conn} do
        assert get(conn, "/items").status == 200
        assert get(conn, "/items/#{id}").status == 200
      end
      """)

      error =
        assert_raise Mix.Error, fn ->
          run_task(root, ["--check-coverage", "--threshold", "50"])
        end

      assert error.message == "Route test coverage 40.0% is below the threshold 50.0%"

      report = output()
      assert report =~ "Route test coverage: 2/5 routes (40.0%), threshold 50.0%"
      assert report =~ "Routes no test requests:\n  POST /items\n  GET /assets/css-:md5"
      assert report =~ "  GET /files/*path"
      refute report =~ "  GET /items\n"
    end

    test "refuses a GET as the test of a POST route", %{root: root} do
      write_test(root, "verbs_test.exs", ~S"""
      get(conn, "/items")
      """)

      assert_raise Mix.Error, fn ->
        run_task(root, ["--check-coverage", "--threshold", "40"])
      end

      assert output() =~ "  POST /items"
    end

    test "refuses an empty test tree", %{root: root} do
      assert_raise Mix.Error, "Route test coverage 0.0% is below the threshold 1.0%", fn ->
        run_task(root, ["--check-coverage", "--threshold", "1"])
      end
    end

    test "passes at the threshold and asks for a raise above it", %{root: root} do
      write_test(root, "all_test.exs", ~S"""
      @routes ["/items", "/items/1", "/assets/css-1", "/files/x"]
      post(conn, "/items", %{})
      """)

      assert run_task(root, ["--check-coverage", "--threshold", "100"]) == :ok
      assert output() =~ "(100.0%), threshold 100.0%"

      assert run_task(root, ["--check-coverage", "--threshold", "80"]) == :ok

      assert output() =~
               "Route test coverage 100.0% is above the threshold 80.0%: raise @threshold in " <>
                 "lib/mix/tasks/routes.test_coverage.ex to 100.0"
    end

    test "only reports without --check-coverage", %{root: root} do
      assert run_task(root, ["--threshold", "90"]) == :ok
      assert output() =~ "Route test coverage: 0/5 routes (0.0%), threshold 90.0%"
    end

    test "refuses an unknown option", %{root: root} do
      assert_raise OptionParser.ParseError, fn -> run_task(root, ["--enforce-coverage"]) end
    end
  end

  test "the threshold never falls below the first measurement" do
    assert TestCoverage.threshold() >= @first_measurement
  end

  test "the application's routes meet the threshold" do
    assert TestCoverage.run(["--check-coverage"]) == :ok
    assert output() =~ ~r/Route test coverage: \d+\/\d+ routes/
  end

  test "an application without routes is fully covered" do
    assert TestCoverage.analyze([], [{:get, "/"}]).coverage == 100.0
  end
end
