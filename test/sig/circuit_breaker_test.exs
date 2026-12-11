defmodule Sig.CircuitBreakerTest do
  use ExUnit.Case, async: true

  alias Sig.CircuitBreaker

  doctest CircuitBreaker, only: [failed_result?: 1]

  # The failing calls' crash reports
  @moduletag :capture_log

  # Short enough to wait out in the recovery tests, long enough that a loaded machine does not
  # half-open the breaker between opening it and asserting that it is open. Every other test
  # runs with a recovery timeout it can never reach, so it never sees a half-open breaker.
  @recovery_timeout 300

  # A breaker of this test's own, registered where call/3 looks breakers up
  setup context do
    name = :"circuit_breaker_test_#{System.unique_integer([:positive])}"
    recovery_timeout = Map.get(context, :recovery_timeout, :timer.minutes(10))
    config = %{failure_threshold: 2, recovery_timeout: recovery_timeout}
    start_supervised!({CircuitBreaker, name: name, config: config})

    {:ok, name: name}
  end

  defp open!(name) do
    for _ <- 1..2, do: {:error, _} = CircuitBreaker.call(name, fn -> exit(:boom) end)
    assert CircuitBreaker.state(name) == :open
  end

  defp failures(name), do: CircuitBreaker.stats(name).failure_count

  test "a call that returns is a success", %{name: name} do
    assert CircuitBreaker.call(name, fn -> 42 end) == {:ok, 42}
    assert %{success_count: 1, failure_count: 0} = CircuitBreaker.stats(name)
  end

  describe "a returned result" do
    test "an error tuple is returned and is a failure, so errors open the breaker", %{
      name: name
    } do
      assert CircuitBreaker.call(name, fn -> {:error, :service_unavailable} end) ==
               {:ok, {:error, :service_unavailable}}

      assert {CircuitBreaker.state(name), failures(name)} == {:closed, 1}

      assert CircuitBreaker.call(name, fn -> {:error, :service_unavailable} end) ==
               {:ok, {:error, :service_unavailable}}

      assert CircuitBreaker.state(name) == :open

      assert CircuitBreaker.call(name, fn -> {:ok, :never_run} end) ==
               {:error, :circuit_breaker_open}
    end

    test "a success between errors starts the count again", %{name: name} do
      CircuitBreaker.call(name, fn -> {:error, :boom} end)
      assert CircuitBreaker.call(name, fn -> {:ok, :fine} end) == {:ok, {:ok, :fine}}
      CircuitBreaker.call(name, fn -> {:error, :boom} end)

      assert %{state: :closed, failure_count: 1, success_count: 1} = CircuitBreaker.stats(name)
    end

    test "the call's classifier decides what fails", %{name: name} do
      server_error? = &match?({:error, {:http, status}} when status >= 500, &1)

      for _ <- 1..3 do
        assert CircuitBreaker.call(name, fn -> {:error, {:http, 400}} end,
                 failure?: server_error?
               ) == {:ok, {:error, {:http, 400}}}
      end

      assert %{state: :closed, failure_count: 0, success_count: 3} = CircuitBreaker.stats(name)

      CircuitBreaker.call(name, fn -> :degraded end, failure?: &(&1 == :degraded))
      CircuitBreaker.call(name, fn -> {:error, {:http, 503}} end, failure?: server_error?)

      assert CircuitBreaker.state(name) == :open
    end

    test "a classifier that cannot judge the result counts it as a failure", %{name: name} do
      assert CircuitBreaker.call(name, fn -> :odd end, failure?: fn _ -> raise "no idea" end) ==
               {:ok, :odd}

      assert failures(name) == 1
    end
  end

  test "a function that raises fails the call, not the caller", %{name: name} do
    assert {:error, {:exception, %RuntimeError{message: "backend broke"}}} =
             CircuitBreaker.call(name, fn -> raise "backend broke" end)

    assert failures(name) == 1
    assert CircuitBreaker.state(name) == :closed
  end

  test "a function that is killed fails the call, not the caller", %{name: name} do
    test_pid = self()

    caller =
      Task.async(fn ->
        CircuitBreaker.call(name, fn ->
          send(test_pid, {:running, self()})
          Process.sleep(:infinity)
        end)
      end)

    assert_receive {:running, function_pid}
    Process.exit(function_pid, :kill)

    assert Task.await(caller) == {:error, {:exit, :killed}}
    assert failures(name) == 1
  end

  test "a throw and an exit are failures in their own terms", %{name: name} do
    assert CircuitBreaker.call(name, fn -> throw(:oops) end) == {:error, {:throw, :oops}}
    assert CircuitBreaker.call(name, fn -> exit(:boom) end) == {:error, {:exit, :boom}}
    assert CircuitBreaker.state(name) == :open
  end

  test "timeouts open the breaker at its threshold, and the late call is stopped", %{
    name: name
  } do
    test_pid = self()

    slow = fn ->
      send(test_pid, {:running, self()})
      Process.sleep(:infinity)
    end

    assert CircuitBreaker.call(name, slow, timeout: 20) == {:error, :timeout}
    assert_receive {:running, first}
    refute Process.alive?(first)
    assert {CircuitBreaker.state(name), failures(name)} == {:closed, 1}

    assert CircuitBreaker.call(name, slow, timeout: 20) == {:error, :timeout}
    assert CircuitBreaker.state(name) == :open

    # An open breaker fails fast, without running the function
    assert CircuitBreaker.call(name, slow, timeout: 20) == {:error, :circuit_breaker_open}
    assert_received {:running, _second}
    refute_received {:running, _}
  end

  test "a caller that goes away stops its call", %{name: name} do
    test_pid = self()

    caller =
      spawn(fn ->
        CircuitBreaker.call(name, fn ->
          send(test_pid, {:running, self()})

          # Blocks once the test watches it, so its exit reason is always observed
          receive do
            :watched -> send(test_pid, {:watched, self()})
          end

          Process.sleep(:infinity)
        end)
      end)

    caller_ref = Process.monitor(caller)

    assert_receive {:running, function_pid}, 5_000
    function = Process.monitor(function_pid)
    send(function_pid, :watched)
    assert_receive {:watched, ^function_pid}, 5_000

    Process.exit(caller, :kill)

    assert_receive {:DOWN, ^caller_ref, :process, ^caller, :killed}, 5_000

    assert_receive {:DOWN, ^function, :process, ^function_pid, {:shutdown, :caller_down}},
                   5_000
  end

  describe "after the recovery timeout" do
    @describetag recovery_timeout: @recovery_timeout

    test "an open breaker half-opens, and a successful call closes it", %{name: name} do
      open!(name)
      Process.sleep(@recovery_timeout + 10)

      assert CircuitBreaker.state(name) == :half_open
      assert CircuitBreaker.call(name, fn -> :recovered end) == {:ok, :recovered}
      assert %{state: :closed, failure_count: 0} = CircuitBreaker.stats(name)
    end

    test "a failed call while half-open opens the breaker again", %{name: name} do
      open!(name)
      Process.sleep(@recovery_timeout + 10)

      assert {:error, {:exception, %RuntimeError{}}} =
               CircuitBreaker.call(name, fn -> raise "still broken" end)

      assert CircuitBreaker.state(name) == :open
    end

    test "an error answered while half-open opens the breaker again", %{name: name} do
      open!(name)
      Process.sleep(@recovery_timeout + 10)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert CircuitBreaker.call(name, fn -> {:error, :still_down} end) ==
                   {:ok, {:error, :still_down}}
        end)

      assert log =~ "Circuit breaker test call failed, reopening circuit"
      assert CircuitBreaker.state(name) == :open
    end
  end
end
