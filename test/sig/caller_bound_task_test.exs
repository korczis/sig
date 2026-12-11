defmodule Sig.CallerBoundTaskTest do
  use ExUnit.Case, async: true

  alias Sig.CallerBoundTask

  # The crashed tasks' reports are logged at error level
  @moduletag :capture_log

  describe "async/1" do
    test "answers the result, and a crash as {:exit, reason} without touching the caller" do
      assert Task.await(CallerBoundTask.async(fn -> :answer end)) == :answer

      task = CallerBoundTask.async(fn -> raise "task exploded" end)
      assert {:exit, {%RuntimeError{message: "task exploded"}, _}} = Task.yield(task, 1_000)
    end

    test "a task stops when its caller is killed" do
      test_pid = self()

      caller =
        spawn(fn ->
          task =
            CallerBoundTask.async(fn -> block_for(test_pid) end)

          Task.yield(task, :infinity)
        end)

      assert_stops_with_caller(caller)
    end
  end

  test "returns every result, and a crash as {:exit, reason} without touching the caller" do
    results =
      [1, :raise, :exit, 4]
      |> CallerBoundTask.async_stream(
        fn
          :raise -> raise "task exploded"
          :exit -> exit(:task_gone)
          n -> n * 10
        end,
        zip_input_on_exit: true
      )
      |> Enum.to_list()

    assert [{:ok, 10}, {:exit, {:raise, {%RuntimeError{message: "task exploded"}, _}}}] =
             Enum.take(results, 2)

    assert Enum.drop(results, 2) == [{:exit, {:exit, :task_gone}}, {:ok, 40}]
  end

  test "a task that outlives the timeout is killed and reported" do
    assert [{:exit, {:slow, :timeout}}] =
             [:slow]
             |> CallerBoundTask.async_stream(fn _ -> Process.sleep(:infinity) end,
               timeout: 50,
               on_timeout: :kill_task,
               zip_input_on_exit: true
             )
             |> Enum.to_list()
  end

  test "a task stops when its caller dies, even when the caller is killed" do
    test_pid = self()

    caller =
      spawn(fn ->
        [:work]
        |> CallerBoundTask.async_stream(
          fn _ -> block_for(test_pid) end,
          timeout: :infinity
        )
        |> Enum.to_list()
      end)

    assert_stops_with_caller(caller)
  end

  # The task's side of the handshake: report its pid, wait until the test watches it, then
  # block until it is stopped
  defp block_for(test_pid) do
    send(test_pid, {:task, self()})

    receive do
      :watched -> send(test_pid, {:blocking, self()})
    end

    Process.sleep(:infinity)
  end

  # Kills `caller` only once the test monitors both the caller and its task and the task
  # has answered while monitored, so the task's exit reason is always observed: a task
  # stopped by anything other than its watcher fails here with that reason
  defp assert_stops_with_caller(caller) do
    caller_ref = Process.monitor(caller)

    assert_receive {:task, task}, 5_000
    task_ref = Process.monitor(task)
    send(task, :watched)
    assert_receive {:blocking, ^task}, 5_000

    Process.exit(caller, :kill)

    assert_receive {:DOWN, ^caller_ref, :process, ^caller, :killed}, 5_000
    assert_receive {:DOWN, ^task_ref, :process, ^task, {:shutdown, :caller_down}}, 5_000
  end
end
