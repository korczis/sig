Code.require_file("support/http_stub.exs", __DIR__)

defmodule Sig.Deploy.ValidatorSelectionTest do
  @moduledoc """
  Which validators `Sig.Deploy.Validator.run_all/2` runs: `mix deploy.validate --only TYPE`
  and `--skip TYPE` arrive as repeatable `:only` and `:skip` options.
  """

  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Sig.Deploy.Validator
  alias Sig.Test.HTTPStub

  defp serve do
    HTTPStub.start!(fn conn ->
      conn
      |> Plug.Conn.put_resp_content_type("application/json")
      |> Plug.Conn.send_resp(200, ~s({"status":"ok"}))
    end)
  end

  defp validators(options) do
    {results, _log} =
      with_log(fn ->
        Validator.run_all(serve(), [retry: 0, response_time_threshold: 30_000] ++ options)
      end)

    results |> Map.keys() |> Enum.sort()
  end

  test "--only picks validation types from every validator, not only the defaults" do
    assert validators(
             only: "health",
             only: "concurrent",
             concurrency: 2,
             iterations: 1,
             delay: 0,
             endpoints: ["/"]
           ) ==
             [Validator.Concurrent, Validator.Health]
  end

  test "--skip leaves a type out of the defaults" do
    assert validators(skip: "openapi") == [Validator.Health]
  end

  test "--skip also applies to --only and to named validators" do
    assert validators(only: "health", only: "openapi", skip: "openapi") == [Validator.Health]
    assert validators(validators: [Validator.Health], skip: "health") == []
  end

  test "an unknown validation type is refused" do
    assert_raise ArgumentError,
                 "unknown validation type helth (known: openapi, health, blackboard, links, " <>
                   "concurrent)",
                 fn -> Validator.run_all("http://never.requested", only: "helth") end
  end
end
