defmodule SigWeb.JSONSafeTest do
  use ExUnit.Case, async: true

  alias SigWeb.JSONSafe

  test "keeps what JSON carries" do
    value = %{"s" => "text", a: 1, b: 1.5, c: true, d: nil, e: :atom, f: [1, "x"]}
    assert JSONSafe.convert(value) == value
  end

  test "keeps the date, time and decimal structs Jason encodes" do
    now = DateTime.utc_now()

    assert JSONSafe.convert(%{at: now, d: Decimal.new("1.5")}) == %{
             at: now,
             d: Decimal.new("1.5")
           }
  end

  test "writes PIDs, references, ports and functions as text, and tuples as lists" do
    pid = self()
    ref = make_ref()
    fun = fn -> :ok end
    port = Port.list() |> List.first()

    converted = JSONSafe.convert(%{pid: pid, ref: ref, fun: fun, port: port, pair: {:ok, pid}})

    assert converted.pid == inspect(pid)
    assert converted.ref == inspect(ref)
    assert converted.fun == inspect(fun)
    assert converted.port == inspect(port)
    assert converted.pair == [:ok, inspect(pid)]
    assert {:ok, _json} = Jason.encode(converted)
  end

  test "turns structs into maps, and keys and binaries JSON cannot carry into text" do
    converted = JSONSafe.convert(%{{:a, 1} => URI.parse("https://example.com"), bin: <<255>>})

    assert %{"{:a, 1}" => %{host: "example.com"} = uri} = converted
    refute Map.has_key?(uri, :__struct__)
    assert converted.bin == inspect(<<255>>)
    assert {:ok, _json} = Jason.encode(converted)
  end

  test "keeps the items of an improper list and writes its tail as text" do
    assert JSONSafe.convert([1, 2 | :tail]) == [1, 2, ":tail"]
  end
end
