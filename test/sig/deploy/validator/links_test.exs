Code.require_file("../support/http_stub.exs", __DIR__)

defmodule Sig.Deploy.Validator.LinksTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Sig.Deploy.Validator.Links
  alias Sig.Test.HTTPStub

  # A site with a good page, a missing page, a redirect, a redirect without a location
  # header and a page that only answers GET.
  defp site do
    HTTPStub.start!(fn conn ->
      case conn.request_path do
        "/" ->
          html = """
          <html><body>
            <a href="/ok">ok</a>
            <a href="/missing">missing</a>
            <a href="/moved">moved</a>
            <a href="/nowhere">nowhere</a>
            <a href="mailto:someone@example.com">mail</a>
            <img src="/ok">
          </body></html>
          """

          conn |> Plug.Conn.put_resp_content_type("text/html") |> Plug.Conn.send_resp(200, html)

        "/ok" ->
          Plug.Conn.send_resp(conn, 200, "ok")

        "/moved" ->
          conn |> Plug.Conn.put_resp_header("location", "/ok") |> Plug.Conn.send_resp(302, "")

        "/nowhere" ->
          Plug.Conn.send_resp(conn, 302, "")

        "/broken" ->
          Plug.Conn.send_resp(conn, 500, "boom")

        _ ->
          Plug.Conn.send_resp(conn, 404, "missing")
      end
    end)
  end

  defp validate(url, opts) do
    {result, _log} =
      with_log(fn -> Links.validate(url, Keyword.merge([timeout: 2_000], opts)) end)

    result
  end

  test "implements the Sig.Deploy.Validator behaviour" do
    behaviours = Links.__info__(:attributes) |> Keyword.get_values(:behaviour) |> List.flatten()
    assert Sig.Deploy.Validator in behaviours
    assert Links.endpoints() == ["/api/swagger", "/", "/docs"]
  end

  test "reports broken links, follows redirects and flags a missing location header" do
    url = site()

    assert {:error,
            %{endpoint: "links", status: :fail, error: %{type: :broken_links}, data: data}} =
             validate(url, endpoints: ["/"])

    assert [result] = data.results
    assert result.error == "2 broken links found"
    # mailto: is ignored by the default patterns, so it is neither checked nor counted
    assert result.total_links == 4
    refute Enum.any?(result.broken_links, &(&1.url =~ "mailto"))
    assert (url <> "/ok") in result.valid_links
    assert (url <> "/moved") in result.valid_links

    broken = Map.new(result.broken_links, &{&1.url, &1})
    assert broken[url <> "/missing"].status == 404
    assert broken[url <> "/nowhere"].error == "Redirect without location header"

    redirects = Map.new(result.redirect_links, &{&1.url, &1.location})
    assert redirects[url <> "/moved"] == url <> "/ok"
  end

  test "passes when every link resolves" do
    url =
      HTTPStub.start!(fn conn ->
        case conn.request_path do
          "/" ->
            conn
            |> Plug.Conn.put_resp_content_type("text/html")
            |> Plug.Conn.send_resp(
              200,
              ~s(<a href="/ok">ok</a><a href="https://example.invalid/x">x</a>)
            )

          "/ok" ->
            Plug.Conn.send_resp(conn, 200, "ok")
        end
      end)

    assert {:ok, %{status: :pass, data: %{results: [result]}}} =
             validate(url, endpoints: ["/"], check_external: false)

    assert result.valid_links == [url <> "/ok"]
    assert result.broken_count == 0
  end

  test "a link check that crashes or hangs is a broken link, not the end of the run" do
    url =
      HTTPStub.start!(fn conn ->
        case conn.request_path do
          "/" ->
            html = """
            <a href="/ok">ok</a>
            <a href="/hang">hang</a>
            <a href="ftp://files.example/report.pdf">ftp</a>
            <a href="http://exa mple/">space</a>
            """

            conn |> Plug.Conn.put_resp_content_type("text/html") |> Plug.Conn.send_resp(200, html)

          "/ok" ->
            Plug.Conn.send_resp(conn, 200, "ok")

          "/hang" ->
            Process.sleep(2_000)
            Plug.Conn.send_resp(conn, 200, "late")
        end
      end)

    assert {:error, %{data: %{results: [result]}}} =
             validate(url, endpoints: ["/"], check_external: true, timeout: 150)

    assert result.valid_links == [url <> "/ok"]

    errors = Map.new(result.broken_links, &{&1.url, &1.error})

    assert errors == %{
             (url <> "/hang") => "Link check did not finish within 300 ms",
             "ftp://files.example/report.pdf" =>
               ~s(Link check failed: invalid scheme "ftp" for url: ftp://files.example/report.pdf),
             "http://exa mple/" => "Link check failed: :badarg"
           }

    assert result.redirect_links == []
  end

  test "check_link/4 stops at the redirect depth without a request" do
    assert Links.check_link("http://never.requested/", [], 100, 0) == %{
             valid: false,
             status: nil,
             error: "Max redirect depth reached",
             redirect: true,
             location: "http://never.requested/"
           }
  end

  test "resolve_url/3 keeps scheme-qualified URLs and resolves relative ones" do
    base = "http://example.test"
    assert Links.resolve_url("mailto:a@b.c", base, "/") == "mailto:a@b.c"
    assert Links.resolve_url("https://x.test/a", base, "/") == "https://x.test/a"
    assert Links.resolve_url("/a", base, "/docs/x") == "http://example.test/a"
    assert Links.resolve_url("#top", base, "/docs") == "http://example.test/docs#top"
    assert Links.resolve_url("b.html", base, "/docs/a.html") == "http://example.test/docs/b.html"
  end

  test "reports a page that cannot be fetched" do
    url = site()

    assert {:error, %{data: %{results: [result]}}} = validate(url, endpoints: ["/broken"])
    assert result.error == "Failed to fetch HTML content: HTTP 500"
    assert result.total_links == 0

    assert {:error, %{data: %{results: [result]}}} =
             validate(HTTPStub.closed_url!(), endpoints: ["/"])

    assert result.error =~ "Failed to fetch HTML content:"
    assert result.error =~ "request_failed"
  end
end
