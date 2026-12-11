defmodule SigWeb.ChatControllerTest do
  @moduledoc """
  How `POST /api/chat/:channel/message` answers a failed LLM request: a model that cannot be
  reached gets the `unavailable` fallback, saying so; anything unknown stays a
  `server_error`.

  Not async: the end-to-end tests change the LLM client's configuration (the test
  configuration's, `config/test.exs`, otherwise) and use the shared circuit breakers. No test
  reaches a provider (`Sig.LLMStub`).
  """

  use SigWeb.ConnCase, async: false

  import ExUnit.CaptureLog

  alias Sig.CircuitBreaker
  alias Sig.LLMStub
  alias SigWeb.ChatController
  alias SigWeb.Schemas.Chat.ChatErrorResponse

  @unreachable "The language model is not reachable right now. Please try again later."

  describe "classify_llm_error/1" do
    test "a missing API key is unavailable" do
      assert ChatController.classify_llm_error(:missing_api_key) == {:unavailable, :fallback}
    end

    test "a malformed API key is unavailable" do
      assert ChatController.classify_llm_error(
               {:invalid_api_key_format, "API key should start with 'sk-ant-'"}
             ) == {:unavailable, :fallback}
    end

    test "a backend that is not configured is unavailable" do
      assert ChatController.classify_llm_error({:unknown_backend, :ollama}) ==
               {:unavailable, :fallback}
    end

    test "a network error is unavailable" do
      assert ChatController.classify_llm_error({:network_error, :econnrefused}) ==
               {:unavailable, :fallback}
    end

    test "a transport error is unavailable" do
      assert ChatController.classify_llm_error(%Req.TransportError{reason: :closed}) ==
               {:unavailable, :fallback}
    end

    test "an open circuit breaker is unavailable" do
      assert ChatController.classify_llm_error(:circuit_breaker_open) ==
               {:unavailable, :fallback}
    end

    test "a refused connection and a provider that is down are unavailable" do
      assert ChatController.classify_llm_error(:connection_refused) == {:unavailable, :fallback}
      assert ChatController.classify_llm_error(:service_unavailable) == {:unavailable, :fallback}
      assert ChatController.classify_llm_error(:unavailable) == {:unavailable, :fallback}
    end

    test "a timeout, a quota and an invalid request keep their own codes" do
      assert ChatController.classify_llm_error(:timeout) == {:timeout, :fallback}
      assert ChatController.classify_llm_error(:quota_exceeded) == {:quota_exceeded, :error}
      assert ChatController.classify_llm_error(:insufficient_quota) == {:quota_exceeded, :error}
      assert ChatController.classify_llm_error(:invalid_request) == {:invalid_request, :error}
    end

    test "a reason it does not know is still a server error" do
      assert ChatController.classify_llm_error({:api_error, 418, "teapot"}) ==
               {:server_error, :fallback}

      assert ChatController.classify_llm_error(:something_new) == {:server_error, :fallback}
    end
  end

  describe "a refused request" do
    test "names an unsupported backend as given, with the invalid_backend code", %{conn: conn} do
      conn =
        conn
        |> put_req_header("content-type", "application/json")
        |> post("/api/chat/general/message", %{backend: "gemini", message: "Hello"})

      assert json_response(conn, 400) == %{
               "error" => %{
                 "code" => "invalid_backend",
                 "message" => "Unsupported backend: gemini",
                 "backend" => "gemini"
               }
             }
    end

    test "lists the required fields it was not given", %{conn: conn} do
      conn =
        conn
        |> put_req_header("content-type", "application/json")
        |> post("/api/chat/general/message", %{message: "Hello"})

      assert %{
               "error" => %{
                 "code" => "invalid_request",
                 "message" => "Missing required fields: backend",
                 "details" => %{"required_fields" => ["backend", "message"]}
               }
             } = json_response(conn, 400)
    end
  end

  describe "POST /api/chat/:channel/message" do
    setup do
      original = Application.get_env(:sig, Sig.LLM.Client)
      # Earlier failing requests may have counted against the shared breakers
      CircuitBreaker.reset(:llm_circuit_breaker_anthropic)

      # The reason the LLM client failed with
      test_pid = self()
      handler = "chat-controller-test-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler,
        [:sig, :llm, :client, :error],
        fn _event, _measurements, metadata, _config -> send(test_pid, {:llm_error, metadata}) end,
        nil
      )

      on_exit(fn ->
        :telemetry.detach(handler)
        Application.put_env(:sig, Sig.LLM.Client, original)
        CircuitBreaker.reset(:llm_circuit_breaker_anthropic)
        CircuitBreaker.reset(:llm_circuit_breaker_ollama)
        CircuitBreaker.reset(:llm_circuit_breaker_openai)
      end)

      {:ok, original: original}
    end

    defp configure_backends(original, fun) do
      backends = fun.(Keyword.fetch!(original, :backends))
      Application.put_env(:sig, Sig.LLM.Client, Keyword.put(original, :backends, backends))
    end

    defp chat(conn, backend) do
      Req.Test.allow(Sig.LLM.HTTP, self(), Process.whereis(Sig.Chat))

      conn
      |> put_req_header("content-type", "application/json")
      |> post("/api/chat/general/message", %{backend: backend, message: "Hello"})
    end

    # The response, with the "LLM request failed" lines it logged asserted
    defp chat_failing(conn, backend \\ "claude") do
      # The LLM call runs in a task of the Sig.Chat server, which may use the stub this test
      # registered (an allowance needs the stub first)
      Req.Test.allow(Sig.LLM.HTTP, self(), Process.whereis(Sig.Chat))

      {response, log} =
        with_log(fn ->
          conn
          |> put_req_header("content-type", "application/json")
          |> post("/api/chat/general/message", %{backend: backend, message: "Hello"})
        end)

      assert log =~ "[warning] LLM request failed"
      assert log =~ "[error] LLM request failed"
      response
    end

    test "a provider that cannot be reached answers the unavailable fallback", %{conn: conn} do
      LLMStub.transport_error(:econnrefused)

      assert %{
               "content" => @unreachable,
               "original_error" => "unavailable",
               "fallback_type" => "static",
               "backend" => "claude"
             } = json_response(chat_failing(conn), 202)

      assert_received {:llm_error, %{error: {:network_error, :econnrefused}}}
    end

    test "an open circuit breaker answers the unavailable fallback", %{conn: conn} do
      breaker_log =
        capture_log(fn ->
          for _ <- 1..5,
              do: CircuitBreaker.call(:llm_circuit_breaker_anthropic, fn -> {:error, :down} end)
        end)

      assert breaker_log =~ "Circuit breaker opened"

      assert CircuitBreaker.state(:llm_circuit_breaker_anthropic) == :open

      assert %{"content" => @unreachable, "original_error" => "unavailable"} =
               json_response(chat_failing(conn), 202)

      assert_received {:llm_error, %{error: :circuit_breaker_open}}
    end

    test "a missing API key answers the unavailable fallback without a request", %{
      conn: conn,
      original: original
    } do
      configure_backends(original, &put_in(&1, [:anthropic, :api_key], nil))

      assert %{"content" => @unreachable, "original_error" => "unavailable"} =
               json_response(chat_failing(conn), 202)

      assert_received {:llm_error, %{error: :missing_api_key}}
      LLMStub.refute_request()
    end

    test "a backend the client has not configured answers the unavailable fallback", %{
      conn: conn,
      original: original
    } do
      configure_backends(original, &Map.delete(&1, :anthropic))

      assert %{"original_error" => "unavailable", "backend" => "claude"} =
               json_response(chat_failing(conn), 202)

      assert_received {:llm_error, %{error: {:unknown_backend, :anthropic}}}
    end

    test "a used-up quota answers the error the ChatErrorResponse example shows", %{conn: conn} do
      LLMStub.respond(429, %{
        "error" => %{"type" => "insufficient_quota", "message" => "You exceeded your quota"}
      })

      body = json_response(chat_failing(conn, "chatgpt"), 429)

      assert body == %{
               "error" => %{
                 "code" => "quota_exceeded",
                 "message" => "I've reached my usage limit. Please try again later.",
                 "backend" => "chatgpt",
                 "circuit_breaker_state" => "closed",
                 "fallback_available" => true
               },
               "fallback" => %{
                 "content" => "I've reached my usage limit. Please try again later.",
                 "type" => "static"
               }
             }

      # The documented example has the same shape, for the Claude backend
      example = ChatErrorResponse.schema().example
      assert Jason.decode!(Jason.encode!(example)) == put_in(body, ["error", "backend"], "claude")
      assert_received {:llm_error, %{error: :quota_exceeded}}
    end

    test "an Anthropic billing error answers 429 quota_exceeded", %{conn: conn} do
      LLMStub.respond(400, %{
        "type" => "error",
        "error" => %{"type" => "billing_error", "message" => "Your credit balance is too low"}
      })

      assert %{
               "error" => %{
                 "code" => "quota_exceeded",
                 "message" => "I've reached my usage limit. Please try again later.",
                 "backend" => "claude"
               },
               "fallback" => %{"type" => "static"}
             } = json_response(chat_failing(conn), 429)

      assert %{path: "/v1/messages"} = LLMStub.next_request()
      assert_received {:llm_error, %{error: :insufficient_quota}}
    end

    test "an OpenAI 403 answers 429 quota_exceeded", %{conn: conn} do
      LLMStub.respond(403, %{
        "error" => %{"message" => "Country, region, or territory not supported"}
      })

      assert %{"error" => %{"code" => "quota_exceeded", "backend" => "chatgpt"}} =
               json_response(chat_failing(conn, "chatgpt"), 429)

      assert %{path: "/v1/chat/completions"} = LLMStub.next_request()
      assert_received {:llm_error, %{error: :insufficient_quota}}
    end

    test "ollama reaches the configured Ollama backend", %{conn: conn} do
      LLMStub.stub(fn
        %{path: "/api/show"} ->
          {200, %{"model_info" => %{"llama.context_length" => 131_072}}}

        %{path: path} when path in ["/api/generate", "/api/chat"] ->
          {200,
           %{
             "model" => "llama3.1:8b",
             "response" => "Hello from Ollama",
             "message" => %{"role" => "assistant", "content" => "Hello from Ollama"},
             "done" => true,
             "done_reason" => "stop",
             "prompt_eval_count" => 12,
             "eval_count" => 4
           }}
      end)

      assert %{"content" => "Hello from Ollama", "backend" => "ollama"} =
               json_response(chat(conn, "ollama"), 200)

      # The backend checks that the configured model is there, then asks it
      assert %{path: "/api/show", body: %{"model" => "llama3.1:8b"}} = LLMStub.next_request()
      assert %{path: path, body: %{"model" => "llama3.1:8b"}} = LLMStub.next_request()
      assert path in ["/api/generate", "/api/chat"]
      LLMStub.refute_request()
    end

    test "an answer it does not know is still a server error", %{conn: conn} do
      LLMStub.respond(418, %{"error" => %{"type" => "teapot_error", "message" => "teapot"}})

      assert %{
               "content" => "I encountered an unexpected error. Please try again.",
               "original_error" => "server_error"
             } = json_response(chat_failing(conn), 202)

      assert_received {:llm_error, %{error: {:unknown_api_error, 418}}}
    end
  end
end
