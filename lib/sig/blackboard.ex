defmodule Sig.Blackboard do
  @moduledoc "Facade for Blackboard operations."

  alias Blackboard.Storage.Ets

  def emit(params) do
    Ets.emit(params)
  end

  def fetch(ns, topic, opts \\ []) do
    Ets.fetch(ns, topic, opts)
  end

  def topic(ns, topic) do
    "sig:blackboard:#{ns}:#{topic}"
  end

  # Keyed API: one topic per key in the "sig:blackboard" namespace. The store is
  # append-only, so the latest message under a key is its current value.

  @keyed_ns "sig:blackboard"

  @doc """
  Posts `value` under topic `key` in the `"sig:blackboard"` namespace.

  Returns `:ok`, or `{:error, message}` when the storage refuses the message.
  """
  def post(key, value) do
    {:ok, _msg} = Ets.emit(%{ns: @keyed_ns, topic: key, payload: value})
    :ok
  rescue
    e -> {:error, Exception.message(e)}
  end

  @doc """
  Reads the latest value posted under `key` with `post/2`.

  Returns `{:ok, value}`, or `{:error, :not_found}` when nothing was posted under
  `key` or it was deleted with `delete/1`.
  """
  def read(key) do
    case Ets.fetch(@keyed_ns, key, limit: 1) do
      {[%{payload: value}], _next_seq} when not is_nil(value) -> {:ok, value}
      {_items, _next_seq} -> {:error, :not_found}
    end
  end

  @doc """
  Deletes `key` by posting a `nil` tombstone, after which `read/1` returns
  `{:error, :not_found}`. Returns what `post/2` returns.
  """
  def delete(key), do: post(key, nil)

  def list_by_namespace(namespace) do
    try do
      messages = Ets.fetch(namespace, "*", [])
      {:ok, messages}
    rescue
      _ -> {:ok, []}
    end
  end

  def clear_namespace(_namespace) do
    try do
      # For now, return ok - actual implementation would clear the namespace
      :ok
    rescue
      _ -> {:error, :clear_failed}
    end
  end

  def get_recent_messages(_limit) do
    try do
      # For now, return empty list - actual implementation would fetch recent messages
      {:ok, []}
    rescue
      _ -> {:error, :fetch_failed}
    end
  end
end
