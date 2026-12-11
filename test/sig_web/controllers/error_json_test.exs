defmodule SigWeb.ErrorJsonTest do
  use SigWeb.ConnCase, async: true

  test "renders 404" do
    assert SigWeb.ErrorJson.render("404.json", %{}) == %{errors: %{detail: "Not Found"}}
  end

  test "renders 500" do
    assert SigWeb.ErrorJson.render("500.json", %{}) ==
             %{errors: %{detail: "Internal Server Error"}}
  end
end
