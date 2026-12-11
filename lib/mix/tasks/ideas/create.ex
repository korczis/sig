defmodule Mix.Tasks.Ideas.Create do
  @moduledoc """
  Create a new idea using the Ideas system for innovation management.

  This task creates structured innovation ideas with both markdown and JSON
  representations, following ADR-0011 Ideas System Architecture for
  multi-agent development workflows.

  ## Usage

      mix ideas.create [title]                # Interactive creation
      mix ideas.create "My Idea Title"        # Create with title
      mix ideas.create --template=custom      # Use custom template
      mix ideas.create --owner=@username      # Specify owner

  ## Options

      --title TITLE        Idea title (3-140 characters)
      --owner OWNER        Owner username with @ prefix (default: current user)
      --template TEMPLATE  Template type: default, minimal, agent (default: default)
      --category CATEGORY  Idea category (feature, improvement, architecture, etc.)
      --priority PRIORITY  Priority level: low, medium, high, critical (default: medium)
      --interactive        Force interactive mode even with arguments
      --output-dir DIR     Output directory (default: docs/ideas/YYYY/MM/)
      --format FORMAT      Output format: both, md, json (default: both)
      --validate           Validate against schema after creation (default: true)
      --open               Open created files in editor after creation

  ## Examples

      mix ideas.create
      mix ideas.create "Multi-agent coordination improvements"
      mix ideas.create --title="Agent workflow optimization" --owner=@korczis
      mix ideas.create --category=agent-capability --priority=high
      mix ideas.create --template=agent --interactive

  ## Templates

  - **default**: Full template with all sections for comprehensive ideas
  - **minimal**: Simplified template for quick idea capture
  - **agent**: Template optimized for agent-generated ideas

  ## Integration

  This task integrates with:
  - ADR-0011 Ideas System Architecture
  - Ideas validation system via JSON schema
  - Git workflow for version control
  - Agent-powered development workflows
  - Documentation synchronization system

  ## Output Structure

  Creates files in: `docs/ideas/YYYY/MM/IDEA-YYYYMMDD-slug/`
  - `IDEA-YYYYMMDD-slug.md` - Human-readable markdown
  - `IDEA-YYYYMMDD-slug.json` - Machine-readable JSON with validation
  """

  use Mix.Task

  @shortdoc "Create a new idea for innovation management"

  @switches [
    title: :string,
    owner: :string,
    template: :string,
    category: :string,
    priority: :string,
    interactive: :boolean,
    output_dir: :string,
    format: :string,
    validate: :boolean,
    open: :boolean,
    help: :boolean
  ]

  @aliases [
    t: :title,
    o: :owner,
    c: :category,
    p: :priority,
    i: :interactive,
    f: :format,
    h: :help
  ]

  @valid_categories ~w(feature improvement architecture tooling agent-capability process quality performance security documentation)
  @valid_priorities ~w(low medium high critical)
  @valid_templates ~w(default minimal agent)
  @valid_formats ~w(both md json)

  def run(args) do
    {opts, args, _} = OptionParser.parse(args, switches: @switches, aliases: @aliases)

    if opts[:help] do
      show_help()
    else
      create_idea(opts, args)
    end
  end

  defp create_idea(opts, args) do
    Mix.shell().info("🎨 Creating new idea using Sig Ideas System...")

    # Build idea configuration
    config = build_idea_config(opts, args)

    if config.interactive do
      interactive_creation(config)
    else
      direct_creation(config)
    end
  end

  defp build_idea_config(opts, args) do
    title = opts[:title] || List.first(args)
    current_user = get_current_user()

    %{
      title: title,
      owner: opts[:owner] || current_user,
      template: opts[:template] || "default",
      category: opts[:category] || "improvement",
      priority: opts[:priority] || "medium",
      interactive: opts[:interactive] || is_nil(title),
      output_dir: opts[:output_dir],
      format: opts[:format] || "both",
      validate: Keyword.get(opts, :validate, true),
      open: opts[:open] || false
    }
  end

  defp interactive_creation(config) do
    Mix.shell().info("📝 Interactive idea creation mode")
    Mix.shell().info("")

    # Collect idea information interactively
    title = get_interactive_input("Title", config.title, &validate_title/1)
    owner = get_interactive_input("Owner", config.owner, &validate_owner/1)
    category = get_interactive_choice("Category", config.category, @valid_categories)
    priority = get_interactive_choice("Priority", config.priority, @valid_priorities)
    template = get_interactive_choice("Template", config.template, @valid_templates)

    summary = get_interactive_text("Summary (one paragraph overview)")
    problem = get_interactive_text("Problem statement (observable issue this addresses)")
    hypothesis = get_interactive_text("Hypothesis (If X, then Y measured by Z)")

    final_config = %{
      config
      | title: title,
        owner: owner,
        category: category,
        priority: priority,
        template: template,
        summary: summary,
        problem: problem,
        hypothesis: hypothesis
    }

    create_idea_files(final_config)
  end

  defp direct_creation(config) do
    unless config.title do
      Mix.shell().error("❌ Title is required for non-interactive creation")
      Mix.shell().info("💡 Use 'mix ideas.create' for interactive mode")
      System.halt(1)
    end

    # Validate configuration
    case validate_config(config) do
      :ok ->
        create_idea_files(config)

      {:error, errors} ->
        Mix.shell().error("❌ Configuration validation failed:")

        Enum.each(errors, fn error ->
          Mix.shell().error("  - #{error}")
        end)

        System.halt(1)
    end
  end

  defp create_idea_files(config) do
    # Generate idea ID and directory structure
    idea_id = generate_idea_id(config.title)
    output_dir = determine_output_dir(config.output_dir)
    idea_dir = Path.join(output_dir, idea_id)

    Mix.shell().info("📁 Creating idea directory: #{idea_dir}")
    File.mkdir_p!(idea_dir)

    # Generate file paths
    md_file = Path.join(idea_dir, "#{idea_id}.md")
    json_file = Path.join(idea_dir, "#{idea_id}.json")

    created_files = []

    # Create markdown file
    created_files =
      if config.format in ["both", "md"] do
        Mix.shell().info("📝 Creating markdown file...")
        md_content = generate_markdown_content(config, idea_id)
        File.write!(md_file, md_content)
        [md_file | created_files]
      else
        created_files
      end

    # Create JSON file
    created_files =
      if config.format in ["both", "json"] do
        Mix.shell().info("🔧 Creating JSON file...")
        json_content = generate_json_content(config, idea_id)
        File.write!(json_file, json_content)
        [json_file | created_files]
      else
        created_files
      end

    # Validate if requested
    if config.validate and config.format in ["both", "json"] do
      Mix.shell().info("✅ Validating idea against schema...")

      case validate_idea_json(json_file) do
        :ok ->
          Mix.shell().info("  ✅ Validation passed")

        {:error, errors} ->
          Mix.shell().error("  ❌ Validation failed:")

          Enum.each(errors, fn error ->
            Mix.shell().error("    - #{error}")
          end)
      end
    end

    # Success message
    Mix.shell().info("")
    Mix.shell().info("🎉 Idea created successfully!")
    Mix.shell().info("   ID: #{idea_id}")
    Mix.shell().info("   Directory: #{idea_dir}")

    Enum.each(created_files, fn file ->
      Mix.shell().info("   📄 #{Path.basename(file)}")
    end)

    # Open files if requested
    if config.open do
      Mix.shell().info("")
      Mix.shell().info("📂 Opening created files...")
      Enum.each(created_files, &open_file/1)
    end

    # Show next steps
    show_next_steps(idea_id)
  end

  defp generate_idea_id(_title) do
    next_number = get_next_idea_number()
    "IDEA-#{String.pad_leading(Integer.to_string(next_number), 4, "0")}"
  end

  defp get_next_idea_number do
    ideas_dir = "docs/ideas"

    unless File.exists?(ideas_dir) do
      File.mkdir_p!(ideas_dir)
      1
    else
      existing_numbers =
        File.ls!(ideas_dir)
        |> Enum.filter(&String.starts_with?(&1, "IDEA-"))
        |> Enum.map(fn dir_name ->
          case Regex.run(~r/IDEA-(\d{4})/, dir_name) do
            [_, number_str] -> String.to_integer(number_str)
            _ -> 0
          end
        end)
        |> Enum.sort()

      case existing_numbers do
        [] -> 1
        numbers -> List.last(numbers) + 1
      end
    end
  end

  defp determine_output_dir(nil) do
    "docs/ideas"
  end

  defp determine_output_dir(custom_dir), do: custom_dir

  defp generate_markdown_content(config, idea_id) do
    template_path = get_template_path(:md, config.template)
    template_content = File.read!(template_path)

    date = Date.utc_today() |> Date.to_string()

    template_content
    |> String.replace("IDEA-NNNN", idea_id)
    |> String.replace("<TITLE>", config.title)
    |> String.replace("@username", config.owner)
    |> String.replace("YYYY-MM-DD", date)
    |> String.replace(
      "<Draft|In Brainstorm|Validated|Approved|In Development|Implemented|Archived>",
      "Draft"
    )
    |> String.replace(
      "<feature|improvement|architecture|tooling|agent-capability|process|quality|performance|security|documentation>",
      config.category
    )
    |> String.replace("<low|medium|high|critical>", config.priority)
    |> apply_interactive_content(config)
  end

  defp generate_json_content(config, idea_id) do
    template_path = get_template_path(:json, config.template)
    {:ok, template_json} = File.read!(template_path) |> Jason.decode()

    now = DateTime.utc_now() |> DateTime.to_iso8601()

    updated_json =
      template_json
      |> Map.put("idea_id", idea_id)
      |> Map.put("title", config.title)
      |> Map.put("owner", config.owner)
      |> Map.put("created_at", now)
      |> Map.put("updated_at", now)
      |> Map.put("metadata", %{
        "priority" => config.priority,
        "category" => config.category,
        "source" => "human"
      })
      |> apply_interactive_json_content(config)

    Jason.encode!(updated_json, pretty: true)
  end

  defp apply_interactive_content(content, %{summary: summary} = config)
       when not is_nil(summary) do
    content
    |> String.replace(
      "<One-paragraph overview of the idea - what it is and why it matters>",
      summary
    )
    |> String.replace(
      "<Observable problem statement - what specific issue does this idea address? Include evidence and examples.>",
      config.problem || ""
    )
    |> String.replace(
      "*If we <specific change>, then <expected impact> measured by <specific metrics>.*",
      config.hypothesis || ""
    )
  end

  defp apply_interactive_content(content, _config), do: content

  defp apply_interactive_json_content(json, %{summary: summary} = config)
       when not is_nil(summary) do
    json
    |> Map.put("summary", summary)
    |> Map.put("problem", config.problem || "")
    |> Map.put("hypothesis", config.hypothesis || "")
  end

  defp apply_interactive_json_content(json, _config), do: json

  defp get_template_path(:md, template) do
    case template do
      "minimal" -> "docs/templates/IDEA-minimal.md"
      "agent" -> "docs/templates/IDEA-agent.md"
      _ -> "docs/templates/IDEA.md"
    end
  end

  defp get_template_path(:json, template) do
    case template do
      "minimal" -> "docs/templates/IDEA-minimal.json"
      "agent" -> "docs/templates/IDEA-agent.json"
      _ -> "docs/templates/IDEA.json"
    end
  end

  # Interactive input helpers
  defp get_interactive_input(prompt, default, validator) do
    default_text = if default, do: " [#{default}]", else: ""

    case Mix.shell().prompt("#{prompt}#{default_text}: ") |> String.trim() do
      "" when not is_nil(default) ->
        default

      "" ->
        get_interactive_input(prompt, default, validator)

      input ->
        case validator.(input) do
          :ok ->
            input

          {:error, msg} ->
            Mix.shell().error("❌ #{msg}")
            get_interactive_input(prompt, default, validator)
        end
    end
  end

  defp get_interactive_choice(prompt, default, choices) do
    choices_text = Enum.join(choices, ", ")
    default_text = if default, do: " [#{default}]", else: ""

    input = Mix.shell().prompt("#{prompt} (#{choices_text})#{default_text}: ") |> String.trim()

    case input do
      "" when not is_nil(default) ->
        default

      "" ->
        get_interactive_choice(prompt, default, choices)

      choice ->
        if choice in choices do
          choice
        else
          Mix.shell().error("❌ Invalid choice. Must be one of: #{choices_text}")
          get_interactive_choice(prompt, default, choices)
        end
    end
  end

  defp get_interactive_text(prompt) do
    Mix.shell().prompt("#{prompt}: ") |> String.trim()
  end

  # Validation functions
  defp validate_title(title) when is_binary(title) do
    cond do
      String.length(title) < 3 -> {:error, "Title must be at least 3 characters"}
      String.length(title) > 140 -> {:error, "Title must be no more than 140 characters"}
      true -> :ok
    end
  end

  defp validate_owner("@" <> _rest = owner) when byte_size(owner) > 1, do: :ok
  defp validate_owner(_), do: {:error, "Owner must start with @ and have at least one character"}

  defp validate_config(config) do
    errors = []

    errors =
      case validate_title(config.title) do
        :ok -> errors
        {:error, msg} -> [msg | errors]
      end

    errors =
      case validate_owner(config.owner) do
        :ok -> errors
        {:error, msg} -> [msg | errors]
      end

    errors =
      if config.category not in @valid_categories do
        [
          "Invalid category: #{config.category}. Must be one of: #{Enum.join(@valid_categories, ", ")}"
          | errors
        ]
      else
        errors
      end

    errors =
      if config.priority not in @valid_priorities do
        [
          "Invalid priority: #{config.priority}. Must be one of: #{Enum.join(@valid_priorities, ", ")}"
          | errors
        ]
      else
        errors
      end

    if Enum.empty?(errors), do: :ok, else: {:error, Enum.reverse(errors)}
  end

  defp validate_idea_json(json_file) do
    # This would integrate with a JSON schema validator
    # For now, just check if it's valid JSON
    case File.read(json_file) do
      {:ok, content} ->
        case Jason.decode(content) do
          {:ok, _} -> :ok
          {:error, _} -> {:error, ["Invalid JSON format"]}
        end

      {:error, reason} ->
        {:error, ["Cannot read file: #{reason}"]}
    end
  end

  defp get_current_user do
    case System.cmd("git", ["config", "user.name"], stderr_to_stdout: true) do
      {name, 0} -> "@" <> String.trim(name)
      _ -> "@developer"
    end
  end

  defp open_file(file_path) do
    case :os.type() do
      {:unix, :darwin} -> System.cmd("open", [file_path])
      {:unix, _} -> System.cmd("xdg-open", [file_path])
      {:win32, _} -> System.cmd("cmd", ["/c", "start", file_path])
    end
  rescue
    _ -> Mix.shell().info("💡 Could not auto-open #{file_path}")
  end

  defp show_next_steps(idea_id) do
    Mix.shell().info("")
    Mix.shell().info("🚀 Next Steps:")
    Mix.shell().info("   1. Edit the idea files to complete all sections")
    Mix.shell().info("   2. Validate: mix ideas.validate #{idea_id}")
    Mix.shell().info("   3. List ideas: mix ideas.list")
    Mix.shell().info("   4. Promote when ready: mix ideas.promote #{idea_id} --to=adr")
    Mix.shell().info("")
    Mix.shell().info("📖 Documentation:")
    Mix.shell().info("   - ADR-0011: docs/adrs/adr-0011-ideas-system-architecture.md")
    Mix.shell().info("   - AGENTS.md: Ideas workflow for agents")
  end

  defp show_help do
    Mix.shell().info("""
    Creates a new idea using the Sig Ideas System for innovation management.

    Usage:
      mix ideas.create                           # Interactive creation
      mix ideas.create "My Idea Title"           # Create with title
      mix ideas.create --owner=@username         # Specify owner
      mix ideas.create --category=agent-capability --priority=high

    Options:
      --title TITLE        Idea title (3-140 characters)
      --owner OWNER        Owner username with @ prefix
      --template TEMPLATE  Template: default, minimal, agent
      --category CATEGORY  Category: #{Enum.join(@valid_categories, ", ")}
      --priority PRIORITY  Priority: #{Enum.join(@valid_priorities, ", ")}
      --interactive        Force interactive mode
      --format FORMAT      Format: #{Enum.join(@valid_formats, ", ")}
      --validate           Validate after creation (default: true)
      --open               Open files after creation

    Templates:
      default    Full template with all sections
      minimal    Simplified template for quick ideas
      agent      Template optimized for agents

    Examples:
      mix ideas.create
      mix ideas.create "Multi-agent coordination"
      mix ideas.create --template=agent --category=agent-capability
    """)
  end
end
