defmodule SigWeb.SSETest do
  use SigWeb.ConnCase, async: true

  alias SigWeb.SSE

  defp stream, do: SSE.start_stream(build_conn())

  # The test adapter also sends this process messages about the response, so every
  # handler keeps going on messages it does not know

  describe "event_loop/4" do
    test "without a timeout it pings until the handler stops" do
      Process.send_after(self(), :stop, 60)

      handler = fn
        :stop, _state -> {:stop, :done}
        _other, state -> {:ok, state}
      end

      conn = SSE.event_loop(stream(), %{}, handler, heartbeat_interval: 10, timeout: :infinity)

      assert conn.state == :chunked
      refute_received :stop
    end

    test "with a timeout it ends after that long without a message" do
      started = System.monotonic_time(:millisecond)

      SSE.event_loop(stream(), %{}, fn _msg, state -> {:ok, state} end,
        heartbeat_interval: 10,
        timeout: 30
      )

      assert System.monotonic_time(:millisecond) - started >= 30
    end

    test "a message restarts the timeout" do
      # The loop runs in this process, so the handler records into the process dictionary
      Process.send_after(self(), :tick, 20)
      Process.send_after(self(), :stop, 45)

      SSE.event_loop(
        stream(),
        %{},
        fn
          :tick, state ->
            Process.put(:ticked, true)
            {:ok, state}

          :stop, _state ->
            {:stop, :done}

          _other, state ->
            {:ok, state}
        end,
        heartbeat_interval: 10,
        timeout: 30
      )

      # :stop arrives 45 ms in, past the 30 ms timeout, so the tick restarted it
      assert Process.get(:ticked)
    end

    test "defaults come from the application environment" do
      # config/test.exs sets a 100 ms timeout
      started = System.monotonic_time(:millisecond)

      SSE.event_loop(stream(), %{}, fn _msg, state -> {:ok, state} end)

      assert System.monotonic_time(:millisecond) - started >= 100
    end
  end
end
