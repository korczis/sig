defmodule Sig.OSINT.ProviderGeneratorTest do
  use ExUnit.Case, async: true

  alias Sig.OSINT.ProviderGenerator

  doctest ProviderGenerator

  @providers_dir Path.expand("../../../../lib/sig/osint/providers", __DIR__)

  @info %{
    id: :fake_trade_registry,
    name: "Fake Trade Registry",
    country: "CZ",
    primary: true,
    priority: 2,
    reliability: 0.9,
    features: [:entity_search, :trade_licenses],
    url: "https://registry.invalid"
  }

  defp new!(info) do
    assert {:ok, source} = ProviderGenerator.new(info)
    source
  end

  defp moduledoc(source) do
    {:ok, {:defmodule, _, [_alias, [do: {:__block__, _, body}]]}} = Code.string_to_quoted(source)
    Enum.find_value(body, fn {:@, _, [{:moduledoc, _, [doc]}]} -> doc end)
  end

  # Compiles a stub under a module name the provider registry never discovers
  defp compile!(source, name) do
    module = Module.concat([SigTest.GeneratedStub, name])
    source = Regex.replace(~r/^defmodule \S+ do/m, source, "defmodule #{inspect(module)} do")
    [{^module, _binary}] = Code.compile_string(source)
    module
  end

  describe "the tree" do
    test "every stub is byte-identical to its regeneration" do
      stubs = ProviderGenerator.stub_files(@providers_dir)
      assert length(stubs) > 400

      stale =
        for path <- stubs,
            source = File.read!(path),
            ProviderGenerator.regenerate(source) != {:ok, source},
            do: Path.relative_to(path, @providers_dir)

      assert stale == []
    end

    test "a hand-written provider is not a stub" do
      source = File.read!(Path.join(@providers_dir, "ares.ex"))

      refute ProviderGenerator.stub?(source)
      assert ProviderGenerator.regenerate(source) == {:error, :hand_written}
    end
  end

  describe "new/1" do
    test "renders a formatted, regenerable stub of the definition" do
      source = new!(@info)

      assert ProviderGenerator.stub?(source)
      assert source =~ "defmodule Sig.OSINT.Providers.FakeTradeRegistry do"
      assert IO.iodata_to_binary([Code.format_string!(source), ?\n]) == source
      assert ProviderGenerator.regenerate(source) == {:ok, source}

      assert {:ok, info} = ProviderGenerator.definition(source)
      assert info == Map.put(@info, :live, false)

      doc = moduledoc(source)
      assert doc =~ "OSINT provider for Fake Trade Registry (CZ)."
      assert doc =~ "Provider for accessing Fake Trade Registry data."
      assert doc =~ "* `entity_search` - Search for entities by name, identifier"
      assert doc =~ "* `trade_licenses` - Provides trade_licenses data"
      assert doc =~ "## Data source\n\nNot backed by a live data source"
    end

    test "a stub keeps the contract: no records, not-found entities, live: false" do
      module = compile!(new!(@info), FakeTradeRegistry)

      assert module.provider_info().live == false
      assert module.search("Skoda Auto") == {:ok, []}
      assert module.get_entity("00027006") == {:error, :not_found}
      assert module.get_documents("00027006") == {:ok, []}
      assert module.get_relationships("00027006") == {:ok, []}
    end

    test "a definition that says live: true still renders live: false" do
      assert {:ok, %{live: false}} =
               @info |> Map.put(:live, true) |> new!() |> ProviderGenerator.definition()
    end

    test "keeps a description with heredoc, interpolation and backslash text" do
      description = ~S(Says """, #{not_code} and C:\path.)
      source = new!(Map.put(@info, :description, description))

      assert moduledoc(source) =~ description
      assert ProviderGenerator.regenerate(source) == {:ok, source}
    end

    test "refuses a definition without a required field" do
      assert ProviderGenerator.new(Map.drop(@info, [:priority, :features])) ==
               {:error, {:missing_fields, [:priority, :features]}}
    end
  end

  describe "regenerate/1" do
    test "rewrites everything but the moduledoc and provider_info/0" do
      source = new!(@info)
      edited = String.replace(source, "do: {:ok, []}", "do: {:ok, [%{id: 1}]}", global: false)

      assert edited != source
      assert ProviderGenerator.regenerate(edited) == {:ok, source}
    end

    test "replaces a previous Data source section instead of adding one" do
      source = new!(@info)
      doubled = String.replace(source, "  ## Data source", "  Kept.\n\n  ## Data source")

      assert {:ok, regenerated} = ProviderGenerator.regenerate(doubled)
      assert length(String.split(moduledoc(regenerated), "## Data source")) == 2
      assert moduledoc(regenerated) =~ "Kept.\n\n## Data source"
    end

    test "refuses a marked source that is not a stub" do
      marker = ProviderGenerator.marker() <> "\n"

      assert {:error, {:not_a_stub, _syntax}} = ProviderGenerator.regenerate(marker <> "def (")

      assert ProviderGenerator.regenerate(marker <> "1 + 1") ==
               {:error, {:not_a_stub, :no_module}}

      assert ProviderGenerator.regenerate(marker <> "defmodule A do\n  def x, do: 1\nend\n") ==
               {:error, {:not_a_stub, :no_moduledoc}}

      no_info = marker <> ~s(defmodule A do\n  @moduledoc "A."\n  def x, do: 1\nend\n)
      assert ProviderGenerator.regenerate(no_info) == {:error, {:not_a_stub, :no_info}}
      assert ProviderGenerator.definition(no_info) == {:error, {:not_a_stub, :no_info}}
    end
  end

  describe "files" do
    setup do
      dir =
        Path.join(System.tmp_dir!(), "provider-generator-#{System.unique_integer([:positive])}")

      on_exit(fn -> File.rm_rf!(dir) end)
      %{dir: dir}
    end

    test "generate_provider/2 writes a new stub and never overwrites a file", %{dir: dir} do
      assert {:ok, path} = ProviderGenerator.generate_provider(@info, dir)
      assert path == Path.join(dir, "fake_trade_registry.ex")
      assert File.read!(path) == new!(@info)

      hand_written = Path.join(dir, "hand_written.ex")
      File.write!(hand_written, "defmodule HandWritten do\nend\n")

      assert ProviderGenerator.generate_provider(%{@info | id: :hand_written}, dir) ==
               {:error, {:exists, hand_written}}

      assert File.read!(hand_written) == "defmodule HandWritten do\nend\n"

      assert ProviderGenerator.generate_provider(@info, dir) == {:error, {:exists, path}}
    end

    test "generate_provider/2 writes nothing for an incomplete definition", %{dir: dir} do
      assert {:error, {:missing_fields, [:name]}} =
               ProviderGenerator.generate_provider(Map.delete(@info, :name), dir)

      refute File.exists?(dir)
    end

    test "stub_files/1 lists the stubs, nested ones too, and no hand-written file", %{dir: dir} do
      {:ok, top} = ProviderGenerator.generate_provider(@info, dir)
      {:ok, nested} = ProviderGenerator.generate_provider(%{@info | id: :nested}, "#{dir}/cz")
      File.write!(Path.join(dir, "hand_written.ex"), "defmodule HandWritten do\nend\n")

      assert ProviderGenerator.stub_files(dir) == Enum.sort([top, nested])
    end
  end

  test "required_fields/0 is the definition a new stub needs" do
    assert ProviderGenerator.required_fields() ==
             [:id, :name, :country, :primary, :priority, :reliability, :features]
  end
end
