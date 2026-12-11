defmodule Mix.Tasks.Osint.GenerateProvidersTest do
  # Changes the working directory and the Mix shell, so not async
  use ExUnit.Case, async: false

  alias Mix.Tasks.Osint.GenerateProviders
  alias Sig.OSINT.ProviderGenerator

  @cz %{
    id: :fake_cz_registry,
    name: "Fake CZ Registry",
    country: "CZ",
    primary: true,
    priority: 1,
    reliability: 0.95,
    features: [:company_search]
  }

  @sk %{
    id: :fake_sk_registry,
    name: "Fake SK Registry",
    country: "SK",
    primary: false,
    priority: 6,
    reliability: 0.5,
    features: [:person_search]
  }

  @hand_written "defmodule Sig.OSINT.Providers.Ares do\n  # hand-written\nend\n"

  setup do
    Mix.shell(Mix.Shell.Process)

    tmp = Path.join(System.tmp_dir!(), "generate-providers-#{System.unique_integer([:positive])}")
    dir = Path.join(tmp, "lib/sig/osint/providers")
    {:ok, cz} = ProviderGenerator.generate_provider(@cz, dir)
    {:ok, sk} = ProviderGenerator.generate_provider(@sk, dir)
    File.write!(Path.join(dir, "ares.ex"), @hand_written)

    on_exit(fn ->
      Mix.shell(Mix.Shell.IO)
      File.rm_rf!(tmp)
    end)

    %{tmp: tmp, dir: dir, cz: cz, sk: sk}
  end

  # Runs the task in `dir`, where it reads and writes its relative paths
  defp run_task(args, dir) do
    File.cd!(dir, fn -> GenerateProviders.run(args) end)
    shell_output()
  end

  defp shell_output(acc \\ []) do
    receive do
      {:mix_shell, kind, [line]} when kind in [:info, :error] -> shell_output([line | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end

  # A stub whose body was edited by hand: its regeneration differs
  defp make_stale(path) do
    edited = String.replace(File.read!(path), "do: {:ok, []}", "do: {:ok, [%{id: 1}]}")
    File.write!(path, edited)
    edited
  end

  test "regenerates every stale stub and leaves fresh stubs and hand-written files", ctx do
    fresh = File.read!(ctx.sk)
    make_stale(ctx.cz)

    output = run_task([], ctx.tmp)

    assert "  updated: lib/sig/osint/providers/fake_cz_registry.ex" in output
    assert "1 of 2 stubs updated" in output
    assert {:ok, File.read!(ctx.cz)} == ProviderGenerator.new(@cz)
    assert File.read!(ctx.sk) == fresh
    assert File.read!(Path.join(ctx.dir, "ares.ex")) == @hand_written

    assert "0 of 2 stubs updated" in run_task(["--all"], ctx.tmp)
  end

  test "--check passes on a regenerated tree and fails on a stale stub", ctx do
    assert "2 stubs match their regeneration" in run_task(["--check"], ctx.tmp)

    stale = make_stale(ctx.sk)

    assert_raise Mix.Error, ~r/1 of 2 stubs differ from their regeneration/, fn ->
      run_task(["--check"], ctx.tmp)
    end

    assert "  stale: lib/sig/osint/providers/fake_sk_registry.ex" in shell_output()
    assert File.read!(ctx.sk) == stale
  end

  test "--check passes on the repository's stubs" do
    GenerateProviders.run(["--check"])

    assert Enum.any?(shell_output(), &(&1 =~ ~r/^\d{3,} stubs match their regeneration$/))
  end

  test "--dry-run lists the stubs it would change and writes nothing", ctx do
    stale = make_stale(ctx.cz)
    output = run_task(["--dry-run"], ctx.tmp)

    assert "  would change: lib/sig/osint/providers/fake_cz_registry.ex" in output
    assert "1 of 2 stubs would change" in output
    assert File.read!(ctx.cz) == stale
  end

  test "--id selects a stub by id or file name, never a hand-written provider", ctx do
    make_stale(ctx.cz)
    make_stale(ctx.sk)

    assert "1 of 1 stubs would change" in run_task(~w[--id=fake_cz_registry --dry-run], ctx.tmp)
    assert "1 of 1 stubs would change" in run_task(~w[--id=fake_sk_registry --dry-run], ctx.tmp)

    assert_raise Mix.Error, ~r/No stub with ID ares \(hand-written providers/, fn ->
      run_task(["--id=ares"], ctx.tmp)
    end

    assert_raise Mix.Error, ~r/No stub with ID missing/, fn ->
      run_task(["--id=missing"], ctx.tmp)
    end
  end

  test "--country, --feature, --primary and --min-reliability filter the stubs", ctx do
    output = run_task(~w[--country=SK --verbose --dry-run], ctx.tmp)
    assert "  - fake_sk_registry: lib/sig/osint/providers/fake_sk_registry.ex" in output
    assert "0 of 1 stubs would change" in output

    assert "0 of 1 stubs would change" in run_task(
             ~w[--feature=company_search --dry-run],
             ctx.tmp
           )

    assert "0 of 1 stubs would change" in run_task(~w[--primary --dry-run], ctx.tmp)
    assert "0 of 1 stubs would change" in run_task(~w[--min-reliability=0.9 --dry-run], ctx.tmp)

    assert "0 of 0 stubs would change" in run_task(
             ~w[--country=CZ --min-reliability=0.99 --dry-run],
             ctx.tmp
           )
  end

  test "--remaining reports that nothing remains", ctx do
    assert [message] = run_task(["--remaining"], ctx.tmp)
    assert message =~ "Every registered provider has a module; none remain."
  end

  test "--new writes a stub that the regeneration keeps", ctx do
    args = [
      "--new=fake_at_registry",
      "--name=Fake AT",
      "--country=AT",
      "--features=entity_search, vat_status",
      "--priority=3",
      "--reliability=0.7",
      "--primary",
      "--description=Austrian"
    ]

    path = Path.join(ctx.dir, "fake_at_registry.ex")
    assert ["Created lib/sig/osint/providers/fake_at_registry.ex"] = run_task(args, ctx.tmp)

    assert {:ok, info} = ProviderGenerator.definition(File.read!(path))

    assert info == %{
             id: :fake_at_registry,
             name: "Fake AT",
             country: "AT",
             primary: true,
             priority: 3,
             reliability: 0.7,
             features: [:entity_search, :vat_status],
             description: "Austrian",
             live: false
           }

    assert "0 of 3 stubs updated" in run_task([], ctx.tmp)
  end

  test "--new defaults the optional fields", ctx do
    run_task(~w[--new=fake_pl_registry --name=Fake --country=PL], ctx.tmp)

    assert {:ok, info} =
             ProviderGenerator.definition(File.read!(Path.join(ctx.dir, "fake_pl_registry.ex")))

    assert Map.take(info, [:primary, :priority, :reliability, :features]) ==
             %{primary: false, priority: 5, reliability: 0.5, features: [:entity_search]}
  end

  test "--new never overwrites a provider and needs a name and a country", ctx do
    assert_raise Mix.Error, ~r/ares.ex exists; a provider is never overwritten/, fn ->
      run_task(~w[--new=ares --name=ARES --country=CZ], ctx.tmp)
    end

    assert File.read!(Path.join(ctx.dir, "ares.ex")) == @hand_written

    assert_raise Mix.Error, ~r/A new stub needs --name, --country/, fn ->
      run_task(["--new=fake_hu_registry"], ctx.tmp)
    end
  end

  test "a marked file that is not a stub stops the task", ctx do
    File.write!(Path.join(ctx.dir, "broken.ex"), ProviderGenerator.marker() <> "\n1 + 1\n")

    assert_raise Mix.Error, ~r/broken.ex carries the stub marker but/, fn ->
      run_task([], ctx.tmp)
    end
  end

  test "an unknown option stops the task", ctx do
    assert_raise Mix.Error, ~r/Unknown or invalid options/, fn ->
      run_task(["--sample"], ctx.tmp)
    end
  end
end
