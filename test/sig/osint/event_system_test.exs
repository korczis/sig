defmodule Sig.OSINT.EventSystemTest do
  @moduledoc """
  Tests for the OSINT event system: `Sig.OSINT.Event.Publisher` broadcasts data changes on
  `Sig.PubSub`, and `Sig.OSINT.Event.Subscriber` subscribes the calling process and
  dispatches the messages it receives to the registered handlers. The topics are shared,
  so these tests run synchronously and match on their own entity ids.
  """

  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Sig.OSINT.Event.{Publisher, Subscriber}

  setup do
    on_exit(&Subscriber.unsubscribe_all/0)
    %{id: "event_test_#{System.unique_integer([:positive])}"}
  end

  describe "publishing" do
    test "broadcasts every kind of change on its topic", %{id: id} do
      handler = fn _event -> :ok end

      for subscribe <- [
            &Subscriber.subscribe_entity_stored/1,
            &Subscriber.subscribe_entity_deleted/1,
            &Subscriber.subscribe_relationship_stored/1,
            &Subscriber.subscribe_relationship_deleted/1,
            &Subscriber.subscribe_document_stored/1
          ] do
        assert :ok = subscribe.(handler)
      end

      assert :ok = Publisher.publish_entity_stored("ares", id, %{name: "Example"})
      assert :ok = Publisher.publish_entity_deleted("ares", id)
      assert :ok = Publisher.publish_relationship_stored("ares", id, "2", %{type: :ownership})
      assert :ok = Publisher.publish_relationship_deleted("ares", id, "2", :ownership)
      assert :ok = Publisher.publish_document_stored("justice", id, %{title: "Report"})

      assert_receive {:entity_stored,
                      %{provider_id: "ares", entity_id: ^id, entity: %{name: "Example"}} = event}

      assert %DateTime{} = event.timestamp
      assert_receive {:entity_deleted, %{entity_id: ^id}}
      assert_receive {:relationship_stored, %{source_id: ^id, target_id: "2"}}

      assert_receive {:relationship_deleted, %{source_id: ^id, relationship_type: :ownership}}

      assert_receive {:document_stored, %{entity_id: ^id, document: %{title: "Report"}}}
    end

    test "broadcasts raw events to custom subscribers", %{id: id} do
      assert :ok = Subscriber.subscribe_custom("osint:test", :tested, fn _event -> :ok end)
      assert :ok = Publisher.publish_raw("osint:test", :tested, %{entity_id: id})

      assert_receive {:tested, %{entity_id: ^id, timestamp: %DateTime{}}}
    end
  end

  describe "Subscriber.handle_info/2" do
    test "passes each message to the handler of its topic", %{id: id} do
      test_pid = self()
      handler = &send(test_pid, {:handled, &1})

      subscriptions = [
        entity_stored: &Subscriber.subscribe_entity_stored/1,
        relationship_stored: &Subscriber.subscribe_relationship_stored/1,
        relationship_deleted: &Subscriber.subscribe_relationship_deleted/1,
        document_stored: &Subscriber.subscribe_document_stored/1,
        tested: &Subscriber.subscribe_custom("osint:test", :tested, &1)
      ]

      for {event_type, subscribe} <- subscriptions do
        subscribe.(handler)

        message = {event_type, %{entity_id: id, type: event_type}}
        assert {:noreply, :state} = Subscriber.handle_info(message, :state)

        assert_received {:handled, %{entity_id: ^id, type: ^event_type}}
      end
    end

    test "logs a handler that raises" do
      Subscriber.subscribe_entity_deleted(fn _event -> raise "broken handler" end)

      log =
        capture_log(fn ->
          assert {:noreply, :state} =
                   Subscriber.handle_info({:entity_deleted, %{entity_id: "1"}}, :state)
        end)

      assert log =~ "Error handling event :entity_deleted"
      assert log =~ "broken handler"
    end

    test "warns about a topic without a handler" do
      log =
        capture_log(fn ->
          assert {:noreply, :state} = Subscriber.handle_info({:document_stored, %{}}, :state)
        end)

      assert log =~ "No handler registered for topic osint:document:stored"
    end

    test "ignores events nobody subscribed to" do
      assert {:noreply, :state} = Subscriber.handle_info({:never_subscribed, %{}}, :state)
    end
  end

  describe "unsubscribing" do
    test "unsubscribe/1 stops the messages of one topic", %{id: id} do
      Subscriber.subscribe_entity_stored(fn _event -> :ok end)
      assert :ok = Subscriber.unsubscribe("osint:entity:stored")

      Publisher.publish_entity_stored("ares", id, %{})
      refute_receive {:entity_stored, %{entity_id: ^id}}, 50
    end

    test "unsubscribe_all/0 stops the messages of every topic", %{id: id} do
      Subscriber.subscribe_entity_deleted(fn _event -> :ok end)
      Subscriber.subscribe_document_stored(fn _event -> :ok end)
      assert :ok = Subscriber.unsubscribe_all()

      Publisher.publish_entity_deleted("ares", id)
      Publisher.publish_document_stored("ares", id, %{})
      refute_receive {_type, %{entity_id: ^id}}, 50
    end
  end

  test "start_subscribers/0 subscribes the storage adapters to every topic", %{id: id} do
    capture_log(fn -> assert :ok = Subscriber.start_subscribers() end)

    Publisher.publish_relationship_deleted("ares", id, "2", :ownership)
    assert_receive {:relationship_deleted, %{source_id: ^id}}
  end
end
