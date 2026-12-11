defmodule Sig.LLM.Impl.OpenAIErrorHandlingTest do
  @moduledoc """
  How the OpenAI backend names what went wrong, from the error bodies OpenAI sends:
  exhausted quota, rate limits, rejected keys, unknown models, invalid requests, outages,
  error bodies it cannot read and failed connections.
  """

  use ExUnit.Case, async: true

  alias Sig.LLM.Impl.OpenAIBackend
  alias Sig.LLMStub

  @moduletag :capture_log

  @config %{backend_type: :openai, model: "gpt-4", api_key: "sk-test-0123456789abcdefghij"}

  defp fail_with(status, error) do
    LLMStub.respond(status, %{"error" => error})
    OpenAIBackend.generate_response(@config, "Hi", %{})
  end

  describe "API errors" do
    test "an exhausted quota (out of funds)" do
      assert {:error, :quota_exceeded} =
               fail_with(429, %{
                 "type" => "insufficient_quota",
                 "code" => "insufficient_quota",
                 "message" => "You exceeded your current quota, please check your plan."
               })

      # the code alone says so too
      assert {:error, :quota_exceeded} =
               fail_with(429, %{"type" => "requests", "code" => "insufficient_quota"})
    end

    test "a rate limit" do
      assert {:error, :rate_limit_exceeded} =
               fail_with(429, %{
                 "type" => "requests",
                 "code" => "rate_limit_exceeded",
                 "message" => "Rate limit reached for requests"
               })
    end

    test "a rejected API key" do
      assert {:error, :invalid_api_key} =
               fail_with(401, %{
                 "type" => "invalid_request_error",
                 "code" => "invalid_api_key",
                 "message" => "Incorrect API key provided"
               })
    end

    test "an account that may not use the API (billing)" do
      assert {:error, :insufficient_quota} =
               fail_with(403, %{"type" => "billing_not_active", "message" => "Billing inactive"})
    end

    test "an unknown model, whatever the status" do
      for status <- [400, 404] do
        assert {:error, :model_not_found} =
                 fail_with(status, %{
                   "type" => "invalid_request_error",
                   "code" => "model_not_found",
                   "message" => "The model `gpt-7` does not exist"
                 })
      end
    end

    test "an invalid request, an exceeded context and a content-filter refusal" do
      for code <- ["invalid_value", "context_length_exceeded", "content_filter"] do
        assert {:error, :invalid_request} =
                 fail_with(400, %{"type" => "invalid_request_error", "code" => code}),
               code
      end
    end

    test "an outage" do
      for status <- [500, 502, 503] do
        assert {:error, :service_unavailable} =
                 fail_with(status, %{
                   "type" => "server_error",
                   "message" => "The server had an error"
                 })
      end
    end

    test "any other status, by its number" do
      assert {:error, {:unknown_api_error, 418}} = fail_with(418, %{"message" => "teapot"})
      assert {:error, {:unknown_api_error, 504}} = fail_with(504, %{"message" => "gateway"})
    end

    test "reports the error's details over telemetry" do
      ref = make_ref()
      test_pid = self()
      handler = "openai-api-error-#{inspect(ref)}"

      :telemetry.attach(
        handler,
        [:sig, :llm, :openai, :api_error],
        fn _event, _measurements, metadata, _config ->
          if self() == test_pid, do: send(test_pid, {ref, metadata})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      assert {:error, :quota_exceeded} =
               fail_with(429, %{
                 "type" => "insufficient_quota",
                 "code" => "insufficient_quota",
                 "message" => "You exceeded your current quota.",
                 "param" => nil,
                 "request_id" => "req_123456789"
               })

      assert_received {^ref, metadata}
      assert metadata.status == 429
      assert metadata.error_type == :quota_exceeded
      assert metadata.error_code == "insufficient_quota"
      assert metadata.error_message == "You exceeded your current quota."
      assert metadata.request_id == "req_123456789"
      assert metadata.model == "gpt-4"
    end
  end

  describe "error bodies it cannot read" do
    test "are passed on with their status" do
      LLMStub.respond(400, "Bad Request")

      assert {:error, {:api_error, 400, "Bad Request"}} =
               OpenAIBackend.generate_response(@config, "Hi", %{})

      LLMStub.respond(400, %{"detail" => "no error object"})

      assert {:error, {:api_error, 400, %{"detail" => "no error object"}}} =
               OpenAIBackend.generate_response(@config, "Hi", %{})

      LLMStub.respond(500, %{"error" => "a string, not an object"})

      assert {:error, {:api_error, 500, %{"error" => "a string, not an object"}}} =
               OpenAIBackend.generate_response(@config, "Hi", %{})
    end
  end

  describe "failed connections" do
    test "are named by their reason" do
      for reason <- [:econnrefused, :timeout, :closed, :nxdomain] do
        LLMStub.transport_error(reason)

        assert {:error, {:network_error, ^reason}} =
                 OpenAIBackend.generate_response(@config, "Hi", %{})
      end
    end
  end
end
