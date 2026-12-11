defmodule Mix.Tasks.Osint.ValidateProvidersTest do
  # Changes the working directory and the Mix shell, so not async
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Mix.Tasks.Osint.ValidateProviders
  alias Sig.OSINT.ProviderGenerator

  # Fixture modules live outside Sig.OSINT.Providers, where the registry never looks
  @prefix SigTest.ValidateProvidersFixture

  @search_stub "def search(_query, _opts \\\\ []), do: {:ok, []}"

  defp stub(id, name) do
    {:ok, source} =
      ProviderGenerator.new(%{
        id: id,
        name: "Fixture #{id}",
        country: "CZ",
        primary: false,
        priority: 5,
        reliability: 0.5,
        features: [:entity_search]
      })

    String.replace(
      source,
      "defmodule #{ProviderGenerator.module_name(id)} do",
      "defmodule #{mod(name)} do"
    )
  end

  defp mod(name), do: inspect(Module.concat(@prefix, name))

  defp fixtures do
    %{
      "good.ex" => stub(:vp_good, Good),
      "stale.ex" =>
        String.replace(
          stub(:vp_stale, Stale),
          "  @behaviour Sig.OSINT.Provider\n",
          "  @behaviour Sig.OSINT.Provider\n  # edited by hand\n"
        ),
      "live.ex" => String.replace(stub(:vp_live, Live), "live: false", "live: true"),
      "inventing.ex" =>
        String.replace(
          stub(:vp_inventing, Inventing),
          @search_stub,
          "def search(_query, _opts \\\\ []), do: {:ok, [%{id: 1}]}"
        ),
      "unregenerable.ex" => """
      #{ProviderGenerator.marker()}
      defmodule #{mod(Unregenerable)} do
        @behaviour Sig.OSINT.Provider
        def provider_info do
          %{id: :vp_unregenerable, name: "U", country: "CZ", primary: false, priority: 5,
            reliability: 0.5, features: [], live: false}
        end
        def search(_query, _opts \\\\ []), do: {:ok, []}
        def get_entity(_id, _opts \\\\ []), do: {:error, :not_found}
        def get_documents(_id, _opts \\\\ []), do: {:ok, []}
        def get_relationships(_id, _opts \\\\ []), do: {:ok, []}
      end
      """,
      "hand_written.ex" => """
      defmodule #{mod(HandWritten)} do
        @moduledoc "Invents results."
        @behaviour Sig.OSINT.Provider
        def provider_info do
          %{id: :vp_hand_written, name: "H", country: "CZ", primary: false, reliability: 2.0,
            features: []}
        end
        def search(_query, _opts \\\\ []), do: {:ok, mock_search_results()}
        def get_entity(_id, _opts \\\\ []), do: {:error, :not_found}
        def get_documents(_id, _opts \\\\ []), do: {:ok, []}
        def get_relationships(_id, _opts \\\\ []), do: {:ok, []}
        defp mock_search_results, do: []
      end
      """,
      "behaviour.ex" => """
      defmodule #{mod(Behaviour)} do
        @behaviour Sig.OSINT.Behaviour
        def search(_query), do: {:ok, []}
        def get_by_id(_id), do: {:error, :not_found}
        def metadata, do: %{name: "Behaviour fixture"}
      end
      """,
      "dup_a.ex" => stub(:vp_dup, DupA),
      "dup_b.ex" => stub(:vp_dup, DupB),
      "unsupported.ex" => """
      defmodule #{mod(Unsupported)} do
        @behaviour Sig.OSINT.Provider
        def provider_info, do: %{}
      end
      """,
      "helper.ex" => "defmodule #{mod(Helper)} do\n  def url, do: \"https://x.invalid\"\nend\n"
    }
  end

  # Never compiled: a file without a module, and a module that does not load
  @uncompiled %{
    "no_module.ex" => "  @behaviour Sig.OSINT.Provider\n",
    "not_loaded.ex" =>
      "defmodule SigTest.ValidateProvidersFixture.NotLoaded do\n  @behaviour Sig.OSINT.Provider\nend\n"
  }

  setup_all do
    capture_io(:stderr, fn ->
      for {file, source} <- fixtures(), do: Code.compile_string(source, file)
    end)

    :ok
  end

  setup do
    Mix.shell(Mix.Shell.Process)

    tmp = Path.join(System.tmp_dir!(), "validate-providers-#{System.unique_integer([:positive])}")
    dir = Path.join(tmp, "lib/sig/osint/providers")
    File.mkdir_p!(dir)

    for {file, source} <- Map.merge(fixtures(), @uncompiled),
        do: File.write!(Path.join(dir, file), source)

    on_exit(fn ->
      Mix.shell(Mix.Shell.IO)
      File.rm_rf!(tmp)
    end)

    %{tmp: tmp, dir: dir}
  end

  defp run_task(args, dir) do
    File.cd!(dir, fn -> ValidateProviders.run(args) end)
    shell_output()
  end

  defp shell_output(acc \\ []) do
    receive do
      {:mix_shell, kind, [line]} when kind in [:info, :error] -> shell_output([line | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  defp fixture(name), do: Module.concat(@prefix, name)

  test "the repository's providers keep the contract" do
    report = ValidateProviders.validate("lib/sig/osint/providers")

    assert report.errors == []
    assert report.warnings == []
    assert report.stubs > 400
    assert report.providers > report.stubs

    ValidateProviders.run(["--strict"])
    {exempt, [summary]} = Enum.split(shell_output(), -1)
    assert summary =~ ~r/^\d+ providers \(\d+ stubs\): 0 errors, 0 warnings$/

    # Every exemption applies (one that no longer does is an error), and every run lists them
    assert Map.new(report.exempt) == ValidateProviders.provider_info_pending()

    assert exempt ==
             Enum.map(report.exempt, fn {module, reason} ->
               "  exempt: #{inspect(module)} lacks provider_info/0: #{reason}"
             end)
  end

  test "reports every broken contract", %{dir: dir} do
    report = ValidateProviders.validate(dir)

    assert report.providers == 12
    assert report.stubs == 7
    refute fixture(Helper) in report.modules

    expected_errors = [
      {fixture(Live), {:stub_not_marked_live_false, true}},
      {fixture(Inventing), {:stub_contract, :search, {:ok, [%{id: 1}]}}},
      {fixture(Unregenerable), {:stub_not_regenerable, {:not_a_stub, :no_moduledoc}}},
      {fixture(HandWritten), {:missing, :priority}},
      {fixture(HandWritten), {:missing, :live}},
      {fixture(HandWritten), {:invalid, :reliability, 2.0}},
      {fixture(HandWritten), :fabricates_results},
      {fixture(DupA), {:duplicate_id, :vp_dup}},
      {fixture(DupB), {:duplicate_id, :vp_dup}},
      {fixture(Unsupported), :unsupported_interface},
      {fixture(NotLoaded), :not_loaded},
      {fixture(Behaviour), :no_provider_info},
      {Path.join(dir, "no_module.ex"), :no_module}
    ]

    # The inventing stub fails both search calls of the contract
    assert Enum.sort(Enum.uniq(report.errors)) == Enum.sort(expected_errors)
    assert length(report.errors) == length(expected_errors) + 1

    assert Enum.sort(report.warnings) ==
             Enum.sort([
               {fixture(Stale), :stale_stub},
               {fixture(Live), :stale_stub},
               {fixture(Inventing), :stale_stub}
             ])

    assert report.exempt == []

    for name <- [Good, Stale] do
      refute Enum.any?(report.errors, &(elem(&1, 0) == fixture(name)))
    end
  end

  test "the task fails on errors and lists them", %{tmp: tmp} do
    assert_raise Mix.Error, ~r/^12 providers \(7 stubs\): 14 errors, 3 warnings$/, fn ->
      run_task([], tmp)
    end

    output = shell_output()
    assert "  error: #{mod(Live)}: {:stub_not_marked_live_false, true}" in output
    assert "  warning: #{mod(Stale)}: :stale_stub" in output
  end

  test "--provider selects one provider by id or file name", %{tmp: tmp, dir: dir} do
    assert ["1 providers (1 stubs): 0 errors, 0 warnings"] =
             run_task(["--provider=vp_good"], tmp)

    assert ["  checked #{mod(Good)}", "1 providers (1 stubs): 0 errors, 0 warnings"] ==
             run_task(["--provider=good", "--verbose"], tmp)

    assert ValidateProviders.validate(dir, only: "dup_a").errors ==
             [{fixture(DupA), {:duplicate_id, :vp_dup}}]
  end

  test "an exemption excuses a missing provider_info/0 only while it applies", %{dir: dir} do
    behaviour = fixture(Behaviour)
    report = ValidateProviders.validate(dir, only: "behaviour", pending: %{behaviour => "why"})

    assert report.errors == []
    assert report.exempt == [{behaviour, "why"}]

    good = fixture(Good)
    report = ValidateProviders.validate(dir, only: "good", pending: %{good => "why"})

    assert report.errors == [{good, :exemption_no_longer_applies}]
    assert report.exempt == []
  end

  test "every run lists the exemptions that applied", %{tmp: tmp} do
    behaviour = fixture(Behaviour)

    output =
      File.cd!(tmp, fn ->
        ValidateProviders.run(["--provider=behaviour"], %{behaviour => "a written reason"})
        shell_output()
      end)

    assert output == [
             "  exempt: #{inspect(behaviour)} lacks provider_info/0: a written reason",
             "1 providers (0 stubs): 0 errors, 0 warnings"
           ]
  end

  test "--strict fails on warnings", %{tmp: tmp} do
    assert "1 providers (1 stubs): 0 errors, 1 warnings" in run_task(["--provider=stale"], tmp)

    assert_raise Mix.Error, ~r/0 errors, 1 warnings/, fn ->
      run_task(["--provider=stale", "--strict"], tmp)
    end
  end

  test "an unknown provider or option stops the task", %{tmp: tmp} do
    assert_raise Mix.Error, ~r/No provider matches "missing"/, fn ->
      run_task(["--provider=missing"], tmp)
    end

    assert_raise Mix.Error, ~r/No provider matches "lib\/sig\/osint\/providers"/, fn ->
      run_task([], Path.join(tmp, "lib"))
    end

    assert_raise Mix.Error, ~r/Unknown or invalid options/, fn -> run_task(["--fix"], tmp) end
  end
end
