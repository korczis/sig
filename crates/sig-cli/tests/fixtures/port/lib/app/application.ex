defmodule App.Application do
  @moduledoc """
  The root. Mentions App.Dead in prose only.
  """
  use Application

  def start(_type, _args) do
    Supervisor.start_link([App.Worker], strategy: :one_for_one)
  end
end
