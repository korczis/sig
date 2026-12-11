defmodule Mix.Tasks.Version.Current do
  @moduledoc """
  Display the current project version.

  This task shows the current semantic version of the project as defined
  in mix.exs, with optional formatting and display options.

  ## Usage

      mix version.current                 # Show current version
      mix version.current --format json   # JSON output
      mix version.current --verbose       # Detailed version information
      mix version.current --build-info    # Include build metadata

  ## Options

      --format FORMAT           Output format (text|json|yaml)
      --verbose, -v             Show detailed version information
      --build-info              Include build metadata and git info
      --check-git               Verify version matches git tags
      --quiet, -q               Minimal output (version only)
      --help, -h                Show this help

  ## Examples

      # Basic version display
      mix version.current

      # JSON output for scripting
      mix version.current --format json

      # Detailed information
      mix version.current --verbose --build-info

      # Verify git tag consistency
      mix version.current --check-git

      # Just the version number
      mix version.current --quiet

  ## Output Formats

  ### Text Format (Default)
  Human-readable version information with optional details

  ### JSON Format
  Machine-readable JSON for CI/CD and tooling integration

  ### YAML Format
  YAML output for configuration files and documentation

  ## Version Sources

  The task retrieves version information from:
  - `mix.exs` project configuration (primary source)
  - Git tags (for verification and metadata)
  - Build environment variables
  - Changelog entries (if available)

  ## Architecture Decision Record Compliance

  This task implements requirements from:
  - ADR-0001: Core System Instructions (reproducible artifacts)
  - ADR-0002: Project Instructions & Workflow (alpine methodology)
  - ADR-0009: Mix Task Architecture (dot notation, one-module-per-file)

  ## Integration

  This task integrates with:
  - `mix version.bump` - Version incrementing
  - `mix version.check` - Version consistency validation
  - `mix changelog.generate` - Changelog generation
  - Git workflow - Tag verification and metadata
  - CI/CD pipelines - Automated version reporting
  """

  use Mix.Task

  @shortdoc "Display the current project version"

  def run(args) do
    {options, _paths} = parse_args(args)

    if options[:help] do
      show_help()
    else
      display_version(options)
    end
  end

  defp parse_args(args) do
    {options, paths, _} =
      OptionParser.parse(args,
        switches: [
          format: :string,
          verbose: :boolean,
          build_info: :boolean,
          check_git: :boolean,
          quiet: :boolean,
          help: :boolean
        ],
        aliases: [
          v: :verbose,
          q: :quiet,
          h: :help
        ]
      )

    options =
      options
      |> Enum.into(%{})
      |> Map.put_new(:format, "text")
      |> Map.put_new(:verbose, false)
      |> Map.put_new(:quiet, false)

    {options, paths}
  end

  defp display_version(options) do
    version_info = gather_version_information(options)

    case options[:format] do
      "json" -> output_json(version_info, options)
      "yaml" -> output_yaml(version_info, options)
      _ -> output_text(version_info, options)
    end

    if options[:check_git] do
      verify_git_consistency(version_info)
    end
  end

  defp gather_version_information(options) do
    base_info = %{
      version: get_project_version(),
      app_name: get_app_name(),
      elixir_version: get_elixir_version()
    }

    if options[:build_info] or options[:verbose] do
      base_info
      |> Map.put(:git_info, get_git_info())
      |> Map.put(:build_info, get_build_info())
      |> Map.put(:dependencies, get_key_dependencies())
    else
      base_info
    end
  end

  defp get_project_version do
    case Mix.Project.config()[:version] do
      version when is_binary(version) -> version
      _ -> "unknown"
    end
  end

  defp get_app_name do
    case Mix.Project.config()[:app] do
      app when is_atom(app) -> Atom.to_string(app)
      _ -> "unknown"
    end
  end

  defp get_elixir_version do
    System.version()
  end

  defp get_git_info do
    %{
      commit_hash: get_git_commit_hash(),
      branch: get_git_branch(),
      tag: get_git_tag(),
      clean: git_working_directory_clean?(),
      remote_url: get_git_remote_url()
    }
  end

  defp get_git_commit_hash do
    case System.cmd("git", ["rev-parse", "HEAD"]) do
      {hash, 0} -> String.trim(hash)
      _ -> "unknown"
    end
  end

  defp get_git_branch do
    case System.cmd("git", ["rev-parse", "--abbrev-ref", "HEAD"]) do
      {branch, 0} -> String.trim(branch)
      _ -> "unknown"
    end
  end

  defp get_git_tag do
    case System.cmd("git", ["describe", "--tags", "--exact-match", "HEAD"]) do
      {tag, 0} -> String.trim(tag)
      _ -> nil
    end
  end

  defp git_working_directory_clean? do
    case System.cmd("git", ["status", "--porcelain"]) do
      {"", 0} -> true
      _ -> false
    end
  end

  defp get_git_remote_url do
    case System.cmd("git", ["config", "--get", "remote.origin.url"]) do
      {url, 0} -> String.trim(url)
      _ -> "unknown"
    end
  end

  defp get_build_info do
    %{
      build_time: DateTime.utc_now() |> DateTime.to_iso8601(),
      elixir_version: System.version(),
      otp_version: System.otp_release(),
      mix_env: Mix.env() |> Atom.to_string(),
      target: Mix.target() |> Atom.to_string()
    }
  end

  defp get_key_dependencies do
    Mix.Project.config()[:deps]
    # Only show first 10 dependencies
    |> Enum.take(10)
    |> Enum.map(fn
      {name, version} when is_binary(version) ->
        {name, version}

      {name, opts} when is_list(opts) ->
        version = Keyword.get(opts, :version, Keyword.get(opts, :tag, "latest"))
        {name, version}

      {name, _} ->
        {name, "latest"}
    end)
    |> Enum.into(%{})
  end

  defp output_text(version_info, options) do
    if options[:quiet] do
      Mix.shell().info(version_info.version)
    else
      Mix.shell().info("📦 #{String.capitalize(version_info.app_name)} v#{version_info.version}")

      if options[:verbose] do
        Mix.shell().info("   Elixir: #{version_info.elixir_version}")

        if Map.has_key?(version_info, :build_info) do
          build = version_info.build_info
          Mix.shell().info("   OTP: #{build.otp_version}")
          Mix.shell().info("   Environment: #{build.mix_env}")
          Mix.shell().info("   Target: #{build.target}")
        end
      end

      if Map.has_key?(version_info, :git_info) do
        git = version_info.git_info
        Mix.shell().info("")
        Mix.shell().info("🔗 Git Information:")
        Mix.shell().info("   Branch: #{git.branch}")
        Mix.shell().info("   Commit: #{String.slice(git.commit_hash, 0, 8)}")

        if git.tag do
          Mix.shell().info("   Tag: #{git.tag}")
        end

        status = if git.clean, do: "clean", else: "modified"
        Mix.shell().info("   Status: #{status}")
      end

      if Map.has_key?(version_info, :dependencies) and options[:verbose] do
        Mix.shell().info("")
        Mix.shell().info("📚 Key Dependencies:")

        Enum.each(version_info.dependencies, fn {name, version} ->
          Mix.shell().info("   #{name}: #{version}")
        end)
      end
    end
  end

  defp output_json(version_info, options) do
    json_output = Jason.encode!(version_info, pretty: true)

    if options[:quiet] do
      # Just the version in JSON format
      Mix.shell().info(Jason.encode!(%{version: version_info.version}))
    else
      Mix.shell().info(json_output)
    end
  end

  defp output_yaml(version_info, options) do
    # Simple YAML output without external dependencies
    yaml_content = version_info_to_yaml(version_info, options)
    Mix.shell().info(yaml_content)
  end

  defp version_info_to_yaml(info, options) do
    if options[:quiet] do
      "version: #{info.version}"
    else
      lines = [
        "version: #{info.version}",
        "app_name: #{info.app_name}",
        "elixir_version: #{info.elixir_version}"
      ]

      lines =
        if Map.has_key?(info, :git_info) do
          git = info.git_info

          lines ++
            [
              "git:",
              "  branch: #{git.branch}",
              "  commit: #{git.commit_hash}",
              "  clean: #{git.clean}"
            ]
        else
          lines
        end

      lines =
        if Map.has_key?(info, :build_info) do
          build = info.build_info

          lines ++
            [
              "build:",
              "  time: #{build.build_time}",
              "  otp_version: #{build.otp_version}",
              "  mix_env: #{build.mix_env}"
            ]
        else
          lines
        end

      Enum.join(lines, "\n")
    end
  end

  defp verify_git_consistency(version_info) do
    project_version = "v#{version_info.version}"
    git_tag = Map.get(version_info, :git_info, %{}) |> Map.get(:tag)

    case git_tag do
      ^project_version ->
        Mix.shell().info("✅ Version consistent with git tag: #{git_tag}")

      nil ->
        Mix.shell().error("⚠️ No git tag found for current commit")
        Mix.shell().info("Consider tagging: git tag #{project_version}")

      other_tag ->
        Mix.shell().error("❌ Version mismatch!")
        Mix.shell().error("   Project version: #{project_version}")
        Mix.shell().error("   Git tag: #{other_tag}")
        System.halt(1)
    end
  end

  defp show_help do
    Mix.shell().info("""
    Display Current Project Version

    USAGE:
        mix version.current [OPTIONS]

    OPTIONS:
        --format FORMAT           Output format (text|json|yaml)
        --verbose, -v             Show detailed version information
        --build-info              Include build metadata and git info
        --check-git               Verify version matches git tags
        --quiet, -q               Minimal output (version only)
        --help, -h                Show this help

    EXAMPLES:
        mix version.current                    # Basic version display
        mix version.current --format json     # JSON output
        mix version.current --verbose --build-info  # Detailed info
        mix version.current --check-git       # Verify git consistency
        mix version.current --quiet           # Just version number

    OUTPUT FORMATS:
        text    Human-readable format (default)
        json    Machine-readable JSON
        yaml    YAML format

    INTEGRATION:
        • Used by release workflows
        • CI/CD pipeline integration
        • Version consistency checking
        • Build metadata collection

    This task follows ADR-0009 dot notation requirements and integrates
    with the complete version management system.
    """)
  end
end
