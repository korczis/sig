defmodule Mix.Tasks.Prompts.List do
  @moduledoc """
  List available prompts with categorization and filtering capabilities.

  This task provides comprehensive listing of all available prompts in the
  system, organized by category, with search and filtering capabilities.
  Supports both human-readable and machine-readable output formats.

  ## Usage

      mix prompts.list [category]

  ## Categories

  - `development` - Feature development, bug fixing, refactoring workflows
  - `architecture` - ADR creation, system design, integration patterns
  - `agents` - Agent-specific roles and capabilities
  - `quality` - Code review, security analysis, testing strategies
  - `cognitive` - Cognitive architecture specific prompts

  ## Options

  - `--format FORMAT` - Output format (table, json, yaml) [default: table]
  - `--search TERM` - Filter prompts containing search term
  - `--tags TAGS` - Filter prompts by comma-separated tags
  - `--verbose` - Show detailed information including descriptions

  ## Examples

      # List all prompts in table format
      mix prompts.list

      # List development-related prompts
      mix prompts.list development

      # Search for architecture prompts
      mix prompts.list --search architecture

      # List prompts with specific tags
      mix prompts.list --tags "elixir,phoenix"

      # Export prompts list as JSON
      mix prompts.list --format json

      # Verbose output with descriptions
      mix prompts.list --verbose

  ## Output Formats

  ### Table Format (default)
  Displays prompts in a formatted table with categories, names, and basic info.

  ### JSON Format
  Machine-readable JSON output suitable for tooling and automation.

  ### YAML Format
  Human-readable YAML output for configuration and documentation.

  ## Architecture Decision Record Compliance

  This module implements requirements from:
  - ADR-0001: Core System Instructions (operational reliability)
  - ADR-0002: Project Instructions & Workflow (development methodology)
  - ADR-0009: Mix Task Architecture with dot notation
  """

  use Mix.Task

  @shortdoc "List available prompts with categorization"

  @prompt_categories %{
    "development" => "Feature development, bug fixing, refactoring workflows",
    "architecture" => "ADR creation, system design, integration patterns",
    "agents" => "Agent-specific roles and capabilities",
    "quality" => "Code review, security analysis, testing strategies",
    "cognitive" => "Cognitive architecture specific prompts"
  }

  @doc """
  Lists available prompts with optional category filtering.

  Scans the prompts directory structure and presents available prompts
  in the specified format with optional filtering capabilities.
  """
  def run(args) do
    # parse!/2 gives {opts, args} and refuses an unknown switch
    {opts, args} =
      OptionParser.parse!(args,
        strict: [
          format: :string,
          search: :string,
          tags: :string,
          verbose: :boolean
        ]
      )

    category = List.first(args)
    prompts = discover_prompts(category)

    filtered_prompts =
      prompts
      |> filter_by_search(opts[:search])
      |> filter_by_tags(opts[:tags])

    case opts[:format] || "table" do
      "table" ->
        display_table_format(filtered_prompts, opts)

      "json" ->
        display_json_format(filtered_prompts)

      "yaml" ->
        display_yaml_format(filtered_prompts)

      format ->
        Mix.raise("Unknown format: #{format}. Available formats: table, json, yaml")
    end
  end

  # Private helper functions

  defp discover_prompts(category_filter) do
    prompts_dir = Path.join([File.cwd!(), "prompts"])

    if File.exists?(prompts_dir) do
      scan_prompts_directory(prompts_dir, category_filter)
    else
      Mix.shell().error("❌ Prompts directory not found: #{prompts_dir}")
      []
    end
  end

  defp scan_prompts_directory(prompts_dir, category_filter) do
    prompts_dir
    |> File.ls!()
    |> Enum.filter(&File.dir?(Path.join(prompts_dir, &1)))
    |> Enum.filter(fn category ->
      category_filter == nil || category == category_filter
    end)
    |> Enum.flat_map(fn category ->
      scan_category_prompts(prompts_dir, category)
    end)
    |> Enum.sort_by(fn prompt -> {prompt.category, prompt.name} end)
  end

  defp scan_category_prompts(base_dir, category) do
    category_dir = Path.join(base_dir, category)

    category_dir
    |> File.ls!()
    |> Enum.filter(&String.ends_with?(&1, ".eex"))
    |> Enum.map(fn filename ->
      prompt_path = Path.join(category_dir, filename)
      parse_prompt_metadata(prompt_path, category, filename)
    end)
  end

  defp parse_prompt_metadata(file_path, category, filename) do
    name = filename |> String.replace_suffix(".eex", "")
    content = File.read!(file_path)

    # Extract metadata from front matter or comments
    metadata = extract_metadata(content)

    %{
      name: name,
      category: category,
      path: file_path,
      description: metadata[:description] || "No description available",
      tags: metadata[:tags] || [],
      version: metadata[:version] || "1.0.0",
      author: metadata[:author] || "Unknown",
      last_modified: get_file_mtime(file_path),
      size: get_file_size(file_path)
    }
  end

  defp extract_metadata(content) do
    # Try to extract YAML front matter
    case Regex.run(~r/^---\n(.*?)\n---/s, content) do
      [_, yaml_content] ->
        parse_yaml_metadata(yaml_content)

      _ ->
        # Fallback to comment-based metadata
        extract_comment_metadata(content)
    end
  end

  defp parse_yaml_metadata(yaml_content) do
    # Simple YAML parsing for basic metadata
    yaml_content
    |> String.split("\n")
    |> Enum.reduce(%{}, fn line, acc ->
      case String.split(line, ":", parts: 2) do
        [key, value] ->
          key = key |> String.trim() |> String.to_atom()
          value = value |> String.trim() |> String.trim("\"'")

          # Handle special cases
          value =
            case key do
              :tags when is_binary(value) ->
                value |> String.split(",") |> Enum.map(&String.trim/1)

              _ ->
                value
            end

          Map.put(acc, key, value)

        _ ->
          acc
      end
    end)
  end

  defp extract_comment_metadata(content) do
    # Extract metadata from comments like @description, @tags, etc.
    metadata_regex = ~r/@(\w+)\s+(.+)/

    Regex.scan(metadata_regex, content)
    |> Enum.reduce(%{}, fn [_, key, value], acc ->
      key = String.to_atom(key)

      value =
        case key do
          :tags -> value |> String.split(",") |> Enum.map(&String.trim/1)
          _ -> String.trim(value)
        end

      Map.put(acc, key, value)
    end)
  end

  defp filter_by_search(prompts, nil), do: prompts

  defp filter_by_search(prompts, search_term) do
    search_lower = String.downcase(search_term)

    Enum.filter(prompts, fn prompt ->
      String.contains?(String.downcase(prompt.name), search_lower) ||
        String.contains?(String.downcase(prompt.description), search_lower) ||
        Enum.any?(prompt.tags, &String.contains?(String.downcase(&1), search_lower))
    end)
  end

  defp filter_by_tags(prompts, nil), do: prompts

  defp filter_by_tags(prompts, tags_string) do
    required_tags =
      tags_string
      |> String.split(",")
      |> Enum.map(&String.trim/1)
      |> Enum.map(&String.downcase/1)

    Enum.filter(prompts, fn prompt ->
      prompt_tags = Enum.map(prompt.tags, &String.downcase/1)
      Enum.all?(required_tags, &(&1 in prompt_tags))
    end)
  end

  defp display_table_format(prompts, opts) do
    if prompts == [] do
      Mix.shell().info("📝 No prompts found matching criteria")
    else
      display_prompts_table(prompts, opts)
    end
  end

  defp display_prompts_table(prompts, opts) do
    Mix.shell().info("📚 Available Prompts")
    Mix.shell().info("=" |> String.duplicate(80))
    Mix.shell().info("")

    # Group by category for better organization
    prompts
    |> Enum.group_by(& &1.category)
    |> Enum.each(fn {category, category_prompts} ->
      Mix.shell().info("🔖 #{String.upcase(category)} (#{@prompt_categories[category]})")
      Mix.shell().info("-" |> String.duplicate(60))

      category_prompts
      |> Enum.each(fn prompt ->
        Mix.shell().info("  📄 #{prompt.name}")

        if opts[:verbose] do
          Mix.shell().info("     Description: #{prompt.description}")
          Mix.shell().info("     Tags: #{Enum.join(prompt.tags, ", ")}")
          Mix.shell().info("     Version: #{prompt.version}")
          Mix.shell().info("     Modified: #{format_date(prompt.last_modified)}")
          Mix.shell().info("     Size: #{format_file_size(prompt.size)}")
        else
          Mix.shell().info("     #{prompt.description}")
        end

        Mix.shell().info("")
      end)
    end)

    Mix.shell().info("📊 Summary: #{length(prompts)} prompts available")
  end

  defp display_json_format(prompts) do
    output = %{
      prompts: prompts,
      total_count: length(prompts),
      categories: @prompt_categories,
      generated_at: DateTime.utc_now() |> DateTime.to_iso8601()
    }

    case Jason.encode(output, pretty: true) do
      {:ok, json} ->
        Mix.shell().info(json)

      {:error, reason} ->
        Mix.shell().error("❌ Failed to generate JSON: #{inspect(reason)}")
    end
  end

  defp display_yaml_format(prompts) do
    # Simple YAML-like output since we don't have a YAML library
    Mix.shell().info("prompts:")

    prompts
    |> Enum.group_by(& &1.category)
    |> Enum.each(fn {category, category_prompts} ->
      Mix.shell().info("  #{category}:")

      category_prompts
      |> Enum.each(fn prompt ->
        Mix.shell().info("    - name: #{prompt.name}")
        Mix.shell().info("      description: \"#{prompt.description}\"")
        Mix.shell().info("      tags: [#{Enum.join(prompt.tags, ", ")}]")
        Mix.shell().info("      version: #{prompt.version}")
        Mix.shell().info("      path: #{prompt.path}")
      end)
    end)

    Mix.shell().info("total_count: #{length(prompts)}")
    Mix.shell().info("generated_at: #{DateTime.utc_now() |> DateTime.to_iso8601()}")
  end

  defp get_file_mtime(file_path) do
    case File.stat(file_path) do
      {:ok, %{mtime: mtime}} ->
        mtime
        |> NaiveDateTime.from_erl!()
        |> DateTime.from_naive!("Etc/UTC")

      _ ->
        DateTime.utc_now()
    end
  end

  defp get_file_size(file_path) do
    case File.stat(file_path) do
      {:ok, %{size: size}} -> size
      _ -> 0
    end
  end

  defp format_date(datetime) do
    datetime
    |> DateTime.to_date()
    |> Date.to_string()
  end

  defp format_file_size(size) when size < 1024, do: "#{size} B"

  defp format_file_size(size) when size < 1024 * 1024 do
    "#{Float.round(size / 1024, 1)} KB"
  end

  defp format_file_size(size) do
    "#{Float.round(size / 1024 / 1024, 1)} MB"
  end
end
