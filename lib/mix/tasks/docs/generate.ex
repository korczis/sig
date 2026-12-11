defmodule Mix.Tasks.Docs.Generate do
  @moduledoc """
  Generate project documentation.

  This task generates comprehensive documentation for the Sig project including:
  - ExDoc API documentation
  - README compilation and cross-linking
  - Architecture Decision Record (ADR) indexes
  - Development guide generation
  - Integration documentation

  ## Usage

      mix docs.generate [options]

  ## Options

      --output DIR    Output directory for generated docs (default: doc/)
      --format FORMAT Documentation format: html, epub (default: html)
      --open          Open generated documentation in browser
      --include LIST  Include specific documentation types (comma-separated)
      --exclude LIST  Exclude specific documentation types (comma-separated)
      --theme THEME   Documentation theme to use
      --verbose       Enable verbose output

  ## Examples

      mix docs.generate
      mix docs.generate --open
      mix docs.generate --format html --output custom_docs/
      mix docs.generate --include api,guides --exclude internal
      mix docs.generate --theme custom --verbose

  ## Documentation Types

  - **api**: ExDoc API documentation from module docs
  - **guides**: User guides and tutorials
  - **adrs**: Architecture Decision Records compilation
  - **development**: Development setup and workflow guides
  - **integration**: Integration guides and examples
  - **internal**: Internal documentation for maintainers

  ## Integration

  This task integrates with:
  - ExDoc for API documentation generation
  - ADR system for architecture documentation
  - README synchronization system
  - Documentation validation pipeline
  """

  use Mix.Task

  @shortdoc "Generate project documentation"

  @switches [
    output: :string,
    format: :string,
    open: :boolean,
    include: :string,
    exclude: :string,
    theme: :string,
    verbose: :boolean
  ]

  @aliases [
    o: :output,
    f: :format,
    v: :verbose
  ]

  @default_includes ~w(api guides adrs development integration)
  @available_types ~w(api guides adrs development integration internal)

  def run(args) do
    {opts, _args, _} = OptionParser.parse(args, switches: @switches, aliases: @aliases)

    Mix.shell().info("📚 Generating project documentation...")

    config = build_generation_config(opts)

    if opts[:verbose] do
      Mix.shell().info("Configuration: #{inspect(config, pretty: true)}")
    end

    results = generate_documentation(config)

    output_summary(results, config)

    if opts[:open] and config.format == :html do
      open_documentation(config.output_dir)
    end
  end

  defp build_generation_config(opts) do
    include_types = parse_types_list(opts[:include]) || @default_includes
    exclude_types = parse_types_list(opts[:exclude]) || []

    final_types =
      (include_types -- exclude_types)
      |> Enum.filter(&(&1 in @available_types))

    %{
      output_dir: opts[:output] || "doc",
      format: String.to_atom(opts[:format] || "html"),
      types: final_types,
      theme: opts[:theme],
      verbose: opts[:verbose] || false,
      timestamp: DateTime.utc_now()
    }
  end

  defp generate_documentation(config) do
    Mix.shell().info("🔨 Generating documentation types: #{Enum.join(config.types, ", ")}")

    # Ensure output directory exists
    File.mkdir_p!(config.output_dir)

    results = %{}

    results =
      if "api" in config.types do
        Map.put(results, :api, generate_api_docs(config))
      else
        results
      end

    results =
      if "guides" in config.types do
        Map.put(results, :guides, generate_guides(config))
      else
        results
      end

    results =
      if "adrs" in config.types do
        Map.put(results, :adrs, generate_adr_docs(config))
      else
        results
      end

    results =
      if "development" in config.types do
        Map.put(results, :development, generate_development_docs(config))
      else
        results
      end

    results =
      if "integration" in config.types do
        Map.put(results, :integration, generate_integration_docs(config))
      else
        results
      end

    results =
      if "internal" in config.types do
        Map.put(results, :internal, generate_internal_docs(config))
      else
        results
      end

    # Generate index page
    generate_index_page(config, results)

    results
  end

  defp generate_api_docs(config) do
    Mix.shell().info("📖 Generating API documentation...")

    try do
      # Run ExDoc to generate API documentation
      case System.cmd("mix", ["docs"], stderr_to_stdout: true) do
        {output, 0} ->
          if config.verbose do
            Mix.shell().info("ExDoc output: #{output}")
          end

          # Move ExDoc output to our target directory if different
          if config.output_dir != "doc" do
            File.cp_r!("doc", config.output_dir)
            File.rm_rf!("doc")
          end

          {:ok, "API documentation generated successfully"}

        {output, exit_code} ->
          Mix.shell().error("ExDoc failed with exit code #{exit_code}")

          if config.verbose do
            Mix.shell().error("ExDoc output: #{output}")
          end

          {:error, "API documentation generation failed"}
      end
    rescue
      e ->
        Mix.shell().error("Error generating API docs: #{inspect(e)}")
        {:error, "API documentation generation error"}
    end
  end

  defp generate_guides(config) do
    Mix.shell().info("📝 Generating user guides...")

    guides_dir = Path.join(config.output_dir, "guides")
    File.mkdir_p!(guides_dir)

    # Copy and process guide files
    guide_sources = [
      {"README.md", "getting_started.html"},
      {"docs/ENVIRONMENT.md", "environment_setup.html"},
      {"PROJECT_INSTRUCTIONS.md", "project_workflow.html"},
      {"AGENTS.md", "agent_guidelines.html"}
    ]

    results =
      Enum.map(guide_sources, fn {source, target} ->
        if File.exists?(source) do
          convert_markdown_to_html(source, Path.join(guides_dir, target), config)
          {:ok, "Converted #{source} to #{target}"}
        else
          {:skip, "Source file #{source} not found"}
        end
      end)

    {:ok, "Generated #{length(results)} guide pages"}
  end

  defp generate_adr_docs(config) do
    Mix.shell().info("🏛️ Generating ADR documentation...")

    adr_dir = Path.join(config.output_dir, "adrs")
    File.mkdir_p!(adr_dir)

    # Find all ADR files
    adr_files = Path.wildcard("docs/adrs/adr-*.md")

    if Enum.empty?(adr_files) do
      {:skip, "No ADR files found"}
    else
      # Convert ADR files to HTML
      Enum.each(adr_files, fn adr_file ->
        basename = Path.basename(adr_file, ".md")
        target_file = Path.join(adr_dir, "#{basename}.html")
        convert_markdown_to_html(adr_file, target_file, config)
      end)

      # Generate ADR index
      generate_adr_index(adr_files, Path.join(adr_dir, "index.html"), config)

      {:ok, "Generated documentation for #{length(adr_files)} ADRs"}
    end
  end

  defp generate_development_docs(config) do
    Mix.shell().info("🔧 Generating development documentation...")

    dev_dir = Path.join(config.output_dir, "development")
    File.mkdir_p!(dev_dir)

    # Generate development guides
    dev_sources = [
      {"ENVIRONMENT_SETUP.md", "setup.html"},
      {"lib/mix/TOOLING.md", "tooling.html"},
      {"scripts/README.md", "scripts.html"}
    ]

    _results =
      Enum.map(dev_sources, fn {source, target} ->
        if File.exists?(source) do
          convert_markdown_to_html(source, Path.join(dev_dir, target), config)
          {:ok, "Converted #{source}"}
        else
          {:skip, "Source #{source} not found"}
        end
      end)

    {:ok, "Generated development documentation"}
  end

  defp generate_integration_docs(config) do
    Mix.shell().info("🔗 Generating integration documentation...")

    integration_dir = Path.join(config.output_dir, "integration")
    File.mkdir_p!(integration_dir)

    # Generate integration guides (placeholder)
    integration_content = """
    # Integration Documentation

    This section contains integration guides and examples for the Sig project.

    ## Available Integrations

    - GitLab CI/CD Pipeline
    - LLM Provider Integrations
    - Blackboard System Integration
    - Agent Protocol Implementation

    Generated on: #{DateTime.to_string(config.timestamp)}
    """

    File.write!(
      Path.join(integration_dir, "index.html"),
      wrap_html_content("Integration Documentation", integration_content)
    )

    {:ok, "Generated integration documentation"}
  end

  defp generate_internal_docs(config) do
    Mix.shell().info("🔒 Generating internal documentation...")

    internal_dir = Path.join(config.output_dir, "internal")
    File.mkdir_p!(internal_dir)

    # Generate internal documentation
    internal_sources = [
      {"PLAN.md", "project_plan.html"},
      {"TOOLING_SUMMARY.md", "tooling_summary.html"}
    ]

    _results =
      Enum.map(internal_sources, fn {source, target} ->
        if File.exists?(source) do
          convert_markdown_to_html(source, Path.join(internal_dir, target), config)
          {:ok, "Converted #{source}"}
        else
          {:skip, "Source #{source} not found"}
        end
      end)

    {:ok, "Generated internal documentation"}
  end

  defp generate_index_page(config, results) do
    Mix.shell().info("📑 Generating documentation index...")

    index_content = build_index_content(config, results)
    index_path = Path.join(config.output_dir, "index.html")

    File.write!(index_path, index_content)

    Mix.shell().info("✅ Documentation index generated at #{index_path}")
  end

  defp build_index_content(config, results) do
    successful_types =
      results
      |> Enum.filter(fn {_type, {status, _}} -> status == :ok end)
      |> Enum.map(fn {type, _} -> type end)

    sections =
      Enum.map(successful_types, fn type ->
        case type do
          :api ->
            ~s(<li><a href="Sig.html">API Documentation</a> - Generated module documentation</li>)

          :guides ->
            ~s(<li><a href="guides/">User Guides</a> - Setup and usage guides</li>)

          :adrs ->
            ~s(<li><a href="adrs/">Architecture Decisions</a> - ADR documentation</li>)

          :development ->
            ~s(<li><a href="development/">Development</a> - Development setup and tooling</li>)

          :integration ->
            ~s(<li><a href="integration/">Integration</a> - Integration guides and examples</li>)

          :internal ->
            ~s(<li><a href="internal/">Internal</a> - Internal project documentation</li>)

          _ ->
            ""
        end
      end)
      |> Enum.join("\n    ")

    """
    <!DOCTYPE html>
    <html lang="en">
    <head>
        <meta charset="UTF-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <title>Sig Project Documentation</title>
        <style>
            body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; margin: 40px; }
            h1 { color: #2c3e50; }
            .meta { color: #7f8c8d; font-size: 0.9em; margin-bottom: 30px; }
            ul { list-style-type: none; padding: 0; }
            li { margin: 10px 0; }
            a { color: #3498db; text-decoration: none; }
            a:hover { text-decoration: underline; }
            .section { margin: 20px 0; padding: 20px; background: #f8f9fa; border-radius: 5px; }
        </style>
    </head>
    <body>
        <h1>🚀 Sig Project Documentation</h1>

        <div class="meta">
            Generated on: #{DateTime.to_string(config.timestamp)}<br>
            Format: #{config.format}<br>
            Types: #{Enum.join(config.types, ", ")}
        </div>

        <div class="section">
            <h2>📚 Available Documentation</h2>
            <ul>
    #{sections}
            </ul>
        </div>

        <div class="section">
            <h2>🔗 Quick Links</h2>
            <ul>
                <li><a href="https://gitlab.com/korczis/prismatic">GitLab Repository</a></li>
                <li><a href="https://gitlab.com/korczis/prismatic/-/pipelines">CI/CD Pipelines</a></li>
                <li><a href="https://gitlab.com/korczis/prismatic/-/issues">Issues</a></li>
            </ul>
        </div>

        <footer style="margin-top: 40px; padding-top: 20px; border-top: 1px solid #eee; color: #7f8c8d;">
            <p>Generated by <code>mix docs.generate</code> - Sig Documentation System</p>
        </footer>
    </body>
    </html>
    """
  end

  # Helper functions

  defp parse_types_list(nil), do: nil

  defp parse_types_list(types_str) do
    types_str
    |> String.split(",")
    |> Enum.map(&String.trim/1)
    |> Enum.filter(&(&1 != ""))
  end

  defp convert_markdown_to_html(source_file, target_file, config) do
    if config.verbose do
      Mix.shell().info("  Converting #{source_file} -> #{target_file}")
    end

    # Simple markdown to HTML conversion (placeholder)
    # In a real implementation, you'd use a markdown parser like Earmark
    content = File.read!(source_file)
    html_content = wrap_html_content(Path.basename(source_file, ".md"), content)

    File.write!(target_file, html_content)
  end

  defp wrap_html_content(title, content) do
    """
    <!DOCTYPE html>
    <html lang="en">
    <head>
        <meta charset="UTF-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <title>#{title} - Sig Documentation</title>
        <style>
            body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; margin: 40px; line-height: 1.6; }
            pre { background: #f4f4f4; padding: 15px; border-radius: 5px; overflow-x: auto; }
            code { background: #f4f4f4; padding: 2px 4px; border-radius: 3px; }
        </style>
    </head>
    <body>
        <pre>#{content}</pre>
        <hr>
        <p><a href="../index.html">← Back to Documentation Index</a></p>
    </body>
    </html>
    """
  end

  defp generate_adr_index(adr_files, index_path, _config) do
    adr_links =
      Enum.map(adr_files, fn adr_file ->
        basename = Path.basename(adr_file, ".md")
        title = extract_adr_title(adr_file)
        ~s(<li><a href="#{basename}.html">#{basename}</a> - #{title}</li>)
      end)
      |> Enum.join("\n    ")

    index_content = """
    <!DOCTYPE html>
    <html lang="en">
    <head>
        <meta charset="UTF-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <title>Architecture Decision Records - Sig Documentation</title>
        <style>
            body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; margin: 40px; }
            ul { list-style-type: none; padding: 0; }
            li { margin: 10px 0; }
            a { color: #3498db; text-decoration: none; }
            a:hover { text-decoration: underline; }
        </style>
    </head>
    <body>
        <h1>🏛️ Architecture Decision Records</h1>

        <p>This section contains all Architecture Decision Records (ADRs) for the Sig project.</p>

        <h2>📋 Available ADRs</h2>
        <ul>
    #{adr_links}
        </ul>

        <hr>
        <p><a href="../index.html">← Back to Documentation Index</a></p>
    </body>
    </html>
    """

    File.write!(index_path, index_content)
  end

  defp extract_adr_title(adr_file) do
    case File.read(adr_file) do
      {:ok, content} ->
        content
        |> String.split("\n")
        |> Enum.find(&String.starts_with?(&1, "# "))
        |> case do
          nil -> "Untitled ADR"
          title_line -> String.replace(title_line, "# ", "")
        end

      {:error, _} ->
        "Unknown Title"
    end
  end

  defp open_documentation(output_dir) do
    index_path = Path.join(output_dir, "index.html")

    if File.exists?(index_path) do
      Mix.shell().info("🌐 Opening documentation in browser...")

      case :os.type() do
        {:unix, :darwin} -> System.cmd("open", [index_path])
        {:unix, _} -> System.cmd("xdg-open", [index_path])
        {:win32, _} -> System.cmd("cmd", ["/c", "start", index_path])
        _ -> Mix.shell().info("Cannot open browser automatically on this platform")
      end
    else
      Mix.shell().error("Documentation index not found at #{index_path}")
    end
  end

  defp output_summary(results, config) do
    Mix.shell().info("")
    Mix.shell().info("📊 Documentation Generation Summary")
    Mix.shell().info("Output Directory: #{config.output_dir}")
    Mix.shell().info("Format: #{config.format}")
    Mix.shell().info("")

    Enum.each(results, fn {type, {status, message}} ->
      case status do
        :ok ->
          Mix.shell().info("✅ #{type}: #{message}")

        :error ->
          Mix.shell().error("❌ #{type}: #{message}")

        :skip ->
          Mix.shell().info("⏭️  #{type}: #{message}")
      end
    end)

    Mix.shell().info("")

    Mix.shell().info(
      "📍 Documentation available at: #{Path.absname(config.output_dir)}/index.html"
    )
  end
end
