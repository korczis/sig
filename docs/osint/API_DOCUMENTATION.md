# OSINT API Documentation

API documentation for the Sig OSINT system: its providers (live ones and generated stubs that
say `live: false`) and helper services. `mix osint.validate_providers` prints how many provider
modules and stubs the tree holds.

## 🌐 Base URLs

| Environment | URL |
|-------------|-----|
| Production | `https://sig-prismatic.fly.dev` |
| Development | `http://localhost:4000` |

## 🔐 Authentication

Most endpoints are public, but some providers require authentication:

| Type | Header | Example |
|------|--------|---------|
| API Key | `X-API-Key: {key}` | For premium providers |
| OAuth 2.0 | `Authorization: Bearer {token}` | For social media APIs |
| Basic Auth | `Authorization: Basic {credentials}` | For some government APIs |

## 📊 Rate Limiting

| Endpoint | Rate Limit | Burst Limit |
|----------|------------|-------------|
| `/api/osint/providers` | 100/hour | 10/minute |
| `/api/osint/search` | 50/hour | 5/minute |
| `/api/osint/entity/*` | 200/hour | 20/minute |

## 🎯 Core API Endpoints

### 1. List All Providers

Retrieve every registered OSINT provider with its metadata, with filtering options.

**Endpoint:**
```http
GET /api/osint/providers
```

**Query Parameters:**

| Parameter | Type | Description | Example |
|-----------|------|-------------|---------|
| `region` | string | The provider's `region`, matched exactly | `Central Europe` |
| `category` | string | The provider's `category`, matched exactly | `business_registry` |
| `country` | string | ISO country code, case-insensitive | `CZ`, `GB`, `US` |
| `data_type` | array | Filter by supported data types | `entity`, `document`, `relationship` |
| `primary` | boolean | Filter primary/authoritative sources | `true`, `false` |

**Example Request:**
```bash
curl -X GET "https://sig-prismatic.fly.dev/api/osint/providers?country=CZ&category=business_registry&primary=true" \
  -H "Accept: application/json"
```

**Example Response:**
```json
{
  "providers": [
    {
      "id": "ares_business",
      "name": "ARES - Administrative Register of Economic Subjects",
      "description": "Official Czech Republic business registry",
      "country": "CZ",
      "region": "Central Europe",
      "category": "business_registry",
      "subcategory": "government_official",
      "url": "https://ares.gov.cz/",
      "api_url": "https://ares.gov.cz/ekonomicke-subjekty-v-be/rest/ekonomicke-subjekty/",
      "language": "cs",
      "data_types": ["entity", "relationship"],
      "entity_types": ["company", "entrepreneur", "branch", "subsidiary"],
      "primary": true,
      "priority": 10,
      "reliability": 0.98,
      "source_type": "official",
      "features": [
        "entity_search",
        "exact_match",
        "relationship_mapping",
        "address_search",
        "legal_form_filter"
      ],
      "authentication": "none",
      "cost": "free",
      "rate_limits": {
        "max_requests_per_second": 2,
        "max_requests_per_hour": 3600,
        "burst_limit": 10
      }
    }
  ],
  "total_count": N,       // every registered provider
  "filtered_count": M,    // the providers that pass the filters
  "regions": {            // every registered provider, counted by its region
    "Central Europe": R
  }
}
```

### 2. Get Provider Details

Get detailed information about a specific provider.

**Endpoint:**
```http
GET /api/osint/providers/{provider_id}
```

**Path Parameters:**

| Parameter | Type | Description |
|-----------|------|-------------|
| `provider_id` | string | Unique provider identifier |

**Example Request:**
```bash
curl -X GET "https://sig-prismatic.fly.dev/api/osint/providers/ares_business" \
  -H "Accept: application/json"
```

