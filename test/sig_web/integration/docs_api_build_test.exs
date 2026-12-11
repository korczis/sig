defmodule SigWeb.Integration.DocsApiBuildTest do
  @moduledoc """
  `/docs/api` serves what `mix docs` writes, the navigation links its entry page, and every
  image that builds a release really builds the docs: a stage runs `mix docs` in an
  environment that has ex_doc, without ignoring a failure, with its sources in the Docker
  build context, and the release takes the output from that stage. Fly deploys the
  Dockerfile `fly.toml` names; docker-compose builds `Dockerfile`.
  """

  use SigWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  @docs_output Mix.Project.config()[:docs].()[:output]
  # Where the release images put what SigWeb.DocumentationController serves
  @documentation_dest "priv/documentation"
  # The migrations Sig.Release.migrate/0 runs from a release
  @migrations_dir "priv/repo"
  {:ex_doc, _requirement, ex_doc_opts} = List.keyfind(Mix.Project.config()[:deps], :ex_doc, 0)
  @ex_doc_envs ex_doc_opts |> Keyword.fetch!(:only) |> List.wrap() |> Enum.map(&to_string/1)

  test "mix docs writes into the static path the endpoint serves as /docs/api" do
    assert @docs_output == "priv/static/docs/api"

    assert [served_root | _] = @docs_output |> Path.relative_to("priv/static") |> Path.split()
    assert served_root in SigWeb.static_paths()
  end

  test "the navigation links the entry page ExDoc always writes", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/chat")

    assert html =~ ~s(href="/#{Path.relative_to(@docs_output, "priv/static")}/index.html")
    refute html =~ "api-reference.html"
  end

  test "every image that builds a release builds the docs it serves" do
    [_, production] = Regex.run(~r/^\s*dockerfile\s*=\s*"([^"]+)"/m, File.read!("fly.toml"))

    releases =
      for path <- Path.wildcard("Dockerfile*"), File.read!(path) =~ "RUN mix release", do: path

    assert production in releases

    for path <- releases do
      assert {path, docs_build_problems(File.read!(path))} == {path, []}
    end
  end

  test "the Docker build context holds what the docs stages copy" do
    ignore = dockerignore(File.read!(".dockerignore"))

    for source <- [
          "mix.exs",
          "README.md",
          "MVP.md",
          "docs/adrs/adr-0001-core-system-instructions.md"
        ] do
      refute ignored?(ignore, source), "#{source} is left out of the Docker build context"
    end
  end

  describe "the Dockerfile check" do
    test "refuses a docs build whose failure is ignored, in the wrong place and env" do
      dockerfile = """
      FROM elixir as builder
      ENV MIX_ENV="prod"
      RUN mix compile
      RUN mix docs --output priv/static/docs || echo "ExDoc not available in prod, skipping"
      RUN mix release
      """

      assert docs_build_problems(dockerfile) == [
               "`RUN mix docs --output priv/static/docs || echo \"ExDoc not available in " <>
                 "prod, skipping\"` ignores a failure",
               "mix docs writes to priv/static/docs, not to #{@docs_output}",
               "stage builder builds the docs in MIX_ENV=prod; ex_doc is only in dev"
             ]
    end

    test "refuses a release that does not take the docs from the docs stage" do
      docs_stage = """
      FROM deps as docs
      ENV MIX_ENV="dev"
      RUN mix docs --formatter html
      """

      not_copied = docs_stage <> "FROM deps as builder\nRUN mix release\n"

      copied_late =
        docs_stage <>
          "FROM deps as builder\nRUN mix release\n" <>
          "COPY --from=docs /app/#{@docs_output} #{@docs_output}\n"

      problem = "the release does not take #{@docs_output} from stage docs before mix release"

      assert docs_build_problems(not_copied) == [problem]
      assert docs_build_problems(copied_late) == [problem]

      assert docs_build_problems(
               docs_stage <>
                 "FROM deps as builder\n" <>
                 "COPY --from=docs /app/#{@docs_output} #{@docs_output}\n" <>
                 "RUN mix release\n"
             ) == []
    end

    test "refuses an image that never builds the docs" do
      assert docs_build_problems("FROM deps as builder\nRUN mix release\n") == [
               "no stage runs mix docs"
             ]
    end

    test "the .dockerignore check honours exclusions, directories and negations" do
      ignore = dockerignore("# comment\n*.md\ndocs\n!README.md\n_build\n")

      assert ignored?(ignore, "MVP.md")
      assert ignored?(ignore, "docs/adrs/adr-0001.md")
      assert ignored?(ignore, "_build/prod/lib")
      refute ignored?(ignore, "README.md")
      refute ignored?(ignore, "lib/sig/README.md")
      refute ignored?(ignore, "mix.exs")
    end

    test "accepts docs built in the release stage before the release" do
      assert docs_build_problems("""
             FROM deps as builder
             RUN MIX_ENV=dev mix docs
             RUN mix release
             """) == []
    end
  end

  describe "the documents /docs serves (SigWeb.DocumentationController)" do
    alias SigWeb.DocumentationController

    test "every image that builds a release copies them into the release's documentation root" do
      releases =
        for path <- Path.wildcard("Dockerfile*"), File.read!(path) =~ "RUN mix release", do: path

      for path <- releases do
        assert {path, documentation_problems(File.read!(path))} == {path, []}
      end
    end

    test "the image's destination is where a release reads them" do
      assert DocumentationController.release_root() ==
               Application.app_dir(:sig, @documentation_dest)
    end

    test "they exist in the checkout and in the Docker build context" do
      ignore = dockerignore(File.read!(".dockerignore"))

      for source <- DocumentationController.sources() do
        assert File.exists?(source), "#{source} does not exist"
        refute ignored?(ignore, source), "#{source} is left out of the Docker build context"
      end
    end

    test "each document and ADR answers from the documentation root", %{conn: conn} do
      for route <- ["/docs/readme", "/docs/mvp", "/docs/agents", "/docs/claude"] do
        assert conn |> get(route) |> html_response(200) =~ "Sig Project", route
      end

      [adr | _] = "docs/adrs/adr-*.md" |> Path.wildcard() |> Enum.map(&Path.basename/1)

      assert conn |> get("/docs/adrs") |> html_response(200) =~ "/docs/adrs/#{adr}"
      assert conn |> get("/docs/adrs/#{adr}") |> html_response(200) =~ "ADR: #{adr}"
    end

    test "every link of the /docs index answers, and nothing links a page no build fills",
         %{conn: conn} do
      index = conn |> get("/docs") |> html_response(200)
      links = for [_, path] <- Regex.scan(~r/\]\((\/[^)\s]*)\)/, index), uniq: true, do: path

      assert "/docs/readme" in links

      for path <- links do
        assert {path, build_conn() |> get(path) |> Map.fetch!(:status)} == {path, 200}
      end

      for removed <- ["/docs/coverage", "/docs/test-results"] do
        refute removed in links
        assert Phoenix.Router.route_info(SigWeb.Router, "GET", removed, "localhost") == :error
      end
    end

    test "the check refuses an image that copies a document late, elsewhere or not at all" do
      [readme, mvp | _] = DocumentationController.sources()

      late = """
      FROM deps as builder
      RUN mix release
      COPY #{readme} #{@documentation_dest}/
      """

      elsewhere = "FROM deps as builder\nCOPY #{mvp} priv/static/\nRUN mix release\n"

      assert "#{readme} is not copied to #{@documentation_dest}/#{readme} before mix release" in documentation_problems(
               late
             )

      assert "#{mvp} is not copied to #{@documentation_dest}/#{mvp} before mix release" in documentation_problems(
               elsewhere
             )

      copied =
        "FROM deps as builder\n" <>
          Enum.map_join(DocumentationController.sources(), fn source ->
            "COPY #{source} #{@documentation_dest}/#{source}\n"
          end) <> "RUN mix release\n"

      assert documentation_problems(copied) == []
    end
  end

  describe "the migrations a release runs (Sig.Release.migrate/0)" do
    test "every image that builds a release puts priv/repo in it" do
      releases =
        for path <- Path.wildcard("Dockerfile*"), File.read!(path) =~ "RUN mix release", do: path

      for path <- releases do
        assert {path, migration_problems(File.read!(path))} == {path, []}
      end

      refute ignored?(dockerignore(File.read!(".dockerignore")), @migrations_dir)
    end

    test "it migrates the repos the application starts, from the app's own priv" do
      repos = Sig.Release.repos()

      assert repos == Mix.Project.config()[:app] |> Application.fetch_env!(:ecto_repos)
      assert repos != []

      started =
        for {id, _pid, _type, _modules} <- Supervisor.which_children(Sig.Supervisor), do: id

      for repo <- repos do
        assert repo in started, "#{inspect(repo)} is not started by Sig.Application"

        # Ecto reads a repo's migrations from the application directory, which a release
        # fills from priv/ at `mix release`
        assert Ecto.Migrator.migrations_path(repo) ==
                 Application.app_dir(:sig, @migrations_dir <> "/migrations")
      end
    end

    test "every migration in priv/repo is one the repo knows and has run" do
      # SigWeb.ConnCase has checked out the SQL sandbox for this test
      files =
        for path <- Path.wildcard("#{@migrations_dir}/migrations/*.exs"),
            [version | _] = path |> Path.basename() |> String.split("_"),
            do: String.to_integer(version)

      migrations = Ecto.Migrator.migrations(Sig.Repo)

      assert Enum.sort(files) == migrations |> Enum.map(&elem(&1, 1)) |> Enum.sort()
      assert Enum.all?(migrations, &match?({:up, _, _}, &1))
    end

    test "the check refuses a release without the migrations, or with them copied late" do
      assert migration_problems("FROM deps as builder\nRUN mix release\n") == [
               "#{@migrations_dir} is not copied before mix release"
             ]

      assert migration_problems(
               "FROM deps as builder\nRUN mix release\nCOPY priv/repo priv/repo\n"
             ) == ["#{@migrations_dir} is not copied before mix release"]

      assert migration_problems("FROM deps as builder\nCOPY priv priv\nRUN mix release\n") == []
    end
  end

  # Whether `dockerfile`'s release stage copies the migrations (priv/repo or all of priv) to
  # their path before `mix release`
  defp migration_problems(dockerfile) do
    release = dockerfile |> stages() |> Enum.find(&(release_index(&1) != nil))
    copied = release.lines |> Enum.take(release_index(release)) |> Enum.flat_map(&copy_targets/1)

    if Enum.any?(copied, fn {source, dest} ->
         dest == source and String.starts_with?(@migrations_dir <> "/", source <> "/")
       end),
       do: [],
       else: ["#{@migrations_dir} is not copied before mix release"]
  end

  # The sources DocumentationController serves that `dockerfile`'s release stage does not
  # copy, at their repository paths, under the documentation root before `mix release`
  defp documentation_problems(dockerfile) do
    release = dockerfile |> stages() |> Enum.find(&(release_index(&1) != nil))
    copied = release.lines |> Enum.take(release_index(release)) |> Enum.flat_map(&copy_targets/1)

    for source <- SigWeb.DocumentationController.sources(),
        {source, "#{@documentation_dest}/#{source}"} not in copied,
        do: "#{source} is not copied to #{@documentation_dest}/#{source} before mix release"
  end

  # The {source, destination path} pairs of a COPY line from the build context
  defp copy_targets("COPY " <> args) do
    case String.split(args) do
      ["--" <> _ | _] ->
        []

      parts when length(parts) >= 2 ->
        {sources, [dest]} = Enum.split(parts, -1)

        for source <- sources do
          {source,
           if(String.ends_with?(dest, "/"), do: dest <> Path.basename(source), else: dest)}
        end

      _ ->
        []
    end
  end

  defp copy_targets(_line), do: []

  # What keeps `dockerfile` from building the docs `/docs/api` serves
  defp docs_build_problems(dockerfile) do
    stages = stages(dockerfile)

    case Enum.find(stages, &Enum.any?(&1.lines, fn line -> docs_run?(line) end)) do
      nil -> ["no stage runs mix docs"]
      docs -> docs_stage_problems(docs) ++ release_problems(stages, docs)
    end
  end

  defp docs_stage_problems(stage) do
    runs = Enum.filter(stage.lines, &docs_run?/1)

    ignored = for line <- runs, line =~ "||", do: "`#{line}` ignores a failure"

    outputs =
      for line <- runs,
          [_, output] <- [Regex.run(~r/(?:--output|-o)\s+(\S+)/, line)],
          output != @docs_output,
          do: "mix docs writes to #{output}, not to #{@docs_output}"

    env =
      case docs_env(stage, hd(runs)) do
        env when env in @ex_doc_envs ->
          []

        env ->
          [
            "stage #{stage.name} builds the docs in MIX_ENV=#{env}; " <>
              "ex_doc is only in #{Enum.join(@ex_doc_envs, ", ")}"
          ]
      end

    ignored ++ outputs ++ env
  end

  defp release_problems(stages, docs) do
    release = Enum.find(stages, &(release_index(&1) != nil))
    release_at = release_index(release)

    taken? =
      if release.name == docs.name do
        Enum.find_index(release.lines, &docs_run?/1) < release_at
      else
        copy = "COPY --from=#{docs.name} /app/#{@docs_output} #{@docs_output}"
        copy_at = Enum.find_index(release.lines, &(&1 == copy))
        copy_at != nil and copy_at < release_at
      end

    if taken?,
      do: [],
      else: [
        "the release does not take #{@docs_output} from stage #{docs.name} before mix release"
      ]
  end

  defp stages(dockerfile) do
    dockerfile
    |> String.split("\n", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.chunk_while(
      nil,
      fn
        "FROM " <> _ = from, nil -> {:cont, stage(from)}
        "FROM " <> _ = from, stage -> {:cont, finish(stage), stage(from)}
        line, nil -> {:cont, %{name: nil, lines: [line]}}
        line, stage -> {:cont, %{stage | lines: [line | stage.lines]}}
      end,
      fn
        nil -> {:cont, nil}
        stage -> {:cont, finish(stage), nil}
      end
    )
  end

  defp stage(from) do
    name =
      case Regex.run(~r/\s+as\s+(\S+)\s*\z/i, from) do
        [_, name] -> name
        nil -> nil
      end

    %{name: name, lines: []}
  end

  # The patterns of a .dockerignore, in order; the last one that matches a path decides
  defp dockerignore(text) do
    for line <- String.split(text, "\n", trim: true),
        line = String.trim(line),
        line != "" and not String.starts_with?(line, "#") do
      case line do
        "!" <> pattern -> {:include, glob_regex(pattern)}
        pattern -> {:exclude, glob_regex(pattern)}
      end
    end
  end

  # A pattern matches the path itself or a directory that contains it
  defp glob_regex(pattern) do
    body =
      pattern
      |> String.trim_trailing("/")
      |> Regex.escape()
      |> String.replace("\\*\\*", ".*")
      |> String.replace("\\*", "[^/]*")
      |> String.replace("\\?", "[^/]")

    Regex.compile!("\\A" <> body <> "(/.*)?\\z")
  end

  defp ignored?(ignore, path) do
    Enum.reduce(ignore, false, fn {kind, regex}, ignored ->
      if Regex.match?(regex, path), do: kind == :exclude, else: ignored
    end)
  end

  defp finish(stage), do: %{stage | lines: Enum.reverse(stage.lines)}

  defp docs_run?(line), do: line =~ ~r/\ARUN\b.*\bmix docs\b/

  defp release_index(stage), do: Enum.find_index(stage.lines, &(&1 =~ ~r/\ARUN mix release\b/))

  # The MIX_ENV of the docs build: set on the command, else the stage's last ENV before it
  defp docs_env(stage, run) do
    case Regex.run(~r/MIX_ENV=(\w+)\s+mix docs/, run) do
      [_, env] ->
        env

      nil ->
        stage.lines
        |> Enum.take_while(&(&1 != run))
        |> Enum.flat_map(
          &(Regex.run(~r/\AENV MIX_ENV="?(\w+)"?/, &1, capture: :all_but_first) || [])
        )
        |> List.last("prod")
    end
  end
end
