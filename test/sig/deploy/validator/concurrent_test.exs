Code.require_file("../support/http_stub.exs", __DIR__)

defmodule Sig.Deploy.Validator.ConcurrentTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Sig.Deploy.Validator.Concurrent
  alias Sig.Test.HTTPStub

  defp validate(url, opts) do
    {result, _log} =
      with_log(fn ->
        Concurrent.validate(url, Keyword.merge([concurrency: 3, iterations: 2, delay: 0], opts))
      end)

    result
  end

  test "implements the Sig.Deploy.Validator behaviour" do
    behaviours =
      Concurrent.__info__(:attributes) |> Keyword.get_values(:behaviour) |> List.flatten()

    assert Sig.Deploy.Validator in behaviours
    assert "/api/health" in Concurrent.endpoints()
    assert length(Concurrent.endpoints()) == 7
  end

  test "passes when every concurrent request succeeds in time" do
    url = HTTPStub.start!(&Plug.Conn.send_resp(&1, 200, "ok"))

    assert {:ok, %{endpoint: "concurrent_load", status: :pass, data: data}} =
             validate(url, endpoints: ["/api/health", "/api/health/live"])

    assert %{concurrency: 3, iterations: 2, results: [first, second]} = data
    assert first.endpoint == "/api/health" and second.endpoint == "/api/health/live"
    assert first.success and first.success_rate == 100.0 and first.status_codes == %{200 => 6}
  end

  test "fails on server errors and records the status codes" do
    url = HTTPStub.start!(&Plug.Conn.send_resp(&1, 500, "boom"))

    assert {:error, %{status: :fail, error: %{type: :concurrent_check_failed}, data: data}} =
             validate(url, endpoints: ["/api/health"])

    assert [%{success: false, status_codes: %{500 => 6}, error: error}] = data.results
    assert error =~ "Error rate (100.0%) exceeds acceptable threshold"
  end

  test "counts requests that could not be made as failures" do
    url = HTTPStub.closed_url!()

    assert [%{success: false, status: nil, error: %{reason: :request_failed}} | _] =
             Concurrent.run_concurrent_requests(url, "/api/health", 2, [])
  end

  test "an endpoint that never answers is a failure within the timeout, not a crash" do
    url = HTTPStub.start_silent!()
    started = System.monotonic_time(:millisecond)

    results = Concurrent.run_concurrent_requests(url, "/api/health", 3, [], timeout: 200)

    assert length(results) == 3
    assert Enum.all?(results, &(&1.success == false and &1.status == nil))
    assert System.monotonic_time(:millisecond) - started < 2_000
  end
end

defmodule Sig.Deploy.Validator.ConcurrentLoggingTest do
  # Changes the global Logger level, so it must not run alongside async tests
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Sig.Deploy.Validator.Concurrent
  alias Sig.Test.HTTPStub

  test "logs the progress of each endpoint at :info" do
    url = HTTPStub.start!(&Plug.Conn.send_resp(&1, 200, "ok"))

    level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: level) end)

    log =
      capture_log([level: :info], fn ->
        assert {:ok, _} =
                 Concurrent.validate(url,
                   endpoints: ["/api/health"],
                   concurrency: 2,
                   iterations: 1,
                   delay: 0
                 )
      end)

    assert log =~ "Starting concurrent validation with 2 concurrent requests per endpoint"
    assert log =~ "Testing endpoint /api/health with 2 concurrent requests over 1 iterations"
  end
end
