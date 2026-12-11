defmodule SigWeb.Plugs.RateLimit.TableTest do
  # Uses the application's rate-limit table
  use ExUnit.Case, async: false

  alias SigWeb.Plugs.RateLimit.Table

  @table :sig_rate_limits

  test "the table belongs to the long-lived Table process, not to a request" do
    assert :ets.info(@table, :owner) == Process.whereis(Table)
  end

  test "a sweep removes expired windows and keeps live ones" do
    expired = {:test_window, System.unique_integer([:positive])}
    live = {:test_window, System.unique_integer([:positive])}
    now = System.system_time(:millisecond)
    :ets.insert(@table, {expired, 3, now - 1_000})
    :ets.insert(@table, {live, 1, now + 60_000})
    on_exit(fn -> :ets.delete(@table, live) end)

    send(Table, :sweep)
    :sys.get_state(Table)

    assert :ets.lookup(@table, expired) == []
    assert [{^live, 1, _expires_at}] = :ets.lookup(@table, live)
  end
end
