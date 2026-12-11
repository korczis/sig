defmodule Sig.DataCase do
  @moduledoc """
  This module defines the setup for tests requiring
  access to the application's data layer.

  You may define functions here to be used as helpers in
  your tests.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use Sig.DataCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate

  alias Ecto.Adapters.SQL.Sandbox

  using do
    quote do
      alias Sig.Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      import Sig.DataCase
    end
  end

  setup tags do
    Sig.DataCase.setup_sandbox(tags)
    :ok
  end

  @doc """
  Sets up the sandbox based on the test tags, and has a test that is not async close every
  circuit breaker when it ends (`close_circuit_breakers/0`).
  """
  def setup_sandbox(tags) do
    pid = Sandbox.start_owner!(Sig.Repo, shared: not tags[:async])
    on_exit(fn -> Sandbox.stop_owner(pid) end)
    unless tags[:async], do: on_exit(&close_circuit_breakers/0)
  end

  @doc """
  Resets every registered `Sig.CircuitBreaker` to closed with no failures counted.

  The breakers are named processes shared by the whole suite (`:llm_circuit_breaker_<type>`
  for each LLM backend). A test that drives a backend into failures, such as the chat API
  tests that check the static fallback, opens its breaker for the next minute, and a later
  test calling that backend got `:circuit_breaker_open` or not depending on how long ago that
  was. Only tests that are not async reset them: an async test could otherwise close a
  breaker another async test is opening.
  """
  def close_circuit_breakers do
    Sig.CircuitBreaker.Registry
    |> Registry.select([{{:"$1", :_, :_}, [], [:"$1"]}])
    |> Enum.each(&Sig.CircuitBreaker.reset/1)
  end

  @doc """
  A helper that transforms changeset errors into a map of messages.

      assert {:error, changeset} = Accounts.create_user(%{password: "short"})
      assert "password is too short" in errors_on(changeset).password
      assert %{password: ["password is too short"]} = errors_on(changeset)

  """
  def errors_on(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end
end
