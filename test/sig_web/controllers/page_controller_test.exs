defmodule SigWeb.PageControllerTest do
  use SigWeb.ConnCase, async: true

  # `/` is the static landing page, PageController.home (page_html/home.html.heex)

  test "GET / serves the landing page", %{conn: conn} do
    html = conn |> get(~p"/") |> html_response(200)

    assert html =~ "Prismatic Sig"
    assert html =~ "Multi-Agent Cognitive Architecture"
    assert html =~ ~s(href="/blackboard")
    assert html =~ ~s(href="/osint")
  end

  test "GET / carries the landing page metadata", %{conn: conn} do
    html = conn |> get(~p"/") |> html_response(200)

    assert html =~ ~r/<meta name="description" content="Advanced multi-agent LLM framework/
  end

  test "every page the landing page links to is served", %{conn: conn} do
    html = conn |> get(~p"/") |> html_response(200)

    links =
      ~r/href="(\/[^"#]*)"/
      |> Regex.scan(html, capture: :all_but_first)
      |> List.flatten()
      |> Enum.reject(&String.starts_with?(&1, "/assets/"))
      |> Enum.uniq()

    assert "/osint" in links

    for path <- links do
      status = build_conn() |> get(path) |> Map.fetch!(:status)
      assert status in 200..399, "#{path} linked from / answered #{status}"
    end
  end
end
