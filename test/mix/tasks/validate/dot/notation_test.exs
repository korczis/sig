defmodule Mix.Tasks.Validate.Dot.NotationTest do
  use ExUnit.Case, async: true

  alias Mix.Tasks.Validate.Dot.Notation

  doctest Mix.Tasks.Validate.Dot.Notation

  # Task files whose names mix `.` and `_`; the validator used to split on `_` and
  # demand modules such as `Mix.Tasks.Osint.generate.Providers`.
  @dotted_files %{
    "lib/mix/tasks/adr.test_sync.ex" => "Mix.Tasks.Adr.TestSync",
    "lib/mix/tasks/osint.generate_providers.ex" => "Mix.Tasks.Osint.GenerateProviders",
    "lib/mix/tasks/osint.validate_providers.ex" => "Mix.Tasks.Osint.ValidateProviders",
    "lib/mix/tasks/routes.test_coverage.ex" => "Mix.Tasks.Routes.TestCoverage",
    "lib/mix/tasks/test.ui_coverage.ex" => "Mix.Tasks.Test.UiCoverage"
  }

  @directory_files %{
    "lib/mix/tasks/validate/dot/notation.ex" => "Mix.Tasks.Validate.Dot.Notation",
    "lib/mix/tasks/anti_proc/check.ex" => "Mix.Tasks.AntiProc.Check",
    "lib/mix/tasks/a.b_c.ex" => "Mix.Tasks.A.BC"
  }

  describe "expected_module_name/1" do
    test "camelizes each dot-separated segment of a dotted task file" do
      for {path, module} <- @dotted_files do
        assert Notation.expected_module_name(path) == module
      end
    end

    test "camelizes each directory segment of a nested task file" do
      for {path, module} <- @directory_files do
        assert Notation.expected_module_name(path) == module
      end
    end

    test "names the module Mix resolves the file's task name to" do
      for {path, module} <- Map.merge(@dotted_files, @directory_files) do
        assert "Mix.Tasks." <> Mix.Utils.command_to_module_name(task_name(path)) == module
      end
    end

    test "round-trips through Mix.Task.task_name/1 for the tree's task files" do
      for {path, _module} <-
            Map.delete(Map.merge(@dotted_files, @directory_files), "lib/mix/tasks/a.b_c.ex") do
        module = Module.concat([Notation.expected_module_name(path)])

        assert Mix.Task.task_name(module) == task_name(path)
      end
    end
  end

  describe "validate_module_name/2" do
    test "accepts the five dotted task files as they are in the tree" do
      for {path, module} <- @dotted_files do
        content = File.read!(path)

        assert content =~ "defmodule #{module} do"
        assert Notation.validate_module_name(path, content) == []
      end
    end

    test "reports a module that does not match the file, naming the valid module" do
      path = "lib/mix/tasks/osint.generate_providers.ex"
      content = "defmodule Mix.Tasks.Osint.Generate.Providers do\nend\n"

      assert [violation] = Notation.validate_module_name(path, content)
      assert violation.type == "incorrect_module_name"
      assert violation.expected == "Mix.Tasks.Osint.GenerateProviders"
      assert violation.actual == "Mix.Tasks.Osint.Generate.Providers"
      assert violation.suggestion == "Rename module to Mix.Tasks.Osint.GenerateProviders"
    end

    test "reads module names that contain digits and underscores in full" do
      path = "lib/mix/tasks/v2.check.ex"

      assert Notation.validate_module_name(path, "defmodule Mix.Tasks.V2.Check do") == []

      assert [%{actual: "Mix.Tasks.V2_old.Check"}] =
               Notation.validate_module_name(path, "defmodule Mix.Tasks.V2_old.Check do")
    end

    test "reports a file without a Mix.Tasks module" do
      assert [%{type: "missing_module"}] =
               Notation.validate_module_name("lib/mix/tasks/x.ex", "defmodule Other do\nend\n")
    end

    test "finds no module-name violation in any task file of the tree" do
      violations =
        "lib/mix/tasks/**/*.ex"
        |> Path.wildcard()
        |> Enum.map(&{&1, File.read!(&1)})
        |> Enum.reject(fn {_path, content} -> String.contains?(content, "defprotocol") end)
        |> Enum.flat_map(fn {path, content} -> Notation.validate_module_name(path, content) end)

      assert violations == []
    end
  end

  defp task_name(path) do
    path
    |> String.replace_prefix("lib/mix/tasks/", "")
    |> String.replace_suffix(".ex", "")
    |> String.replace("/", ".")
  end
end
