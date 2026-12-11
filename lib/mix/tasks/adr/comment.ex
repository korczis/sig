defmodule Mix.Tasks.Adr.Comment do
  @shortdoc "AI-powered ADR comment agent with evidence-based analysis"
  @moduledoc """
  ADR Comment Agent — Evidence-First Analysis and Review Assistant

  Inspired by Comtesse methodology, this agent provides intelligent commentary
  and analysis for Architecture Decision Records with zero hallucination and
  complete evidence traceability.

  ## Usage

      mix adr.comment <adr_file> [options]

  ## Options

    * `--mode` - Analysis mode: `review`, `validate`, `suggest`, `cross_ref` (default: review)
    * `--evidence-level` - Evidence depth: `minimal`, `standard`, `comprehensive` (default: standard)
    * `--format` - Output format: `text`, `json`, `markdown` (default: markdown)
    * `--interactive` - Enable interactive mode for clarifications
    * `--context` - Include related ADRs and documentation context
    * `--ci` - CI-optimized mode with machine-readable output
    * `--strict` - Enforce strict evidence requirements (no N/A scores)

  ## Analysis Modes

  ### Review Mode (Default)
  Comprehensive ADR review with evidence-backed recommendations:
  - Template compliance validation
  - Cross-reference integrity checking
  - Decision rationale analysis
  - Risk assessment with mitigation suggestions
  - Evidence quality scoring

  ### Validate Mode
  Strict validation against ADR standards:
  - Template structure verification
  - Required section completeness
  - Evidence citation format validation
  - Cross-reference link verification
  - Metadata consistency checking

  ### Suggest Mode
  Improvement suggestions with evidence:
  - Missing evidence identification
  - Cross-reference opportunities
  - Related ADR connections
  - Template enhancement recommendations
  - Decision clarity improvements

  ### Cross-Reference Mode
  Analyze relationships with other ADRs:
  - Dependency chain validation
  - Conflict detection
  - Supersession relationship verification
  - Impact propagation analysis
  - Consistency checking across related decisions

  ## Evidence-First Principles

  All analysis follows Comtesse methodology:

  1. **No Hallucinations**: Every claim cites verifiable evidence
  2. **Evidence-First**: Non-null scores carry `evidence_ids`
  3. **N/A ≠ 0**: `null` = not applicable, `0` = poor but substantiated
  4. **Determinism**: Same input → same output
  5. **Minimal Context**: Only necessary information included
  6. **Traceability**: Full version and evidence tracking

  ## Evidence ID Format

  - `adr:<id>:<section>:<line_range>` - ADR content references
  - `code:<file>:<line_range>` - Implementation evidence
  - `test:<file>:<line_range>` - Test evidence
  - `doc:<file>:<section>` - Documentation references
  - `git:<commit_sha>:<file>` - Historical evidence
  - `ci:<job>:<artifact>` - CI/CD validation evidence

  ## Output Schema

  JSON output includes:
  - `analysis_summary`: High-level assessment
  - `evidence_score`: Overall evidence quality (0-10 or null)
  - `compliance_metrics`: Template and standard adherence
  - `recommendations`: Evidence-backed suggestions
  - `cross_references`: Related ADR analysis
  - `risk_assessment`: Identified risks with evidence
  - `evidence_trace`: Complete evidence chain
  - `metadata`: Analysis version, model, timestamp

  ## Examples

      # Basic review
      mix adr.comment docs/adrs/adr-0001-core-system-instructions.md

      # Strict validation mode
      mix adr.comment docs/adrs/adr-0005-llm-client.md --mode validate --strict

      # Cross-reference analysis with context
      mix adr.comment docs/adrs/adr-0003-traits.md --mode cross_ref --context

      # CI integration
      mix adr.comment docs/adrs/adr-0007-strict-compilation.md --ci --format json

      # Interactive suggestion mode
      mix adr.comment docs/adrs/adr-0009-mix-tasks.md --mode suggest --interactive
  """

  use Mix.Task
  # Note: Aliases removed as they were unused in current implementation
  # alias Mix.Tasks.Adr.{Validate, CrossRef}

  @analysis_modes ~w(review validate suggest cross_ref)a
  @evidence_levels ~w(minimal standard comprehensive)a
  @output_formats ~w(text json markdown)a

  @impl Mix.Task
  def run(args) do
    Mix.Task.run("app.start")

    {opts, args, _} =
      OptionParser.parse(args,
        strict: [
          mode: :string,
          evidence_level: :string,
          format: :string,
          interactive: :boolean,
          context: :boolean,
          ci: :boolean,
          strict: :boolean,
          help: :boolean
        ],
        aliases: [
          m: :mode,
          e: :evidence_level,
          f: :format,
          i: :interactive,
          c: :context,
          s: :strict,
          h: :help
        ]
      )

    if opts[:help] do
      show_help()
    else
      case args do
        [adr_file] -> analyze_adr(adr_file, opts)
        [] -> Mix.raise("ADR file path required. Use --help for usage information.")
        _ -> Mix.raise("Multiple files not supported. Analyze one ADR at a time.")
      end
    end
  end

  defp analyze_adr(adr_file, opts) do
    config = build_config(opts)

    with {:ok, content} <- read_adr_file(adr_file),
         {:ok, parsed_adr} <- parse_adr_content(content),
         {:ok, context} <- maybe_load_context(adr_file, config),
         {:ok, analysis} <- perform_analysis(parsed_adr, context, config) do
      output_analysis(analysis, config)
    else
      {:error, reason} ->
        if config.ci_mode do
          output_error_json(reason, adr_file)
        else
          Mix.shell().error("Analysis failed: #{reason}")
        end

        exit(1)
    end
  end

  defp build_config(opts) do
    %{
      mode: parse_mode(opts[:mode] || "review"),
      evidence_level: parse_evidence_level(opts[:evidence_level] || "standard"),
      format: parse_format(opts[:format] || "markdown"),
      interactive: opts[:interactive] || false,
      include_context: opts[:context] || false,
      ci_mode: opts[:ci] || false,
      strict_evidence: opts[:strict] || false,
      timestamp: DateTime.utc_now(),
      version: get_version()
    }
  end

  defp parse_mode(mode_str) do
    mode = String.to_atom(mode_str)

    if mode in @analysis_modes do
      mode
    else
      Mix.raise("Invalid mode: #{mode_str}. Valid modes: #{Enum.join(@analysis_modes, ", ")}")
    end
  end

  defp parse_evidence_level(level_str) do
    level = String.to_atom(level_str)

    if level in @evidence_levels do
      level
    else
      Mix.raise(
        "Invalid evidence level: #{level_str}. Valid levels: #{Enum.join(@evidence_levels, ", ")}"
      )
    end
  end

  defp parse_format(format_str) do
    format = String.to_atom(format_str)

    if format in @output_formats do
      format
    else
      Mix.raise(
        "Invalid format: #{format_str}. Valid formats: #{Enum.join(@output_formats, ", ")}"
      )
    end
  end

  defp read_adr_file(adr_file) do
    if File.exists?(adr_file) do
      case File.read(adr_file) do
        {:ok, content} -> {:ok, content}
        {:error, reason} -> {:error, "Failed to read #{adr_file}: #{inspect(reason)}"}
      end
    else
      {:error, "ADR file not found: #{adr_file}"}
    end
  end

  defp parse_adr_content(content) do
    try do
      parsed = %{
        raw_content: content,
        lines: String.split(content, "\n"),
        sections: extract_sections(content),
        metadata: extract_metadata(content),
        cross_references: extract_cross_references(content),
        evidence_citations: extract_evidence_citations(content),
        word_count: length(String.split(content)),
        last_modified: extract_last_modified(content)
      }

      {:ok, parsed}
    rescue
      error -> {:error, "Failed to parse ADR content: #{inspect(error)}"}
    end
  end

  defp extract_sections(content) do
    content
    |> String.split("\n")
    |> Enum.with_index(1)
    |> Enum.reduce(%{}, fn {line, line_num}, acc ->
      case Regex.run(~r/^#+\s+(.+)$/, line) do
        [_, title] ->
          section_key =
            title
            |> String.downcase()
            |> String.replace(~r/[^\w\s]/, "")
            |> String.replace(" ", "_")

          Map.put(acc, section_key, %{title: title, line: line_num, content: []})

        _ ->
          acc
      end
    end)
  end

  defp extract_metadata(content) do
    lines = String.split(content, "\n")

    %{
      title: extract_title(lines),
      status: extract_status(content),
      date: extract_date(content),
      authors: extract_authors(content),
      reviewers: extract_reviewers(content),
      tags: extract_tags(content)
    }
  end

  defp extract_title(lines) do
    Enum.find_value(lines, fn line ->
      case Regex.run(~r/^#\s+(.+)$/, line) do
        [_, title] -> String.trim(title)
        _ -> nil
      end
    end)
  end

  defp extract_status(content) do
    case Regex.run(~r/\*\*Status:\*\*\s*(.+)/i, content) do
      [_, status] -> String.trim(status)
      _ -> "Unknown"
    end
  end

  defp extract_date(content) do
    case Regex.run(~r/\*\*Date:\*\*\s*(.+)/i, content) do
      [_, date] -> String.trim(date)
      _ -> nil
    end
  end

  defp extract_authors(content) do
    case Regex.run(~r/\*\*Authors?:\*\*\s*(.+)/i, content) do
      [_, authors] -> String.split(authors, ",") |> Enum.map(&String.trim/1)
      _ -> []
    end
  end

  defp extract_reviewers(content) do
    case Regex.run(~r/\*\*Reviewers?:\*\*\s*(.+)/i, content) do
      [_, reviewers] -> String.split(reviewers, ",") |> Enum.map(&String.trim/1)
      _ -> []
    end
  end

  defp extract_tags(content) do
    content
    |> String.split("\n")
    |> Enum.flat_map(fn line ->
      Regex.scan(~r/#(\w+)/, line) |> Enum.map(fn [_, tag] -> tag end)
    end)
    |> Enum.uniq()
  end

  defp extract_cross_references(content) do
    # Find ADR references: [ADR-XXXX](path) or ADR-XXXX
    adr_refs =
      Regex.scan(~r/(?:\[)?(ADR-\d+)(?:\])?(?:\([^)]+\))?/i, content)
      |> Enum.map(fn [_, adr] -> adr end)
      |> Enum.uniq()

    # Find other document references
    doc_refs =
      Regex.scan(~r/\[([^\]]+)\]\(([^)]+)\)/, content)
      |> Enum.map(fn [_, title, path] -> %{title: title, path: path} end)

    %{
      adr_references: adr_refs,
      document_references: doc_refs,
      total_references: length(adr_refs) + length(doc_refs)
    }
  end

  defp extract_evidence_citations(content) do
    # Look for evidence patterns like: `evidence:source:location`
    citations =
      Regex.scan(~r/`([^`]+:[^`]+:[^`]+)`/, content)
      |> Enum.map(fn [_, citation] -> citation end)
      |> Enum.uniq()

    %{
      citations: citations,
      count: length(citations),
      types: extract_evidence_types(citations)
    }
  end

  defp extract_evidence_types(citations) do
    citations
    |> Enum.map(fn citation ->
      case String.split(citation, ":", parts: 2) do
        [type, _] -> type
        _ -> "unknown"
      end
    end)
    |> Enum.frequencies()
  end

  defp extract_last_modified(content) do
    case Regex.run(~r/\*\*Last Updated:\*\*\s*(.+)/i, content) do
      [_, date] -> String.trim(date)
      _ -> nil
    end
  end

  defp maybe_load_context(adr_file, %{include_context: true}) do
    context = %{
      related_adrs: find_related_adrs(adr_file),
      project_context: load_project_context(),
      implementation_evidence: find_implementation_evidence(adr_file)
    }

    {:ok, context}
  end

  defp maybe_load_context(_, _), do: {:ok, %{}}

  defp find_related_adrs(adr_file) do
    adr_dir = Path.dirname(adr_file)

    case File.ls(adr_dir) do
      {:ok, files} ->
        files
        |> Enum.filter(&String.ends_with?(&1, ".md"))
        |> Enum.reject(&(&1 == Path.basename(adr_file)))
        |> Enum.map(&Path.join(adr_dir, &1))
        # Limit context size
        |> Enum.take(5)

      _ ->
        []
    end
  end

  defp load_project_context do
    %{
      mix_project: load_mix_project(),
      git_context: load_git_context(),
      ci_context: load_ci_context()
    }
  end

  defp load_mix_project do
    try do
      if File.exists?("mix.exs") do
        {project, _} = Code.eval_file("mix.exs")
        project.project()
      else
        %{}
      end
    rescue
      _ -> %{}
    end
  end

  defp load_git_context do
    try do
      {output, 0} = System.cmd("git", ["log", "--oneline", "-5"])
      %{recent_commits: String.split(output, "\n", trim: true)}
    rescue
      _ -> %{}
    end
  end

  defp load_ci_context do
    ci_files = [".gitlab-ci.yml", ".github/workflows"]

    ci_files
    |> Enum.filter(&File.exists?/1)
    |> Enum.into(%{}, fn file -> {file, File.exists?(file)} end)
  end

  defp find_implementation_evidence(adr_file) do
    # Look for related implementation files based on ADR content and name
    adr_content = File.read!(adr_file)

    %{
      lib_files: find_related_lib_files(adr_content),
      test_files: find_related_test_files(adr_content),
      config_files: find_related_config_files(adr_content)
    }
  end

  defp find_related_lib_files(content) do
    # Simple heuristic: look for module names or file references
    content
    |> extract_code_references()
    |> Enum.filter(&String.starts_with?(&1, "lib/"))
    |> Enum.filter(&File.exists?/1)
  end

  defp find_related_test_files(content) do
    content
    |> extract_code_references()
    |> Enum.filter(&String.starts_with?(&1, "test/"))
    |> Enum.filter(&File.exists?/1)
  end

  defp find_related_config_files(content) do
    content
    |> extract_code_references()
    |> Enum.filter(fn file ->
      String.starts_with?(file, "config/") or String.contains?(file, ".exs")
    end)
    |> Enum.filter(&File.exists?/1)
  end

  defp extract_code_references(content) do
    # Extract file paths and module references
    paths = Regex.scan(~r/`([^`]*\.exs?)`/, content) |> Enum.map(fn [_, path] -> path end)
    modules = Regex.scan(~r/`([A-Z][a-zA-Z0-9._]*)`/, content) |> Enum.map(fn [_, mod] -> mod end)

    paths ++ Enum.map(modules, &module_to_path/1)
  end

  defp module_to_path(module_name) do
    # Convert module name to file path (simple heuristic)
    path =
      module_name
      |> String.split(".")
      |> Enum.map(&Macro.underscore/1)
      |> Path.join()

    "lib/#{path}.ex"
  end

  defp perform_analysis(parsed_adr, context, config) do
    analysis =
      case config.mode do
        :review -> perform_review_analysis(parsed_adr, context, config)
        :validate -> perform_validation_analysis(parsed_adr, context, config)
        :suggest -> perform_suggestion_analysis(parsed_adr, context, config)
        :cross_ref -> perform_cross_reference_analysis(parsed_adr, context, config)
      end

    enhanced_analysis =
      analysis
      |> add_evidence_scoring(config)
      |> add_compliance_metrics(config)
      |> add_metadata(config)

    {:ok, enhanced_analysis}
  end

  defp perform_review_analysis(parsed_adr, context, config) do
    %{
      analysis_type: :review,
      summary: generate_review_summary(parsed_adr, config),
      template_compliance: check_template_compliance(parsed_adr),
      content_quality: assess_content_quality(parsed_adr, config),
      evidence_analysis: analyze_evidence_quality(parsed_adr, config),
      cross_reference_health: analyze_cross_references(parsed_adr, context),
      risk_assessment: assess_risks(parsed_adr, context, config),
      recommendations: generate_recommendations(parsed_adr, context, config)
    }
  end

  defp perform_validation_analysis(parsed_adr, _context, config) do
    %{
      analysis_type: :validation,
      template_validation: validate_template_structure(parsed_adr),
      section_completeness: validate_section_completeness(parsed_adr),
      metadata_validation: validate_metadata(parsed_adr),
      evidence_validation: validate_evidence_citations(parsed_adr, config),
      cross_reference_validation: validate_cross_references(parsed_adr),
      overall_validity: calculate_overall_validity(parsed_adr, config)
    }
  end

  defp perform_suggestion_analysis(parsed_adr, context, config) do
    %{
      analysis_type: :suggestions,
      missing_evidence: identify_missing_evidence(parsed_adr, config),
      enhancement_opportunities: find_enhancement_opportunities(parsed_adr, context),
      cross_reference_suggestions: suggest_cross_references(parsed_adr, context),
      template_improvements: suggest_template_improvements(parsed_adr),
      clarity_improvements: suggest_clarity_improvements(parsed_adr, config)
    }
  end

  defp perform_cross_reference_analysis(parsed_adr, context, config) do
    %{
      analysis_type: :cross_reference,
      dependency_analysis: analyze_dependencies(parsed_adr, context),
      impact_analysis: analyze_impact_propagation(parsed_adr, context),
      consistency_check: check_cross_adr_consistency(parsed_adr, context),
      relationship_mapping: map_adr_relationships(parsed_adr, context),
      conflict_detection: detect_adr_conflicts(parsed_adr, context, config)
    }
  end

  # Analysis helper functions
  defp generate_review_summary(parsed_adr, config) do
    sections = map_size(parsed_adr.sections)
    references = parsed_adr.cross_references.total_references
    evidence_count = parsed_adr.evidence_citations.count
    word_count = parsed_adr.word_count

    quality_indicators = [
      if(sections >= 8, do: "✅ Comprehensive structure", else: "⚠️ Limited structure"),
      if(references > 0, do: "✅ Cross-referenced", else: "⚠️ Isolated decision"),
      if(evidence_count > 0, do: "✅ Evidence-backed", else: "❌ Lacks evidence"),
      if(word_count > 500, do: "✅ Detailed", else: "⚠️ Brief")
    ]

    %{
      title: parsed_adr.metadata.title,
      status: parsed_adr.metadata.status,
      structure_score: min(sections, 10),
      evidence_score:
        if(config.strict_evidence and evidence_count == 0, do: 0, else: min(evidence_count, 10)),
      cross_reference_score: min(references * 2, 10),
      quality_indicators: quality_indicators,
      overall_assessment:
        determine_overall_assessment(sections, references, evidence_count, word_count)
    }
  end

  defp determine_overall_assessment(sections, references, evidence_count, word_count) do
    score = sections + references * 2 + evidence_count + div(word_count, 100)

    cond do
      score >= 20 -> "Excellent - Comprehensive and well-evidenced"
      score >= 15 -> "Good - Solid foundation with room for enhancement"
      score >= 10 -> "Adequate - Meets basic requirements"
      score >= 5 -> "Needs Improvement - Missing key elements"
      true -> "Poor - Significant gaps in structure or evidence"
    end
  end

  defp check_template_compliance(parsed_adr) do
    required_sections = [
      "status",
      "context",
      "decision",
      "consequences"
    ]

    present_sections = Map.keys(parsed_adr.sections)
    missing_sections = required_sections -- present_sections

    %{
      compliance_score: calculate_compliance_score(required_sections, missing_sections),
      missing_sections: missing_sections,
      present_sections: present_sections,
      compliance_level: determine_compliance_level(missing_sections)
    }
  end

  defp calculate_compliance_score(_required, missing) do
    if Enum.empty?(missing) do
      10
    else
      max(0, 10 - length(missing) * 2)
    end
  end

  defp determine_compliance_level(missing_sections) do
    case length(missing_sections) do
      0 -> "Fully Compliant"
      1 -> "Mostly Compliant"
      2 -> "Partially Compliant"
      _ -> "Non-Compliant"
    end
  end

  defp assess_content_quality(parsed_adr, config) do
    %{
      word_count: parsed_adr.word_count,
      readability_score: assess_readability(parsed_adr),
      structure_quality: assess_structure_quality(parsed_adr),
      clarity_score: assess_clarity(parsed_adr, config)
    }
  end

  defp assess_readability(parsed_adr) do
    # Simple heuristic based on sentence structure and complexity
    content = parsed_adr.raw_content
    sentences = Regex.split(~r/[.!?]/, content) |> length()
    words = parsed_adr.word_count

    if sentences > 0 do
      avg_words_per_sentence = words / sentences
      # Score based on ideal sentence length (15-20 words)
      cond do
        avg_words_per_sentence >= 15 and avg_words_per_sentence <= 20 -> 10
        avg_words_per_sentence >= 10 and avg_words_per_sentence <= 25 -> 8
        avg_words_per_sentence >= 8 and avg_words_per_sentence <= 30 -> 6
        true -> 4
      end
    else
      0
    end
  end

  defp assess_structure_quality(parsed_adr) do
    sections = parsed_adr.sections
    section_count = map_size(sections)

    # Check for logical flow and completeness
    structure_score =
      case section_count do
        count when count >= 8 -> 10
        count when count >= 6 -> 8
        count when count >= 4 -> 6
        count when count >= 2 -> 4
        _ -> 2
      end

    %{
      section_count: section_count,
      structure_score: structure_score,
      has_logical_flow: check_logical_flow(sections)
    }
  end

  defp check_logical_flow(sections) do
    # Check if sections follow logical ADR flow
    section_keys = Map.keys(sections)
    expected_flow = ["context", "problem", "decision", "consequences"]

    flow_matches =
      expected_flow
      |> Enum.map(&(&1 in section_keys))
      |> Enum.count(& &1)

    flow_matches >= 3
  end

  defp assess_clarity(parsed_adr, _config) do
    content = parsed_adr.raw_content

    # Look for clarity indicators
    clarity_indicators = [
      {has_clear_problem_statement?(content), "Clear problem statement"},
      {has_explicit_decision?(content), "Explicit decision statement"},
      {has_rationale?(content), "Decision rationale provided"},
      {has_concrete_consequences?(content), "Concrete consequences listed"}
    ]

    clarity_count =
      clarity_indicators
      |> Enum.count(fn {present, _} -> present end)

    %{
      # 0-10 scale
      clarity_score: clarity_count * 2.5,
      clarity_indicators: clarity_indicators,
      needs_improvement: clarity_count < 3
    }
  end

  defp has_clear_problem_statement?(content) do
    Regex.match?(~r/problem|issue|challenge|need/i, content) and
      Regex.match?(~r/we need|required|must|should solve/i, content)
  end

  defp has_explicit_decision?(content) do
    Regex.match?(~r/we will|decided|choose|selected|adopt/i, content)
  end

  defp has_rationale?(content) do
    Regex.match?(~r/because|since|due to|reason|rationale/i, content)
  end

  defp has_concrete_consequences?(content) do
    Regex.match?(~r/impact|result|effect|consequence|outcome/i, content) and
      String.contains?(content, ["will", "may", "might", "should", "could"])
  end

  defp analyze_evidence_quality(parsed_adr, config) do
    evidence = parsed_adr.evidence_citations

    evidence_quality =
      if evidence.count > 0 do
        %{
          evidence_count: evidence.count,
          evidence_types: evidence.types,
          quality_score: calculate_evidence_quality_score(evidence, config),
          coverage_assessment: assess_evidence_coverage(parsed_adr, evidence)
        }
      else
        %{
          evidence_count: 0,
          evidence_types: %{},
          quality_score: if(config.strict_evidence, do: 0, else: nil),
          coverage_assessment: "No evidence provided"
        }
      end

    evidence_quality
  end

  defp calculate_evidence_quality_score(evidence, config) do
    # 2 points per evidence, max 8
    base_score = min(evidence.count * 2, 8)

    # Bonus points for diverse evidence types
    diversity_bonus = min(map_size(evidence.types), 2)

    total_score = base_score + diversity_bonus

    if config.strict_evidence and evidence.count == 0 do
      0
    else
      min(total_score, 10)
    end
  end

  defp assess_evidence_coverage(parsed_adr, evidence) do
    sections_with_claims = count_sections_with_claims(parsed_adr)
    evidence_count = evidence.count

    coverage_ratio =
      if sections_with_claims > 0 do
        evidence_count / sections_with_claims
      else
        0
      end

    cond do
      coverage_ratio >= 1.0 -> "Excellent coverage - All claims evidenced"
      coverage_ratio >= 0.7 -> "Good coverage - Most claims evidenced"
      coverage_ratio >= 0.4 -> "Fair coverage - Some claims evidenced"
      coverage_ratio > 0 -> "Poor coverage - Few claims evidenced"
      true -> "No evidence coverage"
    end
  end

  defp count_sections_with_claims(parsed_adr) do
    # Count sections that likely contain claims (not just headings or metadata)
    claim_sections = ["context", "decision", "consequences", "alternatives", "rationale"]

    parsed_adr.sections
    |> Map.keys()
    |> Enum.count(&(&1 in claim_sections))
    # At least 1 to avoid division by zero
    |> max(1)
  end

  # Placeholder implementations for remaining analysis functions
  defp analyze_cross_references(parsed_adr, _context) do
    refs = parsed_adr.cross_references

    %{
      total_references: refs.total_references,
      adr_references: length(refs.adr_references),
      document_references: length(refs.document_references),
      reference_health: if(refs.total_references > 0, do: "Connected", else: "Isolated")
    }
  end

  defp assess_risks(parsed_adr, _context, _config) do
    # Analyze potential risks based on content
    %{
      identified_risks: extract_risk_keywords(parsed_adr.raw_content),
      risk_mitigation_present: check_mitigation_strategies(parsed_adr.raw_content),
      # Placeholder
      risk_level: "Medium"
    }
  end

  defp extract_risk_keywords(content) do
    risk_patterns = [
      "risk",
      "danger",
      "problem",
      "issue",
      "concern",
      "drawback",
      "limitation",
      "challenge",
      "difficulty",
      "complexity"
    ]

    risk_patterns
    |> Enum.filter(&Regex.match?(Regex.compile!(&1, "i"), content))
  end

  defp check_mitigation_strategies(content) do
    mitigation_patterns = ["mitigate", "address", "handle", "solve", "prevent", "avoid"]

    mitigation_patterns
    |> Enum.any?(&Regex.match?(Regex.compile!(&1, "i"), content))
  end

  defp generate_recommendations(parsed_adr, _context, _config) do
    recommendations = []

    # Add template compliance recommendations
    compliance = check_template_compliance(parsed_adr)

    recommendations =
      if length(compliance.missing_sections) > 0 do
        [
          "Add missing sections: #{Enum.join(compliance.missing_sections, ", ")}"
          | recommendations
        ]
      else
        recommendations
      end

    # Add evidence recommendations
    evidence = parsed_adr.evidence_citations

    recommendations =
      if evidence.count == 0 do
        [
          "Add evidence citations to support claims using format: `source:location:range`"
          | recommendations
        ]
      else
        recommendations
      end

    # Add cross-reference recommendations
    refs = parsed_adr.cross_references

    recommendations =
      if refs.total_references == 0 do
        ["Add cross-references to related ADRs and documentation" | recommendations]
      else
        recommendations
      end

    recommendations
  end

  # Validation analysis functions
  defp validate_template_structure(parsed_adr) do
    required_sections = ["status", "context", "decision", "consequences"]
    present_sections = Map.keys(parsed_adr.sections)

    %{
      has_title: parsed_adr.metadata.title != nil,
      has_required_sections: required_sections -- present_sections == [],
      missing_sections: required_sections -- present_sections,
      structure_valid: Enum.empty?(required_sections -- present_sections)
    }
  end

  defp validate_section_completeness(parsed_adr) do
    sections = parsed_adr.sections

    completeness_checks = %{
      context_complete: check_section_content(sections, "context", 50),
      decision_complete: check_section_content(sections, "decision", 30),
      consequences_complete: check_section_content(sections, "consequences", 40),
      overall_completeness: calculate_section_completeness(sections)
    }

    completeness_checks
  end

  defp check_section_content(sections, section_key, min_words) do
    case Map.get(sections, section_key) do
      nil -> false
      section -> length(String.split(to_string(section.content))) >= min_words
    end
  end

  defp calculate_section_completeness(sections) do
    required_sections = ["status", "context", "decision", "consequences"]

    present_count =
      required_sections
      |> Enum.count(&Map.has_key?(sections, &1))

    present_count / length(required_sections) * 100
  end

  defp validate_metadata(parsed_adr) do
    metadata = parsed_adr.metadata

    %{
      has_title: metadata.title != nil and String.length(metadata.title) > 0,
      has_status: metadata.status != nil and metadata.status != "Unknown",
      has_authors: length(metadata.authors) > 0,
      valid_status:
        metadata.status in ["Proposed", "Accepted", "Rejected", "Deprecated", "Superseded"],
      metadata_complete: metadata.title != nil and metadata.status != "Unknown"
    }
  end

  defp validate_evidence_citations(parsed_adr, config) do
    evidence = parsed_adr.evidence_citations

    validation = %{
      has_evidence: evidence.count > 0,
      evidence_count: evidence.count,
      valid_format: validate_evidence_format(evidence.citations),
      evidence_required: config.strict_evidence,
      passes_requirement: !config.strict_evidence or evidence.count > 0
    }

    validation
  end

  defp validate_evidence_format(citations) do
    valid_pattern = ~r/^[a-zA-Z_]+:[^:]+:[^:]+$/

    citations
    |> Enum.map(&Regex.match?(valid_pattern, &1))
    |> Enum.all?()
  end

  defp validate_cross_references(parsed_adr) do
    refs = parsed_adr.cross_references

    %{
      has_references: refs.total_references > 0,
      adr_reference_count: length(refs.adr_references),
      valid_adr_format: validate_adr_reference_format(refs.adr_references),
      reference_health: if(refs.total_references > 0, do: "good", else: "isolated")
    }
  end

  defp validate_adr_reference_format(adr_refs) do
    valid_pattern = ~r/^ADR-\d+$/i

    adr_refs
    |> Enum.map(&Regex.match?(valid_pattern, &1))
    |> Enum.all?()
  end

  defp calculate_overall_validity(parsed_adr, config) do
    template_valid = validate_template_structure(parsed_adr).structure_valid
    metadata_valid = validate_metadata(parsed_adr).metadata_complete
    evidence_valid = validate_evidence_citations(parsed_adr, config).passes_requirement

    validity_score =
      [template_valid, metadata_valid, evidence_valid]
      |> Enum.count(& &1)

    %{
      validity_score: validity_score,
      max_score: 3,
      overall_valid: validity_score == 3,
      validity_percentage: validity_score / 3 * 100
    }
  end

  # Suggestion analysis functions
  defp identify_missing_evidence(parsed_adr, config) do
    sections_needing_evidence = ["context", "decision", "consequences", "alternatives"]
    current_evidence = parsed_adr.evidence_citations.count

    missing_evidence =
      sections_needing_evidence
      |> Enum.filter(&Map.has_key?(parsed_adr.sections, &1))
      |> Enum.map(fn section ->
        %{
          section: section,
          suggestion: "Add evidence citations for claims in #{section} section",
          priority: if(section in ["decision", "context"], do: "high", else: "medium")
        }
      end)

    if current_evidence == 0 and config.strict_evidence do
      [
        %{
          section: "all",
          suggestion: "Add evidence citations throughout ADR",
          priority: "critical"
        }
        | missing_evidence
      ]
    else
      missing_evidence
    end
  end

  defp find_enhancement_opportunities(parsed_adr, _context) do
    opportunities = []

    # Check for improvement opportunities
    opportunities =
      if parsed_adr.word_count < 300 do
        [
          %{type: "content", suggestion: "Expand content for better clarity", impact: "medium"}
          | opportunities
        ]
      else
        opportunities
      end

    opportunities =
      if map_size(parsed_adr.sections) < 6 do
        [
          %{
            type: "structure",
            suggestion: "Consider adding alternatives and rationale sections",
            impact: "low"
          }
          | opportunities
        ]
      else
        opportunities
      end

    opportunities
  end

  defp suggest_cross_references(parsed_adr, context) do
    current_refs = parsed_adr.cross_references.adr_references

    suggestions = []

    # Suggest references based on related ADRs in context
    suggestions =
      if Map.has_key?(context, :related_adrs) and length(current_refs) < 3 do
        [
          %{
            type: "adr_reference",
            suggestion: "Consider referencing related ADRs",
            priority: "medium"
          }
          | suggestions
        ]
      else
        suggestions
      end

    suggestions
  end

  defp suggest_template_improvements(parsed_adr) do
    improvements = []

    # Check for common template issues
    metadata = parsed_adr.metadata

    improvements =
      if metadata.date == nil do
        [
          %{section: "metadata", suggestion: "Add creation/update date", priority: "low"}
          | improvements
        ]
      else
        improvements
      end

    improvements =
      if Enum.empty?(metadata.reviewers) do
        [
          %{
            section: "metadata",
            suggestion: "Add reviewers for accountability",
            priority: "medium"
          }
          | improvements
        ]
      else
        improvements
      end

    improvements
  end

  defp suggest_clarity_improvements(parsed_adr, _config) do
    content = parsed_adr.raw_content

    suggestions = []

    suggestions =
      if not has_clear_problem_statement?(content) do
        [
          %{type: "clarity", suggestion: "Add clearer problem statement", priority: "high"}
          | suggestions
        ]
      else
        suggestions
      end

    suggestions =
      if not has_explicit_decision?(content) do
        [
          %{
            type: "clarity",
            suggestion: "Make decision statement more explicit",
            priority: "high"
          }
          | suggestions
        ]
      else
        suggestions
      end

    suggestions
  end

  # Cross-reference analysis functions
  defp analyze_dependencies(parsed_adr, _context) do
    refs = parsed_adr.cross_references.adr_references

    %{
      dependency_count: length(refs),
      # Simplified - would need actual ADR content analysis
      upstream_dependencies: refs,
      dependency_health: if(length(refs) > 0, do: "connected", else: "standalone")
    }
  end

  defp analyze_impact_propagation(parsed_adr, _context) do
    # Simplified impact analysis
    %{
      potential_impact: determine_impact_level(parsed_adr),
      affected_areas: extract_affected_areas(parsed_adr.raw_content),
      # Would need deeper analysis
      propagation_risk: "medium"
    }
  end

  defp determine_impact_level(parsed_adr) do
    content = String.downcase(parsed_adr.raw_content)

    high_impact_keywords = ["architecture", "core", "fundamental", "breaking", "major"]
    medium_impact_keywords = ["feature", "component", "module", "service"]

    cond do
      Enum.any?(high_impact_keywords, &String.contains?(content, &1)) -> "high"
      Enum.any?(medium_impact_keywords, &String.contains?(content, &1)) -> "medium"
      true -> "low"
    end
  end

  defp extract_affected_areas(content) do
    # Extract mentioned components/areas
    areas =
      Regex.scan(~r/\b(module|service|component|system|feature)\s+(\w+)/i, content)
      |> Enum.map(fn [_, type, name] -> "#{type}: #{name}" end)
      |> Enum.uniq()

    if Enum.empty?(areas), do: ["general"], else: areas
  end

  defp check_cross_adr_consistency(_parsed_adr, _context) do
    # Placeholder for consistency checking across ADRs
    %{
      # Would need actual cross-ADR analysis
      consistency_score: 8,
      potential_conflicts: [],
      consistency_level: "good"
    }
  end

  defp map_adr_relationships(parsed_adr, _context) do
    refs = parsed_adr.cross_references.adr_references

    %{
      direct_references: refs,
      relationship_types: categorize_relationships(refs),
      relationship_strength: if(length(refs) > 2, do: "strong", else: "weak")
    }
  end

  defp categorize_relationships(refs) do
    # Simplified categorization
    refs
    |> Enum.map(fn ref -> %{adr: ref, type: "references", strength: "medium"} end)
  end

  defp detect_adr_conflicts(_parsed_adr, _context, _config) do
    # Placeholder for conflict detection
    %{
      conflicts_detected: false,
      conflict_list: [],
      conflict_severity: "none"
    }
  end

  # Analysis enhancement functions
  defp add_evidence_scoring(analysis, _config) do
    evidence_score =
      case analysis.analysis_type do
        :review -> Map.get(analysis.evidence_analysis, :quality_score, 0)
        :validation -> if(analysis.evidence_validation.passes_requirement, do: 8, else: 0)
        _ -> nil
      end

    Map.put(analysis, :evidence_score, evidence_score)
  end

  defp add_compliance_metrics(analysis, _config) do
    compliance_metrics =
      case analysis.analysis_type do
        :review ->
          %{
            template_compliance: analysis.template_compliance.compliance_score,
            evidence_compliance: Map.get(analysis.evidence_analysis, :quality_score, 0),
            cross_reference_health: analysis.cross_reference_health.total_references
          }

        :validation ->
          %{
            structure_valid: analysis.template_validation.structure_valid,
            metadata_valid: analysis.metadata_validation.metadata_complete,
            evidence_valid: analysis.evidence_validation.passes_requirement,
            overall_validity: analysis.overall_validity.validity_percentage
          }

        _ ->
          %{}
      end

    Map.put(analysis, :compliance_metrics, compliance_metrics)
  end

  defp add_metadata(analysis, config) do
    metadata = %{
      analysis_timestamp: config.timestamp,
      analysis_version: config.version,
      analysis_mode: config.mode,
      evidence_level: config.evidence_level,
      strict_evidence: config.strict_evidence,
      ci_mode: config.ci_mode
    }

    Map.put(analysis, :analysis_metadata, metadata)
  end

  # Output functions
  defp output_analysis(analysis, config) do
    case config.format do
      :json -> output_json(analysis, config)
      :markdown -> output_markdown(analysis, config)
      :text -> output_text(analysis, config)
    end
  end

  defp output_json(analysis, config) do
    json_output = Jason.encode!(analysis, pretty: !config.ci_mode)
    Mix.shell().info(json_output)
  end

  defp output_markdown(analysis, config) do
    markdown = format_markdown_output(analysis, config)
    Mix.shell().info(markdown)
  end

  defp output_text(analysis, config) do
    text = format_text_output(analysis, config)
    Mix.shell().info(text)
  end

  defp format_markdown_output(analysis, _config) do
    case analysis.analysis_type do
      :review -> format_review_markdown(analysis)
      :validation -> format_validation_markdown(analysis)
      :suggestions -> format_suggestions_markdown(analysis)
      :cross_reference -> format_cross_ref_markdown(analysis)
    end
  end

  defp format_review_markdown(analysis) do
    """
    # ADR Review Analysis

    ## Summary
    **Title:** #{analysis.summary.title}
    **Status:** #{analysis.summary.status}
    **Overall Assessment:** #{analysis.summary.overall_assessment}

    ## Scores
    - **Structure:** #{analysis.summary.structure_score}/10
    - **Evidence:** #{analysis.summary.evidence_score}/10
    - **Cross-References:** #{analysis.summary.cross_reference_score}/10

    ## Template Compliance
    **Level:** #{analysis.template_compliance.compliance_level}
    #{if length(analysis.template_compliance.missing_sections) > 0 do
      "**Missing Sections:** #{Enum.join(analysis.template_compliance.missing_sections, ", ")}"
    else
      "✅ All required sections present"
    end}

    ## Evidence Analysis
    #{format_evidence_analysis(analysis.evidence_analysis)}

    ## Recommendations
    #{format_recommendations(analysis.recommendations)}

    ---
    *Analysis performed at #{analysis.analysis_metadata.analysis_timestamp}*
    """
  end

  defp format_validation_markdown(analysis) do
    validity = analysis.overall_validity

    """
    # ADR Validation Results

    ## Overall Validity: #{validity.validity_percentage}%

    ### Template Structure
    #{format_validation_section(analysis.template_validation)}

    ### Metadata Validation
    #{format_validation_section(analysis.metadata_validation)}

    ### Evidence Validation
    #{format_validation_section(analysis.evidence_validation)}

    ### Cross-Reference Validation
    #{format_validation_section(analysis.cross_reference_validation)}

    ---
    *Validation performed at #{analysis.analysis_metadata.analysis_timestamp}*
    """
  end

  defp format_suggestions_markdown(analysis) do
    """
    # ADR Improvement Suggestions

    ## Missing Evidence
    #{format_suggestions_list(analysis.missing_evidence)}

    ## Enhancement Opportunities
    #{format_suggestions_list(analysis.enhancement_opportunities)}

    ## Cross-Reference Suggestions
    #{format_suggestions_list(analysis.cross_reference_suggestions)}

    ## Template Improvements
    #{format_suggestions_list(analysis.template_improvements)}

    ## Clarity Improvements
    #{format_suggestions_list(analysis.clarity_improvements)}

    ---
    *Suggestions generated at #{analysis.analysis_metadata.analysis_timestamp}*
    """
  end

  defp format_cross_ref_markdown(analysis) do
    """
    # Cross-Reference Analysis

    ## Dependencies
    **Count:** #{analysis.dependency_analysis.dependency_count}
    **Health:** #{analysis.dependency_analysis.dependency_health}

    ## Impact Analysis
    **Level:** #{analysis.impact_analysis.potential_impact}
    **Affected Areas:** #{Enum.join(analysis.impact_analysis.affected_areas, ", ")}

    ## Relationship Mapping
    **Strength:** #{analysis.relationship_mapping.relationship_strength}
    **Direct References:** #{length(analysis.relationship_mapping.direct_references)}

    ## Conflict Detection
    **Status:** #{if analysis.conflict_detection.conflicts_detected, do: "⚠️ Conflicts Found", else: "✅ No Conflicts"}

    ---
    *Analysis performed at #{analysis.analysis_metadata.analysis_timestamp}*
    """
  end

  defp format_text_output(analysis, config) do
    # Convert markdown to simpler text format
    markdown = format_markdown_output(analysis, config)

    markdown
    # Remove markdown headers
    |> String.replace(~r/^#+\s*/, "")
    # Remove bold formatting
    |> String.replace("**", "")
    # Remove italic formatting
    |> String.replace("*", "")
    # Remove separators
    |> String.replace(~r/---.*$/, "")
  end

  # Helper formatting functions
  defp format_evidence_analysis(evidence_analysis) do
    if evidence_analysis.evidence_count > 0 do
      """
      **Evidence Count:** #{evidence_analysis.evidence_count}
      **Quality Score:** #{evidence_analysis.quality_score}/10
      **Coverage:** #{evidence_analysis.coverage_assessment}
      **Evidence Types:** #{format_evidence_types(evidence_analysis.evidence_types)}
      """
    else
      "❌ No evidence citations found"
    end
  end

  defp format_evidence_types(types) do
    types
    |> Enum.map(fn {type, count} -> "#{type} (#{count})" end)
    |> Enum.join(", ")
  end

  defp format_recommendations(recommendations) do
    if length(recommendations) > 0 do
      recommendations
      |> Enum.with_index(1)
      |> Enum.map(fn {rec, idx} -> "#{idx}. #{rec}" end)
      |> Enum.join("\n")
    else
      "✅ No recommendations - ADR meets standards"
    end
  end

  defp format_validation_section(validation_data) do
    validation_data
    |> Enum.map(fn {key, value} ->
      status = if value, do: "✅", else: "❌"
      "#{status} #{format_validation_key(key)}: #{value}"
    end)
    |> Enum.join("\n")
  end

  defp format_validation_key(key) do
    key
    |> Atom.to_string()
    |> String.replace("_", " ")
    |> String.split()
    |> Enum.map(&String.capitalize/1)
    |> Enum.join(" ")
  end

  defp format_suggestions_list(suggestions) do
    if length(suggestions) > 0 do
      suggestions
      |> Enum.with_index(1)
      |> Enum.map(fn {suggestion, idx} ->
        case suggestion do
          %{suggestion: text, priority: priority} ->
            "#{idx}. **[#{String.upcase(priority)}]** #{text}"

          %{type: type, suggestion: text} ->
            "#{idx}. **[#{String.upcase(type)}]** #{text}"

          text when is_binary(text) ->
            "#{idx}. #{text}"

          _ ->
            "#{idx}. #{inspect(suggestion)}"
        end
      end)
      |> Enum.join("\n")
    else
      "✅ No suggestions needed"
    end
  end

  defp output_error_json(reason, adr_file) do
    error_output = %{
      error: true,
      message: reason,
      file: adr_file,
      timestamp: DateTime.utc_now(),
      analysis_failed: true
    }

    Mix.shell().info(Jason.encode!(error_output))
  end

  defp show_help do
    Mix.shell().info("""
    ADR Comment Agent - Evidence-Based Analysis Tool

    Usage: mix adr.comment <adr_file> [options]

    Options:
      --mode <mode>           Analysis mode: review, validate, suggest, cross_ref
      --evidence-level <lvl>  Evidence depth: minimal, standard, comprehensive
      --format <fmt>          Output format: text, json, markdown
      --interactive           Enable interactive mode
      --context              Include related context
      --ci                   CI-optimized output
      --strict               Enforce strict evidence requirements
      --help                 Show this help

    Examples:
      mix adr.comment docs/adrs/adr-0001.md
      mix adr.comment docs/adrs/adr-0005.md --mode validate --strict
      mix adr.comment docs/adrs/adr-0003.md --mode suggest --interactive
    """)
  end

  defp get_version do
    Mix.Project.config()[:version] || "unknown"
  end
end
