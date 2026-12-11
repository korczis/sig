#!/usr/bin/env elixir

defmodule GeneratedCode do
  @moduledoc false
  # Generated Elixir is written the way `mix format` leaves it: this repository's
  # .formatter.exs options plus the locals_without_parens its import_deps export. A
  # regeneration then reproduces the committed, formatted files byte for byte.

  @root Path.expand("..", __DIR__)

  def format(code, file) do
    {opts, _binding} = Code.eval_file(Path.join(@root, ".formatter.exs"))

    deps_locals =
      for dep <- Keyword.get(opts, :import_deps, []),
          path = Path.join([@root, "deps", to_string(dep), ".formatter.exs"]),
          File.exists?(path),
          {dep_opts, _binding} = Code.eval_file(path),
          local <- dep_opts |> Keyword.get(:export, []) |> Keyword.get(:locals_without_parens, []),
          do: local

    locals = Keyword.get(opts, :locals_without_parens, []) ++ deps_locals

    IO.iodata_to_binary([Code.format_string!(code, file: file, locals_without_parens: locals), ?\n])
  end

  def write!(file, code), do: File.write!(file, format(code, file))
end

defmodule SimpleProviderTestGenerator do
  @moduledoc """
  Simple script to generate tests for all OSINT providers.
  """

  def main(_args) do
    IO.puts("Starting provider test generation...")

    # Get all provider modules
    provider_modules = get_all_provider_modules()
    IO.puts("Found #{length(provider_modules)} provider modules")

    # Generate tests for each provider
    generate_individual_provider_tests(provider_modules)

    IO.puts("Provider test generation completed!")
    IO.puts("Generated #{length(provider_modules)} test files")
  end

  # Top-level providers only: a nested provider such as `czech_republic/business/ares.ex`
  # has a hand-written test at the mirrored path, and its basename would overwrite the
  # top-level `ares_test.exs`.
  defp get_all_provider_modules do
    Path.wildcard("lib/sig/osint/providers/*.ex")
    |> Enum.map(&extract_provider_info/1)
    |> Enum.filter(& &1)
    |> Enum.sort_by(& &1.test_path)
  end

  defp extract_provider_info(file_path) do
    provider_id = file_path
                 |> Path.basename()
                 |> Path.rootname()
                 |> String.to_atom()

    source = File.read!(file_path)

    # The module the file really defines (`dph.ex` defines `Sig.OSINT.Providers.DPH`),
    # never one derived from the path: `Macro.camelize("osint")` is `Osint`.
    case Regex.run(~r/^defmodule\s+([A-Z][A-Za-z0-9_.]*)\s+do/m, source) do
      [_, module_name] ->
        %{
          provider_id: provider_id,
          module_name: module_name,
          file_path: file_path,
          test_path: test_path(file_path),
          has_doctests: String.contains?(source, "iex>"),
          # HTTP-calling providers (directly, or through the ARES client AresApi) run against
          # the live service only (OSINT_NETWORK_TESTS=true);
          # in tests Sig.OSINT.HTTPClient goes through Req.Test stubs (config/test.exs).
          network: Regex.match?(~r/HTTPClient\.|AresApi\.|Req\.(get|post|put|delete|head|request|new)\b/, source),
          category: extract_category(provider_id),
          region: :czech_republic
        }

      nil ->
        nil
    end
  end

  defp test_path(file_path) do
    "test/sig/osint/providers/#{Path.basename(file_path, ".ex")}_test.exs"
  end

  defp extract_category(provider_id) do
    case to_string(provider_id) do
      "ares" -> :business
      "justice_cz" -> :legal
      "cnb" -> :financial
      "dph" -> :tax
      "res" -> :business
      "isvs" -> :government
      "podnikatel" -> :business
      _ -> :general
    end
  end

  defp generate_individual_provider_tests(provider_modules) do
    for provider <- provider_modules do
      test_content = generate_provider_test_content(provider)
      test_file_path = provider.test_path

      # Refuse to write a test file that does not parse
      Code.string_to_quoted!(test_content, file: test_file_path)

      # Ensure directory exists
      test_file_path |> Path.dirname() |> File.mkdir_p!()

      GeneratedCode.write!(test_file_path, test_content)
      IO.puts("Generated test for #{provider.provider_id}")
    end

    IO.puts("Generated #{length(provider_modules)} individual provider tests")
  end

  # A doctest line only for a module whose docs carry examples. It comes after the
  # @moduletag lines: doctests take the module tags set before them, so a
  # `:network_required` doctest is excluded with the rest of the module.
  defp doctest_line(%{has_doctests: true, module_name: module_name}),
    do: "\n  doctest #{module_name}\n"

  defp doctest_line(_provider), do: ""

  defp generate_provider_test_content(provider) do
    """
    defmodule #{provider.module_name}Test do
      use ExUnit.Case, async: true
      alias #{provider.module_name}, as: Provider

      @moduletag :provider_test
    #{if provider.network, do: "  @moduletag :network_required\n", else: ""}  @moduletag provider: :#{provider.provider_id}
      @moduletag category: :#{provider.category}
    #{doctest_line(provider)}

      # Calls follow Sig.OSINT.Provider: a string query and keyword options. They go through
      # the context's `provider`, not the alias: the compiler would otherwise infer this one
      # module's return type (a stub never errs) and flag the contract's other clauses.
      describe "#{provider.provider_id} provider" do
        setup do
          %{provider: Provider}
        end

        test "implements the Sig.OSINT.Provider functions" do
          assert Code.ensure_loaded?(Provider)
          assert function_exported?(Provider, :search, 2)
          assert function_exported?(Provider, :get_entity, 2)
          assert function_exported?(Provider, :get_documents, 2)
          assert function_exported?(Provider, :get_relationships, 2)
        end

        test "search function returns proper format", %{provider: provider} do
          case provider.search("test query", timeout: 5000) do
            {:ok, results} when is_list(results) ->
              assert true
            {:error, reason} when is_binary(reason) or is_atom(reason) ->
              assert true
            other ->
              flunk("Invalid response format from search/2: \#{inspect(other)}")
          end
        end

        test "get_entity function handles basic input", %{provider: provider} do
          case provider.get_entity("test_id", []) do
            {:ok, entity} when is_map(entity) ->
              assert Map.has_key?(entity, :id)
              assert Map.has_key?(entity, :name)
            {:error, _reason} ->
              assert true
            other ->
              flunk("Invalid response format from get_entity/2: \#{inspect(other)}")
          end
        end

        test "get_documents function returns list", %{provider: provider} do
          case provider.get_documents("test_entity_id", []) do
            {:ok, documents} when is_list(documents) ->
              assert true
            {:error, _reason} ->
              assert true
            other ->
              flunk("Invalid response format from get_documents/2: \#{inspect(other)}")
          end
        end

        test "get_relationships function returns list", %{provider: provider} do
          case provider.get_relationships("test_entity_id", []) do
            {:ok, relationships} when is_list(relationships) ->
              assert true
            {:error, _reason} ->
              assert true
            other ->
              flunk("Invalid response format from get_relationships/2: \#{inspect(other)}")
          end
        end

        test "handles timeout properly", %{provider: provider} do
          start_time = System.monotonic_time(:millisecond)

          try do
            provider.search("timeout test", timeout: 100)
          rescue
            _ -> :ok
          catch
            :exit, {:timeout, _} -> :ok
          end

          end_time = System.monotonic_time(:millisecond)
          duration = end_time - start_time

          assert duration <= 1000, "Should respect timeout"
        end

        test "handles blank and oversized queries gracefully", %{provider: provider} do
          # search/2 takes a String.t() or a map; nil is outside the contract.
          invalid_inputs = ["", "   ", String.duplicate("x", 1000)]

          for input <- invalid_inputs do
            case provider.search(input, timeout: 5000) do
              {:ok, _results} -> :ok
              {:error, _reason} -> :ok
              _ -> flunk("Should handle invalid input: \#{inspect(input)}")
            end
          end
        end
      end

      describe "integration tests" do
        @describetag :integration

        test "works with coordinator" do
          case Sig.OSINT.Coordinator.search("integration test", providers: [Provider], timeout: 5_000) do
            {:ok, %{results: results}} -> assert is_list(results)
            {:error, _reason} -> :ok
            other -> flunk("Coordinator integration failed: \#{inspect(other)}")
          end
        end
      end
    end
    """
  end
end

# Run the generator
SimpleProviderTestGenerator.main(System.argv())