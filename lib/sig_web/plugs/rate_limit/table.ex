defmodule SigWeb.Plugs.RateLimit.Table do
  @moduledoc """
  Owns the ETS table of `SigWeb.Plugs.RateLimit` and sweeps it.

  An ETS table dies with the process that created it. The plug's `init/1` runs when the
  router is compiled, so a table created there does not exist at runtime; one created in a
  request would die with the request. This process, started by the application supervisor (`lib/sig/application.ex`), creates
  the table at boot and removes expired windows every `:sweep_interval_ms` (default one
  minute) with `SigWeb.Plugs.RateLimit.cleanup_expired/1`.
  """

  use GenServer

  alias SigWeb.Plugs.RateLimit

  @default_sweep_interval_ms 60_000

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(opts) do
    RateLimit.create_table()
    interval = Keyword.get(opts, :sweep_interval_ms, @default_sweep_interval_ms)
    schedule_sweep(interval)
    {:ok, %{interval: interval}}
  end

  @impl true
  def handle_info(:sweep, %{interval: interval} = state) do
    # A window expires `window_ms` after it opened; drop those already past
    RateLimit.cleanup_expired(0)
    schedule_sweep(interval)
    {:noreply, state}
  end

  defp schedule_sweep(interval), do: Process.send_after(self(), :sweep, interval)
end
