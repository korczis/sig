defmodule Sig.Deploy.Validator do
  @moduledoc """
  Defines the behavior for validators that check API endpoints in a Fly.io deployment.

  Validators are responsible for checking specific aspects of the API, such as:
  - OpenAPI specification availability and response time
  - Health endpoints functionality
  - Blackboard API endpoints
  - HTML content and links
  - Concurrent request handling

  Each validator implements the `validate/2` callback, which performs the validation
  and returns a result map with standardized keys.
  """

  @doc """
  Validates a specific aspect of the API at the given base URL.

  ## Parameters

  - `base_url` - The base URL of the API to validate (e.g., "https://sig-prismatic.fly.dev")
  - `options` - A keyword list of options specific to the validator

  ## Returns

  Returns `{:ok, results}` on successful validation, where `results` is a map containing:
  - `:endpoint` - The endpoint that was validated (e.g., "/api/openapi.json")
  - `:status` - The validation status (`:pass`, `:fail`, or `:warning`)
  - `:response_time_ms` - The response time in milliseconds
  - `:threshold_ms` - The threshold for acceptable response time
  - `:status_code` - The HTTP status code received
  - `:details` - Additional details about the validation

  Returns `{:error, reason}` on validation failure due to technical issues.
  """
  @callback validate(base_url :: String.t(), options :: keyword()) ::
              {:ok, map()} | {:error, any()}

  @doc """
  Returns a list of endpoints that this validator is responsible for.

  ## Returns

  Returns a list of endpoint paths that this validator checks.
  """
  @callback endpoints() :: [String.t()]

  @doc """
  Run all registered validators against the provided base URL.

  ## Parameters

  - `base_url` - The base URL of the API to validate
  - `options` - Options to pass to the validators. Three of them choose the validators:
    `:validators` (the modules), else `:only` (repeatable validation types: openapi,
    health, blackboard, links, concurrent; the default is openapi and health), and `:skip`
    (repeatable types to leave out). An unknown type raises `ArgumentError`.

  ## Returns

  Returns a map with validator names as keys and their results as values.
  """
  def run_all(base_url, options \\ []) do
    options
    |> selected_validators()
    |> Task.async_stream(
      fn validator ->
        {validator, validator.validate(base_url, options)}
      end,
      timeout: :infinity
    )
    |> Enum.into(%{}, fn {:ok, {validator, result}} -> {validator, result} end)
  end

  @validators [
    Sig.Deploy.Validator.OpenAPI,
    Sig.Deploy.Validator.Health,
    Sig.Deploy.Validator.Blackboard,
    Sig.Deploy.Validator.Links,
    Sig.Deploy.Validator.Concurrent
  ]

  @default_validators [Sig.Deploy.Validator.OpenAPI, Sig.Deploy.Validator.Health]

  # `:validators` names the modules; otherwise `:only` (repeatable) picks validation types
  # from every validator, the default is OpenAPI and Health, and `:skip` drops types
  defp selected_validators(options) do
    validators =
      case {options[:validators], Keyword.get_values(options, :only)} do
        {nil, []} -> @default_validators
        {nil, only} -> Enum.filter(@validators, &(validator_type(&1) in known_types(only)))
        {validators, _only} -> validators
      end

    skip = known_types(Keyword.get_values(options, :skip))
    Enum.reject(validators, &(validator_type(&1) in skip))
  end

  defp known_types(types) do
    known = Enum.map(@validators, &validator_type/1)

    case types -- known do
      [] ->
        types

      unknown ->
        raise ArgumentError,
              "unknown validation type #{Enum.join(unknown, ", ")} " <>
                "(known: #{Enum.join(known, ", ")})"
    end
  end

  defp validator_type(validator),
    do: validator |> Module.split() |> List.last() |> String.downcase()
end
