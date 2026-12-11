defmodule Sig.ReqStub do
  @moduledoc """
  The `Req` plug that OSINT and LLM HTTP go through in tests (`config/test.exs`).

  It runs the `Req.Test` stub the test registered under `name`
  (`Req.Test.stub(Sig.OSINT.HTTPClient, fn conn -> ... end)`; LLM tests use `Sig.LLMStub`,
  which registers under `Sig.LLM.HTTP`). A test that registered none
  meets an unreachable service (`econnrefused`), as it would with the service not running,
  instead of crashing in code it does not test. Nothing reaches the network either way.
  """

  @behaviour Plug

  @impl true
  def init(name), do: name

  @impl true
  def call(conn, name) do
    Req.Test.call(conn, name)
  rescue
    error in RuntimeError ->
      if String.starts_with?(error.message, "cannot find mock/stub"),
        do: Req.Test.transport_error(conn, :econnrefused),
        else: reraise(error, __STACKTRACE__)
  end
end
