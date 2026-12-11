# Validation-task fixtures, found by discovery like the real tasks (selected below by type)
defmodule Mix.Tasks.FixturePassing.Validate do
  @moduledoc false
  @behaviour Mix.Tasks.Validate.Behavior

  @impl true
  def validate(_options), do: {:ok, %{status: :pass, violations: [], summary: %{}}}
  @impl true
  def validation_type, do: :fixture_passing
  @impl true
  def supports_format?(format), do: format in [:console, :json]
end

defmodule Mix.Tasks.FixtureViolating.Validate do
  @moduledoc false
  @behaviour Mix.Tasks.Validate.Behavior

  @impl true
  def validate(_options) do
    violations = [%{file_path: "a.md", message: "bad name"}, %{message: "no file named"}]
    {:ok, %{status: :fail, violations: violations, summary: %{}}}
  end

  @impl true
  def validation_type, do: :fixture_violating
  @impl true
  def supports_format?(format), do: format in [:console, :json]
end

defmodule Mix.Tasks.FixtureFailing.Validate do
  @moduledoc false
  @behaviour Mix.Tasks.Validate.Behavior

  @impl true
  def validate(_options), do: {:error, "fixture failure"}
  @impl true
  def validation_type, do: :fixture_failing
  @impl true
  def supports_format?(format), do: format in [:console, :json]
end

defmodule Mix.Tasks.ValidateTest do
  # Sets the Mix shell, so not async
  use ExUnit.Case, async: false

  alias Mix.Tasks.Validate.Runner

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  defp shell_output(acc \\ []) do
    receive do
      {:mix_shell, kind, [line]} when kind in [:info, :error] -> shell_output([line | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  describe "the validation tasks" do
    test "implement the behaviour and its callbacks" do
      for %{original_module: module} <- Mix.Tasks.Validate.discovered_tasks() do
        behaviours = Keyword.get_values(module.__info__(:attributes), :behaviour)
        assert Mix.Tasks.Validate.Behavior in List.flatten(behaviours)

        assert function_exported?(module, :validate, 1)
        assert function_exported?(module, :validation_type, 0)
        assert module.supports_format?(:console)
        assert module.supports_format?(:json)
      end
    end

    test "have metadata with a description, a priority and a category" do
      for %{original_module: module} <- Mix.Tasks.Validate.discovered_tasks(),
          function_exported?(module, :metadata, 0) do
        assert %{description: _, priority: _, category: _} = module.metadata()
      end
    end

    test "return a result map" do
      assert {:ok, result} = Mix.Tasks.Adr.Validate.validate([])
      assert result.status in [:pass, :fail]
      assert %{violations: _, summary: _, metadata: _} = result
    end
  end

  describe "the runner" do
    test "runs one task, several tasks and all of them" do
      assert {status, _} = Runner.execute(Mix.Tasks.Adr.Validate, [], quiet: true)
      assert status in [:ok, :error]

      tasks = [{Mix.Tasks.Adr.Validate, []}, {Mix.Tasks.Naming.Validate, []}]
      assert {status, _} = Runner.execute_multiple(tasks, quiet: true)
      assert status in [:ok, :error]

      assert {status, _} = Runner.execute_all(quiet: true)
      assert status in [:ok, :error]
    end

    test "a failed validation lists its violations" do
      assert {:error, %{status: :fail}} = Runner.execute(Mix.Tasks.FixtureViolating.Validate, [])
      output = shell_output()

      assert "   a.md: bad name" in output
      assert "   no file named" in output
    end

    test "a failed task fails the run, in parallel or in sequence" do
      tasks = [
        {Mix.Tasks.FixturePassing.Validate, []},
        {Mix.Tasks.FixtureFailing.Validate, []}
      ]

      for parallel <- [true, false] do
        assert {:error, %{status: :fail, successful: 1, failed: 1}} =
                 Runner.execute_multiple(tasks, parallel: parallel, quiet: true)

        assert {:error, %{status: :failed, reason: _}} =
                 Runner.execute_multiple(tasks, parallel: parallel, fail_fast: true, quiet: true)
      end

      assert {:ok, %{status: :pass, total_tasks: 1}} =
               Runner.execute_multiple([hd(tasks)], parallel: false, quiet: true)

      shell_output()
    end

    test "refuses a module that is not a validation task" do
      assert {:error, _} = Runner.execute(NonExistent.Module, [], quiet: true)
      assert {:error, _} = Runner.execute(Mix.Tasks.Validate, [], quiet: true)
    end
  end

  describe "run/1" do
    test "runs the selected tasks and reports their success" do
      Mix.Tasks.Validate.run(["--include-only", "fixture_passing", "--verbose"])
      output = shell_output()

      assert "🔍 Running the validation tasks..." in output
      assert "✅ All validations completed successfully" in output
      assert "  Total tasks: 1" in output
      assert "  Successful: 1" in output
    end

    test "fails when a selected task fails" do
      assert_raise Mix.Error, "mix validate: validation failed", fn ->
        Mix.Tasks.Validate.run(["--include-only", "fixture_failing"])
      end

      assert "❌ Validation failed: 0/1 tasks succeeded" in shell_output()
    end

    @tag :tmp_dir
    test "writes json and junit reports", %{tmp_dir: tmp_dir} do
      json = Path.join(tmp_dir, "report.json")

      Mix.Tasks.Validate.run([
        "--include-only",
        "fixture_passing",
        "--format",
        "json",
        "--output",
        json
      ])

      assert %{"successful" => 1} = json |> File.read!() |> Jason.decode!()
      assert "Results written to #{json}" in shell_output()

      Mix.Tasks.Validate.run(["--include-only", "fixture_passing", "--format", "json", "--quiet"])
      assert [report] = shell_output()
      assert %{"total_tasks" => 1} = Jason.decode!(report)

      junit = Path.join(tmp_dir, "report.xml")

      assert_raise Mix.Error, fn ->
        Mix.Tasks.Validate.run([
          "--include-only",
          "fixture_failing",
          "--format",
          "junit",
          "--output",
          junit,
          "--quiet"
        ])
      end

      assert File.read!(junit) =~ ~s(<testsuite name="Umbrella.Validation" tests="1" failures="1")
      # The runner reports the failed task even with --quiet
      assert "   Reason: \"fixture failure\"" in shell_output()

      Mix.Tasks.Validate.run([
        "--include-only",
        "fixture_passing",
        "--format",
        "junit",
        "--quiet"
      ])

      assert [xml] = shell_output()
      assert xml =~ ~s(tests="1" failures="0")
    end
  end

  test "--help describes the task" do
    Mix.Tasks.Validate.run(["--help"])
    assert [help] = shell_output()
    assert help =~ "mix validate: run every validation task"
  end

  test "the moduledoc names the validation tasks it runs" do
    {:docs_v1, _, _, _, %{"en" => doc}, _, _} = Code.fetch_docs(Mix.Tasks.Validate)

    for module <- [Mix.Tasks.Adr.Validate, Mix.Tasks.Naming.Validate, Mix.Tasks.Node.Validate] do
      assert doc =~ "mix #{Mix.Task.task_name(module)}"
    end
  end
end
