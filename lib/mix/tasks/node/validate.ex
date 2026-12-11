defmodule Mix.Tasks.Node.Validate do
  @moduledoc """
  Checks that every build uses the Node.js version `.node-version` pins.

  `.node-version` is the one pin. Node installs the JavaScript packages of `assets/` (Yarn, from
  `assets/yarn.lock`); the tested build is the deployed build only if CI and the Docker images
  run the same version. The check refuses:

    * an `ARG NODE_VERSION=` in `Dockerfile` or `Dockerfile.optimized` that differs from the pin
    * an `engines.node` in `assets/package.json` that is not the pin, so Yarn refuses another node
    * a `node-version:` literal in `.github/workflows/*.{yml,yaml}`; `actions/setup-node` reads the pin
      with `node-version-file: .node-version`
    * a workflow with more `actions/setup-node` steps than `node-version-file: .node-version`
      lines, i.e. a setup-node step that takes the runner's default node
    * a literal `image:` or `container:` `node:<version>` in a workflow that differs from the pin
    * with `--runtime`, a `node` on the PATH whose version differs from the pin

  The node stages of the Dockerfiles and the `assets` job of `.github/workflows/ci.yml` also
  compare their `node --version` with the pin and stop on a difference.

  ## Usage

      mix node.validate [--runtime]

  `mix validate` runs it with the other validation tasks.
  """

  use Mix.Task
  @behaviour Mix.Tasks.Validate.Behavior

  @shortdoc "Checks that every build uses the Node.js version .node-version pins"

  @pin ".node-version"
  @dockerfiles ["Dockerfile", "Dockerfile.optimized"]
  @package "assets/package.json"
  @workflows ".github/workflows/*.{yml,yaml}"

  @impl Mix.Task
  def run(args) do
    {opts, _} = OptionParser.parse!(args, strict: [runtime: :boolean])
    {:ok, result} = validate(opts)

    Enum.each(result.violations, &Mix.shell().error("  #{&1.file_path}: #{&1.message}"))

    case result.status do
      :pass -> Mix.shell().info("node.validate: every pin is #{result.summary.pin}")
      :fail -> Mix.raise("node.validate: #{length(result.violations)} pins differ from #{@pin}")
    end
  end

  @impl Mix.Tasks.Validate.Behavior
  def validate(options \\ []) do
    {pin, violations} =
      case File.read(@pin) do
        {:ok, content} -> {String.trim(content), []}
        {:error, _} -> {nil, [violation(@pin, "is missing; it pins the Node.js version")]}
      end

    violations =
      if pin,
        do: violations ++ file_violations(pin) ++ runtime_violations(pin, options),
        else: violations

    status = if violations == [], do: :pass, else: :fail

    {:ok,
     %{
       status: status,
       violations: violations,
       summary: %{pin: pin, failed: length(violations)},
       metadata: %{validation_type: :node}
     }}
  end

  @impl Mix.Tasks.Validate.Behavior
  def validation_type, do: :node

  @impl Mix.Tasks.Validate.Behavior
  def supports_format?(format), do: format in [:console, :json]

  @impl Mix.Tasks.Validate.Behavior
  def metadata do
    %{
      description: "Node.js version pin consistency",
      priority: :high,
      dependencies: [],
      category: :structure
    }
  end

  defp file_violations(pin) do
    docker =
      for file <- @dockerfiles, File.exists?(file) do
        literal(file, ~r/^ARG NODE_VERSION=(\S+)/m, pin)
      end

    engines =
      if File.exists?(@package),
        do: [literal(@package, ~r/"node":\s*"([^"]+)"/, pin)],
        else: []

    workflows = Enum.flat_map(Path.wildcard(@workflows), &workflow_violations(&1, pin))

    List.flatten(docker ++ engines ++ workflows)
  end

  defp workflow_violations(file, pin) do
    content = File.read!(file)

    literal =
      if Regex.match?(~r/^\s*node-version:/m, content),
        do: [violation(file, "sets node-version:, use node-version-file: #{@pin}")],
        else: []

    setups = length(Regex.scan(~r/uses:\s*["']?actions\/setup-node@/, content))

    pinned =
      length(Regex.scan(~r/^\s*node-version-file:\s*["']?\.node-version["']?\s*$/m, content))

    unpinned =
      if setups > pinned,
        do: [
          violation(
            file,
            "has #{setups - pinned} setup-node steps without node-version-file: #{@pin}"
          )
        ],
        else: []

    images =
      for [_, tag] <- Regex.scan(~r/(?:image|container):\s*["']?node:(\d[^"'\s-]*)/, content),
          tag != pin do
        violation(file, "uses the node:#{tag} image, #{@pin} pins #{pin}")
      end

    literal ++ unpinned ++ images
  end

  defp literal(file, regex, pin) do
    case Regex.run(regex, File.read!(file), capture: :all_but_first) do
      [^pin] -> []
      [other] -> [violation(file, "pins node #{other}, #{@pin} pins #{pin}")]
      nil -> []
    end
  end

  defp runtime_violations(pin, options) do
    if options[:runtime] do
      node = Keyword.get(options, :node, "node")

      case System.find_executable(node) && System.cmd(node, ["--version"]) do
        {"v" <> version, 0} ->
          if String.trim(version) == pin,
            do: [],
            else: [violation("node", "is #{String.trim(version)}, #{@pin} pins #{pin}")]

        _ ->
          [violation("node", "is not on the PATH")]
      end
    else
      []
    end
  end

  defp violation(file, message), do: %{file_path: file, message: message, type: :node_version}
end
