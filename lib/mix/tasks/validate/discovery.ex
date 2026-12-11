defmodule Mix.Tasks.Validate.Discovery do
  @moduledoc """
  Finds the validation tasks `mix validate` runs.

  A validation task is a loaded module named `Mix.Tasks.<Namespace>.Validate` or
  `Mix.Tasks.Validate<Name>` that implements `Mix.Tasks.Validate.Behavior`, such as
  `Mix.Tasks.Adr.Validate` (`mix adr.validate`) and `Mix.Tasks.Naming.Validate`
  (`mix naming.validate`).
  """

  @doc """
  The validation tasks among the loaded modules and the modules of this application, each as
  the map `extract_task_info/1` returns.
  """
  def discover_validation_tasks do
    Mix.Task.load_all()

    all_modules = :code.all_loaded() |> Enum.map(&elem(&1, 0))

    app_modules = Application.spec(:sig, :modules) || []

    (all_modules ++ app_modules)
    |> Enum.uniq()
    |> Enum.filter(&validation_task?/1)
    |> Enum.map(&extract_task_info/1)
    |> Enum.reject(&is_nil/1)
  end

  @doc """
  Whether `module` is a validation task: named as one and implementing
  `Mix.Tasks.Validate.Behavior`.
  """
  def validation_task?(module) when is_atom(module) do
    name = Atom.to_string(module)

    named? =
      Regex.match?(~r/^Elixir\.Mix\.Tasks\.[A-Z][a-zA-Z]*\.Validate$/, name) or
        Regex.match?(~r/^Elixir\.Mix\.Tasks\.Validate[A-Z][a-zA-Z]*$/, name)

    named? and match?({:module, ^module}, Code.ensure_loaded(module)) and
      Mix.Tasks.Validate.Behavior in behaviours(module)
  end

  def validation_task?(_), do: false

  @doc """
  The module of a validation task with its validation type, namespace, supported formats and
  metadata, or `nil` when the module does not load.
  """
  def extract_task_info(module) do
    case Code.ensure_loaded(module) do
      {:module, ^module} ->
        %{
          original_module: module,
          validation_type: validation_type(module),
          namespace: namespace(module),
          supports_formats: supported_formats(module),
          metadata: metadata(module)
        }

      _ ->
        nil
    end
  end

  defp behaviours(module) do
    attributes = module.__info__(:attributes)
    # one entry per @behaviour
    Enum.flat_map(
      Keyword.get_values(attributes, :behaviour) ++ Keyword.get_values(attributes, :behavior),
      &List.wrap/1
    )
  end

  defp validation_type(module) do
    if function_exported?(module, :validation_type, 0),
      do: module.validation_type(),
      else: module |> namespace() |> String.downcase() |> String.to_atom()
  end

  defp namespace(module) do
    module
    |> Atom.to_string()
    |> String.replace("Elixir.Mix.Tasks.", "")
    |> String.replace(".Validate", "")
  end

  defp supported_formats(module) do
    if function_exported?(module, :supports_format?, 1),
      do: Enum.filter([:console, :json, :junit, :yaml], &module.supports_format?/1),
      else: [:console, :json]
  end

  defp metadata(module) do
    if function_exported?(module, :metadata, 0),
      do: module.metadata(),
      else: Mix.Tasks.Validate.Behavior.default_metadata()
  end
end
