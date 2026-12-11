defmodule Sig.ReqStubTest do
  @moduledoc """
  Tests for `Sig.ReqStub`, the `Req` plug OSINT HTTP goes through in tests.
  """

  use ExUnit.Case, async: true

  alias Sig.OSINT.HTTPClient

  defp request(name), do: Req.get("http://osint.test/", plug: {Sig.ReqStub, name}, retry: false)

  test "runs the stub the test registered" do
    Req.Test.stub(:req_stub_test, fn conn -> Req.Test.text(conn, "stubbed") end)

    assert {:ok, %Req.Response{status: 200, body: "stubbed"}} = request(:req_stub_test)
  end

  test "answers econnrefused when the test registered no stub" do
    assert {:error, %Req.TransportError{reason: :econnrefused}} = request(:req_stub_test_none)
  end

  test "is the plug OSINT HTTP goes through in tests" do
    ExUnit.CaptureLog.capture_log(fn ->
      assert {:error, :econnrefused} = HTTPClient.get("http://osint.test/")
    end)
  end

  test "lets every other stub failure through" do
    Req.Test.expect(:req_stub_test_once, fn conn -> Req.Test.text(conn, "once") end)

    assert {:ok, %Req.Response{body: "once"}} = request(:req_stub_test_once)
    assert_raise RuntimeError, ~r/no mock or stub/, fn -> request(:req_stub_test_once) end
  end
end
