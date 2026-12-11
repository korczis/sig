# Sig OSINT System

## Overview

The Sig OSINT (Open Source Intelligence) system provides a comprehensive framework for accessing, searching, and aggregating data from Czech and other public and commercial registries. This system implements a standardized provider-based architecture that allows for consistent data access across diverse sources.

## Architecture

The OSINT system follows a provider-based architecture as described in [ADR-0025](../../../docs/adrs/adr-0025-osint-provider-architecture.md). Key components include:

### Provider Behavior

All OSINT providers implement the `Sig.OSINT.Provider` behavior, which defines a standard interface for:

- Retrieving provider metadata
- Searching for entities, documents, and relationships
- Retrieving detailed entity information
- Accessing associated documents
- Discovering entity relationships

### Provider Registry

The `Sig.OSINT.ProviderRegistry` maintains metadata for every provider module, including:

- Provider identification
- Country and region coverage
- Primary/secondary source status
- Priority and reliability ratings
- Supported features and capabilities
- Authentication requirements

It registers the application's modules under `Sig.OSINT.Providers` that declare
`Sig.OSINT.Provider` or `Sig.OSINT.Behaviour` (`Application.spec(:sig, :modules)`), so what it
finds does not depend on which modules happen to be loaded; `init/1` takes `modules: [...]` to
register a fixed list instead. Every entry (`t:Sig.OSINT.ProviderRegistry.entry/0`) keeps the
registry's own fields at the top level and the provider's own fields (name, country, region,
category, features, `live`, ...) under `:metadata`; read a provider field from
`entry.metadata`. A health check reports a provider whose metadata says `live: false` as
`:stub`, without calling it.

### Provider Generator

