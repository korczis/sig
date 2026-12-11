defmodule Sig.OSINT.Storage.PostgresTest do
  @moduledoc """
  Tests for `Sig.OSINT.Storage.Postgres`: storing organizations, people and generic entities
  with their related data, and reading them back.
  """

  use Sig.DataCase, async: true

  import ExUnit.CaptureLog

  alias Sig.OSINT.Storage.Postgres
  alias Sig.OSINT.Storage.Schema

  @organization %{
    ico: "27074358",
    name: "Example Company s.r.o.",
    legal_form: "s.r.o.",
    type: "company",
    address: %{
      street: "Václavské náměstí 1",
      city: "Praha",
      postal_code: "11000",
      full_address: "Václavské náměstí 1, 110 00 Praha 1"
    },
    officials: [%{name: "Jan Novák", role: "jednatel"}],
    financial_statements: [%{year: 2025, revenue: Decimal.new("1000000")}],
    relationships: [%{id: "99887766", ico: "99887766", type: :subsidiary, percentage: 60}],
    documents: [%{title: "Výroční zpráva 2025", type: "annual_report"}]
  }

  describe "store_entity/3" do
    test "stores an organization with all of its related data" do
      assert {:ok, "27074358"} = Postgres.store_entity("ares", @organization)

      organization =
        Schema.Organization
        |> Repo.get!("27074358")
        |> Repo.preload([
          :addresses,
          :officials,
          :financial_statements,
          :outgoing_relationships,
          :documents
        ])

      assert organization.type == :company
      assert [%{city: "Praha", country: "CZ", address_type: :registered}] = organization.addresses
      assert [%{first_name: "Jan", last_name: "Novák"}] = organization.officials
      assert [%{year: 2025, currency: "CZK"}] = organization.financial_statements
      assert [%{type: :subsidiary, target_id: "99887766"}] = organization.outgoing_relationships
      assert [%{document_type: "annual_report", language: "cs"}] = organization.documents
    end

    test "storing the same organization again updates it" do
      assert {:ok, _} = Postgres.store_entity("ares", @organization)

      updated = %{@organization | name: "Renamed s.r.o.", address: "Nová 2, Brno"}
      assert {:ok, "27074358"} = Postgres.store_entity("ares", updated)

      organization = Schema.Organization |> Repo.get!("27074358") |> Repo.preload(:addresses)
      assert organization.name == "Renamed s.r.o."
      assert [%{full_address: "Nová 2, Brno"}] = organization.addresses
      assert Repo.aggregate(Schema.OfficialRole, :count) == 1
      assert Repo.aggregate(Schema.Relationship, :count) == 1
    end

    test "gives an organization and a relationship without a type the default type" do
      entity = %{ico: "55667788", name: "Untyped s.r.o.", relationships: [%{id: "11111111"}]}

      assert {:ok, "55667788"} = Postgres.store_entity("ares", entity)

      organization =
        Schema.Organization |> Repo.get!("55667788") |> Repo.preload(:outgoing_relationships)

      assert organization.type == :company
      assert [%{type: :other}] = organization.outgoing_relationships
    end

    test "stores officials by their id or by a name of one word, and skips odd addresses" do
      entity = %{
        ico: "44556677",
        name: "Officials s.r.o.",
        address: 42,
        officials: [
          %{id: "person_x", name: "Jan Novák", role: "jednatel"},
          %{name: "Madonna", role: "prokurista"}
        ]
      }

      assert {:ok, "44556677"} = Postgres.store_entity("ares", entity)

      organization =
        Schema.Organization |> Repo.get!("44556677") |> Repo.preload([:addresses, :officials])

      assert organization.addresses == []
      ids = organization.officials |> Enum.map(& &1.id) |> Enum.sort()
      assert "person_x" in ids

      assert %{first_name: "Madonna", last_name: nil} =
               Enum.find(organization.officials, &(&1.id != "person_x"))
    end

    test "stores a person" do
      person = %{id: "person_42", first_name: "Eva", last_name: "Dvořáková", address: "Brno"}

      assert {:ok, "person_42"} = Postgres.store_entity("justice", person)
      assert %Schema.Person{last_name: "Dvořáková"} = Repo.get!(Schema.Person, "person_42")
    end

    test "refuses an entity that is neither an organization nor a person" do
      assert {:error, :unclassified_entity} =
               Postgres.store_entity("other", %{id: "unknown_1", foo: "bar"})

      assert {:error, :not_found} = Postgres.get_entity("unknown_1")
    end

    test "refuses an entity without an id or ICO, and logs why" do
      {result, log} = with_log(fn -> Postgres.store_entity("ares", %{name: "Nameless"}) end)

      assert result == {:error, "Entity must have an :id or :ico field"}
      assert log =~ "[error] Entity must have an :id or :ico field"
    end

    @tag :capture_log
    test "rolls back when related data is invalid" do
      invalid = Map.put(@organization, :documents, [%{title: nil, type: nil}])

      # A document needs a title and a type
      assert {:error, %Ecto.InvalidChangesetError{}} = Postgres.store_entity("ares", invalid)
      assert Repo.get(Schema.Organization, "27074358") == nil
    end
  end

  describe "search/2" do
    setup do
      {:ok, _} = Postgres.store_entity("ares", @organization)
      :ok
    end

    test "finds organizations by ICO, address and official" do
      for query <- [%{ico: "27074358"}, %{address: "Václavské"}, %{person: "Jan Nov"}] do
        assert {:ok, [%{id: "27074358", type: "organization"}]} = Postgres.search(query)
      end
    end

    test "ignores unknown filters and pages the results" do
      assert {:ok, [_]} = Postgres.search(%{ico: "27074358", unknown: "x"}, limit: 5, offset: 0)
      assert {:ok, []} = Postgres.search(%{ico: "27074358"}, offset: 1)
    end
  end

  describe "get_related_entities/2" do
    test "returns the entities on both sides of a relationship" do
      {:ok, _} = Postgres.store_entity("ares", %{ico: "99887766", name: "Subsidiary a.s."})
      {:ok, _} = Postgres.store_entity("ares", @organization)

      assert {:ok, [subsidiary]} = Postgres.get_related_entities("27074358")
      assert subsidiary.name == "Subsidiary a.s."
      assert subsidiary.relationship == :subsidiary

      assert {:ok, [parent]} =
               Postgres.get_related_entities("99887766", relationship_types: [:subsidiary])

      assert parent.id == "27074358"
    end

    test "returns a related person" do
      {:ok, _} =
        Postgres.store_entity("justice", %{id: "person_7", first_name: "Eva", last_name: "Malá"})

      {:ok, _} =
        Postgres.store_entity("ares", %{
          ico: "11223344",
          name: "Family s.r.o.",
          relationships: [%{id: "person_7", first_name: "Eva", type: :other}]
        })

      assert {:ok, [%{id: "person_7", last_name: "Malá"}]} =
               Postgres.get_related_entities("11223344")
    end

    test "returns a related entity that was never stored by its id and type" do
      {:ok, _} = Postgres.store_entity("ares", @organization)

      {result, log} = with_log(fn -> Postgres.get_related_entities("27074358") end)

      assert {:ok, [subsidiary]} = result

      assert %{id: "99887766", entity_type: :organization, stored: false} = subsidiary
      assert subsidiary.relationship == :subsidiary
      assert Decimal.equal?(subsidiary.relationship_percentage, 60)
      refute log =~ "[error]"
    end
  end

  describe "get_entity/2" do
    test "returns an organization, with its relations when asked" do
      {:ok, _} = Postgres.store_entity("ares", @organization)

      assert {:ok, %Schema.Organization{name: "Example Company s.r.o."}} =
               Postgres.get_entity("27074358")

      assert {:ok, organization} = Postgres.get_entity("27074358", include_related: true)
      assert [%{city: "Praha"}] = organization.addresses
      assert [%{name: "Jan Novák", role: "jednatel"}] = organization.officials
      assert [%{year: 2025}] = organization.financial_statements
    end

    test "returns a person, with roles when asked" do
      {:ok, _} = Postgres.store_entity("ares", @organization)
      [role] = Repo.all(Schema.OfficialRole)

      assert {:ok, %Schema.Person{first_name: "Jan"}} = Postgres.get_entity(role.person_id)
      assert {:ok, person} = Postgres.get_entity(role.person_id, include_related: true)
      assert [%{organization_name: "Example Company s.r.o.", role: "jednatel"}] = person.roles
    end

    test "returns :not_found for an unknown id" do
      assert {:error, :not_found} = Postgres.get_entity("does-not-exist")
    end
  end
end
