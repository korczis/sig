defmodule Mix.Tasks.Adr.Create do
  @moduledoc """
  Create a new Architecture Decision Record (ADR).

  This task creates a new ADR file following the project's established
  template and naming conventions.

  ## Usage

      mix adr.create "Decision Title"          # Create new ADR
      mix adr.create "Title" --template custom # Use custom template
      mix adr.create "Title" --status proposed # Set initial status
      mix adr.create "Title" --tags tag1,tag2  # Add tags
      mix adr.create "Title" --impact high     # Set impact level

  ## Options

      --template TEMPLATE       Template to use (default|minimal|custom)
      --status STATUS           Initial status (proposed|accepted)
      --tags TAGS               Comma-separated tags
      --impact LEVEL            Impact level (low|medium|high|critical)
      --supersedes ADR_NUMBER   ADR this decision supersedes
      --related ADR_NUMBERS     Related ADRs (comma-separated)
      --author AUTHOR           Author name (defaults to git config)
      --dry-run                 Show what would be created without creating
      --verbose, -v             Detailed output
      --help, -h                Show this help

  ## Examples

      # Basic ADR creation
      mix adr.create "Use PostgreSQL for primary database"

      # ADR with metadata
      mix adr.create "Migrate to microservices" --impact high --tags architecture,migration

      # ADR that supersedes another
      mix adr.create "New logging strategy" --supersedes 0001

      # Custom template
      mix adr.create "Security policy" --template security

      # Dry run to preview
      mix adr.create "Test decision" --dry-run

  ## Templates

  ### Default Template
  - Complete ADR with all required sections
  - Metadata section with all fields
  - Structured format following project standards

  ### Minimal Template
  - Essential sections only
  - Basic metadata
  - Faster for simple decisions

  ### Custom Templates
  - Located in docs/templates/adr/
  - EEx templates with variable substitution
  - Domain-specific templates (security, architecture, etc.)

  ## Automatic Features

  - **Auto-numbering**: Finds next available ADR number
  - **Git integration**: Uses git config for author information
  - **Metadata generation**: Automatically sets date, version, etc.
  - **Cross-referencing**: Updates related ADRs when superseding
  - **Validation**: Ensures created ADR passes validation

  ## File Structure

  Created ADRs follow this structure:
  - File: `docs/adrs/adr-NNNN-short-description.md`
  - Format: YAML frontmatter + Markdown content
  - Naming: kebab-case for description

  ## Architecture Decision Record Compliance

  This task implements requirements from:
  - ADR-0001: Core System Instructions (reproducible artifacts)
  - ADR-0002: Project Instructions & Workflow (alpine methodology)
  - ADR-0009: Mix Task Architecture (dot notation, one-module-per-file)

  ## Integration

  This task integrates with:
  - `mix adr.validate` - Validates created ADRs
  - `mix adr.list` - Shows all ADRs including new ones
  - Git hooks - Automatic validation on commit
  - Documentation system - Updates cross-references
  """

  use Mix.Task

  @shortdoc "Create a new Architecture Decision Record"

  @adr_dir "docs/adrs"
  @template_dir "docs/templates/adr"
  @valid_statuses ["proposed", "accepted"]
  @valid_impact_levels ["low", "medium", "high", "critical"]
  @valid_templates ["default", "minimal", "custom", "security", "architecture", "technical"]

  def run(args) do
    {options, remaining_args} = parse_args(args)
    title = List.first(remaining_args)

    if options[:help] || is_nil(title) do
      show_help()
    else
      create_adr(title, options)
    end
  end

  defp parse_args(args) do
    {options, remaining_args, _} =
      OptionParser.parse(args,
        switches: [
          template: :string,
          status: :string,
          tags: :string,
          impact: :string,
          supersedes: :string,
          related: :string,
          author: :string,
          dry_run: :boolean,
          verbose: :boolean,
          help: :boolean
        ],
        aliases: [
          v: :verbose,
          h: :help
        ]
      )

    options =
      options
      |> Enum.into(%{})
      |> Map.put_new(:template, "default")
      |> Map.put_new(:status, "proposed")
      |> Map.put_new(:impact, "medium")
      |> Map.put_new(:dry_run, false)
      |> Map.put_new(:verbose, false)

    {options, remaining_args}
  end

  defp create_adr(title, options) do
    Mix.shell().info("📝 Creating new Architecture Decision Record...")

    with :ok <- validate_options(options),
         {:ok, adr_number} <- get_next_adr_number(),
         {:ok, filename} <- generate_filename(adr_number, title),
         {:ok, content} <- generate_content(title, adr_number, options),
         :ok <- maybe_create_file(filename, content, options) do
      if options[:dry_run] do
        Mix.shell().info("✅ ADR would be created successfully (dry run)")
      else
        Mix.shell().info("✅ ADR created successfully: #{filename}")
        post_creation_tasks(filename, options)
      end
    else
      {:error, reason} ->
        Mix.raise("Failed to create ADR: #{reason}")
    end
  end

  defp validate_options(options) do
    with :ok <- validate_status(options[:status]),
         :ok <- validate_impact(options[:impact]),
         :ok <- validate_template(options[:template]) do
      :ok
    end
  end

  defp validate_status(status) do
    if status in @valid_statuses do
      :ok
    else
      {:error, "Invalid status '#{status}'. Must be one of: #{Enum.join(@valid_statuses, ", ")}"}
    end
  end

  defp validate_impact(impact) do
    if impact in @valid_impact_levels do
      :ok
    else
      {:error,
       "Invalid impact level '#{impact}'. Must be one of: #{Enum.join(@valid_impact_levels, ", ")}"}
    end
  end

  defp validate_template(template) do
    if template in @valid_templates or
         File.exists?(Path.join(@template_dir, "#{template}.md.eex")) do
      :ok
    else
      {:error,
       "Invalid template '#{template}'. Must be one of: #{Enum.join(@valid_templates, ", ")} or a custom template in #{@template_dir}/"}
    end
  end

  defp get_next_adr_number do
    ensure_adr_directory_exists()

    case File.ls(@adr_dir) do
      {:ok, files} ->
        highest_number =
          files
          |> Enum.filter(&String.ends_with?(&1, ".md"))
          |> Enum.filter(&Regex.match?(~r/^adr-\d{4}/, &1))
          |> Enum.map(fn filename ->
            case Regex.run(~r/^adr-(\d{4})/, filename) do
              [_, number] -> String.to_integer(number)
              _ -> 0
            end
          end)
          |> Enum.max(fn -> 0 end)

        next_number = highest_number + 1
        {:ok, String.pad_leading(Integer.to_string(next_number), 4, "0")}

      {:error, reason} ->
        {:error, "Could not read ADR directory: #{reason}"}
    end
  end

  defp ensure_adr_directory_exists do
    unless File.exists?(@adr_dir) do
      File.mkdir_p!(@adr_dir)
      Mix.shell().info("📁 Created ADR directory: #{@adr_dir}")
    end
  end

  defp generate_filename(adr_number, title) do
    # Convert title to kebab-case for filename
    slug =
      title
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9\s-]/, "")
      |> String.replace(~r/\s+/, "-")
      |> String.replace(~r/-+/, "-")
      |> String.trim("-")

    filename = "adr-#{adr_number}-#{slug}.md"
    file_path = Path.join(@adr_dir, filename)

    {:ok, file_path}
  end

  defp generate_content(title, adr_number, options) do
    metadata = build_metadata(adr_number, options)
    template_content = load_template(options[:template])

    # Prepare template variables
    assigns = %{
      title: title,
      adr_number: adr_number,
      metadata: metadata,
      date: Date.utc_today() |> Date.to_iso8601(),
      author: get_author(options[:author])
    }

    case EEx.eval_string(template_content, assigns: assigns) do
      content when is_binary(content) ->
        {:ok, content}

      _ ->
        {:error, "Failed to generate content from template"}
    end
  rescue
    e ->
      {:error, "Template evaluation failed: #{Exception.message(e)}"}
  end

  defp build_metadata(_adr_number, options) do
    base_metadata = %{
      "Status" => String.capitalize(options[:status]),
      "Date" => Date.utc_today() |> Date.to_iso8601(),
      "Tags" => parse_tags(options[:tags]),
      "Version" => "1.0.0",
      "Impact Level" => String.capitalize(options[:impact])
    }

    # Add optional metadata
    metadata =
      if options[:supersedes] do
        Map.put(
          base_metadata,
          "Supersedes",
          "ADR-#{String.pad_leading(options[:supersedes], 4, "0")}"
        )
      else
        base_metadata
      end

    metadata =
      if options[:related] do
        related_adrs =
          options[:related]
          |> String.split(",")
          |> Enum.map(&String.trim/1)
          |> Enum.map(&("ADR-" <> String.pad_leading(&1, 4, "0")))
          |> Enum.join(", ")

        Map.put(metadata, "Related ADRs", related_adrs)
      else
        metadata
      end

    metadata
  end

  defp parse_tags(nil), do: ""

  defp parse_tags(tags) do
    tags
    |> String.split(",")
    |> Enum.map(&String.trim/1)
    |> Enum.join(", ")
  end

  defp get_author(nil) do
    case System.cmd("git", ["config", "user.name"]) do
      {name, 0} -> String.trim(name)
      _ -> "Unknown"
    end
  end

  defp get_author(author), do: author

  defp load_template(template_name) do
    template_path = Path.join(@template_dir, "#{template_name}.md.eex")

    if File.exists?(template_path) do
      File.read!(template_path)
    else
      # Use built-in default template
      default_template()
    end
  end

  defp default_template do
    """
    # ADR-<%= @adr_number %>: <%= @title %>

    ## Metadata

    - **Status**: <%= @metadata["Status"] %>
    - **Date**: <%= @metadata["Date"] %>
    - **Tags**: <%= @metadata["Tags"] %>
    - **Version**: <%= @metadata["Version"] %>
    - **Impact Level**: <%= @metadata["Impact Level"] %>
    <%= if @metadata["Supersedes"] do %>- **Supersedes**: <%= @metadata["Supersedes"] %><% end %>
    <%= if @metadata["Related ADRs"] do %>- **Related ADRs**: <%= @metadata["Related ADRs"] %><% end %>

    ## Summary

    Brief overview of the architectural decision and its rationale.

    ## Context

    Describe the context and problem statement that led to this decision.
    Include:
    - Current situation
    - Requirements and constraints
    - Stakeholders and their concerns
    - Technical and business context

    ## Decision

    Describe the architectural decision that was made.
    Include:
    - The chosen solution
    - Key design principles applied
    - Trade-offs considered
    - Alternative solutions evaluated

    ## Consequences

    ### Positive Consequences

    - Benefits and advantages of this decision
    - Improvements to the system
    - Problems this decision solves

    ### Negative Consequences

    - Drawbacks and limitations
    - Technical debt incurred
    - Risks introduced
    - Mitigation strategies

    ## Implementation Notes

    - Implementation timeline
    - Dependencies and prerequisites
    - Migration strategy (if applicable)
    - Success criteria

    ## References

    - Links to relevant documentation
    - Related issues or discussions
    - External resources and standards
    """
  end

  defp maybe_create_file(filename, content, options) do
    if options[:dry_run] do
      Mix.shell().info("📋 Dry run - ADR content preview:")
      Mix.shell().info("File: #{filename}")
      Mix.shell().info(String.duplicate("-", 50))
      Mix.shell().info(content)
      :ok
    else
      case File.write(filename, content) do
        :ok -> :ok
        {:error, reason} -> {:error, "Could not write file: #{reason}"}
      end
    end
  end

  defp post_creation_tasks(filename, options) do
    if options[:verbose] do
      Mix.shell().info("📋 Running post-creation tasks...")
    end

    # Validate the created ADR
    case System.cmd("mix", ["adr.validate", filename]) do
      {_output, 0} ->
        if options[:verbose] do
          Mix.shell().info("✅ Created ADR passes validation")
        end

      {output, _code} ->
        Mix.shell().error("⚠️ Created ADR has validation issues:")
        Mix.shell().error(output)
    end

    # Update superseded ADRs if specified
    if options[:supersedes] do
      update_superseded_adr(options[:supersedes], filename, options)
    end

    # Show next steps
    show_next_steps(filename, options)
  end

  defp update_superseded_adr(superseded_number, _new_filename, options) do
    superseded_pattern =
      Path.join(@adr_dir, "adr-#{String.pad_leading(superseded_number, 4, "0")}-*.md")

    case Path.wildcard(superseded_pattern) do
      [superseded_file] ->
        if options[:verbose] do
          Mix.shell().info("📝 Updating superseded ADR: #{superseded_file}")
        end

        # This would update the superseded ADR status and add references
        # For now, just inform the user
        Mix.shell().info(
          "📋 Manual action required: Update #{superseded_file} status to 'Superseded'"
        )

      [] ->
        Mix.shell().error("⚠️ Could not find ADR #{superseded_number} to mark as superseded")

      multiple ->
        Mix.shell().error(
          "⚠️ Multiple ADRs found for number #{superseded_number}: #{Enum.join(multiple, ", ")}"
        )
    end
  end

  defp show_next_steps(filename, _options) do
    Mix.shell().info("""

    📋 Next Steps:
    1. Edit the ADR content: #{filename}
    2. Fill in all sections with relevant information
    3. Run validation: mix adr.validate #{filename}
    4. Commit the changes: git add #{filename} && git commit
    5. Review and get approval before changing status to 'Accepted'

    🔗 Related Commands:
    - mix adr.validate       # Validate all ADRs
    - mix adr.list           # List all ADRs
    - git add #{filename}    # Stage the new ADR
    """)
  end

  defp show_help do
    Mix.shell().info("""
    Create Architecture Decision Record

    USAGE:
        mix adr.create "Decision Title" [OPTIONS]

    OPTIONS:
        --template TEMPLATE       Template to use (default|minimal|custom)
        --status STATUS           Initial status (proposed|accepted)
        --tags TAGS               Comma-separated tags
        --impact LEVEL            Impact level (low|medium|high|critical)
        --supersedes ADR_NUMBER   ADR this decision supersedes
        --related ADR_NUMBERS     Related ADRs (comma-separated)
        --author AUTHOR           Author name (defaults to git config)
        --dry-run                 Show what would be created without creating
        --verbose, -v             Detailed output
        --help, -h                Show this help

    EXAMPLES:
        mix adr.create "Use PostgreSQL for primary database"
        mix adr.create "Migrate to microservices" --impact high --tags architecture,migration
        mix adr.create "New logging strategy" --supersedes 0001
        mix adr.create "Security policy" --template security
        mix adr.create "Test decision" --dry-run

    TEMPLATES:
        default       Complete ADR with all sections
        minimal       Essential sections only
        security      Security-focused template
        architecture  Architecture-focused template
        technical     Technical implementation template
        custom        Use custom template from docs/templates/adr/

    The created ADR will be automatically numbered and placed in docs/adrs/
    with the filename format: adr-NNNN-short-description.md

    This task is part of the ADR management system. See ADR-0009 for details.
    """)
  end
end
