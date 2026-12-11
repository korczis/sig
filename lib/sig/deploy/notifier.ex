defmodule Sig.Deploy.Notifier do
  @moduledoc """
  Defines the behavior for notifiers that send validation result notifications.

  Notifiers are responsible for sending notifications about validation results to
  external systems, which can include:
  - Webhook notifications with API key authentication
  - Email notifications
  - SMS notifications
  - Integration with monitoring systems

  Each notifier implements the `notify/2` callback, which takes the validation results
  and sends notifications as appropriate.
  """

  @doc """
  Sends notifications about validation results.

  ## Parameters

  - `results` - The validation results to notify about
  - `options` - A keyword list of options specific to the notifier

  ## Returns

  Returns `:ok` on successful notification.

  Returns `{:error, reason}` if notification fails.
  """
  @callback notify(results :: map(), options :: keyword()) ::
              :ok | {:error, any()}

  @doc """
  Run all registered notifiers with the provided validation results.

  ## Parameters

  - `results` - The validation results to notify about
  - `options` - Options to pass to the notifiers

  ## Returns

  Returns `:ok` if all notifiers succeed.

  Returns `{:error, errors}` where `errors` is a map of notifier to error reason.
  """
  def run_all(results, options \\ []) do
    notifiers =
      options[:notifiers] ||
        [
          Sig.Deploy.Notifier.Webhook
        ]

    errors =
      notifiers
      |> Task.async_stream(
        fn notifier ->
          {notifier, notifier.notify(results, options)}
        end,
        timeout: :infinity
      )
      |> Enum.reduce(%{}, fn {:ok, {notifier, result}}, acc ->
        case result do
          :ok -> acc
          {:error, reason} -> Map.put(acc, notifier, reason)
        end
      end)

    if map_size(errors) == 0 do
      :ok
    else
      {:error, errors}
    end
  end
end
