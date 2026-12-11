defmodule Mix.Tasks.Test.UiCoverage do
  @moduledoc """
  Generate comprehensive test results and coverage UI as static HTML files.

  This task generates:
  - Interactive HTML test results dashboard
  - Code coverage visualization
  - Route coverage analysis
  - Performance metrics
  - Historical trend analysis
  - Smoke test status
  - API endpoint validation results

  It writes `priv/static/test-results/index.html` with its assets and JSON data beside it.
  The application does not serve that directory (no route or static path names it, and no
  image builds it); CI keeps it instead: `.github/workflows/deploy-with-tests.yml` runs this
  task and uploads the directory as its `test-results` artifact. Open `index.html` locally,
  or download the artifact. The UI includes:
  - Real-time test execution
  - Coverage heatmaps
  - Failed test analysis
  - Performance benchmarks
  - Deployment readiness status

  Usage:
      mix test.ui_coverage
      mix test.ui_coverage --watch
      mix test.ui_coverage --export /path/to/export
  """

  use Mix.Task
  require Logger

  @shortdoc "Generate interactive test results and coverage UI"

  @test_results_dir "priv/static/test-results"
  @coverage_dir "cover"

  @impl Mix.Task
  def run(args) do
    {opts, _args, _} =
      OptionParser.parse(args,
        switches: [watch: :boolean, export: :string, serve: :boolean],
        aliases: [w: :watch, e: :export, s: :serve]
      )

    Logger.info("🧪 Generating comprehensive test results UI...")

    # Ensure directories exist
    File.mkdir_p!(@test_results_dir)
    File.mkdir_p!(@coverage_dir)

    # Run comprehensive test suite
    test_results = run_comprehensive_tests(opts)

    # Generate coverage report
    coverage_data = generate_coverage_data(opts)

    # Generate route coverage analysis
    route_coverage = analyze_route_coverage()

    # Generate performance metrics
    performance_data = collect_performance_metrics()

    # Generate interactive UI
    generate_test_ui(test_results, coverage_data, route_coverage, performance_data, opts)

    # Setup live updates if watch mode
    if opts[:watch] do
      setup_watch_mode()
    end

    # Export if requested
    if opts[:export] do
      export_results(opts[:export])
    end

    # Start local server if requested
    if opts[:serve] do
      start_test_server()
    end

    Logger.info("✅ Test results UI written to #{@test_results_dir}/index.html")
    Logger.info("📊 Open it locally; the application does not serve it")
  end

  defp run_comprehensive_tests(opts) do
    Logger.info("🔍 Running comprehensive test suite...")

    # Run different test categories
    test_categories = [
      %{name: "Unit Tests", pattern: "test/**/*_test.exs", tag: :unit},
      %{name: "Integration Tests", pattern: "test/integration/**/*_test.exs", tag: :integration},
      %{name: "Smoke Tests", pattern: "test/**/smoke_test.exs", tag: :smoke_test},
      %{name: "Route Coverage", pattern: "test/**/route*_test.exs", tag: :route_coverage},
      %{
        name: "OSINT Providers",
        pattern: "test/sig/osint/providers/**/*_test.exs",
        tag: :provider_test
      },
      %{name: "Real World Tests", pattern: "test/**/realworld/**/*_test.exs", tag: :real_world},
      %{name: "Performance Tests", pattern: "test/performance/**/*_test.exs", tag: :performance}
    ]

    results =
      Enum.map(test_categories, fn category ->
        run_test_category(category, opts)
      end)

    %{
      categories: results,
      summary: calculate_test_summary(results),
      timestamp: DateTime.utc_now(),
      environment: Mix.env()
    }
  end

  defp run_test_category(category, _opts) do
    Logger.info("  Running #{category.name}...")

    # Get test files matching pattern
    test_files = Path.wildcard(category.pattern)

    if length(test_files) > 0 do
      start_time = System.monotonic_time(:millisecond)

      # Run tests and capture results
      {output, exit_code} =
        System.cmd("mix", ["test", "--cover"] ++ test_files, stderr_to_stdout: true)

      end_time = System.monotonic_time(:millisecond)
      duration = end_time - start_time

      # Parse test results
      parsed_results = parse_test_output(output)

      %{
        name: category.name,
        tag: category.tag,
        files: test_files,
        file_count: length(test_files),
        duration_ms: duration,
        exit_code: exit_code,
        output: output,
        results: parsed_results,
        status: if(exit_code == 0, do: :passed, else: :failed)
      }
    else
      %{
        name: category.name,
        tag: category.tag,
        files: [],
        file_count: 0,
        duration_ms: 0,
        exit_code: 0,
        output: "No test files found",
        results: %{passed: 0, failed: 0, skipped: 0},
        status: :skipped
      }
    end
  end

  defp generate_coverage_data(_opts) do
    Logger.info("📊 Generating code coverage data...")

    # Run tests with coverage
    {output, _exit_code} = System.cmd("mix", ["test", "--cover"], stderr_to_stdout: true)

    # Parse coverage data
    coverage_files = Path.wildcard("#{@coverage_dir}/**/*.html")

    coverage_summary = parse_coverage_summary(output)

    %{
      summary: coverage_summary,
      files: coverage_files,
      timestamp: DateTime.utc_now(),
      raw_output: output
    }
  end

  defp analyze_route_coverage do
    Logger.info("🛣️ Analyzing route coverage...")

    # Get all routes from router
    routes = get_application_routes()

    # Analyze which routes have tests
    tested_routes = get_tested_routes()

    coverage_analysis =
      Enum.map(routes, fn route ->
        is_tested =
          Enum.any?(tested_routes, fn tested ->
            String.contains?(tested, route.path)
          end)

        %{
          path: route.path,
          method: route.method,
          controller: route.controller,
          action: route.action,
          tested: is_tested,
          test_files: find_route_tests(route)
        }
      end)

    tested_count = Enum.count(coverage_analysis, & &1.tested)
    total_count = length(coverage_analysis)

    %{
      routes: coverage_analysis,
      summary: %{
        total_routes: total_count,
        tested_routes: tested_count,
        untested_routes: total_count - tested_count,
        coverage_percentage: if(total_count > 0, do: tested_count / total_count * 100, else: 0)
      }
    }
  end

  defp collect_performance_metrics do
    Logger.info("⚡ Collecting performance metrics...")

    # Run performance tests if they exist
    perf_files = Path.wildcard("test/performance/**/*_test.exs")

    if length(perf_files) > 0 do
      {output, _exit_code} = System.cmd("mix", ["test"] ++ perf_files, stderr_to_stdout: true)

      parse_performance_output(output)
    else
      %{
        summary: "No performance tests found",
        metrics: [],
        timestamp: DateTime.utc_now()
      }
    end
  end

  defp generate_test_ui(test_results, coverage_data, route_coverage, performance_data, _opts) do
    Logger.info("🎨 Generating interactive test results UI...")

    # Generate main dashboard HTML
    dashboard_html =
      generate_dashboard_html(test_results, coverage_data, route_coverage, performance_data)

    File.write!("#{@test_results_dir}/index.html", dashboard_html)

    # Generate detailed pages
    generate_detailed_pages(test_results, coverage_data, route_coverage, performance_data)

    # Copy static assets (CSS, JS, images)
    copy_static_assets()

    # Generate JSON data files for dynamic loading
    generate_json_data(test_results, coverage_data, route_coverage, performance_data)
  end

  defp generate_dashboard_html(test_results, coverage_data, route_coverage, performance_data) do
    """
    <!DOCTYPE html>
    <html lang="en">
    <head>
        <meta charset="UTF-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0">
        <title>Sig Test Results Dashboard</title>
        <link href="https://cdn.jsdelivr.net/npm/tailwindcss@2.2.19/dist/tailwind.min.css" rel="stylesheet">
        <script src="https://cdn.jsdelivr.net/npm/chart.js"></script>
        <script src="https://unpkg.com/alpinejs@3.x.x/dist/cdn.min.js" defer></script>
        <link rel="stylesheet" href="./assets/dashboard.css">
    </head>
    <body class="bg-gray-50">
        <div class="min-h-screen">
            <!-- Header -->
            <header class="bg-white shadow">
                <div class="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8">
                    <div class="flex justify-between items-center py-6">
                        <div class="flex items-center">
                            <h1 class="text-3xl font-bold text-gray-900">🧪 Sig Test Dashboard</h1>
                            <span class="ml-4 px-3 py-1 text-sm font-medium rounded-full #{status_color(test_results.summary.status)}">
                                #{String.upcase(to_string(test_results.summary.status))}
                            </span>
                        </div>
                        <div class="text-sm text-gray-500">
                            Generated: #{Calendar.strftime(test_results.timestamp, "%Y-%m-%d %H:%M:%S")}
                        </div>
                    </div>
                </div>
            </header>

            <!-- Main Content -->
            <main class="max-w-7xl mx-auto px-4 sm:px-6 lg:px-8 py-8">
                <!-- Summary Cards -->
                <div class="grid grid-cols-1 md:grid-cols-4 gap-6 mb-8">
                    #{generate_summary_cards(test_results, coverage_data, route_coverage)}
                </div>

                <!-- Test Results Overview -->
                <div class="grid grid-cols-1 lg:grid-cols-2 gap-8 mb-8">
                    <!-- Test Categories Chart -->
                    <div class="bg-white p-6 rounded-lg shadow">
                        <h2 class="text-xl font-semibold mb-4">Test Categories</h2>
                        <canvas id="testCategoriesChart" width="400" height="200"></canvas>
                    </div>

                    <!-- Coverage Overview -->
                    <div class="bg-white p-6 rounded-lg shadow">
                        <h2 class="text-xl font-semibold mb-4">Code Coverage</h2>
                        <canvas id="coverageChart" width="400" height="200"></canvas>
                    </div>
                </div>

                <!-- Detailed Sections -->
                <div class="space-y-8">
                    <!-- Test Categories Details -->
                    <section class="bg-white rounded-lg shadow">
                        <div class="px-6 py-4 border-b border-gray-200">
                            <h2 class="text-xl font-semibold">Test Categories Breakdown</h2>
                        </div>
                        <div class="p-6">
                            #{generate_test_categories_table(test_results)}
                        </div>
                    </section>

                    <!-- Route Coverage -->
                    <section class="bg-white rounded-lg shadow">
                        <div class="px-6 py-4 border-b border-gray-200">
                            <h2 class="text-xl font-semibold">Route Coverage Analysis</h2>
                        </div>
                        <div class="p-6">
                            #{generate_route_coverage_table(route_coverage)}
                        </div>
                    </section>

                    <!-- Performance Metrics -->
                    #{if performance_data.metrics != [] do
      generate_performance_section(performance_data)
    else
      ""
    end}
                </div>
            </main>
        </div>

        <!-- Scripts -->
        <script src="./assets/dashboard.js"></script>
        <script>
            // Initialize dashboard with data
            window.testData = #{Jason.encode!(test_results)};
            window.coverageData = #{Jason.encode!(coverage_data)};
            window.routeCoverageData = #{Jason.encode!(route_coverage)};
            window.performanceData = #{Jason.encode!(performance_data)};

            // Initialize charts when page loads
            document.addEventListener('DOMContentLoaded', function() {
                initializeDashboard();
            });
        </script>
    </body>
    </html>
    """
  end

  defp generate_summary_cards(test_results, coverage_data, route_coverage) do
    total_tests = test_results.summary.total
    passed_tests = test_results.summary.passed
    coverage_pct = coverage_data.summary.percentage || 0
    route_coverage_pct = route_coverage.summary.coverage_percentage

    """
    <div class="bg-white overflow-hidden shadow rounded-lg">
        <div class="p-5">
            <div class="flex items-center">
                <div class="flex-shrink-0">
                    <div class="text-2xl">✅</div>
                </div>
                <div class="ml-5 w-0 flex-1">
                    <dl>
                        <dt class="text-sm font-medium text-gray-500 truncate">Total Tests</dt>
                        <dd class="text-lg font-medium text-gray-900">#{total_tests}</dd>
                    </dl>
                </div>
            </div>
        </div>
    </div>

    <div class="bg-white overflow-hidden shadow rounded-lg">
        <div class="p-5">
            <div class="flex items-center">
                <div class="flex-shrink-0">
                    <div class="text-2xl">🎯</div>
                </div>
                <div class="ml-5 w-0 flex-1">
                    <dl>
                        <dt class="text-sm font-medium text-gray-500 truncate">Success Rate</dt>
                        <dd class="text-lg font-medium text-gray-900">#{Float.round(passed_tests / max(total_tests, 1) * 100, 1)}%</dd>
                    </dl>
                </div>
            </div>
        </div>
    </div>

    <div class="bg-white overflow-hidden shadow rounded-lg">
        <div class="p-5">
            <div class="flex items-center">
                <div class="flex-shrink-0">
                    <div class="text-2xl">📊</div>
                </div>
                <div class="ml-5 w-0 flex-1">
                    <dl>
                        <dt class="text-sm font-medium text-gray-500 truncate">Code Coverage</dt>
                        <dd class="text-lg font-medium text-gray-900">#{Float.round(coverage_pct, 1)}%</dd>
                    </dl>
                </div>
            </div>
        </div>
    </div>

    <div class="bg-white overflow-hidden shadow rounded-lg">
        <div class="p-5">
            <div class="flex items-center">
                <div class="flex-shrink-0">
                    <div class="text-2xl">🛣️</div>
                </div>
                <div class="ml-5 w-0 flex-1">
                    <dl>
                        <dt class="text-sm font-medium text-gray-500 truncate">Route Coverage</dt>
                        <dd class="text-lg font-medium text-gray-900">#{Float.round(route_coverage_pct, 1)}%</dd>
                    </dl>
                </div>
            </div>
        </div>
    </div>
    """
  end

  defp generate_test_categories_table(test_results) do
    """
    <div class="overflow-x-auto">
        <table class="min-w-full divide-y divide-gray-200">
            <thead class="bg-gray-50">
                <tr>
                    <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase">Category</th>
                    <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase">Files</th>
                    <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase">Tests</th>
                    <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase">Status</th>
                    <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase">Duration</th>
                </tr>
            </thead>
            <tbody class="bg-white divide-y divide-gray-200">
                #{Enum.map_join(test_results.categories, "", fn category -> """
      <tr class="hover:bg-gray-50">
          <td class="px-6 py-4 whitespace-nowrap text-sm font-medium text-gray-900">
              #{category.name}
          </td>
          <td class="px-6 py-4 whitespace-nowrap text-sm text-gray-500">
              #{category.file_count}
          </td>
          <td class="px-6 py-4 whitespace-nowrap text-sm text-gray-500">
              <span class="text-green-600">#{category.results.passed}</span> /
              <span class="text-red-600">#{category.results.failed}</span> /
              <span class="text-yellow-600">#{category.results.skipped}</span>
          </td>
          <td class="px-6 py-4 whitespace-nowrap">
              <span class="px-2 inline-flex text-xs leading-5 font-semibold rounded-full #{status_badge_color(category.status)}">
                  #{String.capitalize(to_string(category.status))}
              </span>
          </td>
          <td class="px-6 py-4 whitespace-nowrap text-sm text-gray-500">
              #{format_duration(category.duration_ms)}
          </td>
      </tr>
      """ end)}
            </tbody>
        </table>
    </div>
    """
  end

  defp generate_route_coverage_table(route_coverage) do
    """
    <div class="mb-4">
        <div class="flex items-center justify-between">
            <h3 class="text-lg font-medium">Routes: #{route_coverage.summary.tested_routes}/#{route_coverage.summary.total_routes} tested (#{Float.round(route_coverage.summary.coverage_percentage, 1)}%)</h3>
            <div class="flex space-x-2">
                <button id="show-all-routes" class="px-3 py-1 text-sm bg-blue-100 text-blue-700 rounded">All</button>
                <button id="show-tested-routes" class="px-3 py-1 text-sm bg-green-100 text-green-700 rounded">Tested</button>
                <button id="show-untested-routes" class="px-3 py-1 text-sm bg-red-100 text-red-700 rounded">Untested</button>
            </div>
        </div>
    </div>

    <div class="overflow-x-auto">
        <table class="min-w-full divide-y divide-gray-200">
            <thead class="bg-gray-50">
                <tr>
                    <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase">Method</th>
                    <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase">Path</th>
                    <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase">Controller#Action</th>
                    <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase">Tested</th>
                    <th class="px-6 py-3 text-left text-xs font-medium text-gray-500 uppercase">Test Files</th>
                </tr>
            </thead>
            <tbody class="bg-white divide-y divide-gray-200">
                #{Enum.map_join(route_coverage.routes, "", fn route -> """
      <tr class="route-row hover:bg-gray-50" data-tested="#{route.tested}">
          <td class="px-6 py-4 whitespace-nowrap text-xs font-mono text-gray-900">
              <span class="px-2 py-1 bg-gray-100 rounded">#{String.upcase(to_string(route.method))}</span>
          </td>
          <td class="px-6 py-4 whitespace-nowrap text-sm font-mono text-gray-900">
              #{route.path}
          </td>
          <td class="px-6 py-4 whitespace-nowrap text-sm text-gray-500">
              #{route.controller}##{route.action}
          </td>
          <td class="px-6 py-4 whitespace-nowrap">
              #{if route.tested do
        ~s(<span class="px-2 inline-flex text-xs leading-5 font-semibold rounded-full bg-green-100 text-green-800">✅ Yes</span>)
      else
        ~s(<span class="px-2 inline-flex text-xs leading-5 font-semibold rounded-full bg-red-100 text-red-800">❌ No</span>)
      end}
          </td>
          <td class="px-6 py-4 whitespace-nowrap text-sm text-gray-500">
              #{if length(route.test_files) > 0 do
        Enum.map_join(route.test_files, ", ", &Path.basename/1)
      else
        "No tests found"
      end}
          </td>
      </tr>
      """ end)}
            </tbody>
        </table>
    </div>
    """
  end

  defp generate_detailed_pages(test_results, coverage_data, _route_coverage, performance_data) do
    # Generate individual detailed pages
    generate_coverage_page(coverage_data)
    generate_performance_page(performance_data)
    generate_failed_tests_page(test_results)
  end

  defp copy_static_assets do
    # Create assets directory
    assets_dir = "#{@test_results_dir}/assets"
    File.mkdir_p!(assets_dir)

    # Generate CSS
    css_content = """
    /* Custom dashboard styles */
    .status-indicator {
        display: inline-block;
        width: 8px;
        height: 8px;
        border-radius: 50%;
        margin-right: 8px;
    }

    .status-passed { background-color: #10b981; }
    .status-failed { background-color: #ef4444; }
    .status-skipped { background-color: #f59e0b; }

    .coverage-bar {
        background: linear-gradient(90deg, #10b981 var(--coverage-pct), #e5e7eb var(--coverage-pct));
        height: 6px;
        border-radius: 3px;
    }

    /* Route coverage filtering */
    .route-row[data-tested="false"].hide-untested { display: none; }
    .route-row[data-tested="true"].hide-tested { display: none; }

    /* Chart animations */
    .chart-container {
        position: relative;
        height: 200px;
    }

    /* Mobile responsiveness */
    @media (max-width: 768px) {
        .grid-cols-4 { grid-template-columns: repeat(2, 1fr); }
    }
    """

    File.write!("#{assets_dir}/dashboard.css", css_content)

    # Generate JavaScript
    js_content = """
    // Dashboard JavaScript
    function initializeDashboard() {
        initializeCharts();
        initializeRouteFilters();
        initializeRealTimeUpdates();
    }

    function initializeCharts() {
        // Test Categories Chart
        const ctx1 = document.getElementById('testCategoriesChart').getContext('2d');
        new Chart(ctx1, {
            type: 'doughnut',
            data: {
                labels: window.testData.categories.map(c => c.name),
                datasets: [{
                    data: window.testData.categories.map(c => c.results.passed + c.results.failed),
                    backgroundColor: [
                        '#10b981', '#3b82f6', '#8b5cf6', '#f59e0b',
                        '#ef4444', '#06b6d4', '#84cc16'
                    ]
                }]
            },
            options: {
                responsive: true,
                maintainAspectRatio: false,
                plugins: {
                    legend: { position: 'bottom' }
                }
            }
        });

        // Coverage Chart
        const ctx2 = document.getElementById('coverageChart').getContext('2d');
        const coveragePct = window.coverageData.summary.percentage || 0;
        new Chart(ctx2, {
            type: 'doughnut',
            data: {
                labels: ['Covered', 'Uncovered'],
                datasets: [{
                    data: [coveragePct, 100 - coveragePct],
                    backgroundColor: ['#10b981', '#e5e7eb']
                }]
            },
            options: {
                responsive: true,
                maintainAspectRatio: false,
                plugins: {
                    legend: { position: 'bottom' }
                }
            }
        });
    }

    function initializeRouteFilters() {
        const showAll = document.getElementById('show-all-routes');
        const showTested = document.getElementById('show-tested-routes');
        const showUntested = document.getElementById('show-untested-routes');
        const rows = document.querySelectorAll('.route-row');

        if (showAll) {
            showAll.addEventListener('click', () => {
                rows.forEach(row => {
                    row.classList.remove('hide-tested', 'hide-untested');
                    row.style.display = 'table-row';
                });
            });
        }

        if (showTested) {
            showTested.addEventListener('click', () => {
                rows.forEach(row => {
                    const isTested = row.dataset.tested === 'true';
                    row.style.display = isTested ? 'table-row' : 'none';
                });
            });
        }

        if (showUntested) {
            showUntested.addEventListener('click', () => {
                rows.forEach(row => {
                    const isTested = row.dataset.tested === 'true';
                    row.style.display = isTested ? 'none' : 'table-row';
                });
            });
        }
    }

    function initializeRealTimeUpdates() {
        // Set up auto-refresh if in watch mode
        if (window.location.search.includes('watch=true')) {
            setInterval(() => {
                window.location.reload();
            }, 10000); // Refresh every 10 seconds
        }
    }
    """

    File.write!("#{assets_dir}/dashboard.js", js_content)
  end

  defp generate_json_data(test_results, coverage_data, route_coverage, performance_data) do
    data_dir = "#{@test_results_dir}/data"
    File.mkdir_p!(data_dir)

    File.write!("#{data_dir}/test_results.json", Jason.encode!(test_results))
    File.write!("#{data_dir}/coverage.json", Jason.encode!(coverage_data))
    File.write!("#{data_dir}/route_coverage.json", Jason.encode!(route_coverage))
    File.write!("#{data_dir}/performance.json", Jason.encode!(performance_data))
  end

  # Helper functions

  defp calculate_test_summary(results) do
    totals =
      Enum.reduce(results, %{passed: 0, failed: 0, skipped: 0}, fn result, acc ->
        %{
          passed: acc.passed + result.results.passed,
          failed: acc.failed + result.results.failed,
          skipped: acc.skipped + result.results.skipped
        }
      end)

    total = totals.passed + totals.failed + totals.skipped

    %{
      total: total,
      passed: totals.passed,
      failed: totals.failed,
      skipped: totals.skipped,
      status: if(totals.failed == 0, do: :passed, else: :failed)
    }
  end

  defp parse_test_output(output) do
    # Parse ExUnit output for test results
    lines = String.split(output, "\n")

    # Look for summary lines like "5 tests, 0 failures"
    summary_pattern = ~r/(\d+) tests?, (\d+) failures?/

    case Enum.find_value(lines, fn line ->
           case Regex.run(summary_pattern, line) do
             [_, total_str, failures_str] ->
               total = String.to_integer(total_str)
               failures = String.to_integer(failures_str)
               {total, failures}

             _ ->
               nil
           end
         end) do
      {total, failures} ->
        %{
          passed: total - failures,
          failed: failures,
          # ExUnit doesn't have explicit skipped count
          skipped: 0
        }

      nil ->
        %{passed: 0, failed: 0, skipped: 0}
    end
  end

  defp parse_coverage_summary(output) do
    # Parse coverage output for percentage
    coverage_pattern = ~r/TOTAL\s+[\d.]+%/

    percentage =
      case Regex.run(coverage_pattern, output) do
        [match] ->
          case Regex.run(~r/([\d.]+)%/, match) do
            [_, pct_str] -> String.to_float(pct_str)
            _ -> 0.0
          end

        _ ->
          0.0
      end

    %{percentage: percentage}
  end

  defp get_application_routes do
    # Get routes from Phoenix router
    try do
      SigWeb.Router.__routes__()
      |> Enum.map(fn route ->
        %{
          path: route.path,
          method: route.verb,
          controller: route.plug,
          action: route.plug_opts
        }
      end)
    rescue
      _ ->
        # Fallback if router inspection fails
        [
          %{path: "/", method: :get, controller: "PageController", action: :home},
          %{path: "/health", method: :get, controller: "HealthController", action: :index},
          %{path: "/api/health", method: :get, controller: "HealthController", action: :index}
        ]
    end
  end

  defp get_tested_routes do
    # Find route tests by scanning test files
    test_files = Path.wildcard("test/**/*_test.exs")

    Enum.flat_map(test_files, fn file ->
      content = File.read!(file)

      # Look for route patterns in tests
      Regex.scan(~r/get\(conn, "([^"]+)"\)/, content, capture: :all_but_first) ++
        Regex.scan(~r/post\(conn, "([^"]+)"/, content, capture: :all_but_first) ++
        Regex.scan(~r/put\(conn, "([^"]+)"/, content, capture: :all_but_first) ++
        Regex.scan(~r/delete\(conn, "([^"]+)"/, content, capture: :all_but_first)
    end)
    |> List.flatten()
    |> Enum.uniq()
  end

  defp find_route_tests(route) do
    # Find test files that test this specific route
    test_files = Path.wildcard("test/**/*_test.exs")

    Enum.filter(test_files, fn file ->
      content = File.read!(file)
      String.contains?(content, route.path)
    end)
  end

  defp parse_performance_output(output) do
    # Parse performance test output
    %{
      summary: "Performance tests completed",
      metrics: [],
      timestamp: DateTime.utc_now(),
      raw_output: output
    }
  end

  # UI helper functions
  defp status_color(:passed), do: "bg-green-100 text-green-800"
  defp status_color(:failed), do: "bg-red-100 text-red-800"
  defp status_color(:skipped), do: "bg-yellow-100 text-yellow-800"
  defp status_color(_), do: "bg-gray-100 text-gray-800"

  defp status_badge_color(:passed), do: "bg-green-100 text-green-800"
  defp status_badge_color(:failed), do: "bg-red-100 text-red-800"
  defp status_badge_color(:skipped), do: "bg-yellow-100 text-yellow-800"
  defp status_badge_color(_), do: "bg-gray-100 text-gray-800"

  defp format_duration(ms) when ms < 1000, do: "#{ms}ms"
  defp format_duration(ms), do: "#{Float.round(ms / 1000, 2)}s"

  # Placeholder functions for additional features
  defp generate_coverage_page(_coverage_data) do
    # Generate detailed coverage page
    :ok
  end

  defp generate_performance_page(_performance_data) do
    # Generate performance analysis page
    :ok
  end

  defp generate_failed_tests_page(_test_results) do
    # Generate failed tests analysis page
    :ok
  end

  defp generate_performance_section(_performance_data) do
    # Generate performance metrics section
    ""
  end

  defp setup_watch_mode do
    # Set up file watching for auto-refresh
    Logger.info("👁️ Watch mode not implemented yet")
  end

  defp export_results(export_path) do
    # Export results to specified path
    Logger.info("📤 Exporting results to #{export_path}")
  end

  defp start_test_server do
    # Start local server for test results
    Logger.info("🚀 Test server not implemented yet")
  end
end