`Sig.OSINT.ProviderGenerator` is the single source of the provider **stub**: a provider
without a live data source. A stub's `provider_info/0` says `live: false`, and the stub never
invents records. `mix osint.generate_providers` regenerates every stub from its own
`@moduledoc` and `provider_info/0`, and never touches a hand-written (live) provider. See
[Provider Generation](#provider-generation).

### Search Coordinator

The `Sig.OSINT.Coordinator` orchestrates searches across multiple providers:

- Parallel execution with timeouts
- Different search strategies
- Result merging and deduplication
- Conflict resolution
- Ranking and scoring

Each provider search runs in a task that is not linked to the caller
(`Sig.CallerBoundTask`): a provider that raises or exits is reported as
`%{status: :error, error: "Provider crashed: ..."}` next to the providers that answered,
instead of taking the caller (a LiveView, a controller, `Sig.OSINT.AgentIntegration`) down.
A provider search stops when it outlives its timeout, when the `:any` strategy has its
answer, and when the caller dies. `Sig.OSINT.AgentIntegration` runs its agents' searches
the same way: an agent search that crashes is that agent's failure.

`providers: :all` (the default) means every provider with a live data source: a provider whose
metadata says `live: false` is searched only when the caller names it. `Sig.OSINT.Providers.live_providers/0`
lists them, and `Sig.OSINT.UnifiedSearch` leaves the stubs out the same way.

### HTTP Client

`Sig.OSINT.HTTPClient` reports a response outside 2xx as `{:error, {:http_status, status, body}}`,
with a JSON body decoded, and a transport failure as `{:error, reason}`. It retries transport
failures, 408, 429 and 5xx, and never another 4xx. A provider maps the statuses that mean
something to its callers: the ARES client turns 404 into `{:error, :not_found}` and ARES's
400 `VYSTUP_PRILIS_MNOHO_VYSLEDKU` (over 1,000 results) into `{:error, :too_many_results}`;
SEC EDGAR turns 404 into `{:error, :not_found}`.

### Telemetry

`Sig.OSINT.Coordinator` emits `:telemetry` events. Attach a handler with
`:telemetry.attach_many/4` to measure searches.

| Event | Measurements | Metadata |
| --- | --- | --- |
| `[:sig, :osint, :search, :start]` | `system_time`, `monotonic_time` | `query` |
| `[:sig, :osint, :search, :stop]` | `duration` (native time units) | `query`, `options` |

- `Coordinator.search/2` emits the search events.
- A caller that runs its own span passes it as the `:telemetry_span` option. The module then
  emits no `:start` event, and its `:stop` event carries `monotonic_time` instead of
  `duration`, with the span in the `telemetry_span` metadata key.
- `test/sig/osint/coordinator_test.exs` attaches handlers and asserts both forms.

### Storage

`Sig.OSINT.Storage.Postgres` keeps entities in the `osint_*` tables (`Storage.Schema`). Every
child table (addresses, official roles, financial statements, relationships, documents) has a
UUID primary key, matching the schemas' `:binary_id`; migration
`20261210120000_convert_osint_child_ids_to_uuid` converted the bigint keys in place.
`Storage.KuzuDB` builds Cypher queries but has no database client yet: queries run through
the executor configured as `config :sig, Sig.OSINT.Storage.KuzuDB, executor: {module, fun}`
and return no rows without one.

## Provider Categories

The provider modules cover the following categories. Most of them are stubs without a live
data source; [Implementation Status](#implementation-status) lists the live ones.

### Core Business Registries
- Justice.cz (Business Registry)
- ARES (Administrative Registry of Economic Subjects)
- RES (Registry of Economic Subjects)
- Podnikatel.cz
- ISVS (Information System of Public Administration)
- DPH Registry (VAT Registry)
- Registr živnostenského podnikání (Trade Licensing Register)
- Finanční správa (Financial Administration)

### Property and Land Registries
- Katastr nemovitostí (Land Registry)
- ČÚZK (Czech Office for Surveying)
- RUIAN (Register of Territorial Identification)
- Nahlížení do katastru (Land Registry View)
- Územní plánování (Land Use Planning Registry)
- Majetek státu (State Property Registry)

### Government and Public Administration
- Czech Statistical Office
- Czech Trade Registry
- Registry of Subsidies and State Aid
- Veřejné zakázky (Public Procurement Registry)
- Evidence skutečných majitelů (Beneficial Ownership Registry)
- Czech National Bank Registry
- eJustice Portal
- Registr oznámení (Registry of Notifications)
- Správa základních registrů (Basic Registry Administration)
- Registr práv a povinností (Registry of Rights and Obligations)
- Registr osob (Registry of Persons)
- Registr obyvatel (Registry of Inhabitants)
- Volební registry (Election Registries)
- Centrální registr oznámení (Central Notification Registry)
- Registr smluv (Contract Registry)
- Národní registr poskytovatelů zdravotních služeb (National Registry of Healthcare Providers)

### Health and Social Services
- ÚZIS (Health Statistics Registry)
- ČSSZ (Social Security Registry)
- eRecept (Electronic Prescription Registry)
- Národní zdravotnický informační systém (National Health Information System)
- Registr zdravotnických prostředků (Medical Devices Registry)
- Registr poskytovatelů sociálních služeb (Social Services Provider Registry)
- VZP (Health Insurance Registry)
- Národní registr zdravotnických pracovníků (National Registry of Healthcare Professionals)

### Legal and Judicial
- Insolvenční rejstřík (Insolvency Registry)
- Exekuční rejstřík (Enforcement Registry)
- Rejstřík trestů (Criminal Records Registry)
- Evidence advokátů (Lawyers Registry)
- Evidence notářů (Notaries Registry)
- Evidence znalců a tlumočníků (Experts and Interpreters Registry)
- Evidence exekutorů (Executors Registry)
- Databáze rozhodnutí soudů (Court Decisions Database)
- Evidence soudních znalců (Court Experts Registry)
- Databáze konkurzů (Bankruptcy Database)

### Municipal and Regional
- Praha Municipal Registry
- Brno Municipal Registry
- Ostrava Municipal Registry
- Plzeň Municipal Registry
- Liberec Municipal Registry
- Olomouc Municipal Registry
- Hradec Králové Municipal Registry
- České Budějovice Municipal Registry
- Ústí nad Labem Municipal Registry
- Pardubice Municipal Registry
- Středočeský kraj (Central Bohemia Region Registry)
- Jihočeský kraj (South Bohemia Region Registry)

### Specialized Government Agencies
- Czech Patent Office
- ČTÚ (Czech Telecommunication Office)
- ERÚ (Energy Regulatory Office)
- SÚKL (State Institute for Drug Control)
- ČIŽP (Czech Environmental Inspection)
- SZPI (Czech Food Safety Authority)
- Celní správa (Customs Administration)
- Úřad práce (Czech Labor Office)
- Úřad průmyslového vlastnictví (Industrial Property Office)
- Úřad pro ochranu hospodářské soutěže (Competition Authority)
- Český báňský úřad (Czech Mining Authority)
- Státní pozemkový úřad (State Land Office)

And more: `lib/sig/osint/providers/` holds every provider module, and
[ADR-0025](../../../docs/adrs/adr-0025-osint-provider-architecture.md) the planned list.

## Implementation Status

Every provider module exposes `provider_info/0`, and its `live` key says whether results come
from a real data source. `Mix.Tasks.Osint.ValidateProviders.provider_info_pending/0` lists the
providers allowed to lack it, each with its reason; the list is empty. Every run of
`mix osint.validate_providers` prints how many providers and stubs the tree holds.
[PROVIDERS.md](PROVIDERS.md) lists the providers and every generator flag.

Live providers (hand-written):

| Module | Data source |
|--------|-------------|
| `Sig.OSINT.Providers.CzechRepublic.Business.ARES` (`ares_business`) | ARES REST API v3: subjects, commercial register (relationships) |
| `Sig.OSINT.Providers.Ares` (`ares`) | ARES REST API v3: subjects |
| `Sig.OSINT.Providers.DPH` (`dph`) | ARES REST API v3: VAT payers among the subjects |
| `Sig.OSINT.Providers.RES` (`res`) | ARES REST API v3: RES source |
| `Sig.OSINT.Providers.Rzp` (`rzp`) | ARES REST API v3: RŽP source (trade licences) |
| `Sig.OSINT.Providers.JusticeCz` (`justice_cz`) | or.justice.cz search page (HTML, parsed with Floki) |
| `Sig.OSINT.Providers.Cuzk` (`cuzk`) | ČÚZK WMS capabilities (service layers only) |
| `Sig.OSINT.Providers.SecEdgar` (`sec_edgar`) | SEC `company_tickers.json` and `data.sec.gov` |
| `Sig.OSINT.Providers.UkCompaniesHouse` (`uk_companies_house`) | Companies House API; needs `UK_COMPANIES_HOUSE_API_KEY` |

`Sig.OSINT.Providers.Cnb` is hand-written but has no usable data source and says
`live: false`. Every other provider module is a generated stub.

### ARES REST API

The ARES providers go through `Sig.OSINT.Providers.CzechRepublic.AresApi`, the client of the
ARES REST API v3 (`https://ares.gov.cz/ekonomicke-subjekty-v-be/rest`, OpenAPI at
`/v3/api-docs`). Each source has `GET /<source>/{ico}` and `POST /<source>/vyhledat` (a JSON
filter: `obchodniJmeno`, `ico`, `sidlo.textovaAdresa`, `pravniForma`, `start`, `pocet`);
the RES and RŽP sources search by `ico` only, and name search matches whole words. The client
refuses an IČO that is not 8 digits without a request (`:invalid_ico`) and maps `404` to
`:not_found` and `400 VYSTUP_PRILIS_MNOHO_VYSLEDKU` to `:too_many_results`.

### The stub contract

A stub (a module that starts with the generator's marker line) answers:

| Call | Answer |
|------|--------|
| `provider_info/0` | its metadata, with `live: false` |
| `search/2` | `{:ok, []}` |
| `get_entity/2` | `{:error, :not_found}` |
| `get_documents/2`, `get_relationships/2` | `{:ok, []}` |

`Sig.OSINT.Providers.live_providers/0` leaves stubs out of default fan-outs; a caller that
names a stub still reaches it. `mix osint.validate_providers --strict` and
`test/sig/osint/providers/provider_metadata_test.exs` enforce the contract.

## Usage

### Provider Information

```elixir
# Metadata of one provider
provider_info = Sig.OSINT.Providers.DPH.provider_info()

# Provider modules: all, with a live data source, primary, by feature or reliability
all_providers = Sig.OSINT.Providers.list_providers()
live_providers = Sig.OSINT.Providers.live_providers()
primary_providers = Sig.OSINT.Providers.primary_providers()
vat_providers = Sig.OSINT.Providers.providers_by_feature(:vat_status)
reliable_providers = Sig.OSINT.Providers.providers_by_reliability(0.9)
```

### Searching

```elixir
# Search a single provider by name or IČO
{:ok, results} = Sig.OSINT.Providers.JusticeCz.search("Škoda Auto")
{:ok, results} = Sig.OSINT.Providers.DPH.search("CZ00177041", max_results: 10)

# Search across providers
{:ok, results} = Sig.OSINT.Coordinator.search("Škoda Auto", strategy: :any, timeout: 5_000)
```

### Entities, Documents and Relationships

```elixir
# The ARES record of an IČO, with VAT details unless include_financial: false
{:ok, entity} = Sig.OSINT.Providers.CzechRepublic.Business.ARES.get_entity("00177041")

# A reference to the entity's documents in the commercial register (Justice.cz)
{:ok, documents} = Sig.OSINT.Providers.CzechRepublic.Business.ARES.get_documents("00177041")

# Statutory members and owners from the ARES commercial register source
{:ok, relationships} =
  Sig.OSINT.Providers.CzechRepublic.Business.ARES.get_relationships("00177041",
    relationship_types: [:manager]
  )
```

## Provider Generation

```bash
# Regenerate every stub from its own @moduledoc and provider_info/0
mix osint.generate_providers

# Check that every stub equals its regeneration (CI; writes nothing)
mix osint.generate_providers --check

# Preview: list the stubs a regeneration would change
mix osint.generate_providers --dry-run --verbose

# Regenerate a selection
mix osint.generate_providers --id=katastr
mix osint.generate_providers --country=CZ --primary --min-reliability=0.9

# A new stub (refuses to overwrite any existing file)
mix osint.generate_providers --new=katastr_vfk --name="Katastr VFK" --country=CZ \
  --features=property_records --priority=6 --reliability=0.9
```

A generated stub starts with the marker line `Sig.OSINT.ProviderGenerator.marker/0`; edit
the generator, never the stub. A file without the marker is a hand-written provider and is
never regenerated. Programmatically:

```elixir
{:ok, source} = Sig.OSINT.ProviderGenerator.new(%{
  id: :example_provider,
  name: "Example Provider",
  country: "CZ",
  primary: false,
  priority: 5,
  reliability: 0.9,
  features: [:entity_search]
})

{:ok, ^source} = Sig.OSINT.ProviderGenerator.regenerate(source)
```

Provider tests come from `scripts/generate_simple_provider_tests.exs` and
`scripts/generate_provider_test_queries.exs` (run from the repository root).

## Testing

Each provider includes a comprehensive test suite that verifies:

- Provider metadata
- Search functionality with different parameters
- Entity retrieval with various options
- Document access
- Relationship discovery

To run tests for all providers:

```bash
mix test test/sig/osint/providers
```

To run tests for a specific provider:

```bash
mix test test/sig/osint/providers/dph_test.exs
```

Tests never reach the network. `config/test.exs` routes `Sig.OSINT.HTTPClient` and
`Sig.OSINT.Storage.MeiliSearch` through `Sig.ReqStub` (`test/support/req_stub.ex`), which runs
the test's own `Req.Test` stub and answers `econnrefused` when the test registered none:

```elixir
Req.Test.stub(Sig.OSINT.HTTPClient, fn conn -> Req.Test.json(conn, %{"ico" => "27074358"}) end)
```

Tests tagged `:network_required` call the live services and are excluded by default;
`OSINT_NETWORK_TESTS=true mix test` routes HTTP to the network and runs them. For the
provider tests alone:
`OSINT_NETWORK_TESTS=true MIX_ENV=test mix test test/sig/osint/providers --only network_required`.
Without `UK_COMPANIES_HOUSE_API_KEY` the UK Companies House tests assert
`{:error, :api_key_missing}`. KuzuDB queries
run through `Sig.KuzuExecutorStub`.

A `Req.Test` stub belongs to the test process and the processes it starts (`$callers`). A
request made by another process, such as an application GenServer, finds no stub and meets
`econnrefused`, which is `Sig.ReqStub` answering, not the network: allow that process with
`Req.Test.allow(Sig.OSINT.Storage.MeiliSearch, self(), pid)`, or call
`Req.Test.set_req_test_to_shared()` in a test that does not run async.

## Contributing

To add a new provider:

1. Without a data source yet, generate a stub:
   `mix osint.generate_providers --new=your_provider_id --name=NAME --country=CODE`.
2. With a data source, write the module by hand (without the marker line): implement the
   `Sig.OSINT.Provider` callbacks through `Sig.OSINT.HTTPClient`, and say `live: true` in
   `provider_info/0`. `Sig.OSINT.ProviderRegistry` discovers the module.
3. Generate its tests (see [Provider Generation](#provider-generation)) and tag the tests
   that call the service `:network_required`.
4. `mix osint.validate_providers --strict` and `mix test test/sig/osint/providers` pass.
5. Document any provider-specific features or requirements

## References

- [ADR-0025: OSINT Provider Architecture](../../../docs/adrs/adr-0025-osint-provider-architecture.md)
- [Czech Registry Access Documentation](https://www.czechpoint.cz/public/verejne-registry/)
- [Justice.cz API Documentation](https://or.justice.cz/ias/ui/rejstrik)
- [ARES REST API v3 (OpenAPI)](https://ares.gov.cz/ekonomicke-subjekty-v-be/rest/v3/api-docs)
- [ARES REST API: provider details](../../../docs/osint/API_DOCUMENTATION.md#where-the-ares-data-comes-from)