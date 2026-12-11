defmodule Sig.OSINT.Storage.Schema do
  @moduledoc """
  Defines the database schema for OSINT data.

  This module contains all the Ecto schemas used for storing OSINT data
  in PostgreSQL. These schemas represent the authoritative data model for
  the OSINT system and are designed for:

  - Normalized data storage with proper relationships
  - Comprehensive audit trails
  - Data provenance tracking
  - Historical data preservation
  - Efficient querying patterns

  The schema is structured around core entity types (organizations, people)
  with associated metadata (addresses, documents) and relationship mappings.
  All schemas include creation and modification timestamps, source tracking,
  and data provenance fields.
  """

  use Ecto.Schema
  import Ecto.Changeset

  defmodule Organization do
    @moduledoc """
    Organization schema representing companies, government entities, NGOs,
    and other organizational entities.
    """

    use Ecto.Schema
    import Ecto.Changeset

    alias Sig.OSINT.Storage.Schema.{
      Address,
      Document,
      FinancialStatement,
      OfficialRole,
      Relationship
    }

    @primary_key {:id, :string, autogenerate: false}
    @timestamps_opts [type: :utc_datetime]
    schema "osint_organizations" do
      field :name, :string
      field :ico, :string
      field :dic, :string
      field :legal_form, :string
      field :status, :string

      field :type, Ecto.Enum,
        values: [:company, :government, :ngo, :education, :healthcare, :financial, :other]

      field :founded_at, :date
      field :terminated_at, :date
      field :description, :string
      field :website, :string
      field :phone, :string
      field :email, :string
      field :provider_id, :string
      field :source_url, :string
      field :last_updated_at, :utc_datetime

      has_many :addresses, Address, foreign_key: :entity_id, where: [entity_type: :organization]
      has_many :official_roles, OfficialRole, foreign_key: :organization_id
      has_many :officials, through: [:official_roles, :person]
      has_many :financial_statements, FinancialStatement, foreign_key: :organization_id
      has_many :documents, Document, foreign_key: :entity_id, where: [entity_type: :organization]

      # Relationships where this organization is the source
      has_many :outgoing_relationships, Relationship,
        foreign_key: :source_id,
        where: [source_type: :organization]

      # Relationships where this organization is the target
      has_many :incoming_relationships, Relationship,
        foreign_key: :target_id,
        where: [target_type: :organization]

      timestamps()
    end

    def changeset(organization, attrs) do
      organization
      |> cast(attrs, [
        :id,
        :name,
        :ico,
        :dic,
        :legal_form,
        :status,
        :type,
        :founded_at,
        :terminated_at,
        :description,
        :website,
        :phone,
        :email,
        :provider_id,
        :source_url,
        :last_updated_at
      ])
      |> validate_required([:id, :name, :provider_id])
      |> unique_constraint(:id)
      |> unique_constraint(:ico, name: :osint_organizations_ico_index)
    end
  end

  defmodule Person do
    @moduledoc """
    Person schema representing individuals in the OSINT database.
    """

    use Ecto.Schema
    import Ecto.Changeset

    alias Sig.OSINT.Storage.Schema.{Address, Document, OfficialRole, Relationship}

    @primary_key {:id, :string, autogenerate: false}
    @timestamps_opts [type: :utc_datetime]
    schema "osint_people" do
      field :first_name, :string
      field :last_name, :string
      field :birth_date, :date
      field :nationality, :string
      field :email, :string
      field :phone, :string
      field :provider_id, :string
      field :source_url, :string
      field :last_updated_at, :utc_datetime

      has_many :addresses, Address, foreign_key: :entity_id, where: [entity_type: :person]
      has_many :official_roles, OfficialRole, foreign_key: :person_id
      has_many :organizations, through: [:official_roles, :organization]
      has_many :documents, Document, foreign_key: :entity_id, where: [entity_type: :person]

      # Relationships where this person is the source
      has_many :outgoing_relationships, Relationship,
        foreign_key: :source_id,
        where: [source_type: :person]

      # Relationships where this person is the target
      has_many :incoming_relationships, Relationship,
        foreign_key: :target_id,
        where: [target_type: :person]

      timestamps()
    end

    def changeset(person, attrs) do
      person
      |> cast(attrs, [
        :id,
        :first_name,
        :last_name,
        :birth_date,
        :nationality,
        :email,
        :phone,
        :provider_id,
        :source_url,
        :last_updated_at
      ])
      |> validate_required([:id, :provider_id])
      |> unique_constraint(:id)
    end
  end

  defmodule Address do
    @moduledoc """
    Address schema for storing physical location information for entities.
    """

    use Ecto.Schema
    import Ecto.Changeset

    @primary_key {:id, :binary_id, autogenerate: true}
    @timestamps_opts [type: :utc_datetime]
    schema "osint_addresses" do
      field :entity_id, :string
      field :entity_type, Ecto.Enum, values: [:organization, :person]
      field :street, :string
      field :city, :string
      field :postal_code, :string
      field :country, :string
      field :region, :string
      field :full_address, :string

      field :address_type, Ecto.Enum,
        values: [:registered, :business, :mailing, :residential, :other]

      field :valid_from, :date
      field :valid_to, :date
      field :provider_id, :string
      field :source_url, :string
      field :last_updated_at, :utc_datetime

      timestamps()
    end

    def changeset(address, attrs) do
      address
      |> cast(attrs, [
        :entity_id,
        :entity_type,
        :street,
        :city,
        :postal_code,
        :country,
        :region,
        :full_address,
        :address_type,
        :valid_from,
        :valid_to,
        :provider_id,
        :source_url,
        :last_updated_at
      ])
      |> validate_required([:entity_id, :entity_type, :full_address, :provider_id])
      |> foreign_key_constraint(:entity_id, name: :osint_addresses_entity_id_fkey)
    end
  end

  defmodule OfficialRole do
    @moduledoc """
    OfficialRole schema for storing relationships between people and organizations.
    """

    use Ecto.Schema
    import Ecto.Changeset

    @primary_key {:id, :binary_id, autogenerate: true}
    @timestamps_opts [type: :utc_datetime]
    schema "osint_official_roles" do
      field :organization_id, :string
      field :person_id, :string
      field :role, :string
      field :description, :string
      field :valid_from, :date
      field :valid_to, :date
      field :provider_id, :string
      field :source_url, :string
      field :last_updated_at, :utc_datetime

      belongs_to :organization, Organization,
        define_field: false,
        foreign_key: :organization_id,
        references: :id,
        type: :string

      belongs_to :person, Person,
        define_field: false,
        foreign_key: :person_id,
        references: :id,
        type: :string

      timestamps()
    end

    def changeset(official_role, attrs) do
      official_role
      |> cast(attrs, [
        :organization_id,
        :person_id,
        :role,
        :description,
        :valid_from,
        :valid_to,
        :provider_id,
        :source_url,
        :last_updated_at
      ])
      |> validate_required([:organization_id, :person_id, :role, :provider_id])
      |> foreign_key_constraint(:organization_id,
        name: :osint_official_roles_organization_id_fkey
      )
      |> foreign_key_constraint(:person_id, name: :osint_official_roles_person_id_fkey)
      |> unique_constraint([:organization_id, :person_id, :role],
        name: :osint_official_roles_unique_index
      )
    end
  end

  defmodule FinancialStatement do
    @moduledoc """
    FinancialStatement schema for storing financial data for organizations.
    """

    use Ecto.Schema
    import Ecto.Changeset

    @primary_key {:id, :binary_id, autogenerate: true}
    @timestamps_opts [type: :utc_datetime]
    schema "osint_financial_statements" do
      field :organization_id, :string
      field :year, :integer
      field :currency, :string
      field :revenue, :decimal
      field :profit, :decimal
      field :assets, :decimal
      field :liabilities, :decimal
      field :equity, :decimal
      field :employees, :integer
      field :provider_id, :string
      field :source_url, :string
      field :last_updated_at, :utc_datetime

      belongs_to :organization, Organization,
        define_field: false,
        foreign_key: :organization_id,
        references: :id,
        type: :string

      timestamps()
    end

    def changeset(financial_statement, attrs) do
      financial_statement
      |> cast(attrs, [
        :organization_id,
        :year,
        :currency,
        :revenue,
        :profit,
        :assets,
        :liabilities,
        :equity,
        :employees,
        :provider_id,
        :source_url,
        :last_updated_at
      ])
      |> validate_required([:organization_id, :year, :provider_id])
      |> foreign_key_constraint(:organization_id,
        name: :osint_financial_statements_organization_id_fkey
      )
      |> unique_constraint([:organization_id, :year],
        name: :osint_financial_statements_unique_index
      )
    end
  end

  defmodule Relationship do
    @moduledoc """
    Relationship schema for storing connections between entities.
    """

    use Ecto.Schema
    import Ecto.Changeset

    @primary_key {:id, :binary_id, autogenerate: true}
    @timestamps_opts [type: :utc_datetime]
    schema "osint_relationships" do
      field :source_id, :string
      field :source_type, Ecto.Enum, values: [:organization, :person]
      field :target_id, :string
      field :target_type, Ecto.Enum, values: [:organization, :person]

      field :type, Ecto.Enum,
        values: [
          :ownership,
          :management,
          :subsidiary,
          :parent,
          :partner,
          :customer,
          :supplier,
          :competitor,
          :member,
          :other
        ]

      field :subtype, :string
      field :percentage, :decimal
      field :description, :string
      field :valid_from, :date
      field :valid_to, :date
      field :provider_id, :string
      field :source_url, :string
      field :last_updated_at, :utc_datetime

      timestamps()
    end

    def changeset(relationship, attrs) do
      relationship
      |> cast(attrs, [
        :source_id,
        :source_type,
        :target_id,
        :target_type,
        :type,
        :subtype,
        :percentage,
        :description,
        :valid_from,
        :valid_to,
        :provider_id,
        :source_url,
        :last_updated_at
      ])
      |> validate_required([
        :source_id,
        :source_type,
        :target_id,
        :target_type,
        :type,
        :provider_id
      ])
      |> foreign_key_constraint(:source_id, name: :osint_relationships_source_id_fkey)
      |> foreign_key_constraint(:target_id, name: :osint_relationships_target_id_fkey)
      |> unique_constraint([:source_id, :target_id, :type],
        name: :osint_relationships_unique_index
      )
    end
  end

  defmodule Document do
    @moduledoc """
    Document schema for storing documents related to entities.
    """

    use Ecto.Schema
    import Ecto.Changeset

    @primary_key {:id, :binary_id, autogenerate: true}
    @timestamps_opts [type: :utc_datetime]
    schema "osint_documents" do
      field :entity_id, :string
      field :entity_type, Ecto.Enum, values: [:organization, :person]
      field :title, :string
      field :document_type, :string
      field :document_date, :date
      field :content, :string
      field :file_url, :string
      field :mime_type, :string
      field :language, :string
      field :page_count, :integer
      field :file_size, :integer
      field :provider_id, :string
      field :source_url, :string
      field :last_updated_at, :utc_datetime

      timestamps()
    end

    def changeset(document, attrs) do
      document
      |> cast(attrs, [
        :entity_id,
        :entity_type,
        :title,
        :document_type,
        :document_date,
        :content,
        :file_url,
        :mime_type,
        :language,
        :page_count,
        :file_size,
        :provider_id,
        :source_url,
        :last_updated_at
      ])
      |> validate_required([:entity_id, :entity_type, :title, :document_type, :provider_id])
      |> foreign_key_constraint(:entity_id, name: :osint_documents_entity_id_fkey)
    end
  end
end
