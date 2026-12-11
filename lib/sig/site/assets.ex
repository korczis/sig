defmodule Sig.Site.Assets do
  @moduledoc """
  The site's files that are not pages: the stylesheet compiled by the pinned tailwind CLI
  with the Flowbite plugin (`assets/css/site.css`), Flowbite's own built bundle, the site's
  scripts (`assets/js/site/`), Swagger UI from `swagger-ui-dist`, `sig_core.wasm` built by
  `scripts/wasm.sh`, the federation data the wasm demo reads, and the ExDoc output.

  Every script is served from the site itself: no CDN.
  """

  @swagger_files ~w(swagger-ui-bundle.js swagger-ui.css)

  @doc """
  Copies the ExDoc output in `source` (written by `mix docs`) to `dest`, and writes the
  `docs_config.js` every ExDoc page loads (hexdocs serves it; ExDoc does not write it): one
  version, the project's, at `url`.
  """
  @spec copy_docs!(Path.t(), Path.t(), String.t()) :: :ok
  def copy_docs!(source, dest, url) do
    unless File.regular?(Path.join(source, "index.html")) do
      raise ArgumentError, "no ExDoc output in #{source}: run `mix docs` first"
    end

    File.mkdir_p!(dest)
    File.cp_r!(source, dest)
    version = Jason.encode!([%{version: "v#{Mix.Project.config()[:version]}", url: url}])
    File.write!(Path.join(dest, "docs_config.js"), "var versionNodes = #{version};\n")
    :ok
  end

  @doc "Compiles `assets/css/site.css` into `<out>/assets/site.css` with the tailwind CLI."
  @spec stylesheet!(Path.t(), Path.t()) :: :ok
  def stylesheet!(root, out) do
    css = Path.join(out, "assets/site.css")
    args = ["--input=assets/css/site.css", "--output=#{css}", "--minify"]
    Application.put_env(:tailwind, :sig_site, args: args, cd: root)
    0 = Tailwind.install_and_run(:sig_site, [])
    :ok
  end

  @doc """
  Copies the scripts: Flowbite's bundle and the site's own to `<out>/assets/`, Swagger UI to
  `<out>/api/swagger-ui/`. The packages come from `yarn install` in `assets/`.
  """
  @spec scripts!(Path.t(), Path.t()) :: :ok
  def scripts!(root, out) do
    modules = Path.join(root, "assets/node_modules")

    unless File.dir?(Path.join(modules, "swagger-ui-dist")) do
      raise ArgumentError, "#{modules} lacks the site's packages: run `yarn install` in assets/"
    end

    copy!(Path.join(modules, "flowbite/dist/flowbite.min.js"), Path.join(out, "assets"))

    for file <- Path.wildcard(Path.join(root, "assets/js/site/*.{js,mjs}")) do
      copy!(file, Path.join(out, "assets/site"))
    end

    for file <- @swagger_files do
      copy!(Path.join([modules, "swagger-ui-dist", file]), Path.join(out, "api/swagger-ui"))
    end

    :ok
  end

  defp copy!(file, dir) do
    File.mkdir_p!(dir)
    File.cp!(file, Path.join(dir, Path.basename(file)))
  end

  @doc """
  Builds `sig_core.wasm` with `scripts/wasm.sh` (which also proves its C ABI in Node) and
  copies it to `<out>/wasm/`. Returns its size and SHA-256.
  """
  @spec wasm!(Path.t(), Path.t()) :: %{bytes: pos_integer(), sha256: String.t()}
  def wasm!(root, out) do
    {log, status} = System.cmd("sh", ["scripts/wasm.sh"], cd: root, stderr_to_stdout: true)
    if status != 0, do: raise(ArgumentError, "scripts/wasm.sh failed:\n#{log}")
    module = Path.join(root, "dist/sig_core.wasm")
    copy!(module, Path.join(out, "wasm"))
    bytes = File.read!(module)
    %{bytes: byte_size(bytes), sha256: Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)}
  end

  @doc """
  The detectors and secret-name patterns of `share/dev/federation.yaml`, the data `sig dev`
  gives the core's `dev.envrc` operation, so the demo classifies a line as `sig dev` does.
  """
  @spec federation(Path.t()) :: %{detectors: [map()], secret_vars: [String.t()]}
  def federation(root) do
    # YamlElixir is a dev and test dependency (through mix_audit), like the task that calls this
    {:ok, data} =
      apply(YamlElixir, :read_from_file, [Path.join(root, "share/dev/federation.yaml")])

    %{
      secret_vars: data["secret_vars"],
      detectors:
        for %{"id" => id, "detect" => pattern} = provider <- data["providers"] do
          %{provider: id, pattern: pattern, class: provider["class"]}
        end
    }
  end
end
