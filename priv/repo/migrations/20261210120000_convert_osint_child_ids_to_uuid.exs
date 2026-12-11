defmodule Sig.Repo.Migrations.ConvertOsintChildIdsToUuid do
  @moduledoc """
  Gives the OSINT child tables UUID primary keys.

  `20250913000001_create_osint_tables` created these tables with the default `bigserial`
  id, while their schemas (`Sig.OSINT.Storage.Schema.*`) declare
  `@primary_key {:id, :binary_id, autogenerate: true}`, so every insert through Ecto failed.

  PostgreSQL has no cast from `bigint` to `uuid`, so each table gets a new `uuid` column
  (filled for existing rows by `gen_random_uuid()`), which then replaces the old id as
  primary key. No row is lost: only the surrogate id values change, and no foreign key
  references these ids (the official roles and financial statements reference organizations
  and people, not the other way round). `down` restores `bigserial` ids the same way.
  """

  use Ecto.Migration

  @tables ~w(
    osint_addresses
    osint_official_roles
    osint_financial_statements
    osint_relationships
    osint_documents
  )

  def up do
    Enum.each(@tables, &replace_primary_key(&1, "uuid NOT NULL DEFAULT gen_random_uuid()"))
  end

  def down do
    Enum.each(@tables, &replace_primary_key(&1, "bigserial NOT NULL"))
  end

  defp replace_primary_key(table, column_type) do
    execute("ALTER TABLE #{table} ADD COLUMN new_id #{column_type}")
    execute("ALTER TABLE #{table} DROP CONSTRAINT #{table}_pkey")
    execute("ALTER TABLE #{table} DROP COLUMN id")
    execute("ALTER TABLE #{table} RENAME COLUMN new_id TO id")
    execute("ALTER TABLE #{table} ADD PRIMARY KEY (id)")
  end
end
