defmodule Sig.OSINT.Storage.SchemaTest do
  @moduledoc """
  Inserts the OSINT schemas through `Sig.Repo`.

  The child tables were created with `bigserial` ids while the schemas declare
  `:binary_id`; `20261210120000_convert_osint_child_ids_to_uuid` gave them `uuid` ids, and
  these tests prove the schemas and the tables agree.
  """

  use Sig.DataCase, async: true

  alias Sig.OSINT.Storage.Schema.{
    Address,
    Document,
    FinancialStatement,
    OfficialRole,
    Organization,
    Person,
    Relationship
  }

  defp insert!(struct, attrs), do: struct |> struct.__struct__.changeset(attrs) |> Repo.insert!()

  defp organization!(id, name) do
    insert!(%Organization{}, %{id: id, name: name, ico: id, type: :company, provider_id: "ares"})
  end

  test "an Organization is stored with an Address and a Relationship" do
    organization = organization!("12345678", "Example Company s.r.o.")
    subsidiary = organization!("87654321", "Example Subsidiary s.r.o.")

    address =
      insert!(%Address{}, %{
        entity_id: organization.id,
        entity_type: :organization,
        full_address: "Václavské náměstí 1, 110 00 Praha 1",
        city: "Praha",
        address_type: :registered,
        provider_id: "ares"
      })

    relationship =
      insert!(%Relationship{}, %{
        source_id: organization.id,
        source_type: :organization,
        target_id: subsidiary.id,
        target_type: :organization,
        type: :subsidiary,
        percentage: Decimal.new("100"),
        provider_id: "justice"
      })

    assert {:ok, _} = Ecto.UUID.cast(address.id)
    assert {:ok, _} = Ecto.UUID.cast(relationship.id)

    loaded =
      Organization
      |> Repo.get!(organization.id)
      |> Repo.preload([:addresses, :outgoing_relationships])

    assert [%Address{id: address_id, city: "Praha"}] = loaded.addresses
    assert address_id == address.id

    assert [%Relationship{type: :subsidiary, target_id: "87654321"}] =
             loaded.outgoing_relationships

    assert [%Relationship{source_id: "12345678"}] =
             subsidiary
             |> Repo.preload(:incoming_relationships)
             |> Map.get(:incoming_relationships)
  end

  test "officials, financial statements and documents get UUID ids" do
    organization = organization!("11223344", "Officials s.r.o.")

    person =
      insert!(%Person{}, %{
        id: "person_1",
        first_name: "Jan",
        last_name: "Novák",
        provider_id: "justice"
      })

    role =
      insert!(%OfficialRole{}, %{
        organization_id: organization.id,
        person_id: person.id,
        role: "jednatel",
        provider_id: "justice"
      })

    statement =
      insert!(%FinancialStatement{}, %{
        organization_id: organization.id,
        year: 2025,
        currency: "CZK",
        revenue: Decimal.new("1000000"),
        provider_id: "justice"
      })

    document =
      insert!(%Document{}, %{
        entity_id: organization.id,
        entity_type: :organization,
        title: "Výroční zpráva 2025",
        document_type: "annual_report",
        provider_id: "justice"
      })

    for record <- [role, statement, document], do: assert({:ok, _} = Ecto.UUID.cast(record.id))

    loaded =
      Organization
      |> Repo.get!(organization.id)
      |> Repo.preload([:officials, :financial_statements, :documents])

    assert [%Person{last_name: "Novák"}] = loaded.officials
    assert [%FinancialStatement{year: 2025}] = loaded.financial_statements
    assert [%Document{document_type: "annual_report"}] = loaded.documents
  end
end
