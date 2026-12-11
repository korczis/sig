defmodule Mix.Tasks.Routes.TestCoverage do
  @shortdoc "Map every route to the tests that request it, and gate on the share covered"

  @moduledoc """
  Maps every route of the router to the tests that request it, prints the routes no test
  requests, and with `--check-coverage` fails below a threshold.

      mix routes.test_coverage                    # report
      mix routes.test_coverage --check-coverage   # report, exit 1 below the threshold

  Options:

    * `--check-coverage` - exit non-zero when the share of covered routes is below the
      threshold
    * `--threshold PERCENT` - the threshold (default: `threshold/0`)
    * `--test-dir DIR` - the test tree to read (default: `test`)
    * `--router MODULE` - the router (default: `SigWeb.Router`)

  ## What counts as a request

  The task reads every `.exs` and `.ex` file under the test tree:

    * a path in a request call, such as `get(conn, "/api/health")`,
      `conn |> post("/api/osint/search", body)` or `live(conn, "/chat")`, covers the
      routes of that verb (`live` is a GET);
    * any other string that starts with `/` covers the routes of every verb. That is how the
      meta-programmed route tests name their routes, in tables they request in a loop
      (`@routes [%{path: "/dashboard", ...}]`).

  An interpolated segment (`"/chat/rooms/\#{channel}"`) matches any segment, and a route
  parameter (`/labs/:category`) matches any request segment. The query string is ignored.

  ## The threshold

  `threshold/0` starts at the coverage measured when the gate was introduced and may only
  rise: when the coverage is above it, the task says so, and the threshold is raised to the
  new value in the same change. `test/mix/tasks/routes_test_coverage_test.exs` refuses a
  threshold below that first measurement.
  """

  use Mix.Task

  @threshold 82.7

  @verbs ~w(get post put patch delete head options)
  @wildcard "\u0000"

  @doc "The share of routes (in percent) that `--check-coverage` requires."
  @spec threshold() :: float()
  def threshold, do: @threshold

  @impl Mix.Task
  def run(args) do
    {opts, _args} =
      OptionParser.parse!(args,
        strict: [check_coverage: :boolean, threshold: :float, test_dir: :string, router: :string]
      )

    Mix.Task.run("compile")

    router = Module.concat([Keyword.get(opts, :router, "SigWeb.Router")])
    test_dir = Keyword.get(opts, :test_dir, "test")
    threshold = Keyword.get(opts, :threshold, @threshold)

    report = analyze(Phoenix.Router.routes(router), requests_in_tree(test_dir))
    print_report(report, threshold)

    if opts[:check_coverage], do: enforce(report, threshold)

    :ok
  end

  @doc """
  Splits `routes` (as `Phoenix.Router.routes/1` returns them) into the covered and the
  uncovered, for the `requests` found by `requests_in_source/1`.
  """
  @spec analyze([map()], [{atom(), String.t()}]) :: %{
          covered: [map()],
          uncovered: [map()],
          coverage: float()
        }
  def analyze(routes, requests) do
    {covered, uncovered} = Enum.split_with(routes, &requested?(&1, requests))

    %{covered: covered, uncovered: uncovered, coverage: percentage(covered, routes)}
  end

  @doc """
  The requests a test source makes, as `{verb, path}`; `verb` is `:any` for a path named
  outside a request call.
  """
  @spec requests_in_source(String.t()) :: [{atom(), String.t()}]
  def requests_in_source(source) do
    calls =
      Regex.scan(
        ~r/(?<![.\w])(get|post|put|patch|delete|head|options|live)\(\s*(?:[^,()"]+(?:\([^()]*\))?\s*,\s*)?(?:~p)?("(?:[^"\\]|\\.)*")/,
        source,
        return: :index
      )

    call_literals = MapSet.new(calls, fn [_call, _verb, literal] -> literal end)

    from_calls =
      Enum.map(calls, fn [_call, verb, literal] ->
        {call_verb(at(source, verb)), path_of(at(source, literal))}
      end)

    named =
      ~r/(?:~p)?("\/(?:[^"\\]|\\.)*")/
      |> Regex.scan(source, return: :index, capture: :all_but_first)
      |> Enum.reject(fn [literal] -> MapSet.member?(call_literals, literal) end)
      |> Enum.map(fn [literal] -> {:any, path_of(at(source, literal))} end)

    Enum.filter(from_calls ++ named, fn {_verb, path} -> String.starts_with?(path, "/") end)
  end

  @doc "Whether the route `path` matches the request `path` (both as written in source)."
  @spec matches?(String.t(), String.t()) :: boolean()
  def matches?(route_path, request_path),
    do: match_segments(segments(route_path), segments(request_path))

  defp requests_in_tree(dir) do
    Path.wildcard(Path.join(dir, "**/*.{exs,ex}"))
    |> Enum.flat_map(&requests_in_source(File.read!(&1)))
    |> Enum.uniq()
  end

  defp requested?(route, requests) do
    verb = route.verb

    Enum.any?(requests, fn {request_verb, path} ->
      request_verb in [:any, verb] and matches?(route.path, path)
    end)
  end

  defp at(source, {start, length}), do: binary_part(source, start, length)

  defp call_verb("live"), do: :get
  defp call_verb(verb) when verb in @verbs, do: String.to_existing_atom(verb)

  # The path of a string literal: interpolations become wildcards, and the query string
  # and the fragment are dropped
  defp path_of(literal) do
    literal
    |> String.slice(1..-2//1)
    |> String.replace(~r/#\{(?:[^{}]|\{[^{}]*\})*\}/, @wildcard)
    |> String.replace(~r/[?#].*\z/s, "")
  end

  defp segments(path), do: String.split(path, "/", trim: true)

  defp match_segments([], []), do: true
  defp match_segments(["*" <> _glob | _routes], _requests), do: true

  defp match_segments([route | routes], [request | requests]) do
    segment_matches?(route, request) and match_segments(routes, requests)
  end

  defp match_segments(_routes, _requests), do: false

  defp segment_matches?(route, request) do
    String.contains?(request, @wildcard) or
      Regex.match?(segment_regex(route), request)
  end

  # A route segment as a regex: `:name` matches any text, the rest matches itself
  defp segment_regex(segment) do
    pattern =
      ~r/:[a-zA-Z_][a-zA-Z0-9_]*/
      |> Regex.split(segment, include_captures: true)
      |> Enum.map_join(fn
        ":" <> _param -> "[^/]+"
        text -> Regex.escape(text)
      end)

    Regex.compile!("\\A" <> pattern <> "\\z")
  end

  defp percentage(_covered, []), do: 100.0
  defp percentage(covered, routes), do: Float.floor(length(covered) * 100 / length(routes), 1)

  defp print_report(report, threshold) do
    total = length(report.covered) + length(report.uncovered)

    Mix.shell().info(
      "Route test coverage: #{length(report.covered)}/#{total} routes " <>
        "(#{report.coverage}%), threshold #{threshold}%"
    )

    if report.uncovered != [] do
      Mix.shell().info("\nRoutes no test requests:")

      for route <- report.uncovered do
        Mix.shell().info("  #{route.verb |> to_string() |> String.upcase()} #{route.path}")
      end
    end
  end

  defp enforce(%{coverage: coverage}, threshold) when coverage < threshold do
    Mix.raise("Route test coverage #{coverage}% is below the threshold #{threshold}%")
  end

  defp enforce(%{coverage: coverage}, threshold) when coverage > threshold do
    Mix.shell().info(
      "Route test coverage #{coverage}% is above the threshold #{threshold}%: " <>
        "raise @threshold in #{Path.relative_to_cwd(__ENV__.file)} to #{coverage}"
    )
  end

  defp enforce(_report, _threshold), do: :ok
end
