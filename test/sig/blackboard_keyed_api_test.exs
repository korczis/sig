defmodule Sig.BlackboardKeyedApiTest do
  @moduledoc """
  The keyed API of `Sig.Blackboard` (`post/2`, `read/1`, `delete/1`) and its
  `Blackboard.write/2`, `Blackboard.read/1`, `Blackboard.delete/1` delegates, over the
  application's ETS store.
  """
  use ExUnit.Case, async: true

  defp unique_key, do: "keyed-test:#{System.unique_integer([:positive])}"

  describe "Sig.Blackboard keyed API" do
    test "read of a key never posted is not found" do
      assert Sig.Blackboard.read(unique_key()) == {:error, :not_found}
    end

    test "post then read returns the value" do
      key = unique_key()

      assert Sig.Blackboard.post(key, %{status: :active}) == :ok
      assert Sig.Blackboard.read(key) == {:ok, %{status: :active}}
    end

    test "the latest post wins" do
      key = unique_key()

      :ok = Sig.Blackboard.post(key, 1)
      :ok = Sig.Blackboard.post(key, 2)

      assert Sig.Blackboard.read(key) == {:ok, 2}
    end

    test "delete makes the key not found" do
      key = unique_key()

      :ok = Sig.Blackboard.post(key, "value")
      assert Sig.Blackboard.delete(key) == :ok
      assert Sig.Blackboard.read(key) == {:error, :not_found}
    end

    test "post refused by the storage returns an error message" do
      assert {:error, message} = Sig.Blackboard.post(:not_a_binary_key, "value")
      assert is_binary(message)
    end

    test "get_recent_messages returns an empty list" do
      assert Sig.Blackboard.get_recent_messages(10) == {:ok, []}
    end
  end

  describe "Blackboard delegates" do
    test "write/read/delete go through Sig.Blackboard" do
      key = unique_key()

      assert Blackboard.write(key, %{lab: 1}) == :ok
      assert Blackboard.read(key) == {:ok, %{lab: 1}}
      assert Sig.Blackboard.read(key) == {:ok, %{lab: 1}}
      assert Blackboard.delete(key) == :ok
      assert Blackboard.read(key) == {:error, :not_found}
    end
  end
end
