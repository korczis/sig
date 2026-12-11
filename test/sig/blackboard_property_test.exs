defmodule Sig.BlackboardPropertyTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Sig.Blackboard

  property "ordering is monotonic and no duplicates per topic" do
    check all(
            payloads <-
              list_of(map_of(string(:alphanumeric), integer(), min_length: 1),
                min_length: 5,
                max_length: 30
              )
          ) do
      ns = "prop"
      topic = "order"

      Enum.each(payloads, fn p ->
        assert {:ok, _msg} = Blackboard.emit(%{ns: ns, topic: topic, payload: p})
      end)

      {items, _next} = Blackboard.fetch(ns, topic, limit: 1000)
      seqs = Enum.map(items, & &1.seq)

      assert seqs == Enum.sort(seqs)
      assert Enum.uniq(seqs) == seqs
    end
  end
end
