defmodule Mix.Tasks.Validate.DiscoveryTest do
  use ExUnit.Case, async: true

  alias Mix.Tasks.Validate.Discovery

  test "finds the validation tasks, each with its type, namespace, formats and metadata" do
    tasks = Discovery.discover_validation_tasks()
    modules = Enum.map(tasks, & &1.original_module)

    assert Mix.Tasks.Adr.Validate in modules
    assert Mix.Tasks.Naming.Validate in modules

    for task <- tasks do
      assert Map.keys(task) |> Enum.sort() ==
               [:metadata, :namespace, :original_module, :supports_formats, :validation_type]

      assert is_atom(task.validation_type)
      assert :console in task.supports_formats
    end
  end

  test "a validation task is named as one and implements the behaviour" do
    assert Discovery.validation_task?(Mix.Tasks.Adr.Validate)

    # Named like one, no behaviour; the behaviour itself; not a module name; not an atom
    refute Discovery.validation_task?(Mix.Tasks.Docs.Validate)
    refute Discovery.validation_task?(Mix.Tasks.Validate.Behavior)
    refute Discovery.validation_task?(Mix.Tasks.Validate)
    refute Discovery.validation_task?(String)
    refute Discovery.validation_task?(Mix.Tasks.Missing.Validate)
    refute Discovery.validation_task?("Mix.Tasks.Adr.Validate")
  end

  test "extracts a task's information, and nothing from a module that does not load" do
    assert %{
             original_module: Mix.Tasks.Adr.Validate,
             validation_type: :adr,
             namespace: "Adr"
           } = Discovery.extract_task_info(Mix.Tasks.Adr.Validate)

    assert Discovery.extract_task_info(Mix.Tasks.Missing.Validate) == nil
  end

  test "falls back to the name, the default formats and the default metadata" do
    # docs.validate implements none of the behaviour's callbacks
    info = Discovery.extract_task_info(Mix.Tasks.Docs.Validate)

    assert info.validation_type == :docs
    assert info.supports_formats == [:console, :json]
    assert info.metadata == Mix.Tasks.Validate.Behavior.default_metadata()
  end
end
