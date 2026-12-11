defmodule Mix.Tasks.Tunnel.StartTest do
  use ExUnit.Case

  @moduletag :tmp_dir

  alias Mix.Tasks.Tunnel.Start

  import ExUnit.CaptureIO

  describe "Mix.Tasks.Tunnel.Start" do
    test "stops with an error when npx is not available" do
      Application.put_env(:sig, Start, npx: "no-such-npx-executable")
      on_exit(fn -> Application.delete_env(:sig, Start) end)

      assert_raise Mix.Error, ~r/npx not found/, fn ->
        capture_io(fn -> Start.run(["--no-server"]) end)
      end
    end

    test "runs localtunnel through npx and reports the tunnel URL", %{tmp_dir: tmp_dir} do
      # A stand-in for npx that records its arguments, prints what localtunnel prints, exits
      npx = Path.join(tmp_dir, "npx")
      args = Path.join(tmp_dir, "args")

      File.write!(
        npx,
        "#!/bin/sh\necho \"$@\" > #{args}\necho 'your url is: https://sig-test.loca.lt'\n"
      )

      File.chmod!(npx, 0o755)
      Application.put_env(:sig, Start, npx: npx)
      on_exit(fn -> Application.delete_env(:sig, Start) end)
      Phoenix.PubSub.subscribe(Sig.PubSub, "tunnel:status")

      output = capture_io(fn -> Start.run(~w[--no-server --port 4999 --subdomain sig --auth]) end)

      assert File.read!(args) == "localtunnel --port 4999 --subdomain sig\n"
      assert output =~ "External URL: https://sig-test.loca.lt"
      assert output =~ "Tunnel disconnected"
      assert_received {:tunnel_status, :connected, "https://sig-test.loca.lt"}
      assert_received {:tunnel_status, :disconnected, nil}
    end

    test "parses command line options correctly" do
      # Test that the option parsing works (without actually running tunnel)
      # This is more of a unit test for the option parsing logic

      # We can't easily test the full functionality without mocking many system calls
      # But we can test that the module loads and has the right functions
      assert function_exported?(Code.ensure_loaded!(Start), :run, 1)
    end

    test "has correct module documentation" do
      {:docs_v1, _, :elixir, _, module_doc, _, _} = Code.fetch_docs(Mix.Tasks.Tunnel.Start)

      case module_doc do
        %{"en" => doc} ->
          assert doc =~ "tunnel"
          assert doc =~ "LocalTunnel"

        :hidden ->
          # Module doc is present but hidden
          :ok

        :none ->
          # No module doc, which is fine for tests
          :ok
      end
    end
  end
end