**Example Response:**
```json
{
  "id": "ares_business",
  "name": "ARES - Administrative Register of Economic Subjects",
  "description": "Official Czech Republic business registry",
  "country": "CZ",
  "region": "Central Europe",
  "category": "business_registry",
  "subcategory": "government_official",
  "url": "https://ares.gov.cz/",
  "api_url": "https://ares.gov.cz/ekonomicke-subjekty-v-be/rest/ekonomicke-subjekty/",
  "language": "cs",
  "data_types": ["entity", "relationship"],
  "entity_types": ["company", "entrepreneur", "branch", "subsidiary"],
  "primary": true,
  "priority": 10,
  "reliability": 0.98,
  "source_type": "official",
  "last_updated": "2025-01-13",
  "features": [
    "entity_search",
    "exact_match",
    "relationship_mapping",
    "address_search",
    "legal_form_filter"
  ],
  "authentication": "none",
  "cost": "free",
  "rate_limits": {
    "max_requests_per_second": 2,
    "max_requests_per_hour": 3600,
    "burst_limit": 10
  },
  "terms_url": null,
  "example_queries": [
    {
      "type": "ico_search",
      "query": "70994226",
      "description": "Search by IČO for České dráhy (Czech Railways)"
    },
    {
      "type": "name_search",
      "query": "ČEZ",
      "description": "Search by company name for ČEZ energy company"
    }
  ]
}
```

### Where the ARES data comes from

The ARES providers (`ares`, `ares_business`, and the `dph`, `res` and `rzp` providers built on
ARES sources) call the **ARES REST API v3** through
`Sig.OSINT.Providers.CzechRepublic.AresApi`. The retired ARES XML services are
not used.

| Source | Lookup by IČO | Search |
|--------|---------------|--------|
| Economic subjects (core record) | `GET /ekonomicke-subjekty/{ico}` | `POST /ekonomicke-subjekty/vyhledat` |
| Commercial register (VR) | `GET /ekonomicke-subjekty-vr/{ico}` | `POST /ekonomicke-subjekty-vr/vyhledat` |
| Register of economic subjects (RES) | `GET /ekonomicke-subjekty-res/{ico}` | by `ico` only |
| Trade register (RŽP) | `GET /ekonomicke-subjekty-rzp/{ico}` | by `ico` only |

- Base URL: `https://ares.gov.cz/ekonomicke-subjekty-v-be/rest`; the OpenAPI document is at
  `https://ares.gov.cz/ekonomicke-subjekty-v-be/rest/v3/api-docs`.
- A search posts a JSON filter (`obchodniJmeno`, `ico`, `sidlo.textovaAdresa`,
  `pravniForma`, `start`, `pocet`). The name filter matches whole words.
- Errors the client maps: an IČO that is not 8 digits is refused before any request
  (`:invalid_ico`), `404 NENALEZENO` is `:not_found`, and
  `400 VYSTUP_PRILIS_MNOHO_VYSLEDKU` (more than 1,000 matches) is `:too_many_results`.
- `GET /api/osint/providers/ares_business` returns the provider's metadata;
  `POST /api/osint/search` with `"providers": ["ares_business"]` calls ARES.

### Providers without a live data source

