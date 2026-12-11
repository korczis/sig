defmodule Sig.LLM.TestConfigTest do
  @moduledoc """
  The LLM backends the tests run with (`config/test.exs`) are the same in every shell: fixed
  fake keys and the local servers' default URLs, nothing taken from the environment.

  Not async: other tests change the client's configuration for a while and restore it.
  A failure names environment variables only, never a value.
  """

  use ExUnit.Case, async: false

  alias Sig.LLM.Impl.{AnthropicBackend, LMStudioBackend, OllamaBackend, OpenAIBackend}

  # What config.exs reads from the environment for the LLM backends, with the value the test
  # configuration fixes for each (a shell that sets a variable to that value leaks nothing)
  @environment %{
    "OPENAI_API_KEY" => "sk-test-fake-openai-key-0123456789",
    "ANTHROPIC_API_KEY" => "sk-ant-test-fake-anthropic-key-0123456789",
    "OLLAMA_BASE_URL" => "http://localhost:11434",
    "LM_STUDIO_BASE_URL" => "http://localhost:1234"
  }

  defp backends, do: Application.fetch_env!(:sig, Sig.LLM.Client)[:backends]

  test "holds no value taken from the environment" do
    values =
      for {_backend, config} <- backends(),
          {_key, value} <- config,
          is_binary(value),
          into: MapSet.new(),
          do: value

    leaked =
      for {name, fixed} <- @environment,
          value = System.get_env(name),
          value not in [nil, "", fixed],
          MapSet.member?(values, value),
          do: name

    assert leaked == []
  end

  test "gives the provider backends fixed fake keys of the right format" do
    %{openai: openai, anthropic: anthropic} = backends()

    assert openai.api_key == @environment["OPENAI_API_KEY"]
    assert anthropic.api_key == @environment["ANTHROPIC_API_KEY"]

    # The backends accept them, so a request goes as far as the test's stub
    assert {:ok, _config} = OpenAIBackend.validate_config(openai)
    assert {:ok, _config} = AnthropicBackend.validate_config(anthropic)
  end

  test "points the local backends at the servers' default URLs" do
    %{ollama: ollama, lm_studio: lm_studio} = backends()

    assert ollama.base_url == @environment["OLLAMA_BASE_URL"]
    assert lm_studio.base_url == @environment["LM_STUDIO_BASE_URL"]
    assert {:ok, _config} = OllamaBackend.validate_config(ollama)
    assert {:ok, _config} = LMStudioBackend.validate_config(lm_studio)
  end
end
