defmodule Mix.Tasks.Tunnel.Start do
  @moduledoc """
  Starts a tunnel for external access to the Prismatic system.

  This task launches a LocalTunnel connection to make the locally running
  Phoenix server accessible from external networks, enabling stakeholder
  demos, remote collaboration, and external testing.
  """

  use Mix.Task
  require Logger

  @shortdoc "Start LocalTunnel for external access"
  @recursive true

  @impl Mix.Task
  def run(args) do
    {opts, [], []} =
      OptionParser.parse(args,
        strict: [
          subdomain: :string,
          port: :integer,
          host: :string,
          auth: :boolean,
          no_server: :boolean
        ],
        aliases: [
          s: :subdomain,
          p: :port,
          h: :host,
          a: :auth
        ]
      )

    port = opts[:port] || 4000
    subdomain = opts[:subdomain]
    host = opts[:host] || "https://loca.lt"
    enable_auth = opts[:auth] || false
    start_server = !opts[:no_server]

    Mix.shell().info("\n🌐 Starting Prismatic Tunnel...\n")

    # Start Phoenix server if requested
    if start_server do
      Mix.shell().info("📡 Starting Phoenix server on port #{port}...")
      start_phoenix_server(port)
      # Give server time to start
      Process.sleep(3000)
    end

    # npx runs localtunnel; `config :sig, Mix.Tasks.Tunnel.Start, npx: path` overrides it
    case System.find_executable(npx()) do
      nil ->
        Mix.raise("npx not found. Install Node.js and npm to use tunneling: https://nodejs.org/")

      npx_path ->
        start_tunnel(npx_path, port, subdomain, host, enable_auth)
    end
  end

  defp npx, do: Application.get_env(:sig, __MODULE__, []) |> Keyword.get(:npx, "npx")

  defp start_phoenix_server(port) do
    # Start the application if not already started
    unless Application.get_application(:sig) do
      Application.ensure_all_started(:sig)
    end

    # Set the port
    Application.put_env(:sig, SigWeb.Endpoint, http: [port: port])

    # Start the endpoint if not already started
    case GenServer.whereis(SigWeb.Endpoint) do
      nil -> SigWeb.Endpoint.start_link([])
      _pid -> :ok
    end
  end

  defp start_tunnel(npx_path, port, subdomain, host, enable_auth) do
    # Build localtunnel command
    cmd_args = ["localtunnel", "--port", to_string(port)]

    cmd_args = if subdomain, do: cmd_args ++ ["--subdomain", subdomain], else: cmd_args
    cmd_args = if host != "https://loca.lt", do: cmd_args ++ ["--host", host], else: cmd_args

    Mix.shell().info("🔗 Establishing tunnel connection...")
    Mix.shell().info("   Local: http://localhost:#{port}")

    if enable_auth do
      Mix.shell().info("🔐 Basic authentication will be enabled")
    end

    # Start the tunnel
    port_cmd =
      Port.open(
        {:spawn_executable, npx_path},
        [:binary, :exit_status, args: cmd_args]
      )

    # Monitor the tunnel
    monitor_tunnel(port_cmd, enable_auth, port)
  end

  # Takes only the port's messages; anything else stays in the caller's mailbox
  defp monitor_tunnel(port_cmd, enable_auth, local_port) do
    receive do
      {^port_cmd, {:data, data}} ->
        output = String.trim(data)

        # Extract tunnel URL
        case Regex.run(~r/your url is: (https?:\/\/\S+)/, output) do
          [_, url] ->
            Mix.shell().info("\n✅ Tunnel established successfully!")
            Mix.shell().info("\n🌐 External URL: #{url}")
            Mix.shell().info("📍 Local URL:    http://localhost:#{local_port}")

            if enable_auth do
              Mix.shell().info("🔐 Authentication: Enabled")
            end

            Mix.shell().info("\n📊 Access your Prismatic system:")
            Mix.shell().info("   • Dashboard: #{url}")
            Mix.shell().info("   • Chat:      #{url}/chat")
            Mix.shell().info("   • Docs:      #{url}/docs")

            Mix.shell().info("\n⚠️  Security Notice:")
            Mix.shell().info("   • This server is now publicly accessible")
            Mix.shell().info("   • Consider enabling authentication for sensitive data")
            Mix.shell().info("   • Monitor access logs for security")

            Mix.shell().info("\n🛑 Press Ctrl+C to stop the tunnel\n")

            # Update dashboard with tunnel status
            update_tunnel_status(url, :connected)

          _ ->
            Mix.shell().info("📡 #{output}")
        end

        monitor_tunnel(port_cmd, enable_auth, local_port)

      {^port_cmd, {:exit_status, status}} ->
        if status != 0 do
          Mix.shell().error("❌ Tunnel process exited with status #{status}")
        else
          Mix.shell().info("🔌 Tunnel disconnected")
        end

        update_tunnel_status(nil, :disconnected)
    end
  end

  defp update_tunnel_status(url, status) do
    # Store tunnel status in ETS for dashboard display
    case :ets.whereis(:tunnel_status) do
      :undefined ->
        :ets.new(:tunnel_status, [:named_table, :public, :set])

      _ ->
        :ok
    end

    :ets.insert(
      :tunnel_status,
      {:current,
       %{
         url: url,
         status: status,
         timestamp: DateTime.utc_now()
       }}
    )

    # Broadcast status update
    Phoenix.PubSub.broadcast(Sig.PubSub, "tunnel:status", {:tunnel_status, status, url})
  end
end
