defmodule SigWeb.DeployHealthCheckTest do
  @moduledoc """
  The deploy's health probes must ask for readiness, on a route the application serves:
  the fly.toml checks and the HEALTHCHECK of every Dockerfile, the one fly.toml builds
  (`[build] dockerfile`) included.
  """

  use SigWeb.ConnCase, async: true

  # The Dockerfile Fly builds (fly.toml `[build] dockerfile`)
  defp production_dockerfile do
    [_, path] = Regex.run(~r/^\s*dockerfile\s*=\s*"([^"]+)"/m, File.read!("fly.toml"))
    path
  end

  # Every Dockerfile that declares a HEALTHCHECK, with the paths its probes ask for
  defp dockerfile_probes do
    for path <- Path.wildcard("Dockerfile*"),
        text = File.read!(path),
        text =~ ~r/^HEALTHCHECK\b/m,
        into: %{} do
      {path,
       for([_, probe] <- Regex.scan(~r{curl -f http://localhost:\d+(/\S*)}, text), do: probe)}
    end
  end

  defp fly_paths do
    for [_, path] <- Regex.scan(~r/^\s*path\s*=\s*"([^"]+)"/m, File.read!("fly.toml")), do: path
  end

  test "every fly.toml check asks for readiness" do
    assert fly_paths() != []
    assert Enum.uniq(fly_paths()) == ["/health/ready"]
  end

  test "every Dockerfile HEALTHCHECK asks for readiness, the deployed one included" do
    probes = dockerfile_probes()

    assert Map.has_key?(probes, production_dockerfile())
    assert Map.has_key?(probes, "Dockerfile")

    for {path, paths} <- probes do
      assert {path, Enum.uniq(paths)} == {path, ["/health/ready"]}
    end
  end

  describe "fly.toml [[statics]]" do
    test "every guest_path is a directory the deployed release has" do
      fly = File.read!("fly.toml")
      release_static = release_static_dir(File.read!(production_dockerfile()))

      assert statics_problems(fly, release_static) == []
    end

    test "the check refuses a path the release does not produce, a versioned one included" do
      release_static = "/app/lib/sig-1.0.0/priv/static"
      block = &"[[statics]]\n  guest_path = \"#{&1}\"\n  url_prefix = \"/assets\"\n"

      assert statics_problems(block.("/app/priv/static"), release_static) == [
               "guest_path /app/priv/static is not in the release (#{release_static})"
             ]

      assert statics_problems(block.("/app/lib/sig-0.9.0/priv/static"), release_static) != []
      assert statics_problems(block.(release_static <> "/assets"), release_static) == []
      assert statics_problems("[http_service]\n", release_static) == []
    end

    test "the release directory comes from the image's release copy and the app version" do
      dockerfile = """
      FROM debian as runtime
      WORKDIR /app
      COPY --from=app-builder --chown=app:app /app/_build/prod/rel/sig ./
      """

      assert release_static_dir(dockerfile) ==
               "/app/lib/sig-#{Mix.Project.config()[:version]}/priv/static"
    end
  end

  # The guest_path of every [[statics]] block that is not under the release's priv/static
  defp statics_problems(fly, release_static) do
    for [_, block] <- Regex.scan(~r/^\[\[statics\]\]\n((?:(?!^\[).*\n?)*)/m, fly),
        [_, guest] <- Regex.scan(~r/^\s*guest_path\s*=\s*"([^"]+)"/m, block),
        guest != release_static and not String.starts_with?(guest, release_static <> "/"),
        do: "guest_path #{guest} is not in the release (#{release_static})"
  end

  # Where the image's release keeps priv/static: the directory the release is copied to (in
  # its stage's WORKDIR), then lib/<app>-<version>/priv/static
  defp release_static_dir(dockerfile) do
    app = Mix.Project.config()[:app]

    {workdir, dest} =
      dockerfile
      |> String.split("\n")
      |> Enum.reduce({"/", nil}, fn line, {workdir, dest} ->
        cond do
          match = Regex.run(~r/^\s*WORKDIR\s+(\S+)/, line) ->
            {Path.expand(Enum.at(match, 1), workdir), dest}

          match = Regex.run(~r{^\s*COPY\s+--from=\S+.*/_build/prod/rel/#{app}/?\s+(\S+)}, line) ->
            {workdir, Path.expand(Enum.at(match, 1), workdir)}

          true ->
            {workdir, dest}
        end
      end)

    assert dest, "the image never copies the #{app} release (workdir #{workdir})"
    Path.join([dest, "lib", "#{app}-#{Mix.Project.config()[:version]}", "priv", "static"])
  end

  test "the readiness route the probes call answers 200 when the application is ready", %{
    conn: conn
  } do
    assert %{"status" => "ready", "checks" => checks} =
             conn |> get("/health/ready") |> json_response(200)

    assert Enum.all?(checks, fn {_check, status} -> status == "ok" end)
  end
end
