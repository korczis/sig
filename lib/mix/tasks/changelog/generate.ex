defmodule Mix.Tasks.Changelog.Generate do
  @moduledoc """
  Generate changelog from git commits following conventional commits format.

  This task generates a changelog from conventional commits with user-focused
  summaries for developers, managers, and end users using EEx templates.

  ## Usage

      mix changelog.generate                    # Generate changelog for unreleased changes
      mix changelog.generate --version 1.2.3   # Generate changelog for specific version
      mix changelog.generate --output FILE     # Write to specific file
      mix changelog.generate --format FORMAT   # Use specific format (markdown, json, html)

  ## Options

      --version VERSION       Generate changelog for specific version
      --output FILE          Write changelog to specified file
      --format FORMAT        Output format: markdown, json, html (default: markdown)
      --template TEMPLATE    Use custom template
      --since REF            Generate changelog since specific git ref
      --until REF            Generate changelog until specific git ref
      --include-all          Include all commit types (not just user-facing)
      --dry-run              Show what would be generated without writing

  ## Examples

      mix changelog.generate
      mix changelog.generate --version 1.2.3
      mix changelog.generate --output CHANGELOG.md --format markdown
      mix changelog.generate --since v1.0.0 --until HEAD
      mix changelog.generate --dry-run

  ## Conventional Commits Format

  This task follows the [Conventional Commits](https://www.conventionalcommits.org/) specification:

  - `feat:` - A new feature (user-facing)
  - `fix:` - A bug fix (user-facing)
  - `docs:` - Documentation only changes
  - `style:` - Code style changes (formatting, etc.)
  - `refactor:` - Code refactoring without functionality change
  - `perf:` - Performance improvements
  - `test:` - Adding or updating tests
  - `build:` - Build system changes
  - `ci:` - CI/CD changes
  - `chore:` - Maintenance tasks
  - `revert:` - Reverts previous commit

  ## Configuration

  Add to your mix.exs:

      def project do
        [
          # ... other config
          changelog: [
            types: [
              feat: "🎉 Features",
              fix: "🐛 Bug Fixes",
              docs: "📚 Documentation",
              style: "💄 Styling",
              refactor: "♻️  Code Refactoring",
              perf: "⚡ Performance Improvements",
              test: "🚨 Tests",
              build: "👷 Build System",
              ci: "💚 Continuous Integration",
              chore: "🔧 Chores",
              revert: "⏪ Reverts"
            ],
            unreleased_title: "Unreleased",
            file_name: "CHANGELOG.md",
            templates_dir: "priv/templates/changelog"
          ]
        ]
      end

  ## Template System

  Uses EEx templates for flexible formatting:

  - `changelog.md.eex` - Main changelog template
  - `section.md.eex` - Section template for each commit type
  - `commit.md.eex` - Individual commit entry template

  ## Integration

  This task integrates with:
  - `mix version.bump` - Automatic changelog generation on version bump
  - `mix release.prepare` - Changelog validation before release
  - Git hooks for automatic changelog updates
  - CI/CD pipeline for release automation
  """

  use Mix.Task

  @shortdoc "Generate changelog from git commits using conventional commits"

  @switches [
    version: :string,
    output: :string,
    format: :string,
    template: :string,
    since: :string,
    until: :string,
    include_all: :boolean,
    dry_run: :boolean,
    verbose: :boolean
  ]

  @aliases [
    v: :version,
    o: :output,
    f: :format,
    t: :template,
    d: :dry_run
  ]

  @default_config [
    types: [
      feat: "🎉 Features",
      fix: "🐛 Bug Fixes",
      docs: "📚 Documentation",
      style: "💄 Styling",
      refactor: "♻️  Code Refactoring",
      perf: "⚡ Performance Improvements",
      test: "🚨 Tests",
      build: "👷 Build System",
      ci: "💚 Continuous Integration",
      chore: "🔧 Chores",
      revert: "⏪ Reverts"
    ],
    unreleased_title: "Unreleased",
    file_name: "CHANGELOG.md",
    templates_dir: "priv/templates/changelog"
  ]

  def run(args) do
    {opts, _args, _} = OptionParser.parse(args, switches: @switches, aliases: @aliases)

    config = build_config(opts)

    if opts[:verbose] do
      Mix.shell().info("📊 Changelog generation configuration:")
      Mix.shell().info("  Version: #{config.version || "unreleased"}")
      Mix.shell().info("  Output: #{config.output}")
      Mix.shell().info("  Format: #{config.format}")
      Mix.shell().info("  Since: #{config.since}")
      Mix.shell().info("  Until: #{config.until}")
    end

    Mix.shell().info("📝 Generating changelog...")

    commits = fetch_commits(config)
    grouped_commits = group_commits_by_type(commits, config)
    changelog_content = generate_changelog_content(grouped_commits, config)

    if opts[:dry_run] do
      Mix.shell().info("🔍 Dry run - changelog content:")
      Mix.shell().info(String.duplicate("=", 80))
      Mix.shell().info(changelog_content)
      Mix.shell().info(String.duplicate("=", 80))
    else
      write_changelog(changelog_content, config)
      Mix.shell().info("✅ Changelog generated: #{config.output}")
    end
  end

  defp build_config(opts) do
    project_config = Mix.Project.config()
    changelog_config = Keyword.get(project_config, :changelog, [])
    merged_config = Keyword.merge(@default_config, changelog_config)

    %{
      version: opts[:version],
      output: opts[:output] || Keyword.get(merged_config, :file_name, "CHANGELOG.md"),
      format: String.to_atom(opts[:format] || "markdown"),
      template: opts[:template],
      since: opts[:since] || get_last_version_tag(),
      until: opts[:until] || "HEAD",
      include_all: opts[:include_all] || false,
      types: Keyword.get(merged_config, :types),
      unreleased_title: Keyword.get(merged_config, :unreleased_title),
      templates_dir: Keyword.get(merged_config, :templates_dir)
    }
  end

  defp fetch_commits(config) do
    git_range =
      if config.since do
        "#{config.since}..#{config.until}"
      else
        config.until
      end

    {output, 0} =
      System.cmd("git", [
        "log",
        git_range,
        "--pretty=format:%H|%s|%an|%ad|%b",
        "--date=short"
      ])

    output
    |> String.split("\n", trim: true)
    |> Enum.map(&parse_commit/1)
    |> Enum.reject(&is_nil/1)
  end

  defp parse_commit(line) do
    case String.split(line, "|", parts: 5) do
      [hash, subject, author, date, body] ->
        case parse_conventional_commit(subject) do
          {:ok, type, scope, description, breaking} ->
            %{
              hash: hash,
              type: type,
              scope: scope,
              description: description,
              breaking: breaking,
              author: author,
              date: date,
              body: String.trim(body)
            }

          :error ->
            # Non-conventional commit
            %{
              hash: hash,
              type: :other,
              scope: nil,
              description: subject,
              breaking: false,
              author: author,
              date: date,
              body: String.trim(body)
            }
        end

      _ ->
        nil
    end
  end

  defp parse_conventional_commit(subject) do
    # Regex to parse conventional commit format
    regex = ~r/^(?<type>\w+)(?:\((?<scope>.*?)\))?(?<breaking>!)?: (?<description>.+)$/

    case Regex.named_captures(regex, subject) do
      %{"type" => type, "scope" => scope, "breaking" => breaking, "description" => description} ->
        scope = if scope == "", do: nil, else: scope
        breaking = breaking == "!"

        {:ok, String.to_atom(type), scope, description, breaking}

      _ ->
        :error
    end
  end

  defp group_commits_by_type(commits, config) do
    user_facing_types =
      if config.include_all do
        Keyword.keys(config.types)
      else
        [:feat, :fix, :perf, :revert]
      end

    commits
    |> Enum.filter(fn commit ->
      commit.type in user_facing_types or commit.breaking
    end)
    |> Enum.group_by(& &1.type)
    |> Enum.sort_by(fn {type, _commits} ->
      # Sort by type priority
      case type do
        :feat -> 1
        :fix -> 2
        :perf -> 3
        :revert -> 4
        _ -> 5
      end
    end)
  end

  defp generate_changelog_content(grouped_commits, config) do
    case config.format do
      :markdown -> generate_markdown_changelog(grouped_commits, config)
      :json -> generate_json_changelog(grouped_commits, config)
      :html -> generate_html_changelog(grouped_commits, config)
      _ -> generate_markdown_changelog(grouped_commits, config)
    end
  end

  defp generate_markdown_changelog(grouped_commits, config) do
    version_title = config.version || config.unreleased_title
    date_str = Date.utc_today() |> Date.to_string()

    header = "## #{version_title} - #{date_str}\n\n"

    sections =
      Enum.map(grouped_commits, fn {type, commits} ->
        type_title = Keyword.get(config.types, type, String.capitalize(Atom.to_string(type)))

        commit_lines =
          Enum.map(commits, fn commit ->
            scope_str = if commit.scope, do: "**#{commit.scope}**: ", else: ""
            breaking_str = if commit.breaking, do: "**BREAKING**: ", else: ""
            "- #{breaking_str}#{scope_str}#{commit.description}"
          end)

        "### #{type_title}\n\n" <> Enum.join(commit_lines, "\n") <> "\n"
      end)

    header <> Enum.join(sections, "\n")
  end

  defp generate_json_changelog(grouped_commits, config) do
    version_title = config.version || config.unreleased_title
    date_str = Date.utc_today() |> Date.to_string()

    changelog_data = %{
      version: version_title,
      date: date_str,
      sections:
        Enum.map(grouped_commits, fn {type, commits} ->
          %{
            type: type,
            title: Keyword.get(config.types, type, String.capitalize(Atom.to_string(type))),
            commits:
              Enum.map(commits, fn commit ->
                %{
                  hash: commit.hash,
                  scope: commit.scope,
                  description: commit.description,
                  breaking: commit.breaking,
                  author: commit.author,
                  date: commit.date
                }
              end)
          }
        end)
    }

    Jason.encode!(changelog_data, pretty: true)
  end

  defp generate_html_changelog(grouped_commits, config) do
    version_title = config.version || config.unreleased_title
    date_str = Date.utc_today() |> Date.to_string()

    sections_html =
      Enum.map(grouped_commits, fn {type, commits} ->
        type_title = Keyword.get(config.types, type, String.capitalize(Atom.to_string(type)))

        commits_html =
          Enum.map(commits, fn commit ->
            scope_html = if commit.scope, do: "<strong>#{commit.scope}</strong>: ", else: ""
            breaking_html = if commit.breaking, do: "<strong>BREAKING</strong>: ", else: ""
            "<li>#{breaking_html}#{scope_html}#{commit.description}</li>"
          end)

        "<h3>#{type_title}</h3>\n<ul>\n" <> Enum.join(commits_html, "\n") <> "\n</ul>"
      end)

    """
    <!DOCTYPE html>
    <html>
    <head>
        <title>Changelog - #{version_title}</title>
        <meta charset="utf-8">
        <style>
            body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; margin: 40px; }
            h2 { color: #2c3e50; border-bottom: 2px solid #3498db; padding-bottom: 10px; }
            h3 { color: #34495e; margin-top: 30px; }
            ul { padding-left: 20px; }
            li { margin-bottom: 5px; }
            strong { color: #e74c3c; }
        </style>
    </head>
    <body>
        <h2>#{version_title} - #{date_str}</h2>
        #{Enum.join(sections_html, "\n")}
    </body>
    </html>
    """
  end

  defp write_changelog(content, config) do
    # Ensure output directory exists
    output_dir = Path.dirname(config.output)
    File.mkdir_p!(output_dir)

    # Write changelog content
    File.write!(config.output, content)
  end

  defp get_last_version_tag do
    case System.cmd("git", ["describe", "--tags", "--abbrev=0"], stderr_to_stdout: true) do
      {tag, 0} -> String.trim(tag)
      _ -> nil
    end
  end
end
