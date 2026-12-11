# Tests tagged `:network_required` call the real OSINT services. By default OSINT HTTP goes
# through `Req.Test` stubs (config/test.exs), so they are excluded; OSINT_NETWORK_TESTS=true
# routes HTTP to the live services and runs them.
network_tests? = System.get_env("OSINT_NETWORK_TESTS") == "true"

# Tests tagged `:built_docs` read the ExDoc output in priv/static/docs/api, which only
# `mix docs` (a dev dependency) writes; without it they are excluded, and the run says so.
built_docs? = File.exists?("priv/static/docs/api/index.html")

unless built_docs? do
  IO.puts("Excluding :built_docs tests: priv/static/docs/api is not built (run `mix docs`).")
end

ExUnit.start(
  exclude:
    if(network_tests?, do: [], else: [:network_required]) ++
      if(built_docs?, do: [], else: [:built_docs])
)

Ecto.Adapters.SQL.Sandbox.mode(Sig.Repo, :manual)
