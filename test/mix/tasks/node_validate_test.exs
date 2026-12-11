defmodule Mix.Tasks.NodeValidateTest do
  # Changes the working directory and the Mix shell, so not async
  use ExUnit.Case, async: false

  alias Mix.Tasks.Node.Validate

  setup do
    root = Path.join(System.tmp_dir!(), "node_validate_#{System.unique_integer([:positive])}")
    File.mkdir_p!(root)
    Mix.shell(Mix.Shell.Process)

    on_exit(fn ->
      Mix.shell(Mix.Shell.IO)
      File.rm_rf!(root)
    end)

    %{root: root}
  end

  defp write(root, files) do
    for {path, content} <- files do
      full = Path.join(root, path)
      File.mkdir_p!(Path.dirname(full))
      File.write!(full, content)
    end
  end

  defp fake_node(root, output) do
    path = Path.join(root, "fake-node")
    File.write!(path, "#!/bin/sh\necho #{output}\n")
    File.chmod!(path, 0o755)
    path
  end

  defp consistent(root) do
    write(root, [
      {".node-version", "26.15.0\n"},
      {"Dockerfile", "ARG NODE_VERSION=26.15.0\n"},
      {"Dockerfile.optimized", "FROM x\nARG NODE_VERSION=26.15.0\n"},
      {".github/workflows/ci.yml",
       "steps:\n  - uses: actions/setup-node@v7\n    with:\n      node-version-file: .node-version\n"},
      {".github/workflows/e2e.yaml", "jobs:\n  e2e:\n    container: node:26.15.0-bookworm\n"},
      {".github/workflows/rust.yml", "steps:\n  - run: cargo test\n"},
      {"assets/package.json", ~s({"engines": {"node": "26.15.0"}})}
    ])
  end

  defp messages do
    receive do
      {:mix_shell, _, [line]} -> [line | messages()]
    after
      0 -> []
    end
  end

  test "passes when every pin is .node-version", %{root: root} do
    consistent(root)
    File.cd!(root, fn -> Validate.run([]) end)
    assert messages() == ["node.validate: every pin is 26.15.0"]
  end

  test "refuses a Dockerfile, package or workflow pin that differs", %{root: root} do
    consistent(root)

    write(root, [
      {"Dockerfile", "ARG NODE_VERSION=20\n"},
      {".github/workflows/ci.yml",
       "steps:\n  - uses: actions/setup-node@v7\n    with:\n      node-version: '20.x'\n"},
      {".github/workflows/e2e.yaml", "jobs:\n  e2e:\n    container: node:20-alpine\n"},
      {".github/workflows/pages.yml",
       "steps:\n  - uses: actions/setup-node@v7\n  - uses: 'actions/setup-node@v7'\n" <>
         "    with:\n      node-version-file: '.node-version'\n"},
      {".github/workflows/svc.yml", "services:\n  web:\n    image: \"node:22.1.0\"\n"},
      {"assets/package.json", ~s({"engines": {"node": ">=20"}})}
    ])

    assert_raise Mix.Error, "node.validate: 7 pins differ from .node-version", fn ->
      File.cd!(root, fn -> Validate.run([]) end)
    end

    assert Enum.sort(messages()) == [
             "  .github/workflows/ci.yml: has 1 setup-node steps without node-version-file: " <>
               ".node-version",
             "  .github/workflows/ci.yml: sets node-version:, use node-version-file: .node-version",
             "  .github/workflows/e2e.yaml: uses the node:20 image, .node-version pins 26.15.0",
             "  .github/workflows/pages.yml: has 1 setup-node steps without node-version-file: " <>
               ".node-version",
             "  .github/workflows/svc.yml: uses the node:22.1.0 image, .node-version pins 26.15.0",
             "  Dockerfile: pins node 20, .node-version pins 26.15.0",
             "  assets/package.json: pins node >=20, .node-version pins 26.15.0"
           ]
  end

  test "refuses a missing pin; files without a literal pass", %{root: root} do
    write(root, [{"Dockerfile", "FROM node\n"}])

    assert {:ok, %{status: :fail, violations: [%{file_path: ".node-version"}]}} =
             File.cd!(root, fn -> Validate.validate() end)

    write(root, [{".node-version", "26.15.0\n"}])
    assert {:ok, %{status: :pass}} = File.cd!(root, fn -> Validate.validate() end)
  end

  test "--runtime compares the node on the PATH with the pin", %{root: root} do
    consistent(root)
    right = fake_node(root, "v26.15.0")

    assert {:ok, %{status: :pass}} =
             File.cd!(root, fn -> Validate.validate(runtime: true, node: right) end)

    wrong = fake_node(root, "v22.20.0")

    assert {:ok, %{violations: [%{message: "is 22.20.0, .node-version pins 26.15.0"}]}} =
             File.cd!(root, fn -> Validate.validate(runtime: true, node: wrong) end)

    missing = Path.join(root, "no-such-node")

    assert {:ok, %{violations: [%{message: "is not on the PATH"}]}} =
             File.cd!(root, fn -> Validate.validate(runtime: true, node: missing) end)
  end

  test "is a validation task mix validate discovers" do
    assert Validate.validation_type() == :node
    assert Validate.supports_format?(:console)
    assert Validate.supports_format?(:json)
    refute Validate.supports_format?(:junit)
    assert %{category: :structure, priority: :high} = Validate.metadata()
    assert Mix.Tasks.Validate.Discovery.validation_task?(Validate)
  end
end
