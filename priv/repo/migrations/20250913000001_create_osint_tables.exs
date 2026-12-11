defmodule Sig.Repo.Migrations.CreateOsintTables do
  use Ecto.Migration

  def change do
    # Organizations table - Stores data about companies, government entities, etc.
    create table(:osint_organizations, primary_key: false) do
      add :id, :string, primary_key: true
      add :name, :string, null: false
      add :ico, :string
      add :dic, :string
      add :legal_form, :string
      add :status, :string
      add :type, :string, null: false
      add :founded_at, :date
      add :terminated_at, :date
      add :description, :text
      add :website, :string
      add :phone, :string
      add :email, :string
      add :provider_id, :string, null: false
      add :source_url, :string
      add :last_updated_at, :utc_datetime

      timestamps()
    end

    create index(:osint_organizations, [:ico])
    create index(:osint_organizations, [:name])
    create index(:osint_organizations, [:provider_id])
    create index(:osint_organizations, [:type])
    create index(:osint_organizations, [:status])

    # People table - Stores data about individuals
    create table(:osint_people, primary_key: false) do
      add :id, :string, primary_key: true
      add :first_name, :string
      add :last_name, :string
      add :birth_date, :date
      add :nationality, :string
      add :email, :string
      add :phone, :string
      add :provider_id, :string, null: false
      add :source_url, :string
      add :last_updated_at, :utc_datetime

      timestamps()
    end

    create index(:osint_people, [:last_name])
    create index(:osint_people, [:provider_id])

    # Addresses table - Stores physical addresses for entities
    create table(:osint_addresses) do
      add :entity_id, :string, null: false
      add :entity_type, :string, null: false
      add :street, :string
      add :city, :string
      add :postal_code, :string
      add :country, :string
      add :region, :string
      add :full_address, :text, null: false
      add :address_type, :string, null: false
      add :valid_from, :date
      add :valid_to, :date
      add :provider_id, :string, null: false
      add :source_url, :string
      add :last_updated_at, :utc_datetime

      timestamps()
    end

    create index(:osint_addresses, [:entity_id, :entity_type])
    create index(:osint_addresses, [:city])
    create index(:osint_addresses, [:postal_code])
    create index(:osint_addresses, [:provider_id])

    # Official roles - Links people to organizations with roles (CEO, board member, etc.)
    create table(:osint_official_roles) do
      add :organization_id,
          references(:osint_organizations, type: :string, on_delete: :delete_all),
          null: false

      add :person_id, references(:osint_people, type: :string, on_delete: :delete_all),
        null: false

      add :role, :string, null: false
      add :description, :text
      add :valid_from, :date
      add :valid_to, :date
      add :provider_id, :string, null: false
      add :source_url, :string
      add :last_updated_at, :utc_datetime

      timestamps()
    end

    create index(:osint_official_roles, [:organization_id])
    create index(:osint_official_roles, [:person_id])

    create unique_index(:osint_official_roles, [:organization_id, :person_id, :role],
             name: :osint_official_roles_unique_index
           )

    # Financial statements - Stores financial data for organizations
    create table(:osint_financial_statements) do
      add :organization_id,
          references(:osint_organizations, type: :string, on_delete: :delete_all),
          null: false

      add :year, :integer, null: false
      add :currency, :string, null: false
      add :revenue, :decimal
      add :profit, :decimal
      add :assets, :decimal
      add :liabilities, :decimal
      add :equity, :decimal
      add :employees, :integer
      add :provider_id, :string, null: false
      add :source_url, :string
      add :last_updated_at, :utc_datetime

      timestamps()
    end

    create index(:osint_financial_statements, [:organization_id])

    create unique_index(:osint_financial_statements, [:organization_id, :year],
             name: :osint_financial_statements_unique_index
           )

    # Relationships - Stores connections between entities (ownership, partnership, etc.)
    create table(:osint_relationships) do
      add :source_id, :string, null: false
      add :source_type, :string, null: false
      add :target_id, :string, null: false
      add :target_type, :string, null: false
      add :type, :string, null: false
      add :subtype, :string
      add :percentage, :decimal
      add :description, :text
      add :valid_from, :date
      add :valid_to, :date
      add :provider_id, :string, null: false
      add :source_url, :string
      add :last_updated_at, :utc_datetime

      timestamps()
    end

    create index(:osint_relationships, [:source_id, :source_type])
    create index(:osint_relationships, [:target_id, :target_type])
    create index(:osint_relationships, [:type])

    create unique_index(:osint_relationships, [:source_id, :target_id, :type],
             name: :osint_relationships_unique_index
           )

    # Documents - Stores documents related to entities
    create table(:osint_documents) do
      add :entity_id, :string, null: false
      add :entity_type, :string, null: false
      add :title, :string, null: false
      add :document_type, :string, null: false
      add :document_date, :date
      add :content, :text
      add :file_url, :string
      add :mime_type, :string
      add :language, :string
      add :page_count, :integer
      add :file_size, :integer
      add :provider_id, :string, null: false
      add :source_url, :string
      add :last_updated_at, :utc_datetime

      timestamps()
    end

    create index(:osint_documents, [:entity_id, :entity_type])
    create index(:osint_documents, [:document_type])
    create index(:osint_documents, [:document_date])
    create index(:osint_documents, [:provider_id])

    # Sync log - Tracks synchronization between databases
    create table(:osint_sync_logs) do
      add :source_database, :string, null: false
      add :target_database, :string, null: false
      add :entity_id, :string
      add :entity_type, :string
      add :operation, :string, null: false
      add :status, :string, null: false
      add :error_message, :text
      add :provider_id, :string
      add :metadata, :map

      timestamps()
    end

    create index(:osint_sync_logs, [:source_database, :target_database])
    create index(:osint_sync_logs, [:entity_id])
    create index(:osint_sync_logs, [:status])
    create index(:osint_sync_logs, [:inserted_at])
  end
end
