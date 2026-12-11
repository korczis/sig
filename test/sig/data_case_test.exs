defmodule Sig.DataCaseTest do
  @moduledoc """
  The shared test cases leave no circuit breaker open behind a test that is not async: the
  breakers are named processes the whole suite shares, and one a test opened made a later
  test's backend call answer `:circuit_breaker_open` for the next minute.
  """

  use Sig.DataCase, async: false

  alias Sig.CircuitBreaker

  test "close_circuit_breakers/0 closes every registered breaker and forgets its failures" do
    names = [:data_case_test_breaker_a, :data_case_test_breaker_b]

    for name <- names do
      for _ <- 1..5, do: CircuitBreaker.call(name, fn -> {:error, :down} end)
      assert CircuitBreaker.state(name) == :open
    end

    assert Sig.DataCase.close_circuit_breakers() == :ok

    for name <- names do
      assert %{state: :closed, failure_count: 0} = CircuitBreaker.stats(name)
    end
  end
end
