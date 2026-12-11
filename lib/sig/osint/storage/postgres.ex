defmodule Sig.OSINT.Storage.Postgres do
  @moduledoc """
  PostgreSQL adapter for OSINT data storage.

  This module provides the PostgreSQL implementation of the storage interface,
  responsible for persisting OSINT data in the relational database. As the
  system of record, PostgreSQL stores the complete and authoritative version
  of all OSINT data.

  Key responsibilities:

  - Store all OSINT entities and their relationships
  - Maintain data integrity and referential constraints
  - Track data provenance and history
  - Emit change events for synchronization with other databases
  - Handle complex joins and relational queries
  - Support ACID transactions for data modifications

  ## Database Design Principles

  1. **Normalized Structure**: Primary entities are normalized to reduce redundancy
  2. **Data Integrity**: Foreign key constraints ensure referential integrity
  3. **Auditability**: All tables include creation and modification timestamps
  4. **Provenance**: All records include source tracking
  5. **Performance**: Indexes on frequently queried fields
  6. **Partitioning**: Large tables are partitioned for performance
  """

  require Logger
  import Ecto.Query
  alias Sig.Repo
  alias Sig.OSINT.Storage.Schema
  alias Sig.OSINT.Event.Publisher

  @doc """
  Stores an entity in PostgreSQL.

  ## Parameters

  - `provider_id`: String identifier of the OSINT provider
  - `entity`: Map containing the entity data
  - `opts`: Optional keyword list of options

  ## Returns

  - `{:ok, entity_id}` on success
  - `{:error, :unclassified_entity}` when the entity is neither an organization (it has
    `:ico`, `:legal_form` or `:company_type`) nor a person (`:first_name`, `:last_name` or
    `:birth_date`): there is no table for other entities, so nothing is stored
  - `{:error, reason}` on another failure

  ## Examples

      iex> Sig.OSINT.Storage.Postgres.store_entity("justice.cz", %{
      ...>   ico: "12345678",
      ...>   name: "Test Company s.r.o.",
      ...>   address: "Dlouhá 123, Praha"
      ...> })
      {:ok, "12345678"}
  """
  def store_entity(provider_id, entity, opts \\ []) do
    case {Map.get(entity, :id) || Map.get(entity, :ico), determine_entity_type(entity)} do
      {nil, _type} -> return_error("Entity must have an :id or :ico field")
      {_entity_id, :unknown} -> {:error, :unclassified_entity}
      {entity_id, type} -> store_entity_with_id(provider_id, entity_id, type, entity, opts)
    end
  end

  defp store_entity_with_id(provider_id, entity_id, type, entity, opts) do
    Logger.info("Storing entity #{entity_id} from provider #{provider_id} in PostgreSQL")

    # Start a transaction to ensure data consistency
    Repo.transaction(fn ->
      try do
        # Store the entity based on its type
        case type do
          :organization -> store_organization(provider_id, entity, opts)
          :person -> store_person(provider_id, entity, opts)
        end

        # Store any related data included with the entity
        store_related_data(provider_id, entity_id, entity, opts)

        # Publish event for synchronization with other databases
        Publisher.publish_entity_stored(provider_id, entity_id, entity)

        entity_id
      rescue
        error ->
          Logger.error("Failed to store entity in PostgreSQL: #{inspect(error)}")
          Repo.rollback(error)
      end
    end)
  end

  @doc """
  Retrieves an entity by its ID.

  ## Parameters

  - `entity_id`: ID of the entity to retrieve
  - `opts`: Optional keyword list of options

  ## Returns

  - `{:ok, entity}` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.Postgres.get_entity("12345678")
      {:ok, %{ico: "12345678", name: "Test Company s.r.o.", ...}}
  """
  def get_entity(entity_id, opts \\ []) do
    Logger.info("Retrieving entity #{entity_id} from PostgreSQL")

    include_related = Keyword.get(opts, :include_related, false)

    # Try to find the entity in the organizations table first
    case get_organization(entity_id, opts) do
      {:ok, organization} ->
        entity =
          if include_related do
            load_organization_relations(organization, opts)
          else
            organization
          end

        {:ok, entity}

      {:error, :not_found} ->
        # If not found in organizations, try the people table
        case get_person(entity_id, opts) do
          {:ok, person} ->
            entity =
              if include_related do
                load_person_relations(person, opts)
              else
                person
              end

            {:ok, entity}

          {:error, :not_found} = not_found ->
            not_found
        end

      {:error, reason} = error ->
        Logger.error("Error retrieving entity #{entity_id} from PostgreSQL: #{inspect(reason)}")
        error
    end
  end

  @doc """
  Searches for entities matching the given query.

  ## Parameters

  - `query`: Map containing search parameters
  - `opts`: Optional keyword list of options

  ## Returns

  - `{:ok, entities}` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.Postgres.search(%{name: "Test Company"})
      {:ok, [%{ico: "12345678", name: "Test Company s.r.o.", ...}]}
  """
  def search(query, opts \\ []) do
    Logger.info("Searching entities in PostgreSQL with query: #{inspect(query)}")

    limit = Keyword.get(opts, :limit, 100)
    offset = Keyword.get(opts, :offset, 0)

    # Build dynamic query based on search parameters
    search_query = build_search_query(query)

    # Execute the query and return results
    try do
      results =
        search_query
        |> limit(^limit)
        |> offset(^offset)
        |> Repo.all()

      {:ok, results}
    rescue
      error ->
        Logger.error("Error searching entities in PostgreSQL: #{inspect(error)}")
        {:error, error}
    end
  end

  @doc """
  Retrieves entities related to the given entity.

  ## Parameters

  - `entity_id`: ID of the entity to find relationships for
  - `opts`: Optional keyword list of options

  ## Returns

  - `{:ok, related_entities}` on success. A relationship may name an entity that was never
    stored (a subsidiary known only by its ICO); it is returned as
    `%{id: id, entity_type: type, stored: false}` with the relationship fields, so the
    relationship is not lost and no record is invented
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.Postgres.get_related_entities("12345678")
      {:ok, [%{ico: "87654321", name: "Related Company a.s.", relationship: "subsidiary", ...}]}
  """
  def get_related_entities(entity_id, opts \\ []) do
    Logger.info("Retrieving related entities for #{entity_id} from PostgreSQL")

    relationship_types = Keyword.get(opts, :relationship_types, nil)

    # Query the relationships table
    try do
      # Source relationships (entity_id is the source)
      source_relationships_query =
        from r in Schema.Relationship,
          where: r.source_id == ^entity_id,
          select: r

      # Target relationships (entity_id is the target)
      target_relationships_query =
        from r in Schema.Relationship,
          where: r.target_id == ^entity_id,
          select: r

      # Filter by relationship type if specified
      {source_relationships_query, target_relationships_query} =
        if relationship_types do
          {
            from(r in source_relationships_query, where: r.type in ^relationship_types),
            from(r in target_relationships_query, where: r.type in ^relationship_types)
          }
        else
          {source_relationships_query, target_relationships_query}
        end

      # Execute the queries
      source_relationships = Repo.all(source_relationships_query)
      target_relationships = Repo.all(target_relationships_query)

      # Load the related entities
      source_related = load_related_entities(source_relationships, :target_id, :target_type)
      target_related = load_related_entities(target_relationships, :source_id, :source_type)

      # Combine and return results
      related_entities = source_related ++ target_related

      {:ok, related_entities}
    rescue
      error ->
        Logger.error(
          "Error retrieving related entities for #{entity_id} from PostgreSQL: #{inspect(error)}"
        )

        {:error, error}
    end
  end

  # Private functions

  defp determine_entity_type(entity) do
    cond do
      Map.has_key?(entity, :ico) or Map.has_key?(entity, :legal_form) or
          Map.has_key?(entity, :company_type) ->
        :organization

      Map.has_key?(entity, :first_name) or Map.has_key?(entity, :last_name) or
          Map.has_key?(entity, :birth_date) ->
        :person

      true ->
        :unknown
    end
  end

  defp store_organization(provider_id, entity, _opts) do
    entity_id = Map.get(entity, :id) || Map.get(entity, :ico)

    # Check if organization already exists
    existing =
      from(o in Schema.Organization, where: o.id == ^entity_id)
      |> Repo.one()

    # Extract organization data from entity
    org_data = %{
      id: entity_id,
      name: Map.get(entity, :name),
      ico: Map.get(entity, :ico) || entity_id,
      dic: Map.get(entity, :dic),
      legal_form: Map.get(entity, :legal_form),
      status: Map.get(entity, :status),
      type: get_organization_type(entity),
      founded_at: Map.get(entity, :founded) || Map.get(entity, :founded_at),
      terminated_at: Map.get(entity, :terminated) || Map.get(entity, :terminated_at),
      description: Map.get(entity, :description),
      website: Map.get(entity, :website),
      phone: Map.get(entity, :phone),
      email: Map.get(entity, :email),
      provider_id: provider_id,
      source_url: Map.get(entity, :source_url),
      last_updated_at: DateTime.utc_now()
    }

    # Create or update the organization
    if existing do
      # Update existing organization
      existing
      |> Schema.Organization.changeset(org_data)
      |> Repo.update!()
    else
      # Create new organization
      %Schema.Organization{}
      |> Schema.Organization.changeset(org_data)
      |> Repo.insert!()
    end
  end

  defp store_person(provider_id, entity, _opts) do
    entity_id = Map.get(entity, :id)

    # Check if person already exists
    existing =
      from(p in Schema.Person, where: p.id == ^entity_id)
      |> Repo.one()

    # Extract person data from entity
    person_data = %{
      id: entity_id,
      first_name: Map.get(entity, :first_name),
      last_name: Map.get(entity, :last_name),
      birth_date: Map.get(entity, :birth_date),
      nationality: Map.get(entity, :nationality),
      email: Map.get(entity, :email),
      phone: Map.get(entity, :phone),
      provider_id: provider_id,
      source_url: Map.get(entity, :source_url),
      last_updated_at: DateTime.utc_now()
    }

    # Create or update the person
    if existing do
      # Update existing person
      existing
      |> Schema.Person.changeset(person_data)
      |> Repo.update!()
    else
      # Create new person
      %Schema.Person{}
      |> Schema.Person.changeset(person_data)
      |> Repo.insert!()
    end
  end

  defp store_related_data(provider_id, entity_id, entity, _opts) do
    # Store addresses
    if Map.has_key?(entity, :address) do
      store_address(provider_id, entity_id, determine_entity_type(entity), entity.address)
    end

    # Store officials (for organizations)
    if Map.has_key?(entity, :officials) and is_list(entity.officials) do
      Enum.each(entity.officials, fn official ->
        store_official(provider_id, entity_id, official)
      end)
    end

    # Store financial statements (for organizations)
    if Map.has_key?(entity, :financial_statements) and is_list(entity.financial_statements) do
      Enum.each(entity.financial_statements, fn statement ->
        store_financial_statement(provider_id, entity_id, statement)
      end)
    end

    # Store relationships
    if Map.has_key?(entity, :relationships) and is_list(entity.relationships) do
      Enum.each(entity.relationships, fn relationship ->
        store_relationship(provider_id, entity_id, determine_entity_type(entity), relationship)
      end)
    end

    # Store documents
    if Map.has_key?(entity, :documents) and is_list(entity.documents) do
      Enum.each(entity.documents, fn document ->
        store_document(provider_id, entity_id, determine_entity_type(entity), document)
      end)
    end
  end

  defp store_address(provider_id, entity_id, entity_type, address) do
    # Extract address data
    address_data =
      cond do
        is_map(address) ->
          %{
            entity_id: entity_id,
            entity_type: entity_type,
            street: Map.get(address, :street),
            city: Map.get(address, :city),
            postal_code: Map.get(address, :postal_code),
            country: Map.get(address, :country) || "CZ",
            region: Map.get(address, :region),
            full_address: Map.get(address, :full_address) || to_string(address),
            address_type: Map.get(address, :address_type) || :registered,
            valid_from: Map.get(address, :valid_from),
            valid_to: Map.get(address, :valid_to),
            provider_id: provider_id,
            source_url: Map.get(address, :source_url),
            last_updated_at: DateTime.utc_now()
          }

        is_binary(address) ->
          %{
            entity_id: entity_id,
            entity_type: entity_type,
            full_address: address,
            address_type: :registered,
            country: "CZ",
            provider_id: provider_id,
            last_updated_at: DateTime.utc_now()
          }

        true ->
          nil
      end

    if address_data do
      # Check if address already exists
      existing =
        from(a in Schema.Address,
          where:
            a.entity_id == ^entity_id and
              a.entity_type == ^entity_type and
              a.address_type == ^address_data.address_type
        )
        |> Repo.one()

      # Create or update address
      if existing do
        existing
        |> Schema.Address.changeset(address_data)
        |> Repo.update!()
      else
        %Schema.Address{}
        |> Schema.Address.changeset(address_data)
        |> Repo.insert!()
      end
    end
  end

  defp store_official(provider_id, organization_id, official) do
    # Create or find the person record
    person_id =
      case official do
        %{id: id} when not is_nil(id) ->
          id

        _ ->
          # Generate a stable ID based on name to avoid duplicates
          name = Map.get(official, :name, "")
          role = Map.get(official, :role, "")
          org_prefix = String.slice(organization_id, 0, 4)
          "person_#{org_prefix}_#{name}_#{role}" |> String.replace(~r/\s+/, "_")
      end

    # Extract name parts (assuming format like "Jan Novák")
    name = Map.get(official, :name, "")

    # Splitting into at most two parts gives one or two
    {first_name, last_name} =
      case String.split(name, " ", parts: 2) do
        [first, last] -> {first, last}
        [only] -> {only, nil}
      end

    # Store person first
    store_person(
      provider_id,
      %{
        id: person_id,
        first_name: first_name,
        last_name: last_name
      },
      []
    )

    # Extract official role data
    role_data = %{
      organization_id: organization_id,
      person_id: person_id,
      role: Map.get(official, :role),
      description: Map.get(official, :description),
      valid_from: Map.get(official, :from),
      valid_to: Map.get(official, :to),
      provider_id: provider_id,
      source_url: Map.get(official, :source_url),
      last_updated_at: DateTime.utc_now()
    }

    # Check if the official role already exists
    existing =
      from(o in Schema.OfficialRole,
        where:
          o.organization_id == ^organization_id and
            o.person_id == ^person_id and
            o.role == ^Map.get(official, :role)
      )
      |> Repo.one()

    # Create or update official role
    if existing do
      existing
      |> Schema.OfficialRole.changeset(role_data)
      |> Repo.update!()
    else
      %Schema.OfficialRole{}
      |> Schema.OfficialRole.changeset(role_data)
      |> Repo.insert!()
    end
  end

  defp store_financial_statement(provider_id, organization_id, statement) do
    # Extract financial statement data
    statement_data = %{
      organization_id: organization_id,
      year: Map.get(statement, :year),
      currency: Map.get(statement, :currency, "CZK"),
      revenue: Map.get(statement, :revenue),
      profit: Map.get(statement, :profit),
      assets: Map.get(statement, :assets),
      liabilities: Map.get(statement, :liabilities),
      equity: Map.get(statement, :equity),
      employees: Map.get(statement, :employees),
      provider_id: provider_id,
      source_url: Map.get(statement, :source_url),
      last_updated_at: DateTime.utc_now()
    }

    # Check if the financial statement already exists
    existing =
      from(fs in Schema.FinancialStatement,
        where:
          fs.organization_id == ^organization_id and
            fs.year == ^Map.get(statement, :year)
      )
      |> Repo.one()

    # Create or update financial statement
    if existing do
      existing
      |> Schema.FinancialStatement.changeset(statement_data)
      |> Repo.update!()
    else
      %Schema.FinancialStatement{}
      |> Schema.FinancialStatement.changeset(statement_data)
      |> Repo.insert!()
    end
  end

  defp store_relationship(provider_id, source_id, source_type, relationship) do
    target_id = Map.get(relationship, :id)
    target_type = determine_relationship_target_type(relationship)

    # Extract relationship data
    relationship_data = %{
      source_id: source_id,
      source_type: source_type,
      target_id: target_id,
      target_type: target_type,
      type: get_relationship_type(relationship),
      subtype: Map.get(relationship, :subtype),
      percentage:
        Map.get(relationship, :ownership_percentage) || Map.get(relationship, :percentage),
      description: Map.get(relationship, :description),
      valid_from: Map.get(relationship, :valid_from) || Map.get(relationship, :from),
      valid_to: Map.get(relationship, :valid_to) || Map.get(relationship, :to),
      provider_id: provider_id,
      source_url: Map.get(relationship, :source_url),
      last_updated_at: DateTime.utc_now()
    }

    # Check if the relationship already exists
    existing =
      from(r in Schema.Relationship,
        where:
          r.source_id == ^source_id and
            r.target_id == ^target_id and
            r.type == ^relationship_data.type
      )
      |> Repo.one()

    # Create or update relationship
    if existing do
      existing
      |> Schema.Relationship.changeset(relationship_data)
      |> Repo.update!()
    else
      %Schema.Relationship{}
      |> Schema.Relationship.changeset(relationship_data)
      |> Repo.insert!()
    end
  end

  defp store_document(provider_id, entity_id, entity_type, document) do
    # Extract document data
    document_data = %{
      entity_id: entity_id,
      entity_type: entity_type,
      title: Map.get(document, :title),
      document_type: Map.get(document, :document_type) || Map.get(document, :type),
      document_date: Map.get(document, :document_date) || Map.get(document, :date),
      content: Map.get(document, :content),
      file_url: Map.get(document, :file_url) || Map.get(document, :url),
      mime_type: Map.get(document, :mime_type),
      language: Map.get(document, :language, "cs"),
      page_count: Map.get(document, :page_count),
      file_size: Map.get(document, :file_size),
      provider_id: provider_id,
      source_url: Map.get(document, :source_url),
      last_updated_at: DateTime.utc_now()
    }

    # Check if the document already exists
    existing =
      from(d in Schema.Document, where: d.entity_id == ^entity_id)
      |> where_equal(:title, document_data.title)
      |> where_equal(:document_type, document_data.document_type)
      |> Repo.one()

    # Create or update document
    if existing do
      existing
      |> Schema.Document.changeset(document_data)
      |> Repo.update!()
    else
      %Schema.Document{}
      |> Schema.Document.changeset(document_data)
      |> Repo.insert!()
    end
  end

  # `==` refuses nil, so a missing value matches a NULL column
  defp where_equal(query, field, nil), do: where(query, [d], is_nil(field(d, ^field)))
  defp where_equal(query, field, value), do: where(query, [d], field(d, ^field) == ^value)

  defp get_organization(entity_id, _opts) do
    case Repo.get(Schema.Organization, entity_id) do
      nil -> {:error, :not_found}
      organization -> {:ok, organization}
    end
  end

  defp get_person(entity_id, _opts) do
    case Repo.get(Schema.Person, entity_id) do
      nil -> {:error, :not_found}
      person -> {:ok, person}
    end
  end

  defp load_organization_relations(organization, _opts) do
    # Load addresses
    addresses =
      from(a in Schema.Address,
        where:
          a.entity_id == ^organization.id and
            a.entity_type == :organization
      )
      |> Repo.all()

    # Load officials
    officials =
      from(o in Schema.OfficialRole,
        where: o.organization_id == ^organization.id,
        preload: [:person]
      )
      |> Repo.all()
      |> Enum.map(fn role ->
        %{
          id: role.person_id,
          name: "#{role.person.first_name} #{role.person.last_name}",
          role: role.role,
          from: role.valid_from,
          to: role.valid_to
        }
      end)

    # Load financial statements
    financial_statements =
      from(fs in Schema.FinancialStatement,
        where: fs.organization_id == ^organization.id,
        order_by: [desc: fs.year]
      )
      |> Repo.all()

    # Add related data to the organization map
    organization
    |> Map.put(:addresses, addresses)
    |> Map.put(:officials, officials)
    |> Map.put(:financial_statements, financial_statements)
  end

  defp load_person_relations(person, _opts) do
    # Load addresses
    addresses =
      from(a in Schema.Address,
        where:
          a.entity_id == ^person.id and
            a.entity_type == :person
      )
      |> Repo.all()

    # Load official roles
    roles =
      from(o in Schema.OfficialRole,
        where: o.person_id == ^person.id,
        preload: [:organization]
      )
      |> Repo.all()
      |> Enum.map(fn role ->
        %{
          organization_id: role.organization_id,
          organization_name: role.organization.name,
          role: role.role,
          from: role.valid_from,
          to: role.valid_to
        }
      end)

    # Add related data to the person map
    person
    |> Map.put(:addresses, addresses)
    |> Map.put(:roles, roles)
  end

  defp load_related_entities(relationships, id_field, type_field) do
    Enum.map(relationships, fn relationship ->
      # Get the ID and type of the related entity
      related_id = Map.get(relationship, id_field)
      related_type = Map.get(relationship, type_field)

      # Load the related entity (the schema allows only these two types)
      found =
        case related_type do
          :organization -> get_organization(related_id, [])
          :person -> get_person(related_id, [])
        end

      entity =
        case found do
          {:ok, entity} -> entity
          {:error, :not_found} -> %{id: related_id, entity_type: related_type, stored: false}
        end

      # Add relationship information to the entity
      entity
      |> Map.put(:relationship, relationship.type)
      |> Map.put(:relationship_subtype, relationship.subtype)
      |> Map.put(:relationship_percentage, relationship.percentage)
      |> Map.put(:relationship_description, relationship.description)
      |> Map.put(:relationship_valid_from, relationship.valid_from)
      |> Map.put(:relationship_valid_to, relationship.valid_to)
    end)
  end

  defp build_search_query(query) do
    # Start with a base query that unions organizations and people
    base_query =
      from(o in Schema.Organization,
        select: %{
          id: o.id,
          name: o.name,
          type: "organization",
          ico: o.ico,
          legal_form: o.legal_form,
          status: o.status
        }
      )

    # Apply filters based on query parameters
    query =
      Enum.reduce(query, base_query, fn {key, value}, acc ->
        case key do
          :name ->
            from q in acc, where: ilike(q.name, ^"%#{value}%")

          :id ->
            from q in acc, where: q.id == ^value

          :ico ->
            from o in Schema.Organization,
              where: o.ico == ^value,
              select: %{
                id: o.id,
                name: o.name,
                type: "organization",
                ico: o.ico,
                legal_form: o.legal_form,
                status: o.status
              }

          :address ->
            # Join with addresses table
            from o in Schema.Organization,
              join: a in Schema.Address,
              on: a.entity_id == o.id and a.entity_type == :organization,
              where:
                ilike(a.full_address, ^"%#{value}%") or
                  ilike(a.street, ^"%#{value}%") or
                  ilike(a.city, ^"%#{value}%"),
              select: %{
                id: o.id,
                name: o.name,
                type: "organization",
                ico: o.ico,
                legal_form: o.legal_form,
                status: o.status
              }

          :person ->
            # Join with officials table to find organizations where the person is an official
            from o in Schema.Organization,
              join: of in Schema.OfficialRole,
              on: of.organization_id == o.id,
              join: p in Schema.Person,
              on: p.id == of.person_id,
              where:
                ilike(fragment("concat(?, ' ', ?)", p.first_name, p.last_name), ^"%#{value}%"),
              select: %{
                id: o.id,
                name: o.name,
                type: "organization",
                ico: o.ico,
                legal_form: o.legal_form,
                status: o.status
              }

          _ ->
            acc
        end
      end)

    query
  end

  defp get_organization_type(entity) do
    type = Map.get(entity, :type) || Map.get(entity, :organization_type)

    cond do
      is_binary(type) -> String.to_existing_atom(type)
      # nil is an atom too: a missing type gets the default
      is_atom(type) and not is_nil(type) -> type
      true -> :company
    end
  end

  defp get_relationship_type(relationship) do
    type = Map.get(relationship, :relationship) || Map.get(relationship, :type)

    cond do
      is_binary(type) -> String.to_existing_atom(type)
      # nil is an atom too: a missing type gets the default
      is_atom(type) and not is_nil(type) -> type
      true -> :other
    end
  end

  defp determine_relationship_target_type(relationship) do
    cond do
      Map.has_key?(relationship, :target_type) ->
        relationship.target_type

      Map.has_key?(relationship, :ico) or Map.has_key?(relationship, :legal_form) ->
        :organization

      Map.has_key?(relationship, :first_name) or Map.has_key?(relationship, :last_name) ->
        :person

      true ->
        # Default to organization
        :organization
    end
  end

  defp return_error(message) do
    Logger.error(message)
    {:error, message}
  end
end
