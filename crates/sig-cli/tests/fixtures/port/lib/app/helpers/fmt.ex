defmodule App.Helpers.Fmt do
  @moduledoc false
  def format(x), do: inspect({x, %Options{}})

  defmodule Options do
    @moduledoc false
    defstruct width: 80
  end
end
