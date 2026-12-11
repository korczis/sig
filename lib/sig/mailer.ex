defmodule Sig.Mailer do
  @moduledoc """
  Application mailer for sending emails.

  This module configures Swoosh for the Sig application and provides
  email delivery functionality. Configuration is handled through the
  `:sig` OTP application environment.

  ## Configuration

  Configure the mailer in `config/config.exs`:

      config :sig, Sig.Mailer,
        adapter: Swoosh.Adapters.Local

    For production, use a production adapter:

      config :sig, Sig.Mailer,
        adapter: Swoosh.Adapters.SMTP,
        relay: "smtp.example.com",
          username: System.get_env("SMTP_USERNAME"),
          password: System.get_env("SMTP_PASSWORD")

  ## Usage

      import Swoosh.Email

      new()
      |> to("user@example.com")
      |> from({"Sig", "noreply@sig.com"})
      |> subject("Welcome!")
      |> html_body("<h1>Hello World</h1>")
      |> Sig.Mailer.deliver()
  """

  use Swoosh.Mailer, otp_app: :sig
end
