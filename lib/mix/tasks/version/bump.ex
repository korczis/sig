defmodule Mix.Tasks.Version.Bump do
  @shortdoc "Bump project version with semantic versioning"
  @moduledoc """
  Bump project version following semantic versioning.

  ## Usage

      mix version.bump [major|minor|patch]
      mix version.bump patch --pre alpha
      mix version.bump minor --build 123

  ## Examples

      # Bump patch version (0.1.0 -> 0.1.1)
      mix version.bump patch

      # Bump minor version (0.1.1 -> 0.2.0)
      mix version.bump minor

      # Bump major version (0.2.0 -> 1.0.0)
      mix version.bump major

      # Add pre-release version (1.0.0 -> 1.0.0-alpha.1)
      mix version.bump --pre alpha

      # Add build metadata (1.0.0 -> 1.0.0+build.123)
      mix version.bump --build 123

  ## Semantic Versioning

  This follows [Semantic Versioning 2.0.0](https://semver.org/):

  - MAJOR version when you make incompatible API changes
  - MINOR version when you add functionality in a backwards compatible manner
  - PATCH version when you make backwards compatible bug fixes
  """

  use Mix.Task

  @version_regex ~r/^(?<major>0|[1-9]\d*)\.(?<minor>0|[1-9]\d*)\.(?<patch>0|[1-9]\d*)(?:-(?<prerelease>(?:0|[1-9]\d*|\d*[a-zA-Z-][0-9a-zA-Z-]*)(?:\.(?:0|[1-9]\d*|\d*[a-zA-Z-][0-9a-zA-Z-]*))*))?(?:\+(?<buildmetadata>[0-9a-zA-Z-]+(?:\.[0-9a-zA-Z-]+)*))?$/

  @impl Mix.Task
  def run(args) do
    {opts, args} =
      OptionParser.parse!(args,
        strict: [pre: :string, build: :string, dry_run: :boolean]
      )

    type =
      case args do
        [type | _] -> type
        [] -> "patch"
      end

    current_version = get_current_version()
    Mix.shell().info("📦 Current version: #{current_version}")

    case parse_version(current_version) do
      {:ok, parsed} ->
        new_version = calculate_new_version(parsed, type, opts)

        if opts[:dry_run] do
          Mix.shell().info("🔍 Dry run - would bump to: #{new_version}")
        else
          update_version_in_mix_exs(new_version)
          Mix.shell().info("✅ Version bumped to: #{new_version}")
        end

      {:error, reason} ->
        Mix.shell().error("❌ Cannot bump version: #{reason}")
        System.halt(1)
    end
  end

  defp get_current_version do
    Mix.Project.config()[:version]
  end

  defp parse_version(version) do
    case Regex.named_captures(@version_regex, version) do
      nil ->
        {:error, "does not match semantic versioning format"}

      captures ->
        parsed = %{
          major: String.to_integer(captures["major"]),
          minor: String.to_integer(captures["minor"]),
          patch: String.to_integer(captures["patch"]),
          prerelease: if(captures["prerelease"] != "", do: captures["prerelease"], else: nil),
          buildmetadata:
            if(captures["buildmetadata"] != "", do: captures["buildmetadata"], else: nil)
        }

        {:ok, parsed}
    end
  end

  defp calculate_new_version(parsed, type, opts) do
    base_version =
      cond do
        opts[:pre] ->
          increment_prerelease(parsed, opts[:pre])

        opts[:build] ->
          add_build_metadata(parsed, opts[:build])

        true ->
          bump_semantic_version(parsed, type)
      end

    format_version(base_version)
  end

  defp bump_semantic_version(parsed, type) do
    case String.downcase(type) do
      "major" ->
        %{
          parsed
          | major: parsed.major + 1,
            minor: 0,
            patch: 0,
            prerelease: nil,
            buildmetadata: nil
        }

      "minor" ->
        %{parsed | minor: parsed.minor + 1, patch: 0, prerelease: nil, buildmetadata: nil}

      "patch" ->
        %{parsed | patch: parsed.patch + 1, prerelease: nil, buildmetadata: nil}

      _ ->
        Mix.shell().error("❌ Invalid bump type. Use: major, minor, or patch")
        System.halt(1)
    end
  end

  defp increment_prerelease(parsed, pre_type) do
    current_pre = parsed.prerelease

    new_prerelease =
      cond do
        is_nil(current_pre) ->
          "#{pre_type}.1"

        String.starts_with?(current_pre, pre_type) ->
          case String.split(current_pre, ".") do
            [^pre_type, num_str] ->
              case Integer.parse(num_str) do
                {num, ""} -> "#{pre_type}.#{num + 1}"
                _ -> "#{pre_type}.1"
              end

            _ ->
              "#{pre_type}.1"
          end

        true ->
          "#{pre_type}.1"
      end

    %{parsed | prerelease: new_prerelease, buildmetadata: nil}
  end

  defp add_build_metadata(parsed, build) do
    %{parsed | buildmetadata: build}
  end

  defp format_version(parsed) do
    base = "#{parsed.major}.#{parsed.minor}.#{parsed.patch}"

    with_pre =
      if parsed.prerelease do
        "#{base}-#{parsed.prerelease}"
      else
        base
      end

    if parsed.buildmetadata do
      "#{with_pre}+#{parsed.buildmetadata}"
    else
      with_pre
    end
  end

  defp update_version_in_mix_exs(new_version) do
    mix_exs_path = "mix.exs"

    unless File.exists?(mix_exs_path) do
      Mix.shell().error("❌ mix.exs not found")
      System.halt(1)
    end

    content = File.read!(mix_exs_path)

    updated_content =
      Regex.replace(
        ~r/version:\s*"[^"]+"/,
        content,
        "version: \"#{new_version}\""
      )

    if content == updated_content do
      Mix.shell().error("❌ Failed to update version in mix.exs")
      System.halt(1)
    end

    File.write!(mix_exs_path, updated_content)
  end
end
