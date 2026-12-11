defmodule Sig.OSINT.Storage.KuzuDB do
  @moduledoc """
  KuzuDB adapter for OSINT data storage.

  This module provides graph database capabilities for OSINT data through
  the KuzuDB graph database. It maintains a synchronized copy of entity
  relationships from the primary PostgreSQL database, optimized for
  efficient graph traversal and relationship analysis.

  Key features:

  - Graph-based relationship modeling and traversal
  - Shortest path and pathfinding between entities
  - Relationship pattern matching
  - Efficient traversal of complex relationship networks

  This adapter subscribes to events from the PostgreSQL adapter and automatically
  synchronizes data to maintain eventual consistency.
  """

  require Logger
  alias Sig.OSINT.Event.Subscriber

  @kuzu_db_path Application.compile_env(:sig, :kuzu_db_path, "priv/kuzu_db")

  # Node labels
  @org_label "Organization"
  @person_label "Person"

  # Edge types
  @ownership_type "OWNS"
  @management_type "MANAGES"
  @subsidiary_type "SUBSIDIARY_OF"
  @partner_type "PARTNERS_WITH"
  @member_type "MEMBER_OF"
  @family_type "FAMILY_RELATION"
  @transaction_type "TRANSACTS_WITH"
  @other_type "RELATED_TO"

  @doc """
  Initializes the KuzuDB database.

  This function should be called during application startup to ensure
  the database is properly set up with the necessary schema.

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure
  """
  def initialize do
    Logger.info("Initializing KuzuDB database")

    # Ensure database directory exists
    :ok = File.mkdir_p(@kuzu_db_path)

    # Initialize database connection
    {:ok, conn} = connect()

    # Create node labels and their properties
    :ok = create_node_schema(conn)

    # Create edge types and their properties
    :ok = create_edge_schema(conn)

    # Close connection
    :ok = disconnect(conn)

    # Subscribe to events for auto-synchronization
    Subscriber.subscribe_entity_stored(&handle_entity_stored/1)
    Subscriber.subscribe_entity_deleted(&handle_entity_deleted/1)
    Subscriber.subscribe_relationship_stored(&handle_relationship_stored/1)
    Subscriber.subscribe_relationship_deleted(&handle_relationship_deleted/1)

    :ok
  end

  @doc """
  Stores an entity in KuzuDB.

  ## Parameters

  - `entity_id`: ID of the entity
  - `entity`: Map containing the entity data
  - `opts`: Optional keyword list of options

  ## Returns

  - `{:ok, entity_id}` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.KuzuDB.store_entity("12345678", %{
      ...>   name: "Test Company s.r.o.",
      ...>   ico: "12345678",
      ...>   type: :company
      ...> })
      {:ok, "12345678"}
  """
  def store_entity(entity_id, entity, _opts \\ []) do
    Logger.debug("Storing entity #{entity_id} in KuzuDB")

    with_connection("storing entity", fn conn ->
      # Determine entity type and prepare properties
      {label, properties} = prepare_entity_node(entity_id, entity)

      # Create or update node
      {query, params} = create_node_cypher(label, properties)
      {:ok, _rows} = execute_cypher(conn, query, params)
      {:ok, entity_id}
    end)
  end

  @doc """
  Stores a relationship in KuzuDB.

  ## Parameters

  - `source_id`: ID of the source entity
  - `target_id`: ID of the target entity
  - `relationship`: Map containing the relationship data
  - `opts`: Optional keyword list of options

  ## Returns

  - `{:ok, relationship_id}` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.KuzuDB.store_relationship("12345678", "87654321", %{
      ...>   type: :ownership,
      ...>   percentage: 100
      ...> })
      {:ok, "12345678_87654321_ownership"}
  """
  def store_relationship(source_id, target_id, relationship, _opts \\ []) do
    Logger.debug("Storing relationship from #{source_id} to #{target_id} in KuzuDB")

    with_connection("storing relationship", fn conn ->
      # Determine relationship type and prepare properties
      {edge_type, properties} = prepare_relationship_edge(relationship)

      # Create or update edge
      {query, params} = create_edge_cypher(source_id, target_id, edge_type, properties)
      {:ok, _rows} = execute_cypher(conn, query, params)
      {:ok, "#{source_id}_#{target_id}_#{edge_type}"}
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

      iex> Sig.OSINT.Storage.KuzuDB.get_entity("12345678")
      {:ok, %{id: "12345678", name: "Test Company s.r.o.", ...}}
  """
  def get_entity(entity_id, _opts \\ []) do
    Logger.debug("Retrieving entity #{entity_id} from KuzuDB")

    with_connection("retrieving entity", fn conn ->
      query = """
      MATCH (n)
      WHERE n.id = $id
      RETURN n
      """

      {:ok, rows} = execute_cypher(conn, query, %{id: entity_id})

      Enum.find_value(rows, {:error, :not_found}, fn
        %{"n" => node} -> {:ok, normalize_node(node)}
        _ -> nil
      end)
    end)
  end

  @doc """
  Searches for entities matching the given query.

  ## Parameters

  - `query`: Map containing search parameters
  - `opts`: Optional keyword list of options

  ## Options

  - `:limit`: Maximum number of results to return (default: `100`)
  - `:offset`: Number of results to skip (default: `0`)

  ## Returns

  - `{:ok, entities}` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.KuzuDB.search(%{name: "Test"})
      {:ok, [%{id: "12345678", name: "Test Company s.r.o.", ...}]}
  """
  def search(query, opts \\ []) do
    Logger.debug("Searching entities in KuzuDB with query: #{inspect(query)}")

    limit = Keyword.get(opts, :limit, 100)
    offset = Keyword.get(opts, :offset, 0)

    with_connection("searching entities", fn conn ->
      {cypher_query, params} = build_search_query(query, limit, offset)
      {:ok, results} = execute_cypher(conn, cypher_query, params)

      entities =
        Enum.flat_map(results, fn
          %{"n" => node} -> [normalize_node(node)]
          _ -> []
        end)

      {:ok, entities}
    end)
  end

  @doc """
  Retrieves entities related to the given entity.

  ## Parameters

  - `entity_id`: ID of the entity to find relationships for
  - `opts`: Optional keyword list of options

  ## Options

  - `:relationship_types`: List of relationship types to include
  - `:max_depth`: Maximum traversal depth (default: `1`)
  - `:limit`: Maximum number of results to return (default: `100`)
  - `:direction`: Direction of relationships (`:outgoing`, `:incoming`, or `:both`, default: `:both`)

  ## Returns

  - `{:ok, related_entities}` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.KuzuDB.get_related_entities("12345678")
      {:ok, [%{id: "87654321", name: "Related Company a.s.", relationship: "subsidiary", ...}]}
  """
  def get_related_entities(entity_id, opts \\ []) do
    Logger.debug("Retrieving related entities for #{entity_id} from KuzuDB")

    relationship_types = Keyword.get(opts, :relationship_types)
    max_depth = Keyword.get(opts, :max_depth, 1)
    limit = Keyword.get(opts, :limit, 100)
    direction = Keyword.get(opts, :direction, :both)

    with_connection("retrieving related entities", fn conn ->
      {cypher_query, params} =
        build_related_entities_query(entity_id, relationship_types, max_depth, limit, direction)

      {:ok, results} = execute_cypher(conn, cypher_query, params)

      related_entities =
        Enum.map(results, fn result ->
          target = normalize_node(result["target"])
          relationship = normalize_relationship(result["r"])

          Map.merge(target, %{
            relationship: relationship.type,
            relationship_subtype: relationship.subtype,
            relationship_percentage: relationship.percentage,
            relationship_valid_from: relationship.valid_from,
            relationship_valid_to: relationship.valid_to
          })
        end)

      {:ok, related_entities}
    end)
  end

  @doc """
  Deletes an entity from KuzuDB.

  ## Parameters

  - `entity_id`: ID of the entity to delete
  - `opts`: Optional keyword list of options

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.KuzuDB.delete_entity("12345678")
      :ok
  """
  def delete_entity(entity_id, _opts \\ []) do
    Logger.debug("Deleting entity #{entity_id} from KuzuDB")

    with_connection("deleting entity", fn conn ->
      query = """
      MATCH (n {id: $id})
      DETACH DELETE n
      """

      {:ok, _rows} = execute_cypher(conn, query, %{id: entity_id})
      :ok
    end)
  end

  @doc """
  Deletes a relationship from KuzuDB.

  ## Parameters

  - `source_id`: ID of the source entity
  - `target_id`: ID of the target entity
  - `relationship_type`: Type of the relationship
  - `opts`: Optional keyword list of options

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.KuzuDB.delete_relationship("12345678", "87654321", :ownership)
      :ok
  """
  def delete_relationship(source_id, target_id, relationship_type, _opts \\ []) do
    Logger.debug(
      "Deleting relationship from #{source_id} to #{target_id} of type #{relationship_type} from KuzuDB"
    )

    with_connection("deleting relationship", fn conn ->
      edge_type = map_relationship_type_to_edge_type(relationship_type)

      query = """
      MATCH (source {id: $source_id})-[r:#{edge_type}]->(target {id: $target_id})
      DELETE r
      """

      {:ok, _rows} = execute_cypher(conn, query, %{source_id: source_id, target_id: target_id})
      :ok
    end)
  end

  @doc """
  Computes the shortest path between two entities.

  ## Parameters

  - `source_id`: ID of the source entity
  - `target_id`: ID of the target entity
  - `opts`: Optional keyword list of options

  ## Options

  - `:max_depth`: Maximum path length (default: `4`)
  - `:relationship_types`: List of relationship types to consider

  ## Returns

  - `{:ok, path}` on success, where path is a list of alternating entities and relationships
  - `{:error, reason}` on failure

  ## Examples

      iex> Sig.OSINT.Storage.KuzuDB.find_shortest_path("12345678", "87654321")
      {:ok, [%{id: "12345678", ...}, %{type: :ownership, ...}, %{id: "87654321", ...}]}
  """
  def find_shortest_path(source_id, target_id, opts \\ []) do
    Logger.debug("Finding shortest path from #{source_id} to #{target_id} in KuzuDB")

    max_depth = Keyword.get(opts, :max_depth, 4)
    relationship_types = Keyword.get(opts, :relationship_types)

    with_connection("finding shortest path", fn conn ->
      {cypher_query, params} =
        build_shortest_path_query(source_id, target_id, max_depth, relationship_types)

      {:ok, rows} = execute_cypher(conn, cypher_query, params)

      Enum.find_value(rows, {:error, :no_path_found}, fn
        %{"path" => path} -> {:ok, normalize_path(path)}
        _ -> nil
      end)
    end)
  end

  @doc """
  Handles an entity stored event from PostgreSQL.

  This function is called by the Event.Subscriber when an entity is stored or
  updated in PostgreSQL.

  ## Parameters

  - `event`: Map containing the event data

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure
  """
  def handle_entity_stored(event) do
    Logger.debug("Handling entity stored event in KuzuDB")

    entity_id = event.entity_id
    entity = event.entity

    # Store the entity in KuzuDB
    case store_entity(entity_id, entity) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Handles an entity deleted event from PostgreSQL.

  This function is called by the Event.Subscriber when an entity is deleted
  in PostgreSQL.

  ## Parameters

  - `event`: Map containing the event data

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure
  """
  def handle_entity_deleted(event) do
    Logger.debug("Handling entity deleted event in KuzuDB")

    entity_id = event.entity_id

    # Delete the entity from KuzuDB
    delete_entity(entity_id)
  end

  @doc """
  Handles a relationship stored event from PostgreSQL.

  This function is called by the Event.Subscriber when a relationship is stored or
  updated in PostgreSQL.

  ## Parameters

  - `event`: Map containing the event data

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure
  """
  def handle_relationship_stored(event) do
    Logger.debug("Handling relationship stored event in KuzuDB")

    source_id = event.source_id
    target_id = event.target_id
    relationship = event.relationship

    # Store the relationship in KuzuDB
    case store_relationship(source_id, target_id, relationship) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Handles a relationship deleted event from PostgreSQL.

  This function is called by the Event.Subscriber when a relationship is deleted
  in PostgreSQL.

  ## Parameters

  - `event`: Map containing the event data

  ## Returns

  - `:ok` on success
  - `{:error, reason}` on failure
  """
  def handle_relationship_deleted(event) do
    Logger.debug("Handling relationship deleted event in KuzuDB")

    source_id = event.source_id
    target_id = event.target_id
    relationship_type = event.relationship_type

    # Delete the relationship from KuzuDB
    delete_relationship(source_id, target_id, relationship_type)
  end

  # Private functions

  defp connect do
    # In a real implementation, this would connect to KuzuDB
    # For now, we return a mock connection
    {:ok, %{db_path: @kuzu_db_path}}
  end

  defp disconnect(_conn) do
    # In a real implementation, this would disconnect from KuzuDB
    :ok
  end

  # Runs `fun` with a database connection and always disconnects afterwards;
  # an error raised by `fun` is logged and returned as `{:error, error}`.
  defp with_connection(action, fun) do
    {:ok, conn} = connect()

    try do
      fun.(conn)
    rescue
      error ->
        Logger.error("Error #{action} in KuzuDB: #{inspect(error)}")
        {:error, error}
    after
      disconnect(conn)
    end
  end

  defp create_node_schema(conn) do
    # Create node labels and their properties

    # Organization nodes
    execute_cypher(conn, """
    CREATE NODE LABEL #{@org_label} IF NOT EXISTS
    WITH PROPERTIES (
      id STRING,
      name STRING,
      ico STRING,
      dic STRING,
      legal_form STRING,
      status STRING,
      type STRING,
      founded_at DATE,
      terminated_at DATE,
      description STRING,
      website STRING,
      phone STRING,
      email STRING,
      provider_id STRING,
      created_at TIMESTAMP,
      updated_at TIMESTAMP
    )
    """)

    # Person nodes
    execute_cypher(conn, """
    CREATE NODE LABEL #{@person_label} IF NOT EXISTS
    WITH PROPERTIES (
      id STRING,
      first_name STRING,
      last_name STRING,
      birth_date DATE,
      nationality STRING,
      email STRING,
      phone STRING,
      provider_id STRING,
      created_at TIMESTAMP,
      updated_at TIMESTAMP
    )
    """)

    :ok
  end

  defp create_edge_schema(conn) do
    # Create edge types and their properties

    # Ownership relationships
    execute_cypher(conn, """
    CREATE EDGE LABEL #{@ownership_type} IF NOT EXISTS
    WITH PROPERTIES (
      percentage FLOAT,
      description STRING,
      valid_from DATE,
      valid_to DATE,
      provider_id STRING,
      created_at TIMESTAMP,
      updated_at TIMESTAMP
    )
    """)

    # Management relationships
    execute_cypher(conn, """
    CREATE EDGE LABEL #{@management_type} IF NOT EXISTS
    WITH PROPERTIES (
      role STRING,
      description STRING,
      valid_from DATE,
      valid_to DATE,
      provider_id STRING,
      created_at TIMESTAMP,
      updated_at TIMESTAMP
    )
    """)

    # Subsidiary relationships
    execute_cypher(conn, """
    CREATE EDGE LABEL #{@subsidiary_type} IF NOT EXISTS
    WITH PROPERTIES (
      description STRING,
      valid_from DATE,
      valid_to DATE,
      provider_id STRING,
      created_at TIMESTAMP,
      updated_at TIMESTAMP
    )
    """)

    # Partner relationships
    execute_cypher(conn, """
    CREATE EDGE LABEL #{@partner_type} IF NOT EXISTS
    WITH PROPERTIES (
      partnership_type STRING,
      description STRING,
      valid_from DATE,
      valid_to DATE,
      provider_id STRING,
      created_at TIMESTAMP,
      updated_at TIMESTAMP
    )
    """)

    # Member relationships
    execute_cypher(conn, """
    CREATE EDGE LABEL #{@member_type} IF NOT EXISTS
    WITH PROPERTIES (
      role STRING,
      description STRING,
      valid_from DATE,
      valid_to DATE,
      provider_id STRING,
      created_at TIMESTAMP,
      updated_at TIMESTAMP
    )
    """)

    # Family relationships
    execute_cypher(conn, """
    CREATE EDGE LABEL #{@family_type} IF NOT EXISTS
    WITH PROPERTIES (
      relation_type STRING,
      description STRING,
      provider_id STRING,
      created_at TIMESTAMP,
      updated_at TIMESTAMP
    )
    """)

    # Transaction relationships
    execute_cypher(conn, """
    CREATE EDGE LABEL #{@transaction_type} IF NOT EXISTS
    WITH PROPERTIES (
      amount FLOAT,
      currency STRING,
      transaction_date DATE,
      description STRING,
      provider_id STRING,
      created_at TIMESTAMP,
      updated_at TIMESTAMP
    )
    """)

    # Other relationships
    execute_cypher(conn, """
    CREATE EDGE LABEL #{@other_type} IF NOT EXISTS
    WITH PROPERTIES (
      type STRING,
      subtype STRING,
      description STRING,
      valid_from DATE,
      valid_to DATE,
      provider_id STRING,
      created_at TIMESTAMP,
      updated_at TIMESTAMP
    )
    """)

    :ok
  end

  # No KuzuDB client exists yet, so a query runs through an executor: a `{module, function}`
  # called with the query and its parameters and returning `{:ok, rows}`, set with
  # `config :sig, Sig.OSINT.Storage.KuzuDB, executor: {module, function}`. Without one,
  # every query succeeds with no rows.
  defp execute_cypher(_conn, query, params \\ %{}) do
    Logger.debug("Executing Cypher query: #{query}")
    Logger.debug("With parameters: #{inspect(params)}")

    case :sig |> Application.get_env(__MODULE__, []) |> Keyword.get(:executor) do
      {module, function} -> apply(module, function, [query, params])
      nil -> {:ok, []}
    end
  end

  defp prepare_entity_node(entity_id, entity) do
    # Determine entity type and prepare node properties
    if Map.has_key?(entity, :ico) or Map.has_key?(entity, :legal_form) do
      # Organization
      properties = %{
        id: entity_id,
        name: Map.get(entity, :name),
        ico: Map.get(entity, :ico),
        dic: Map.get(entity, :dic),
        legal_form: Map.get(entity, :legal_form),
        status: Map.get(entity, :status),
        type: to_string(Map.get(entity, :type, "company")),
        founded_at: Map.get(entity, :founded_at),
        terminated_at: Map.get(entity, :terminated_at),
        description: Map.get(entity, :description),
        website: Map.get(entity, :website),
        phone: Map.get(entity, :phone),
        email: Map.get(entity, :email),
        provider_id: Map.get(entity, :provider_id),
        created_at: DateTime.utc_now(),
        updated_at: DateTime.utc_now()
      }

      {@org_label, properties}
    else
      # Person
      properties = %{
        id: entity_id,
        first_name: Map.get(entity, :first_name),
        last_name: Map.get(entity, :last_name),
        birth_date: Map.get(entity, :birth_date),
        nationality: Map.get(entity, :nationality),
        email: Map.get(entity, :email),
        phone: Map.get(entity, :phone),
        provider_id: Map.get(entity, :provider_id),
        created_at: DateTime.utc_now(),
        updated_at: DateTime.utc_now()
      }

      {@person_label, properties}
    end
  end

  defp prepare_relationship_edge(relationship) do
    # Determine relationship type and prepare edge properties
    type = Map.get(relationship, :type, :other)
    edge_type = map_relationship_type_to_edge_type(type)

    base_properties = %{
      description: Map.get(relationship, :description),
      valid_from: Map.get(relationship, :valid_from),
      valid_to: Map.get(relationship, :valid_to),
      provider_id: Map.get(relationship, :provider_id),
      created_at: DateTime.utc_now(),
      updated_at: DateTime.utc_now()
    }

    # Add type-specific properties
    properties =
      case type do
        :ownership ->
          Map.put(base_properties, :percentage, Map.get(relationship, :percentage))

        :management ->
          Map.put(base_properties, :role, Map.get(relationship, :role))

        :member ->
          Map.put(base_properties, :role, Map.get(relationship, :role))

        :partner ->
          Map.put(base_properties, :partnership_type, Map.get(relationship, :subtype))

        :family ->
          Map.put(base_properties, :relation_type, Map.get(relationship, :subtype))

        :transaction ->
          base_properties
          |> Map.put(:amount, Map.get(relationship, :amount))
          |> Map.put(:currency, Map.get(relationship, :currency))
          |> Map.put(:transaction_date, Map.get(relationship, :transaction_date))

        _ ->
          base_properties
          |> Map.put(:type, to_string(type))
          |> Map.put(:subtype, Map.get(relationship, :subtype))
      end

    {edge_type, properties}
  end

  defp map_relationship_type_to_edge_type(type) do
    case type do
      :ownership -> @ownership_type
      :management -> @management_type
      :subsidiary -> @subsidiary_type
      # Inverse of subsidiary
      :parent -> @subsidiary_type
      :partner -> @partner_type
      :member -> @member_type
      :family -> @family_type
      :transaction -> @transaction_type
      _ -> @other_type
    end
  end

  defp create_node_cypher(label, properties) do
    # Generate Cypher query (and its parameters) to create or update a node
    query = """
    MERGE (n:#{label} {id: $id})
    ON CREATE SET n = $properties
    ON MATCH SET n = $properties
    RETURN n
    """

    {query, %{id: properties.id, properties: properties}}
  end

  defp create_edge_cypher(source_id, target_id, edge_type, properties) do
    # Generate Cypher query (and its parameters) to create or update an edge
    query = """
    MATCH (source {id: $source_id})
    MATCH (target {id: $target_id})
    MERGE (source)-[r:#{edge_type}]->(target)
    ON CREATE SET r = $properties
    ON MATCH SET r = $properties
    RETURN r
    """

    {query, %{source_id: source_id, target_id: target_id, properties: properties}}
  end

  defp build_search_query(query, limit, offset) do
    # Build a Cypher query for searching entities
    conditions = []
    params = %{}

    # Add conditions based on query parameters
    {conditions, params} =
      Enum.reduce(query, {conditions, params}, fn
        {:name, value}, {conditions, params} ->
          {["n.name CONTAINS $name" | conditions], Map.put(params, :name, value)}

        {:id, value}, {conditions, params} ->
          {["n.id = $id" | conditions], Map.put(params, :id, value)}

        {:ico, value}, {conditions, params} ->
          {["n.ico = $ico" | conditions], Map.put(params, :ico, value)}

        {:type, value}, {conditions, params} ->
          {["n.type = $type" | conditions], Map.put(params, :type, to_string(value))}

        {:provider_id, value}, {conditions, params} ->
          {["n.provider_id = $provider_id" | conditions], Map.put(params, :provider_id, value)}

        _, acc ->
          acc
      end)

    # Combine conditions and build the query
    where_clause =
      if Enum.empty?(conditions) do
        ""
      else
        "WHERE " <> Enum.join(conditions, " AND ")
      end

    cypher_query = """
    MATCH (n)
    #{where_clause}
    RETURN n
    SKIP #{offset}
    LIMIT #{limit}
    """

    {cypher_query, params}
  end

  defp build_related_entities_query(entity_id, relationship_types, max_depth, limit, direction) do
    # Build a Cypher query for finding related entities

    # Relationship type filter
    type_filter =
      if relationship_types do
        relationship_types
        |> Enum.map(&map_relationship_type_to_edge_type/1)
        |> Enum.map(&":#{&1}")
        |> Enum.join("|")
      else
        ""
      end

    # Traversal depth: a single hop, or a variable-length path up to max_depth
    depth_filter = if max_depth > 1, do: "*1..#{max_depth}", else: ""
    relationship_filter = "[r#{type_filter}#{depth_filter}]"

    # Determine direction
    direction_pattern =
      case direction do
        :outgoing -> "-#{relationship_filter}->"
        :incoming -> "<-#{relationship_filter}-"
        :both -> "-#{relationship_filter}-"
      end

    # Build the query
    cypher_query = """
    MATCH (source {id: $id})#{direction_pattern}(target)
    WHERE source <> target
    RETURN target, r
    LIMIT #{limit}
    """

    params = %{id: entity_id}

    {cypher_query, params}
  end

  defp build_shortest_path_query(source_id, target_id, max_depth, relationship_types) do
    # Build a Cypher query for finding the shortest path

    # Add relationship type filter
    relationship_filter =
      if relationship_types do
        types =
          relationship_types
          |> Enum.map(&map_relationship_type_to_edge_type/1)
          |> Enum.map(&":#{&1}")
          |> Enum.join("|")

        "r#{types}*"
      else
        "r*"
      end

    # Build the query
    cypher_query = """
    MATCH (source {id: $source_id}), (target {id: $target_id})
    MATCH path = shortestPath((source)-[#{relationship_filter}..#{max_depth}]-(target))
    RETURN path
    """

    params = %{
      source_id: source_id,
      target_id: target_id
    }

    {cypher_query, params}
  end

  defp normalize_node(node) do
    # Convert KuzuDB node to entity map
    node
    |> Map.drop([:created_at, :updated_at])
    |> transform_keys_to_atoms()
  end

  defp normalize_relationship(relationship) do
    # Convert KuzuDB relationship to relationship map
    edge_type = relationship.type
    relationship_type = map_edge_type_to_relationship_type(edge_type)

    relationship
    |> Map.drop([:created_at, :updated_at])
    |> Map.put(:type, relationship_type)
    |> transform_keys_to_atoms()
  end

  defp map_edge_type_to_relationship_type(edge_type) do
    case edge_type do
      @ownership_type -> :ownership
      @management_type -> :management
      @subsidiary_type -> :subsidiary
      @partner_type -> :partner
      @member_type -> :member
      @family_type -> :family
      @transaction_type -> :transaction
      @other_type -> :other
    end
  end

  defp normalize_path(path) do
    # Extract nodes and relationships from path
    nodes = path.nodes
    relationships = path.relationships

    # Interleave nodes and relationships
    path_elements = interleave_path(nodes, relationships)

    # Normalize each element
    Enum.map(path_elements, fn
      {:node, node} -> normalize_node(node)
      {:relationship, relationship} -> normalize_relationship(relationship)
    end)
  end

  defp interleave_path(nodes, relationships) do
    # Interleave nodes and relationships to form a path
    Enum.zip(nodes, [nil] ++ relationships ++ [nil])
    |> Enum.flat_map(fn
      {node, nil} -> [{:node, node}]
      {node, relationship} -> [{:node, node}, {:relationship, relationship}]
    end)
  end

  defp transform_keys_to_atoms(map) when is_map(map) do
    Map.new(map, fn
      {key, value} when is_map(value) ->
        {to_atom(key), transform_keys_to_atoms(value)}

      {key, value} when is_list(value) ->
        {to_atom(key), Enum.map(value, &transform_keys_if_map/1)}

      {key, value} ->
        {to_atom(key), value}
    end)
  end

  defp transform_keys_if_map(value) when is_map(value), do: transform_keys_to_atoms(value)
  defp transform_keys_if_map(value), do: value

  defp to_atom(key) when is_atom(key), do: key
  defp to_atom(key) when is_binary(key), do: String.to_existing_atom(key)
end
