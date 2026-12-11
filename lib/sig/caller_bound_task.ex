defmodule Sig.CallerBoundTask do
  @moduledoc """
  Tasks that are not linked to their caller, yet never outlive it.

  A task started with `Task.async/1` or `Task.async_stream/3` is linked to its caller: when
  the work raises or exits, the caller (a LiveView, a controller, a GenServer) dies with it.
  The tasks started here run under the application's `Sig.CircuitBreaker.TaskSupervisor`
  instead, so a crash reaches the caller as `{:exit, reason}`, a failure it can report.

  Unlinked tasks of `Task.Supervisor` keep running when their caller dies, and a stream's
  clean-up does not run when its caller is killed. Each task here therefore watches its
  caller and stops with `{:shutdown, :caller_down}` when the caller goes away, taking any
  task linked to it along, since nothing waits for its result any more.
  """

  @supervisor Sig.CircuitBreaker.TaskSupervisor

  @doc """
  Like `Task.Supervisor.async_nolink/2` under the application's task supervisor, with the
  task bound to the calling process. Collect it with `Task.yield/2` and `Task.shutdown/2`:
  a crash comes back as `{:exit, reason}`.
  """
  @spec async((-> term())) :: Task.t()
  def async(fun) do
    caller = self()
    Task.Supervisor.async_nolink(@supervisor, fn -> run_for(caller, fun) end)
  end

  @doc """
  Like `Task.Supervisor.async_stream_nolink/4` under the application's task supervisor, with
  every task bound to the calling process. Takes the same options.
  """
  @spec async_stream(Enumerable.t(), (term() -> term()), keyword()) :: Enumerable.t()
  def async_stream(enumerable, fun, opts) do
    caller = self()

    Task.Supervisor.async_stream_nolink(
      @supervisor,
      enumerable,
      fn element -> run_for(caller, fn -> fun.(element) end) end,
      opts
    )
  end

  # Runs `fun` in the task. A watcher linked to the task stops it when the caller goes away,
  # and ends with the task otherwise.
  defp run_for(caller, fun) do
    task = self()

    spawn_link(fn ->
      caller_ref = Process.monitor(caller)
      task_ref = Process.monitor(task)

      receive do
        {:DOWN, ^caller_ref, :process, _pid, _reason} -> exit({:shutdown, :caller_down})
        {:DOWN, ^task_ref, :process, _pid, _reason} -> :ok
      end
    end)

    fun.()
  end
end
