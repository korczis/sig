defmodule Sig.MixProject do
  use Mix.Project

  def project do
    [
      app: :sig,
      version: "0.2.2",
      elixir: "~> 1.15",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      releases: releases(),
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      listeners: [Phoenix.CodeReloader],

      # Test Coverage
      test_coverage: [
        tool: ExCoveralls,
        threshold: 15,
        summary: [threshold: 15]
      ],
      preferred_cli_env: [
        coveralls: :test,
        "coveralls.detail": :test,
        "coveralls.html": :test,
        "coveralls.cobertura": :test
      ],

      # Docs
      name: "🧠 SIG - PRISMATIC MULTI-AGENT SYSTEM",
      source_url: "https://github.com/korczis/sig",
      homepage_url: "https://github.com/korczis/sig",
      docs: &docs/0
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {Sig.Application, []},
      extra_applications: [:logger, :runtime_tools, :os_mon]
    ]
  end

  def cli do
    [
      preferred_envs: [
        precommit: :dev,
        test: :test,
        "test.watch": :test
      ]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      # tidewave >= 0.6 no longer depends on req; igniter (unused here) has no release
      # accepting req 0.6 (<= 0.8.x need ~> 0.5, >= 0.8.6 need ~> 0.7)
      {:tidewave, "~> 0.6", only: [:dev]},
      {:phoenix, "~> 1.8.18"},
      {:phoenix_ecto, "~> 4.5"},
      # 3.14.x needs decimal ~> 3.0; 3.15 raises on unknown migration column options (own step)
      {:ecto_sql, "~> 3.14.0"},
      {:postgrex, ">= 0.22.4"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      {:phoenix_live_view, "~> 1.1.0"},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:phoenix_live_dashboard, "~> 0.8.3"},
      {:esbuild, "~> 0.10", runtime: Mix.env() == :dev},
      {:tailwind, "~> 0.3", runtime: Mix.env() == :dev},
      {:heroicons,
       github: "tailwindlabs/heroicons",
       tag: "v2.2.0",
       sparse: "optimized",
       app: false,
       compile: false,
       depth: 1},
      {:swoosh, "~> 1.31"},
      # 0.6.x until swoosh accepts 0.7 (swoosh 1.31: "~> 0.5.10 or ~> 0.6 or ~> 1.0")
      {:req, "~> 0.6.3"},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:telemetry_ui, "~> 4.1"},
      {:gettext, "~> 0.26"},
      {:jason, "~> 1.2"},
      {:sweet_xml, "~> 0.7"},
      {:floki, "~> 0.35"},
      {:open_api_spex, "~> 3.20"},
      {:dns_cluster, "~> 0.2.0"},
      {:bandit, "~> 1.15"},
      {:oban, "~> 2.18"},
      {:gen_lsp, "~> 0.6"},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false, warn_if_outdated: true},
      {:stream_data, "~> 1.4", only: [:dev, :test], runtime: false},

      # Documentation processing
      # earmark is retired with an unfixed XSS advisory (GHSA-52mm-h59v-f3c7)
      {:mdex, "~> 0.15.1"},
      {:toml, "~> 0.7"},

      # Code quality and security
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:sobelow, "~> 0.13", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},

      # Test coverage reporting
      {:excoveralls, "~> 0.18", only: :test},

      # Memento for Blackboard persistence (https://hexdocs.pm/memento/readme.html)
      {:memento, "~> 0.5.0", optional: true},

      # Fix sourceror compatibility with Elixir 1.18.3
      {:sourceror, "~> 1.8.2", override: true},

      # Performance and monitoring
      {:benchee, "~> 1.3", only: [:dev, :test], runtime: false},
      {:observer_cli, "~> 1.7", only: [:dev, :test], runtime: false},

      # Enhanced LiveDashboard plugins and profiling
      {:ecto_psql_extras, "~> 0.7", only: [:dev]},

      # Comprehensive telemetry and monitoring infrastructure
      {:broadway, "~> 1.1"},
      {:libcluster, "~> 3.4"},
      {:quantum, "~> 3.5", only: [:dev, :prod]},
      {:nebulex, "~> 2.6"},

      # Documentation ecosystem management
      {:file_system, "~> 1.0", only: [:dev, :test]},

      # Image processing and manipulation
      {:vix, "~> 0.26"},
      {:vega_lite_convert, "~> 0.6"}
    ]
  end

  # Configure releases according to Phoenix releases documentation
  defp releases do
    [
      sig: [
        steps: [:assemble],
        runtime_config_path: "config/runtime.exs"
      ]
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: [
        "deps.get",
        "ecto.setup",
        "assets.setup",
        "assets.build"
      ],
      "ecto.setup": [
        "ecto.create",
        "ecto.migrate",
        "run priv/repo/seeds.exs"
      ],
      "ecto.reset": [
        "ecto.drop",
        "ecto.setup"
      ],
      test: [
        "ecto.create --quiet",
        "ecto.migrate --quiet",
        "test"
      ],
      "assets.setup": [
        "tailwind.install --if-missing",
        "esbuild.install --if-missing"
      ],
      "assets.build": [
        "tailwind sig",
        "esbuild sig"
      ],
      "assets.deploy": [
        "tailwind sig --minify",
        "esbuild sig --minify",
        "phx.digest"
      ],
      precommit: [
        "compile --strict --all --force --warnings-as-errors",
        "deps.unlock --unused",
        "deps.audit",
        "format --check-formatted",
        "naming.validate --staged-only",
        "validate.dot.notation --strict",
        "validate --quiet --fail-fast --staged-only",
        "docs.validate --staged-only",
        "adr.validate --staged-only"
        # "sobelow --config .sobelow-conf",
        # "adr.cross_ref",
        # "adr.completeness",
        # "prompts.validate",
        # "test --cover",  # Temporarily disabled due to memory/database issues
        # "cmd mix env check"  # Temporarily disabled to focus on garden docs commit
      ],
      "test.ci": [
        "ecto.create --quiet",
        "ecto.migrate --quiet",
        "test"
      ],
      "validate.all": [
        "precommit",
        "cmd MIX_ENV=test mix test.ci"
      ],
      "check.all": [
        "precommit"
      ],
      "check.quick": [
        "compile --strict --all --force --warnings-as-errors",
        "format --check-formatted",
        "naming.validate",
        "credo --strict --only=warning,error",
        "test --max-failures=1"
      ],
      "dev.setup": [
        "env.setup"
      ],

      # Documentation and ADR management aliases (MANDATORY dot notation)
      "docs.validate": [
        "docs.validate"
      ],
      "docs.quick": [
        "docs.validate --quick"
      ],
      "docs.strict": [
        "docs.validate --strict"
      ],
      "docs.sync": [
        "docs.sync"
      ],
      "docs.ci": [
        "docs.validate --ci --format junit --output docs-validation-report.xml"
      ],
      "adr.validate": [
        "adr.validate"
      ],
      "adr.create": [
        "adr.create"
      ],
      "adr.comment": [
        "adr.comment"
      ],
      "adr.list": [
        "adr.list"
      ],
      "adr.ci": [
        "adr.validate --format junit --output adr-compliance-report.xml"
      ],

      # File naming convention validation aliases
      "naming.validate": [
        "naming.validate"
      ],
      "naming.report": [
        "naming.report"
      ],
      "naming.fix": [
        "naming.fix"
      ],
      "naming.staged": [
        "naming.validate --staged-only"
      ],
      "naming.ci": [
        "naming.validate --format junit --output naming-compliance-report.xml"
      ],

      # Quality assurance aliases (MANDATORY dot notation)
      "quality.full": [
        "check.all"
      ],
      "quality.quick": [
        "check.quick"
      ],
      "quality.ci": [
        "compile --strict --all --force --warnings-as-errors",
        "format --check-formatted",
        "validate --format junit --output umbrella-validation-report.xml --quiet",
        "naming.validate --format junit --output naming-compliance-report.xml",
        "credo --strict --format junit --output credo-report.xml",
        "docs.validate --ci --format junit --output docs-validation-report.xml",
        "adr.validate --format junit --output adr-compliance-report.xml",
        "test --cover"
      ],

      # Version management aliases (MANDATORY dot notation)
      "version.current": [
        "version.current"
      ],
      "version.bump": [
        "version.bump"
      ],
      "version.check": [
        "version.check"
      ],
      "version.tag": [
        "version.tag"
      ],

      # Development utilities (MANDATORY dot notation)
      "dev.setup": [
        "dev.setup"
      ],
      "health.check": [
        "health.check"
      ],

      # Tunnel utilities (MANDATORY dot notation)
      "tunnel.start": [
        "tunnel.start"
      ],
      "tunnel.demo": [
        "tunnel.start --subdomain prismatic-demo"
      ],
      "tunnel.dev": [
        "tunnel.start --subdomain prismatic-dev"
      ],

      # Release preparation aliases (MANDATORY dot notation)
      "release.validate": [
        "quality.full",
        "version.check",
        "changelog.validate"
      ],
      "changelog.generate": [
        "changelog.generate"
      ],
      "changelog.validate": [
        "changelog.validate"
      ],

      # Umbrella validation system aliases (MANDATORY dot notation)
      validate: [
        "validate"
      ],
      "validate.all": [
        "validate --include-only all"
      ],
      "validate.adr": [
        "validate.adr"
      ],
      "validate.naming": [
        "validate.naming"
      ],
      "validate.docs": [
        "validate.docs"
      ],
      "validate.changelog": [
        "validate.changelog"
      ],

      # Development workflow aliases
      "dev.validate": [
        "precommit"
      ],
      "dev.full_check": [
        "check.all"
      ]
    ]
  end

  defp docs do
    [
      # The main page in the docs
      # main: "readme",
      name: "🧠 SIG - PRISMATIC PHOENIX MULTI-AGENT SYSTEM",
      source_url: "https://github.com/korczis/sig",
      homepage_url: "https://github.com/korczis/sig",

      # Logo and branding
      # logo: "priv/static/images/sig-logo.png",

      # Enhanced visual theme and emoji-based organization
      api_reference: false,
      main: "readme",
      logo: nil,

      # Enhanced metadata with emoji branding
      language: "en",
      # HTML only: the app serves priv/static/docs/api, and nothing serves an EPUB.
      formatters: ["html"],
      output: "priv/static/docs/api",

      # Custom CSS and JavaScript for better branding
      before_closing_head_tag: fn _ ->
        # ExDoc 0.38's search reads this meta tag unconditionally (a TypeError on every page
        # without it); 10 is ExDoc's documented default
        """
        <meta name="exdoc:autocomplete-limit" content="10">
        <style>
        .sidebar-projectName { font-weight: bold; }
        .content h1::before { content: "🧠 "; }
        .content h2::before { content: "🔥 "; }
        .content h3::before { content: "⚡ "; }
        .content h4::before { content: "🔧 "; }
        .sidebar-listItem a[href*="adr-"]::before { content: "🏗️ "; }
        .sidebar-listItem a[href*="idea-"]::before { content: "💡 "; }
        .sidebar-listItem a[href*="feature-"]::before { content: "⭐ "; }
        .sidebar-listItem a[href*="requirement-"]::before { content: "📋 "; }
        .sidebar-listItem a[href*="mix-tasks"]::before { content: "🛠️ "; }
        /* Uppercase section titles in navigation */
        .sidebar-listItem:has(+ .sidebar-listItem .sidebar-listItemName) {
          text-transform: uppercase;
          font-weight: bold;
        }
        </style>
        """
      end,
      before_closing_body_tag: fn _ ->
        """
        <script>
        document.addEventListener('DOMContentLoaded', function() {
          // Add emoji prefixes to navigation items based on content
          const navItems = document.querySelectorAll('.sidebar-listItem');
          navItems.forEach(item => {
            const link = item.querySelector('a');
            if (link) {
              const text = link.textContent.toLowerCase();
              if (text.includes('adr-') && !text.includes('🏗️')) {
                link.textContent = '🏗️ ADR-' + link.textContent.replace(/adr-/i, '').toUpperCase();
              } else if (text.includes('idea-') && !text.includes('💡')) {
                link.textContent = '💡 IDEA-' + link.textContent.replace(/idea-/i, '').toUpperCase();
              } else if (text.includes('feature-') && !text.includes('⭐')) {
                link.textContent = '⭐ FEATURE-' + link.textContent.replace(/feature-/i, '').toUpperCase();
              } else if (text.includes('requirement-') && !text.includes('📋')) {
                link.textContent = '📋 REQUIREMENT-' + link.textContent.replace(/requirement-/i, '').toUpperCase();
              }
            }
          });

          // Ensure section headings are properly formatted with emojis and uppercase
          const sectionHeaders = document.querySelectorAll('.content h2, .content h3, .content h4');
          sectionHeaders.forEach(header => {
            if (!/^[\\u{1F300}-\\u{1FAFF}]/u.test(header.textContent)) {
              // Add appropriate emoji based on header level
              const level = header.tagName.toLowerCase();
              let emoji = '';
              switch(level) {
                case 'h2': emoji = '🔥 '; break;
                case 'h3': emoji = '⚡ '; break;
                case 'h4': emoji = '🔧 '; break;
              }
              // Capitalize first letter of each word
              const words = header.textContent.split(' ');
              const capitalizedText = words.map(word =>
                word.charAt(0).toUpperCase() + word.slice(1).toLowerCase()
              ).join(' ');
              header.textContent = emoji + capitalizedText;
            }
          });
        });
        </script>
        """
      end,

      # Dynamic documentation discovery
      extras: documentation_extras(),
      groups_for_extras: organize_documentation_groups(),

      # Module groups for better API organization
      groups_for_modules: [
        # Core Application
        "Core Application": [
          Sig,
          Sig.Application,
          Sig.Repo
        ],

        # Web Layer
        "Web Layer": [
          SigWeb,
          SigWeb.Router,
          SigWeb.Endpoint,
          SigWeb.UserAuth,
          SigWeb.Telemetry
        ],

        # LiveView Components
        LiveView: [
          ~r/SigWeb.*Live$/,
          ~r/SigWeb.*Component$/
        ],

        # Mix Tasks - Core
        "Mix Tasks: Core": [
          ~r/Mix.Tasks.Adr/,
          ~r/Mix.Tasks.Docs/,
          ~r/Mix.Tasks.Naming/
        ],

        # Mix Tasks - Development
        "Mix Tasks: Development": [
          ~r/Mix.Tasks.Dev/,
          ~r/Mix.Tasks.Health/,
          ~r/Mix.Tasks.Version/
        ],

        # Mix Tasks - Validation
        "Mix Tasks: Validation": [
          ~r/Mix.Tasks.Validate/
        ],

        # Mix Tasks - Ideas System
        "Mix Tasks: Ideas System": [
          ~r/Mix.Tasks.Ideas/
        ],

        # Mix Tasks - Prompts System
        "Mix Tasks: Prompts": [
          ~r/Mix.Tasks.Prompts/
        ],

        # Mix Tasks - Release Management
        "Mix Tasks: Release": [
          ~r/Mix.Tasks.Changelog/,
          ~r/Mix.Tasks.Release/
        ],

        # Blackboard System
        "Blackboard System": [
          ~r/^Blackboard(\.|$)/,
          ~r/Sig.Blackboard/
        ],

        # Utilities & Helpers
        "Utilities & Helpers": [
          ~r/Sig.Utils/,
          ~r/Sig.Helpers/
        ]
      ],

      # Enhanced metadata and configuration
      authors: ["Tomas Korcak"],

      # Search and navigation improvements
      skip_undefined_reference_warnings_on: [
        "CHANGELOG.md",
        "docs/garden/README.md"
      ],

      # Enhanced sidebar and navigation
      # AGENTS.md and CLAUDE.md link to `.ai/` from a Majordomus-generated region, which is
      # never hand-edited; this page answers that link inside the ExDoc output
      assets: %{"priv/docs_assets/ai" => ".ai"},
      nest_modules_by_prefix: [
        Blackboard,
        Mix.Tasks,
        SigWeb,
        Sig
      ],

      # Filter private modules from documentation
      filter_modules: fn module, _metadata ->
        case to_string(module) do
          "Elixir." <> name ->
            # Sig modules, Mix.Tasks and the top-level Blackboard namespace (ADR-0010), whose
            # modules the guides link to
            String.starts_with?(name, "Sig") or String.starts_with?(name, "Mix.Tasks") or
              name == "Blackboard" or String.starts_with?(name, "Blackboard.")

          _ ->
            false
        end
      end,

      # Enhanced source linking
      source_url_pattern: "https://github.com/korczis/sig/blob/main/%{path}#L%{line}"

      # JavaScript and CSS customization paths
      # proglang: "elixir",
      # before_closing_head_tag: &docs_before_closing_head_tag/1,
      # before_closing_body_tag: &docs_before_closing_body_tag/1
    ]
  end

  # ExDoc resolves a Markdown link to an extra by its base name alone, and of the extras that
  # share one the last listed wins. The root README is listed last, so every `README.md` link
  # (most of them mean the root, some from Majordomus-generated text that is never hand-edited)
  # opens the root README's page; a link to docs/README.md or docs/garden/README.md uses its
  # GitHub URL in the Markdown source.
  @doc false
  def documentation_extras do
    {root_readme, others} =
      discover_documentation_files()
      |> Enum.map(&documentation_extra/1)
      |> Enum.split_with(&(&1 == documentation_extra("README.md")))

    others ++ root_readme
  end

  # Several extras share a base name (README.md in the root, docs/ and docs/garden/). ExDoc
  # would number them readme-1, readme-2, ..., so `main: "readme"` would point at no page.
  # The root README keeps "readme"; every other one is named after its path.
  @doc false
  def documentation_extra("README.md"), do: {"README.md", [filename: "readme"]}

  def documentation_extra(path) do
    if Path.basename(path) == "README.md" do
      filename =
        path
        |> Path.rootname()
        |> String.downcase()
        |> String.replace(~r/[^a-z0-9]+/, "-")

      {path, [filename: filename]}
    else
      path
    end
  end

  # Dynamic documentation discovery functions
  defp discover_documentation_files do
    root_files = discover_root_markdown_files()
    adr_files = discover_adr_files()
    ideas_files = discover_ideas_files()
    feature_files = discover_feature_files()
    requirement_files = discover_requirement_files()
    docs_files = discover_docs_markdown_files()
    garden_files = discover_garden_files()

    root_files ++
      adr_files ++ ideas_files ++ feature_files ++ requirement_files ++ docs_files ++ garden_files
  end

  defp discover_root_markdown_files do
    Path.wildcard("*.md")
    |> Enum.sort()
  end

  defp discover_adr_files do
    Path.wildcard("docs/adrs/adr-*.md")
    |> Enum.sort()
  end

  defp discover_ideas_files do
    Path.wildcard("docs/ideas/idea-*.md")
    |> Enum.sort()
  end

  defp discover_feature_files do
    Path.wildcard("docs/features/feature-*.md")
    |> Enum.sort()
  end

  defp discover_requirement_files do
    Path.wildcard("docs/requirements/requirement-*.md")
    |> Enum.sort()
  end

  defp discover_docs_markdown_files do
    core_docs =
      Path.wildcard("docs/*.md")
      |> Enum.reject(&String.contains?(&1, "/adrs/"))
      |> Enum.sort()

    core_docs
  end

  defp discover_garden_files do
    Path.wildcard("docs/garden/*.md")
    |> Enum.sort()
  end

  defp organize_documentation_groups do
    root_files = discover_root_markdown_files()
    adr_files = discover_adr_files()
    ideas_files = discover_ideas_files()
    feature_files = discover_feature_files()
    requirement_files = discover_requirement_files()
    docs_files = discover_docs_markdown_files()
    garden_files = discover_garden_files()

    groups = []

    # Core Project - prioritized files
    core_files =
      Enum.filter(root_files, fn file ->
        file in ["README.md", "AGENTS.md", "PLAN.md"]
      end)

    groups = if core_files != [], do: groups ++ [{"📋 CORE PROJECT", core_files}], else: groups

    # Architecture Decision Records
    groups =
      if adr_files != [],
        do: groups ++ [{"🏗️ ARCHITECTURE DECISION RECORDS", adr_files}],
        else: groups

    # Ideas & Innovation
    groups =
      if ideas_files != [],
        do: groups ++ [{"💡 IDEAS & INNOVATION", ideas_files}],
        else: groups

    # Features & Implementation
    groups =
      if feature_files != [],
        do: groups ++ [{"⭐ FEATURES & IMPLEMENTATION", feature_files}],
        else: groups

    # Requirements & Specifications
    groups =
      if requirement_files != [],
        do: groups ++ [{"📋 REQUIREMENTS & SPECIFICATIONS", requirement_files}],
        else: groups

    # Development & Tooling
    tooling_files =
      Enum.filter(root_files ++ docs_files, fn file ->
        String.contains?(file, "TOOLING") or
          String.contains?(file, "ENVIRONMENT") or
          String.contains?(file, "CI_CD")
      end)

    groups =
      if tooling_files != [],
        do: groups ++ [{"🔧 DEVELOPMENT & TOOLING", tooling_files}],
        else: groups

    # Garden System
    garden_files_with_root =
      Enum.filter(root_files, &String.contains?(&1, "GARDEN")) ++ garden_files

    groups =
      if garden_files_with_root != [],
        do: groups ++ [{"🌱 GARDEN SYSTEM", garden_files_with_root}],
        else: groups

    # Version Management
    version_files =
      Enum.filter(root_files, fn file ->
        String.contains?(file, "CHANGELOG") or String.contains?(file, "VERSION")
      end)

    groups =
      if version_files != [],
        do: groups ++ [{"📦 VERSION MANAGEMENT", version_files}],
        else: groups

    # Analysis & Reports
    analysis_files =
      Enum.filter(root_files, fn file ->
        String.contains?(file, "COMMIT") or
          String.contains?(file, "PIPELINE") or
          String.contains?(file, "ANALYSIS") or
          String.contains?(file, "REPORT")
      end)

    groups =
      if analysis_files != [],
        do: groups ++ [{"📊 ANALYSIS & REPORTS", analysis_files}],
        else: groups

    # Project Management
    mgmt_files =
      Enum.filter(root_files, fn file ->
        file in ["MVP.md"] or String.contains?(file, "PROJECT")
      end)

    groups =
      if mgmt_files != [], do: groups ++ [{"📋 PROJECT MANAGEMENT", mgmt_files}], else: groups

    # Legal & Licensing - prioritize LICENSE.md over other license files
    legal_files =
      Enum.filter(root_files, fn file ->
        file in ["LICENSE.md", "GHL.md"]
      end)
      |> Enum.sort_by(fn
        "LICENSE.md" -> 0
        "GHL.md" -> 1
        _ -> 2
      end)

    groups =
      if legal_files != [], do: groups ++ [{"⚖️ LEGAL & LICENSING", legal_files}], else: groups

    # Uncategorized - catch remaining files
    categorized_files = groups |> Enum.flat_map(fn {_, files} -> files end)

    uncategorized =
      ((root_files ++ docs_files) -- categorized_files)
      |> Enum.reject(fn file ->
        # Skip files already in specific categories
        Enum.any?(categorized_files, &(&1 == file))
      end)

    groups =
      if uncategorized != [],
        do: groups ++ [{"📄 ADDITIONAL DOCUMENTATION", uncategorized}],
        else: groups

    groups
  end
end
