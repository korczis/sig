defmodule SigWeb.Schemas.API.OSINTSchemas do
  @moduledoc """
  OpenAPI schemas for OSINT endpoints.
  """

  require OpenApiSpex
  alias OpenApiSpex.Schema

  defmodule Provider do
    @moduledoc "OSINT Provider schema"

    OpenApiSpex.schema(%{
      title: "OSINT Provider",
      description: "An OSINT data provider",
      type: :object,
      properties: %{
        id: %Schema{type: :string, description: "Provider unique identifier"},
        name: %Schema{type: :string, description: "Human readable provider name"},
        description: %Schema{type: :string, description: "Provider description", nullable: true},
        country: %Schema{type: :string, description: "Provider country code"},
        region: %Schema{type: :string, description: "Provider region", nullable: true},
        category: %Schema{type: :string, description: "Provider category", nullable: true},
        subcategory: %Schema{type: :string, description: "Provider subcategory", nullable: true},
        url: %Schema{
          type: :string,
          format: :uri,
          description: "Provider website URL",
          nullable: true
        },
        api_url: %Schema{
          type: :string,
          format: :uri,
          description: "Provider API URL",
          nullable: true
        },
        language: %Schema{type: :string, description: "Provider language", nullable: true},
        data_types: %Schema{
          type: :array,
          items: %Schema{type: :string},
          description: "Supported data types"
        },
        entity_types: %Schema{
          type: :array,
          items: %Schema{type: :string},
          description: "Supported entity types"
        },
        primary: %Schema{type: :boolean, description: "Whether this is a primary provider"},
        priority: %Schema{type: :integer, description: "Provider priority (1-10)"},
        reliability: %Schema{type: :number, description: "Provider reliability score (0.0-1.0)"},
        source_type: %Schema{type: :string, description: "Type of data source", nullable: true},
        features: %Schema{
          type: :array,
          items: %Schema{type: :string},
          description: "Supported features"
        },
        authentication: %Schema{type: :string, description: "Authentication method"},
        cost: %Schema{type: :string, description: "Cost information"},
        rate_limits: %Schema{type: :object, description: "Rate limiting information"},
        live: %Schema{
          type: :boolean,
          description:
            "Whether the provider has a live data source. A stub (false) is searched only " <>
              "when a search names it."
        }
      },
      required: [:id, :name, :country, :live]
    })
  end

  defmodule ProviderDetail do
    @moduledoc "Detailed OSINT Provider schema"

    OpenApiSpex.schema(%{
      title: "OSINT Provider Detail",
      description: "Detailed information about an OSINT provider",
      allOf: [
        Provider,
        %Schema{
          type: :object,
          properties: %{
            last_updated: %Schema{
              type: :string,
              format: :"date-time",
              description: "Last update time",
              nullable: true
            },
            terms_url: %Schema{
              type: :string,
              format: :uri,
              description: "Terms of service URL",
              nullable: true
            },
            example_queries: %Schema{
              type: :array,
              items: %Schema{
                type: :object,
                properties: %{
                  type: %Schema{type: :string, description: "Query type"},
                  query: %Schema{type: :string, description: "Example query"},
                  description: %Schema{type: :string, description: "Query description"}
                }
              },
              description: "Example queries for this provider"
            }
          }
        }
      ]
    })
  end

  defmodule ProvidersResponse do
    @moduledoc "Response schema for listing providers"

    OpenApiSpex.schema(%{
      title: "Providers Response",
      description: "Response containing list of OSINT providers",
      type: :object,
      properties: %{
        providers: %Schema{type: :array, items: Provider, description: "List of providers"},
        total_count: %Schema{type: :integer, description: "Total number of providers"},
        filtered_count: %Schema{
          type: :integer,
          description: "Number of providers after filtering"
        },
        regions: %Schema{
          type: :object,
          description: "Provider count by region",
          additionalProperties: %Schema{type: :integer}
        }
      },
      required: [:providers, :total_count, :filtered_count, :regions]
    })
  end

  defmodule Address do
    @moduledoc "Address schema"

    OpenApiSpex.schema(%{
      title: "Address",
      description: "Physical address information",
      type: :object,
      properties: %{
        street: %Schema{type: :string, description: "Street address", nullable: true},
        city: %Schema{type: :string, description: "City", nullable: true},
        postal_code: %Schema{type: :string, description: "Postal code", nullable: true},
        country: %Schema{type: :string, description: "Country", nullable: true},
        region: %Schema{type: :string, description: "Region/state", nullable: true}
      }
    })
  end

  defmodule Entity do
    @moduledoc "OSINT Entity schema"

    OpenApiSpex.schema(%{
      title: "OSINT Entity",
      description: "An entity found through OSINT search",
      type: :object,
      properties: %{
        id: %Schema{type: :string, description: "Entity unique identifier"},
        name: %Schema{type: :string, description: "Entity name"},
        type: %Schema{type: :string, description: "Entity type", nullable: true},
        ico: %Schema{type: :string, description: "Czech IČO number", nullable: true},
        dic: %Schema{type: :string, description: "Czech DIČ number", nullable: true},
        legal_form: %Schema{type: :string, description: "Legal form", nullable: true},
        address: Address,
        status: %Schema{type: :string, description: "Entity status", nullable: true},
        founded: %Schema{
          type: :string,
          format: :date,
          description: "Foundation date",
          nullable: true
        },
        share_capital: %Schema{type: :number, description: "Share capital", nullable: true},
        currency: %Schema{type: :string, description: "Currency", nullable: true},
        business_activities: %Schema{
          type: :array,
          items: %Schema{type: :string},
          description: "Business activities"
        },
        confidence: %Schema{
          type: :number,
          description: "Confidence score (0.0-1.0)",
          nullable: true
        },
        source: %Schema{type: :string, description: "Data source", nullable: true},
        provider: %Schema{
          type: :string,
          description: "Provider that found this entity",
          nullable: true
        },
        last_updated: %Schema{
          type: :string,
          format: :"date-time",
          description: "Last update time",
          nullable: true
        }
      },
      required: [:id, :name]
    })
  end

  defmodule Relationship do
    @moduledoc "Entity relationship schema"

    OpenApiSpex.schema(%{
      title: "Entity Relationship",
      description: "Relationship between two entities",
      type: :object,
      properties: %{
        id: %Schema{type: :string, description: "Relationship unique identifier"},
        from_entity: %Schema{type: :string, description: "Source entity ID"},
        to_entity: %Schema{type: :string, description: "Target entity ID"},
        to_entity_name: %Schema{type: :string, description: "Target entity name", nullable: true},
        relationship_type: %Schema{type: :string, description: "Type of relationship"},
        strength: %Schema{
          type: :number,
          description: "Relationship strength (0.0-1.0)",
          nullable: true
        },
        ownership_percentage: %Schema{
          type: :number,
          description: "Ownership percentage",
          nullable: true
        },
        confidence: %Schema{
          type: :number,
          description: "Confidence score (0.0-1.0)",
          nullable: true
        },
        source: %Schema{type: :string, description: "Data source", nullable: true},
        established_date: %Schema{
          type: :string,
          format: :date,
          description: "Relationship established date",
          nullable: true
        }
      },
      required: [:id, :from_entity, :to_entity, :relationship_type]
    })
  end

  defmodule Document do
    @moduledoc "Entity document schema"

    OpenApiSpex.schema(%{
      title: "Entity Document",
      description: "Document associated with an entity",
      type: :object,
      properties: %{
        id: %Schema{type: :string, description: "Document unique identifier"},
        entity_id: %Schema{type: :string, description: "Associated entity ID"},
        title: %Schema{type: :string, description: "Document title"},
        type: %Schema{type: :string, description: "Document type"},
        description: %Schema{type: :string, description: "Document description", nullable: true},
        date: %Schema{type: :string, format: :date, description: "Document date", nullable: true},
        url: %Schema{type: :string, format: :uri, description: "Document URL", nullable: true},
        provider: %Schema{
          type: :string,
          description: "Provider that found this document",
          nullable: true
        },
        confidence: %Schema{
          type: :number,
          description: "Confidence score (0.0-1.0)",
          nullable: true
        }
      },
      required: [:id, :entity_id, :title, :type]
    })
  end

  defmodule EntityDetail do
    @moduledoc "Detailed entity information"

    OpenApiSpex.schema(%{
      title: "Entity Detail",
      description: "Detailed information about an entity",
      allOf: [
        Entity,
        %Schema{
          type: :object,
          properties: %{
            officers: %Schema{
              type: :array,
              items: %Schema{type: :object},
              description: "Entity officers"
            },
            relationships: %Schema{
              type: :array,
              items: Relationship,
              description: "Entity relationships"
            },
            financial: %Schema{
              type: :object,
              description: "Financial information",
              nullable: true
            }
          }
        }
      ]
    })
  end

  defmodule SearchRequest do
    @moduledoc "Search request schema"

    OpenApiSpex.schema(%{
      title: "Search Request",
      description: "Request for OSINT search",
      type: :object,
      properties: %{
        query: %Schema{
          description: "A search string, or an object of search parameters",
          oneOf: [
            %Schema{type: :string},
            %Schema{
              type: :object,
              properties: %{
                term: %Schema{type: :string, description: "Search term"},
                name: %Schema{type: :string, description: "Entity name"},
                id: %Schema{type: :string, description: "Registry identifier"},
                type: %Schema{type: :string, description: "Search type"},
                country: %Schema{type: :string, description: "Country filter", nullable: true},
                entity_type: %Schema{
                  type: :string,
                  description: "Entity type filter",
                  nullable: true
                }
              }
            }
          ]
        },
        providers: %Schema{
          type: :array,
          items: %Schema{type: :string},
          description: "Specific providers to search (empty = all)"
        },
        options: %Schema{
          type: :object,
          properties: %{
            timeout: %Schema{type: :integer, description: "Timeout in milliseconds"},
            max_results: %Schema{type: :integer, description: "Maximum number of results"},
            search_type: %Schema{
              type: :string,
              enum: ["all", "entity", "document", "relationship"],
              description: "Kind of data to search"
            }
          },
          description:
            "Search options; `timeout`, `max_results` and `search_type` are also read " <>
              "from the top level of the request"
        }
      },
      required: [:query]
    })
  end

  defmodule SearchResponse do
    @moduledoc "Search response schema"

    OpenApiSpex.schema(%{
      title: "Search Response",
      description: "Response from OSINT search",
      type: :object,
      properties: %{
        query: %Schema{description: "The search query as sent"},
        results: %Schema{
          type: :array,
          items: Entity,
          description: "Results merged across providers, each with its `provider`"
        },
        providers_searched: %Schema{
          type: :array,
          items: %Schema{type: :string},
          description: "Providers that were searched"
        },
        total_results: %Schema{type: :integer, description: "Number of results returned"},
        search_time_ms: %Schema{type: :integer, description: "Search duration in milliseconds"},
        search_metadata: %Schema{
          type: :object,
          properties: %{
            providers_queried: %Schema{type: :integer, description: "Number of providers queried"},
            providers_succeeded: %Schema{
              type: :integer,
              description: "Number of providers that succeeded"
            },
            providers_failed: %Schema{
              type: :integer,
              description: "Number of providers that failed"
            }
          }
        }
      },
      required: [:query, :results, :providers_searched, :total_results, :search_time_ms]
    })
  end

  defmodule RelationshipsResponse do
    @moduledoc "Entity relationships response"

    OpenApiSpex.schema(%{
      title: "Entity Relationships Response",
      description: "Response containing entity relationships",
      type: :object,
      properties: %{
        entity_id: %Schema{type: :string, description: "Entity ID"},
        total_count: %Schema{type: :integer, description: "Number of relationships found"},
        relationships: %Schema{
          type: :array,
          items: Relationship,
          description: "Entity relationships"
        }
      },
      required: [:entity_id, :relationships]
    })
  end

  defmodule DocumentsResponse do
    @moduledoc "Entity documents response"

    OpenApiSpex.schema(%{
      title: "Entity Documents Response",
      description: "Response containing entity documents",
      type: :object,
      properties: %{
        entity_id: %Schema{type: :string, description: "Entity ID"},
        total_count: %Schema{
          type: :integer,
          description: "Number of documents of the requested type found"
        },
        documents: %Schema{type: :array, items: Document, description: "Entity documents"}
      },
      required: [:entity_id, :documents]
    })
  end

  defmodule ErrorResponse do
    @moduledoc "Error response schema"

    OpenApiSpex.schema(%{
      title: "Error Response",
      description: "Standard error response",
      type: :object,
      properties: %{
        error: %Schema{type: :string, description: "Error code"},
        message: %Schema{type: :string, description: "Human readable error message"},
        details: %Schema{type: :object, description: "Additional error details", nullable: true}
      },
      required: [:error, :message]
    })
  end
end
