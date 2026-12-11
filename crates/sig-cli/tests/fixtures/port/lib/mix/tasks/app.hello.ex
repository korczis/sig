defmodule Mix.Tasks.App.Hello do
  @moduledoc false
  use Mix.Task
  def run(_args), do: Mix.shell().info("hello")
end
