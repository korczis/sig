defmodule Mix.Tasks.Validate.Behavior do
  @moduledoc """
  The contract of a validation task, the tasks `mix validate` runs.

  `Mix.Tasks.Validate.Discovery` finds the modules that implement it and are named
  `Mix.Tasks.<Namespace>.Validate` or `Mix.Tasks.Validate<Name>`.

  ## Implementation Requirements

  A validation task implements this behaviour to be run by `mix validate`. It defines a
  standard interface for:

  - Task execution with options
  - Result reporting and formatting
  - Integration with CI/CD pipelines
  - Error handling and exit codes

  ## Example Implementation

      defmodule Mix.Tasks.Adr.Validate do
        @behaviour Mix.Tasks.Validate.Behavior
        use Mix.Task

        @impl Mix.Tasks.Validate.Behavior
        def validate(options \\ []) do
          # Implementation here
          {:ok, results} # or {:error, reason}
        end

        @impl Mix.Tasks.Validate.Behavior
        def validation_type, do: :adr

        @impl Mix.Tasks.Validate.Behavior
        def supports_format?(format), do: format in ~w[console json junit]a

        def run(args), do: Mix.Tasks.Validate.Runner.execute(__MODULE__, args)
      end

  ## Architecture Decision Record Compliance

  This behavior implements requirements from:
  - ADR-0001: Core System Instructions (reproducible artifacts, no fabrication)
  - ADR-0002: Project Instructions & Workflow (alpine methodology)
  - ADR-0009: Mix Task Architecture (dot notation, one-module-per-file)
  """

  @doc """
  Execute validation with given options.

  This is the main validation function that all implementing modules must provide.
  It should perform the specific validation logic and return a standardized result.

  ## Parameters

  - `options` - Keyword list of options (format, output, verbose, etc.)

  ## Returns

  - `{:ok, results}` - Validation succeeded with results map
  - `{:error, reason}` - Validation failed with error information

  ## Result Format

  The results map should contain:
  - `:status` - `:pass` or `:fail`
  - `:violations` - List of violations (if any)
  - `:summary` - Summary statistics
  - `:metadata` - Additional metadata

  ## Examples

      # Basic validation
      validate([])
      #=> {:ok, %{status: :pass, violations: [], summary: %{total: 100, passed: 100}}}

      # With options
      validate(format: :json, verbose: true)
      #=> {:ok, %{status: :fail, violations: [...], summary: %{...}}}
  """
  @callback validate(options :: keyword()) ::
              {:ok, map()} | {:error, String.t() | atom()}

  @doc """
  Return the validation type identifier.

  This should be a unique atom identifying the type of validation this
  module performs; `mix validate --include-only` and `--exclude` select tasks by it.

  ## Examples

      validation_type() #=> :adr
      validation_type() #=> :naming
      validation_type() #=> :changelog
  """
  @callback validation_type() :: atom()

  @doc """
  Check if the validation task supports a specific output format.

  ## Parameters

  - `format` - The format to check (`:console`, `:json`, `:junit`, etc.)

  ## Returns

  - `true` if format is supported
  - `false` if format is not supported

  ## Examples

      supports_format?(:json) #=> true
      supports_format?(:xml) #=> false
  """
  @callback supports_format?(format :: atom()) :: boolean()

  @doc """
  Get validation task metadata.

  Optional callback that provides additional metadata about the validation task.
  Default implementation returns basic metadata.

  ## Returns

  Map containing:
  - `:description` - Human-readable description
  - `:priority` - Validation priority (`:critical`, `:high`, `:medium`, `:low`)
  - `:dependencies` - List of other validations this depends on
  - `:category` - Category of validation (`:code`, `:docs`, `:structure`, etc.)
  """
  @callback metadata() :: map()

  @optional_callbacks [metadata: 0]

  @doc """
  Default metadata implementation.

  Provides sensible defaults for validation tasks that don't implement
  the metadata/0 callback.
  """
  def default_metadata do
    %{
      description: "Validation task",
      priority: :medium,
      dependencies: [],
      category: :general
    }
  end
end
