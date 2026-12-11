defmodule Sig.LLM.Impl.OpenAIBackendEdgeCasesTest do
  @moduledoc """
  The OpenAI backend on unusual input and unusual answers: every finish reason, missing
  or null fields, bodies that are not a completion, conversations and invalid prompts.
  """

  use ExUnit.Case, async: true

  alias Sig.LLM.Impl.OpenAIBackend
  alias Sig.LLMStub

  @moduletag :capture_log

  @config %{backend_type: :openai, model: "gpt-4", api_key: "sk-test-0123456789abcdefghij"}

  defp choice(overrides) do
    Map.merge(
      %{"index" => 0, "message" => %{"role" => "assistant", "content" => "Done."}},
      overrides
    )
  end

  defp answer(
         choice,
         usage \\ %{"prompt_tokens" => 3, "completion_tokens" => 2, "total_tokens" => 5}
       ) do
    LLMStub.respond(200, %{"id" => "chatcmpl-1", "choices" => [choice], "usage" => usage})
    OpenAIBackend.generate_response(@config, "Hi", %{})
  end

  describe "finish reasons" do
    test "maps every finish reason OpenAI documents" do
      for {raw, expected} <- [
            {"stop", :stop},
            {"length", :length},
            {"content_filter", :content_filter},
            {"tool_calls", :tool_calls},
            {"function_call", :function_call}
          ] do
        assert {:ok, response} = answer(choice(%{"finish_reason" => raw}))
        assert response.metadata.finish_reason == expected
        assert response.metadata.provider_metadata.openai_finish_reason == raw
      end
    end

    test "is :unknown, with OpenAI's value kept, for a null, missing, empty or new reason" do
      assert {:ok, response} = answer(choice(%{"finish_reason" => nil}))
      assert response.metadata.finish_reason == :unknown
      assert response.metadata.provider_metadata.openai_finish_reason == nil

      assert {:ok, response} = answer(choice(%{}))
      assert response.metadata.finish_reason == :unknown

      assert {:ok, response} = answer(choice(%{"finish_reason" => ""}))
      assert response.metadata.finish_reason == :unknown
      assert response.metadata.provider_metadata.openai_finish_reason == ""

      reason = "max_output_reached:" <> String.duplicate("x", 300)
      assert {:ok, response} = answer(choice(%{"finish_reason" => reason}))
      assert response.metadata.finish_reason == :unknown
      assert response.metadata.provider_metadata.openai_finish_reason == reason
    end
  end

  describe "answer content" do
    test "is empty when the message, its content or the content's value is missing" do
      assert {:ok, %{content: ""}} = answer(%{"index" => 0, "finish_reason" => "stop"})
      assert {:ok, %{content: ""}} = answer(choice(%{"message" => %{"role" => "assistant"}}))

      assert {:ok, %{content: "", metadata: %{finish_reason: :tool_calls}}} =
               answer(
                 choice(%{
                   "message" => %{"role" => "assistant", "content" => nil, "tool_calls" => []},
                   "finish_reason" => "tool_calls"
                 })
               )
    end

    test "keeps unicode and long answers whole" do
      text = "Příliš žluťoučký kůň úpěl ďábelské ódy. 日本語 🚀"
      assert {:ok, %{content: ^text}} = answer(choice(%{"message" => %{"content" => text}}))

      long = String.duplicate("Lorem ipsum dolor sit amet. ", 5_000)
      assert {:ok, %{content: ^long}} = answer(choice(%{"message" => %{"content" => long}}))
    end

    test "reads the first of several choices and ignores fields it does not know" do
      LLMStub.respond(200, %{
        "choices" => [
          choice(%{"message" => %{"content" => "first"}, "finish_reason" => "stop"}),
          choice(%{"message" => %{"content" => "second"}, "finish_reason" => "length"})
        ],
        "system_fingerprint" => "fp_44709d6fcb",
        "service_tier" => "default",
        "usage" => %{"total_tokens" => 1, "completion_tokens_details" => %{}}
      })

      assert {:ok, response} = OpenAIBackend.generate_response(@config, "Hi", %{})
      assert response.content == "first"
      assert response.metadata.finish_reason == :stop
    end
  end

  describe "usage" do
    test "counts zero tokens and costs nothing when the usage is missing" do
      LLMStub.respond(200, %{"choices" => [choice(%{"finish_reason" => "stop"})]})
      assert {:ok, response} = OpenAIBackend.generate_response(@config, "Hi", %{})

      assert response.metadata.tokens_used == 0
      assert response.metadata.input_tokens == 0
      assert response.metadata.output_tokens == 0
      assert response.metadata.estimated_cost_usd == 0.0
    end

    test "counts what a partial usage reports and zero for the rest" do
      assert {:ok, response} =
               answer(choice(%{}), %{"prompt_tokens" => 12, "total_tokens" => "?"})

      assert response.metadata.input_tokens == 12
      assert response.metadata.output_tokens == 0
      assert response.metadata.tokens_used == 0
      assert response.metadata.estimated_cost_usd == 0.00036
    end

    test "handles very large token counts" do
      usage = %{
        "prompt_tokens" => 120_000_000,
        "completion_tokens" => 30_000_000,
        "total_tokens" => 150_000_000
      }

      assert {:ok, response} = answer(choice(%{}), usage)
      assert response.metadata.tokens_used == 150_000_000
      # 120M at $0.03 and 30M at $0.06 per 1K
      assert response.metadata.estimated_cost_usd == 5_400.0
    end

    test "has no cost for a model without a price" do
      LLMStub.respond(200, %{
        "choices" => [choice(%{})],
        "usage" => %{"prompt_tokens" => 3, "completion_tokens" => 2, "total_tokens" => 5}
      })

      config = %{@config | model: "gpt-5-mini"}
      assert {:ok, response} = OpenAIBackend.generate_response(config, "Hi", %{})
      assert response.metadata.tokens_used == 5
      assert response.metadata.estimated_cost_usd == nil
    end
  end

  describe "bodies that are not a completion" do
    test "refuses an answer without choices" do
      LLMStub.respond(200, %{"choices" => []})

      assert {:error, {:unexpected_response_format, %{"choices" => []}}} =
               OpenAIBackend.generate_response(@config, "Hi", %{})

      LLMStub.respond(200, %{"id" => "chatcmpl-1"})

      assert {:error, {:unexpected_response_format, %{"id" => "chatcmpl-1"}}} =
               OpenAIBackend.generate_response(@config, "Hi", %{})
    end

    test "refuses a body that is not JSON, empty, or null" do
      LLMStub.respond(200, "upstream proxy error")

      assert {:error, {:unexpected_response_format, "upstream proxy error"}} =
               OpenAIBackend.generate_response(@config, "Hi", %{})

      LLMStub.stub(fn _request -> {:raw, 200, "application/json", ""} end)

      assert {:error, {:unexpected_response_format, ""}} =
               OpenAIBackend.generate_response(@config, "Hi", %{})

      LLMStub.stub(fn _request -> {:raw, 200, "application/json", "null"} end)

      assert {:error, {:unexpected_response_format, nil}} =
               OpenAIBackend.generate_response(@config, "Hi", %{})
    end

    test "names a JSON body that does not parse" do
      LLMStub.stub(fn _request -> {:raw, 200, "application/json", "{\"choices\": [tru"} end)

      assert {:error, {:invalid_response, message}} =
               OpenAIBackend.generate_response(@config, "Hi", %{})

      assert message =~ "unexpected"
    end
  end

  describe "prompts" do
    test "sends a conversation with string or atom keys and roles" do
      LLMStub.respond(200, %{"choices" => [choice(%{})]})

      messages = [
        %{role: "system", content: "Be brief."},
        %{"role" => "user", "content" => "Hello"},
        %{role: :assistant, content: "Hi."},
        %{role: "function", content: "{\"temperature\": 21}"},
        "What now?",
        %{type: "text", text: "Describe this:"},
        %{type: "image_url", image_url: %{url: "https://example.org/cat.png"}}
      ]

      assert {:ok, _response} = OpenAIBackend.generate_response(@config, messages, %{})

      assert LLMStub.next_request().body["messages"] == [
               %{"role" => "system", "content" => "Be brief."},
               %{"role" => "user", "content" => "Hello"},
               %{"role" => "assistant", "content" => "Hi."},
               %{"role" => "function", "content" => "{\"temperature\": 21}"},
               %{"role" => "user", "content" => "What now?"},
               %{"role" => "user", "content" => "Describe this:"},
               %{
                 "role" => "user",
                 "content" => [
                   %{
                     "type" => "image_url",
                     "image_url" => %{"url" => "https://example.org/cat.png"}
                   }
                 ]
               }
             ]
    end

    test "refuses an unknown role, a message it cannot read and a prompt of another type" do
      assert {:error, {:invalid_role, "robot"}} =
               OpenAIBackend.generate_response(@config, [%{role: "robot", content: "beep"}], %{})

      assert {:error, {:invalid_role, nil}} =
               OpenAIBackend.generate_response(@config, [%{role: nil, content: "x"}], %{})

      assert {:error, {:invalid_message, 42}} =
               OpenAIBackend.generate_response(@config, ["Hi", 42], %{})

      assert {:error, {:invalid_prompt, 42}} = OpenAIBackend.generate_response(@config, 42, %{})

      LLMStub.refute_request()
    end
  end

  describe "failed connections" do
    test "names a timeout and reports the error over telemetry" do
      LLMStub.transport_error(:timeout)
      ref = make_ref()
      test_pid = self()
      handler = "openai-error-#{inspect(ref)}"

      :telemetry.attach(
        handler,
        [:sig, :llm, :openai, :error],
        fn _event, _measurements, metadata, _config ->
          if self() == test_pid, do: send(test_pid, {ref, metadata})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      assert {:error, {:network_error, :timeout}} =
               OpenAIBackend.generate_response(@config, "Hi", %{})

      assert_received {^ref, %{error: {:network_error, :timeout}, backend_type: :openai}}
    end
  end
end
