defmodule Sig.Repo do
  @moduledoc """
  Ecto repository for the Sig application.

  This module provides database access and query functionality for the application.
  It uses PostgreSQL as the database adapter and is configured through the
  `:sig` OTP application environment.

  ## Configuration

  Configure the repository in `config/config.exs`:

      config :sig, Sig.Repo,
        username: "postgres",
        password: "postgres",
        hostname: "localhost",
        database: "sig_dev",
        stacktrace: true,
        show_sensitive_data_on_connection_error: true,
        pool_size: 10

  For production environments, use environment variables:

      config :sig, Sig.Repo,
        url: System.get_env("DATABASE_URL"),
        pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10")

  ## Usage

      # Basic queries
      Sig.Repo.all(User)
      Sig.Repo.get(User, 1)
      Sig.Repo.insert(%User{name: "John"})

      # Custom queries
      import Ecto.Query

      query = from u in User, where: u.active == true
      Sig.Repo.all(query)
  """

  use Ecto.Repo,
    otp_app: :sig,
    adapter: Ecto.Adapters.Postgres
end
