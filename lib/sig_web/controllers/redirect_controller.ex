defmodule SigWeb.RedirectController do
  @moduledoc """
  Permanent (301) redirects from the former URLs of a page to its canonical URL, so links
  written into older documents keep working.
  """

  use SigWeb, :controller

  @doc """
  `/chat/:channel` (ADR-0027) and `/ai-chat/:channel` lead to the canonical
  `/chat/rooms/:channel`.
  """
  def chat_room(conn, %{"channel" => channel}) do
    conn
    |> put_status(:moved_permanently)
    |> redirect(to: ~p"/chat/rooms/#{channel}")
  end
end