Most provider modules are generated stubs: their `provider_info/0` says `live: false`, a
search returns no results, `get_entity/2` returns `{:error, :not_found}`, and
`get_documents/2` and `get_relationships/2` return empty lists. A stub never invents
records. Default fan-outs (`Sig.OSINT.Providers.live_providers/0`) leave stubs out; a
request that names a stub still reaches it and gets an empty answer.
`mix osint.generate_providers` regenerates the stubs and `mix osint.validate_providers
--strict` checks the contract; see
[`lib/sig/osint/README.md`](../../lib/sig/osint/README.md#provider-generation).

### 3. Search Across Providers

Perform comprehensive searches across multiple OSINT providers.

**Endpoint:**
```http
POST /api/osint/search
```

**Request Body Schema:**
```json
{
  "query": {
    "name": "string",           // Entity name
    "ico": "string",            // Czech IČO number
    "address": "string",        // Address search
    "country": "string",        // ISO country code
    "legal_form": "string",     // Legal form
    "phone": "string",          // Phone number
    "email": "string",          // Email address
    "website": "string"         // Website URL
  },
  "providers": ["string"],      // Specific providers (empty = all)
  "options": {
    "search_type": "entity|document|relationship|all",
    "max_results": "number",    // Default: 10
    "include_relationships": "boolean",  // Default: false
    "include_financial": "boolean",      // Default: false
    "timeout": "number"         // Timeout in milliseconds
  }
}
```

**Example Request:**
```bash
curl -X POST "https://sig-prismatic.fly.dev/api/osint/search" \
  -H "Content-Type: application/json" \
  -H "Accept: application/json" \
  -d '{
    "query": {
      "name": "České dráhy",
      "ico": "70994226"
    },
    "providers": ["ares_business", "justice_cz"],
    "options": {
      "max_results": 5,
      "include_relationships": true,
      "timeout": 30000
    }
  }'
```

**Example Response:**
```json
{
  "query": {
    "name": "České dráhy",
    "ico": "70994226"
  },
  "providers_searched": ["ares_business", "justice_cz"],
  "total_results": 2,
  "results": {
    "ares_business": [
      {
        "id": "70994226",
        "name": "České dráhy, a.s.",
        "type": "company",
        "ico": "70994226",
        "dic": "CZ70994226",
        "legal_form": "akciová společnost",
        "address": {
          "street": "Nábřeží Ludvíka Svobody 1222",
          "city": "Praha",
          "postal_code": "11015",
          "country": "CZ"
        },
        "status": "active",
        "founded": "1993-01-01",
        "share_capital": 20000000000,
        "business_activities": [
          {
            "code": "49100",
            "description": "Osobní železniční doprava",
            "primary": true
          }
        ],
        "confidence": 0.98,
        "source": "ARES",
        "provider": "ares_business",
        "last_updated": "2025-01-13T10:30:00Z"
      }
    ],
    "justice_cz": [
      {
        "id": "justice_70994226",
        "name": "České dráhy, a.s.",
        "type": "company",
        "court_file": "B 8039/MSPH",
        "court": "Městský soud v Praze",
        "documents_count": 45,
        "confidence": 0.95,
        "source": "Justice.cz",
        "provider": "justice_cz"
      }
    ]
  },
  "search_metadata": {
    "duration_ms": 1250,
    "providers_queried": 2,
    "providers_succeeded": 2,
    "providers_failed": 0,
    "cached_results": 0
  }
}
```

### 4. Get Entity Details

Retrieve comprehensive information about a specific entity.

**Endpoint:**
```http
GET /api/osint/entity/{entity_id}
```

**Path Parameters:**

| Parameter | Type | Description |
|-----------|------|-------------|
| `entity_id` | string | Entity identifier (IČO, company number, etc.) |

**Query Parameters:**

| Parameter | Type | Description | Default |
|-----------|------|-------------|---------|
| `provider` | string | Specific provider to query | Auto-select |
| `include_relationships` | boolean | Include entity relationships | `true` |
| `include_financial` | boolean | Include financial data | `false` |

**Example Request:**
```bash
curl -X GET "https://sig-prismatic.fly.dev/api/osint/entity/70994226?include_relationships=true&include_financial=true" \
  -H "Accept: application/json"
```

**Example Response:**
```json
{
  "id": "70994226",
  "name": "České dráhy, a.s.",
  "type": "company",
  "ico": "70994226",
  "dic": "CZ70994226",
  "legal_form": "akciová společnost",
  "address": {
    "street": "Nábřeží Ludvíka Svobody 1222",
    "city": "Praha",
    "postal_code": "11015",
    "country": "CZ",
    "region": "Hlavní město Praha"
  },
  "status": "active",
  "founded": "1993-01-01",
  "share_capital": 20000000000,
  "currency": "CZK",
  "business_activities": [
    {
      "code": "49100",
      "description": "Osobní železniční doprava",
      "primary": true
    }
  ],
  "officers": [
    {
      "name": "Michal Krapinec",
      "role": "předseda představenstva",
      "appointed": "2022-01-01"
    }
  ],
  "relationships": [
    {
      "id": "rel_70994226_subsidiary_1",
      "to_entity": "26078201",
      "to_entity_name": "ČD Cargo, a.s.",
      "relationship_type": "subsidiary",
      "ownership_percentage": 100,
      "confidence": 0.98
    }
  ],
  "financial": {
    "revenue_2023": 5000000000,
    "employees_count": 25000,
    "accounting_period": "2023-01-01 to 2023-12-31"
  },
  "confidence": 0.98,
  "source": "ARES",
  "provider": "ares_business",
  "last_updated": "2025-01-13T10:30:00Z"
}
```

### 5. Get Entity Relationships

Retrieve all known relationships for an entity.

**Endpoint:**
```http
GET /api/osint/entity/{entity_id}/relationships
```

**Query Parameters:**

| Parameter | Type | Description |
|-----------|------|-------------|
| `relationship_types` | array | Filter by relationship types |

**Relationship Types:**
- `subsidiary` - Subsidiary companies
- `parent` - Parent companies
- `branch` - Branch offices
- `officer` - Company officers
- `shareholder` - Shareholders
- `supplier` - Business suppliers
- `customer` - Business customers

**Example Request:**
```bash
curl -X GET "https://sig-prismatic.fly.dev/api/osint/entity/45274649/relationships?relationship_types=subsidiary,parent" \
  -H "Accept: application/json"
```

### 6. Get Entity Documents

Retrieve available documents for an entity.

**Endpoint:**
```http
GET /api/osint/entity/{entity_id}/documents
```

**Example Response:**
```json
{
  "entity_id": "70994226",
  "documents": [
    {
      "id": "ares_doc_ref_70994226",
      "entity_id": "70994226",
      "type": "external_reference",
      "title": "Collection of Documents (Justice.cz)",
      "description": "Legal documents and filings",
      "date": "2025-01-13",
      "url": "https://or.justice.cz/ias/ui/vypis-sl-firma?subjektId=70994226",
      "provider": "justice.cz",
      "confidence": 0.95,
      "document_types": ["articles_of_association", "annual_reports", "amendments"]
    }
  ]
}
```

## 🔧 Helper Services API

### Weather Services

Get weather data for location verification and timeline analysis.

**Endpoint:**
```http
GET /api/helper/weather/current
```

**Query Parameters:**

| Parameter | Type | Description |
|-----------|------|-------------|
| `location` | string | City name, coordinates, or address |
| `provider` | string | Weather provider (openweathermap, weatherapi) |

**Example:**
```bash
curl -X GET "https://sig-prismatic.fly.dev/api/helper/weather/current?location=Prague&provider=openweathermap"
```

### Currency Conversion

Convert currencies for financial investigations.

**Endpoint:**
```http
GET /api/helper/finance/convert
```

**Query Parameters:**

| Parameter | Type | Description |
|-----------|------|-------------|
| `from` | string | Source currency code |
| `to` | string | Target currency code |
| `amount` | number | Amount to convert |

**Example:**
```bash
curl -X GET "https://sig-prismatic.fly.dev/api/helper/finance/convert?from=USD&to=CZK&amount=1000"
```

### Phone Validation

Validate phone numbers and get carrier information.

**Endpoint:**
```http
GET /api/helper/communication/phone/validate
```

**Query Parameters:**

| Parameter | Type | Description |
|-----------|------|-------------|
| `phone` | string | Phone number in international format |

## 📊 Response Formats

### Success Response

All successful API responses follow this structure:

```json
{
  "data": {},           // Response data
  "metadata": {         // Response metadata
    "timestamp": "2025-01-13T10:30:00Z",
    "duration_ms": 250,
    "cached": false
  }
}
```

### Error Response

All error responses follow this structure:

```json
{
  "error": {
    "code": "PROVIDER_NOT_FOUND",
    "message": "Provider 'invalid_provider' not found",
    "details": {},
    "timestamp": "2025-01-13T10:30:00Z",
    "request_id": "req_123456789"
  }
}
```

### Common Error Codes

| Code | Description | HTTP Status |
|------|-------------|-------------|
| `PROVIDER_NOT_FOUND` | Provider does not exist | 404 |
| `ENTITY_NOT_FOUND` | Entity not found | 404 |
| `INVALID_QUERY` | Invalid search query | 400 |
| `RATE_LIMIT_EXCEEDED` | Rate limit exceeded | 429 |
| `PROVIDER_UNAVAILABLE` | Provider temporarily unavailable | 503 |
| `AUTHENTICATION_REQUIRED` | API key required | 401 |
| `INSUFFICIENT_PERMISSIONS` | Access denied | 403 |

## 🧪 Testing API

### Test Endpoints

Use these endpoints to test the API:

```bash
# Test provider listing
curl -X GET "https://sig-prismatic.fly.dev/api/osint/providers?country=CZ"

# Test search with known entity
curl -X POST "https://sig-prismatic.fly.dev/api/osint/search" \
  -H "Content-Type: application/json" \
  -d '{"query": {"ico": "70994226"}}'

# Test entity details
curl -X GET "https://sig-prismatic.fly.dev/api/osint/entity/70994226"
```

### Test Data

Use these verified entities for testing:

| Entity | IČO | Description |
|--------|-----|-------------|
| České dráhy | 70994226 | Czech Railways |
| ČEZ | 45274649 | Energy company |
| Škoda Auto | 00177041 | Automotive manufacturer |
| Česká pošta | 47114983 | Czech Post |
| Česká televize | 00027383 | Czech Television |

### Provider tests against the live services

`mix test` never calls a public registry: `Sig.OSINT.HTTPClient` goes through `Req.Test`
stubs in the test environment, and the provider tests that need a live service carry the
`:network_required` tag, which `test/test_helper.exs` excludes. To run them against the
real services:

```bash
OSINT_NETWORK_TESTS=true MIX_ENV=test mix test test/sig/osint/providers --only network_required
```

UK Companies House needs `UK_COMPANIES_HOUSE_API_KEY` (or
`config :sig, :uk_companies_house_api_key`); without it every call returns
`{:error, :api_key_missing}` and its tests assert exactly that.

## 📖 OpenAPI Specification

The complete OpenAPI specification is available at:

- **JSON Format:** `/api/openapi.json`
- **Interactive Documentation:** `/api/swagger`

## 🔍 Advanced Search Examples

### Multi-criteria Search

```json
{
  "query": {
    "name": "ČEZ",
    "country": "CZ",
    "legal_form": "akciová společnost"
  },
  "providers": ["ares_business", "cnb_registry"],
  "options": {
    "search_type": "entity",
    "max_results": 5,
    "include_relationships": true,
    "include_financial": true
  }
}
```

### Address-based Search

```json
{
  "query": {
    "address": "Wenceslas Square, Prague"
  },
  "options": {
    "max_results": 20
  }
}
```

### Fuzzy Name Search

```json
{
  "query": {
    "name": "Ceske drahy"
  },
  "options": {
    "search_type": "entity",
    "max_results": 10
  }
}
```

## 🚀 Performance Optimization

### Caching

- **Provider metadata:** Cached for 1 hour
- **Entity details:** Cached for 15 minutes
- **Search results:** No caching (real-time data)

### Pagination

For large result sets, use pagination:

```json
{
  "options": {
    "max_results": 50,
    "offset": 0
  }
}
```

### Batch Requests

For multiple entities, use batch endpoint:

```http
POST /api/osint/batch/entities
```

```json
{
  "entity_ids": ["70994226", "45274649", "00177041"],
  "options": {
    "include_relationships": false
  }
}
```

---

**Last Updated:** December 10, 2026
**Endpoints:** `/api/openapi.json` lists them; `mix phx.routes | grep /api` counts them.