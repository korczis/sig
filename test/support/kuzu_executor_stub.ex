defmodule Sig.KuzuExecutorStub do
  @moduledoc """
  Cypher executor for tests (`config :sig, Sig.OSINT.Storage.KuzuDB, executor: ...`). No
  KuzuDB client exists, so a test installs this executor with `install/0`: it reports each
  query to the calling process as `{:cypher, query, params}` and returns the rows the test
  put in its process dictionary under `:kuzu_rows`. The executor is global configuration,
  so tests that install it run synchronously.
  """

  @doc "Installs the executor for the current test and restores the configuration on exit."
  def install do
    previous = Application.get_env(:sig, Sig.OSINT.Storage.KuzuDB, [])
    Application.put_env(:sig, Sig.OSINT.Storage.KuzuDB, executor: {__MODULE__, :execute})

    ExUnit.Callbacks.on_exit(fn ->
      Application.put_env(:sig, Sig.OSINT.Storage.KuzuDB, previous)
    end)
  end

  @doc false
  def execute(query, params) do
    send(self(), {:cypher, query, params})
    {:ok, Process.get(:kuzu_rows, [])}
  end
end
