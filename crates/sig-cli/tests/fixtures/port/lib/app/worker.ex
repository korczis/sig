defmodule App.Worker do
  @moduledoc false
  use GenServer
  alias App.Helpers.{Fmt}

  # App.Plan is mentioned in a comment only
  def init(state), do: {:ok, Fmt.format(state)}
end
