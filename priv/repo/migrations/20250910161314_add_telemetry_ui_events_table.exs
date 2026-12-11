defmodule Sig.Repo.Migrations.AddTelemetryUiEventsTable do
  use Ecto.Migration

  @disable_migration_lock true
  @disable_ddl_transaction true

  def up do
    TelemetryUI.Backend.EctoPostgres.Migrations.up()
  end

  def down do
    TelemetryUI.Backend.EctoPostgres.Migrations.down(version: 1)
  end
end
