defmodule Sig.LLM.HTTPTest do
  @moduledoc """
  `Sig.LLM.HTTP`, the one HTTP path of the LLM backends, and `Sig.LLMStub`, the stand-in
  provider the LLM tests answer from.
  """

  use ExUnit.Case, async: true

  alias Sig.LLM.HTTP
  alias Sig.LLMStub

  @config %{base_url: "https://llm.example/v1", timeout: 1_000}

  describe "request/2" do
    test "sends the request under the base URL and answers the decoded JSON" do
      LLMStub.respond(201, %{"id" => "chatcmpl-1", "choices" => []})

      assert {:ok, 201, %{"id" => "chatcmpl-1", "choices" => []}} =
               HTTP.request(@config,
                 method: :post,
                 url: "/chat/completions",
                 json: %{model: "gpt-4"},
                 headers: [{"authorization", "Bearer sk-test"}],
                 params: [limit: 5]
               )

      assert %{
               method: "POST",
               path: "/v1/chat/completions",
               query: %{"limit" => "5"},
               headers: %{"authorization" => "Bearer sk-test"},
               body: %{"model" => "gpt-4"}
             } = LLMStub.next_request()

      LLMStub.refute_request()
    end

    test "keeps a body that is not JSON as a binary" do
      ndjson = ~s({"response":"Hel"}\n{"response":"lo","done":true}\n)
      LLMStub.stub(fn _request -> {:raw, 200, "application/x-ndjson", ndjson} end)
      assert {:ok, 200, ^ndjson} = HTTP.request(@config, url: "/api/generate")

      LLMStub.respond(502, "Bad Gateway")
      assert {:ok, 502, "Bad Gateway"} = HTTP.request(@config, url: "/models")
    end

    test "reports a failed connection with the transport's reason" do
      for reason <- [:econnrefused, :timeout, :nxdomain] do
        LLMStub.transport_error(reason)
        assert {:error, {:network_error, ^reason}} = HTTP.request(@config, url: "/models")
      end
    end

    test "reports a JSON response it cannot read" do
      LLMStub.stub(fn _request -> {:raw, 200, "application/json", "{not json"} end)

      assert {:error, {:invalid_response, message}} = HTTP.request(@config, url: "/models")
      assert message =~ "unexpected"
    end
  end

  describe "Sig.LLMStub" do
    test "next_request/0 fails the test when the backend sent no request" do
      error = assert_raise ExUnit.AssertionError, fn -> LLMStub.next_request() end
      assert error.message == "the backend sent no (further) request"
    end

    test "refute_request/0 fails the test on a request nobody took" do
      LLMStub.respond(200, %{})
      {:ok, 200, _body} = HTTP.request(@config, url: "/models")

      error = assert_raise ExUnit.AssertionError, fn -> LLMStub.refute_request() end
      assert error.message =~ ~s(unexpected request: %{)
      assert error.message =~ ~s(path: "/v1/models")
    end
  end
end
