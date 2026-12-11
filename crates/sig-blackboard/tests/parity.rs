//! Parity with the Elixir suites: each module is one Elixir test file, each test one of its
//! tests (same inputs, same observable results), named after it. Elixir-only plumbing is
//! left out and listed in `crates/sig-blackboard/README.md` (GenServer restarts, ETS table
//! types, telemetry, keyword-vs-map opts, adapter modules as values, sinks).
//!
//! Times are explicit: `T0` is an arbitrary Unix millisecond, and a test that needs time to
//! pass passes a later `now`.

use serde_json::{json, Value};
use sig_blackboard::board::Board;
use sig_blackboard::doc::{Doc, Filter};
use sig_blackboard::envelope::{self, Envelope};
use sig_blackboard::facade::PostOpts;
use sig_blackboard::store::{MemoryStore, Store};
use sig_blackboard::wal::{Op, Wal, WalEvent};
use sig_blackboard::Code;

const T0: i64 = 1_765_000_000_000;

fn obj(v: Value) -> serde_json::Map<String, Value> {
    v.as_object().unwrap().clone()
}

fn stored(id: &str, ns: &str, kind: &str, value: Value) -> Value {
    json!({"id": id, "bb_id": "test", "ns": ns, "kind": kind,
           "meta": {"rev": 1, "created_at": T0, "updated_at": T0}, "value": value})
}

fn wal_event(id: &str, op: Op) -> WalEvent {
    let doc = Doc::from_stored(&json!({"id": id, "value": "data"})).unwrap();
    WalEvent {
        op,
        key: format!("default:{id}:0"),
        doc,
    }
}

/// test/blackboard/core_test.exs, describe "Blackboard.Envelope"
mod core_envelope {
    use super::*;

    #[test]
    fn creates_envelope_with_all_required_fields() {
        let e = Envelope::new(
            "msg_001",
            "test_board",
            obj(json!({"schema": "test", "version": "1.0", "revision": 1})),
            json!({"text": "Hello World"}),
        );
        assert_eq!(e.id, "msg_001");
        assert_eq!(e.blackboard_id, "test_board");
        assert_eq!(e.meta["schema"], "test");
        assert_eq!(e.value["text"], "Hello World");
    }

    #[test]
    fn create_generates_envelope_with_automatic_metadata() {
        let e = Envelope::create(
            "msg_002",
            "test_board",
            json!({"data": "test"}),
            Value::Null,
            T0,
        );
        assert_eq!(e.meta["revision"], 1);
        assert_eq!(e.meta["created_at"], T0);
        assert_eq!(e.meta["updated_at"], T0);
        assert_eq!(e.value["data"], "test");
    }

    #[test]
    fn create_merges_custom_metadata() {
        let e = Envelope::create(
            "msg_003",
            "test_board",
            json!({"data": "test"}),
            json!({"schema": "custom", "tags": ["test", "unit"]}),
            T0,
        );
        assert_eq!(e.meta["schema"], "custom");
        assert_eq!(e.meta["tags"], json!(["test", "unit"]));
        assert_eq!(e.meta["revision"], 1);
    }

    #[test]
    fn update_value_increments_revision_and_updates_timestamp() {
        let e = Envelope::create(
            "msg_004",
            "test_board",
            json!({"counter": 1}),
            Value::Null,
            T0,
        );
        let u = e.update_value(json!({"counter": 2}), T0 + 1);
        assert_eq!(u.value["counter"], 2);
        assert_eq!(u.meta["revision"], 2);
        assert!(u.meta["updated_at"].as_i64() > e.meta["updated_at"].as_i64());
    }

    #[test]
    fn update_meta_merges_new_metadata() {
        let e = Envelope::create(
            "msg_005",
            "test_board",
            json!({"data": "test"}),
            Value::Null,
            T0,
        );
        let u = e.update_meta(obj(
            json!({"schema": "updated_schema", "tags": ["new", "tags"]}),
        ));
        assert_eq!(u.meta["schema"], "updated_schema");
        assert_eq!(u.meta["tags"], json!(["new", "tags"]));
        assert_eq!(u.meta["revision"], e.meta["revision"]);
    }

    #[test]
    fn expired_detects_expired_envelopes() {
        let past = T0 - 3_600_000;
        let old = Envelope::create(
            "msg_006",
            "b",
            json!({}),
            json!({"ttl": 1800, "created_at": past}),
            T0,
        );
        assert!(old.expired(T0));
        let fresh = Envelope::create(
            "msg_007",
            "b",
            json!({}),
            json!({"ttl": 3600, "created_at": T0}),
            T0,
        );
        assert!(!fresh.expired(T0));
        let no_ttl = Envelope::create("msg_008", "b", json!({}), Value::Null, T0);
        assert!(!no_ttl.expired(T0 + 10_000_000));
    }

    #[test]
    fn address_generates_hierarchical_address() {
        let e = Envelope::create("msg_009", "chat_room", json!({}), Value::Null, T0);
        assert_eq!(e.address(), "/blackboards/chat_room/messages/msg_009");
    }

    #[test]
    fn tags_extracts_tags_from_metadata() {
        let e = Envelope::create(
            "msg_010",
            "b",
            json!({}),
            json!({"tags": ["urgent", "important"]}),
            T0,
        );
        assert_eq!(e.tags(), vec!["urgent", "important"]);
        assert!(Envelope::create("msg_011", "b", json!({}), Value::Null, T0)
            .tags()
            .is_empty());
    }

    #[test]
    fn add_tags_adds_unique_tags() {
        let e = Envelope::create("msg_012", "b", json!({}), json!({"tags": ["existing"]}), T0);
        let mut tags = e.add_tags(&["new", "existing", "another"]).tags();
        tags.sort();
        assert_eq!(tags, vec!["another", "existing", "new"]);
    }

    #[test]
    fn validate_validates_envelope_structure() {
        assert_eq!(
            Envelope::create("msg_013", "b", json!({}), Value::Null, T0).validate(),
            Ok(())
        );
        for invalid in [
            json!({"id": "", "blackboard_id": "board", "meta": {}, "value": {}}),
            json!({"id": "valid", "blackboard_id": "", "meta": {}, "value": {}}),
            json!({"id": "valid", "blackboard_id": "board", "meta": "not_map", "value": {}}),
            json!({"not_an_envelope": true}),
        ] {
            assert!(envelope::validate(&invalid).is_err(), "{invalid}");
        }
    }

    #[test]
    fn json_serializes_envelope_and_round_trips() {
        let e = Envelope::create(
            "msg_014",
            "test_board",
            json!({"text": "hello"}),
            Value::Null,
            T0,
        );
        let text = serde_json::to_string(&e).unwrap();
        assert!(text.contains("msg_014") && text.contains("test_board") && text.contains("hello"));
        let back: Envelope = serde_json::from_str(&text).unwrap();
        assert_eq!(back, e);
    }
}

/// test/blackboard/core_test.exs, describe "Blackboard.Storage.Ets"
mod core_storage {
    use super::*;

    fn store_with(docs: &[Value]) -> MemoryStore {
        let mut s = MemoryStore::new();
        for d in docs {
            s.upsert_value(d, T0).unwrap();
        }
        s
    }

    #[test]
    fn read_returns_document_when_exists() {
        let s = store_with(&[stored(
            "test_doc",
            "test",
            "message",
            json!({"text": "test message"}),
        )]);
        let d = s.read("test_doc", T0, false).unwrap();
        assert_eq!(d.value["text"], "test message");
        assert_eq!(d.id, "test_doc");
    }

    #[test]
    fn read_returns_not_found_when_document_does_not_exist() {
        assert!(MemoryStore::new().read("non_existent", T0, false).is_none());
    }

    #[test]
    fn read_returns_not_found_for_expired_documents() {
        let mut d = stored("expired_doc", "test", "message", json!({"text": "expired"}));
        d["meta"]["ttl"] = json!(T0 / 1000 - 3600);
        let s = store_with(&[d]);
        assert!(s.read("expired_doc", T0, false).is_none());
        assert!(
            s.read("expired_doc", T0, true).is_some(),
            "include_expired reads it back"
        );
    }

    #[test]
    fn upsert_stores_new_document() {
        let s = store_with(&[stored(
            "upsert_test",
            "test",
            "message",
            json!({"text": "new document"}),
        )]);
        assert_eq!(
            s.read("upsert_test", T0, false).unwrap().value["text"],
            "new document"
        );
    }

    #[test]
    fn upsert_updates_existing_document() {
        let mut updated = stored("update_test", "test", "message", json!({"text": "updated"}));
        updated["meta"]["rev"] = json!(2);
        let s = store_with(&[
            stored(
                "update_test",
                "test",
                "message",
                json!({"text": "original"}),
            ),
            updated,
        ]);
        let d = s.read("update_test", T0, false).unwrap();
        assert_eq!(d.value["text"], "updated");
        assert_eq!(d.meta.rev, 2);
    }

    #[test]
    fn delete_removes_existing_document() {
        let mut s = store_with(&[stored("delete_test", "test", "message", json!({}))]);
        assert!(s.delete("delete_test"));
        assert!(s.read("delete_test", T0, false).is_none());
    }

    #[test]
    fn delete_returns_not_found_for_non_existent_document() {
        assert!(!MemoryStore::new().delete("non_existent_delete"));
    }

    #[test]
    fn match_filters_by_namespace() {
        let s = store_with(&[
            stored("match_1", "unique_ns", "msg", json!({"n": 1})),
            stored("match_2", "unique_ns", "msg", json!({"n": 2})),
            stored("match_3", "other", "msg", json!({"n": 3})),
        ]);
        let ids: Vec<String> = s
            .matching(&[Filter::Ns("unique_ns".into())], 100, T0)
            .into_iter()
            .map(|d| d.id)
            .collect();
        assert_eq!(ids, vec!["match_1", "match_2"]);
    }

    #[test]
    fn match_filters_by_kind() {
        let s = store_with(&[
            stored("kind_1", "test", "unique_kind", json!({})),
            stored("kind_2", "test", "unique_kind", json!({})),
            stored("kind_3", "test", "other", json!({})),
        ]);
        assert_eq!(
            s.matching(&[Filter::Kind("unique_kind".into())], 100, T0)
                .len(),
            2
        );
    }

    fn indexed(id: &str, ns: &str, key: &str, value: &str) -> Value {
        let mut d = stored(id, ns, "msg", json!({}));
        d["indexes"] = json!({ key: value });
        d
    }

    #[test]
    fn match_filters_by_index_value() {
        let s = store_with(&[
            indexed("idx_1", "test", "author", "unique_author"),
            indexed("idx_2", "test", "author", "other_author"),
        ]);
        let r = s.matching(
            &[Filter::Index("author".into(), json!("unique_author"))],
            100,
            T0,
        );
        assert_eq!(r.len(), 1);
        assert_eq!(r[0].id, "idx_1");
    }

    #[test]
    fn match_filters_by_index_in_list() {
        let s = store_with(&[
            indexed("list_1", "test", "status", "s1"),
            indexed("list_2", "test", "status", "s2"),
            indexed("list_3", "test", "status", "s3"),
        ]);
        let r = s.matching(
            &[Filter::IndexIn(
                "status".into(),
                vec![json!("s1"), json!("s2")],
            )],
            100,
            T0,
        );
        assert_eq!(
            r.iter().map(|d| d.id.as_str()).collect::<Vec<_>>(),
            vec!["list_1", "list_2"]
        );
    }

    #[test]
    fn match_combines_multiple_filters() {
        let s = store_with(&[
            indexed("combo_1", "combo_ns", "author", "combo_author"),
            indexed("combo_2", "combo_ns", "author", "other"),
            indexed("combo_3", "other", "author", "combo_author"),
        ]);
        let r = s.matching(
            &[
                Filter::Ns("combo_ns".into()),
                Filter::Index("author".into(), json!("combo_author")),
            ],
            100,
            T0,
        );
        assert_eq!(r.len(), 1);
        assert_eq!(r[0].id, "combo_1");
    }

    #[test]
    fn match_respects_limit_parameter() {
        let docs: Vec<Value> = (1..=10)
            .map(|i| {
                stored(
                    &format!("limit_test_{i}"),
                    "limit_test",
                    "msg",
                    json!({"index": i}),
                )
            })
            .collect();
        let s = store_with(&docs);
        let r = s.matching(&[Filter::Ns("limit_test".into())], 5, T0);
        assert_eq!(r.len(), 5);
        assert_eq!(r[0].value["index"], 6, "the latest five, oldest first");
    }

    #[test]
    fn apply_event_handles_upsert_events() {
        let mut s = MemoryStore::new();
        let doc = Doc::from_stored(&stored(
            "event_upsert",
            "test",
            "msg",
            json!({"text": "event test"}),
        ))
        .unwrap();
        s.apply(Op::Upsert, &doc, T0).unwrap();
        assert_eq!(
            s.read("event_upsert", T0, false).unwrap().value["text"],
            "event test"
        );
        s.apply(Op::Upsert, &doc, T0 + 5).unwrap();
        assert_eq!(s.len(), 1, "re-applying is a no-op");
        assert_eq!(s.read("event_upsert", T0, false).unwrap().inserted_at, T0);
    }

    #[test]
    fn apply_event_handles_delete_events() {
        let mut s = store_with(&[stored("event_delete", "test", "msg", json!({}))]);
        let doc = s.read("event_delete", T0, false).unwrap();
        s.apply(Op::Delete, &doc, T0).unwrap();
        assert!(s.read("event_delete", T0, false).is_none());
        s.apply(Op::Delete, &doc, T0).unwrap();
    }

    #[test]
    fn reset_from_snapshot_clears_all_data_for_empty_snapshot() {
        let docs: Vec<Value> = (1..=5)
            .map(|i| stored(&format!("reset_test_{i}"), "test", "msg", json!({})))
            .collect();
        let mut s = store_with(&docs);
        assert!(s.len() >= 5);
        s.reset();
        assert!(s.is_empty());
        s.upsert_value(&docs[0], T0).unwrap();
        assert_eq!(
            s.read("reset_test_1", T0, false).unwrap().seq,
            1,
            "sequence counters reset too"
        );
    }

    #[test]
    fn stats_returns_storage_statistics() {
        let s = store_with(&[stored("a", "test", "msg", json!({}))]);
        let st = s.stats(T0);
        assert_eq!(st["docs"], 1);
        assert!(st["memory_bytes"].as_u64().unwrap() > 0);
    }

    #[test]
    fn describe_returns_storage_description() {
        assert_eq!(MemoryStore::new().engine(), "memory");
    }

    #[test]
    fn sequence_numbers_count_within_ns_and_board() {
        let s = store_with(&[
            stored("a", "x", "msg", json!({})),
            stored("b", "x", "msg", json!({})),
            stored("c", "y", "msg", json!({})),
        ]);
        let seq = |id| s.read(id, T0, false).unwrap().seq;
        assert_eq!((seq("a"), seq("b"), seq("c")), (1, 2, 1));
    }
}

/// test/blackboard/core_test.exs, describe "Blackboard.Wal.Memory"
mod core_wal {
    use super::*;

    #[test]
    fn append_stores_event_and_returns_sequence_number() {
        let mut w = Wal::new();
        assert!(w.append(wal_event("test", Op::Upsert), T0, None) > 0);
    }

    #[test]
    fn append_assigns_sequential_numbers() {
        let mut w = Wal::new();
        let s: Vec<u64> = [
            ("test1", Op::Upsert),
            ("test2", Op::Upsert),
            ("test1", Op::Delete),
        ]
        .into_iter()
        .map(|(id, op)| w.append(wal_event(id, op), T0, None))
        .collect();
        assert_eq!(s, vec![1, 2, 3]);
    }

    #[test]
    fn replay_replays_events_in_sequence() {
        let mut w = Wal::new();
        w.append(wal_event("before", Op::Upsert), T0, None);
        let start = w.last_seq() + 1;
        for (id, op) in [
            ("replay1", Op::Upsert),
            ("replay2", Op::Upsert),
            ("replay1", Op::Delete),
        ] {
            w.append(wal_event(id, op), T0, None);
        }
        let mut seen = vec![];
        let r = w.replay(start, None, |rec| {
            seen.push((rec.event.doc.id.clone(), rec.event.op))
        });
        assert_eq!((r.from, r.count), (start, 3));
        assert_eq!(
            seen,
            vec![
                ("replay1".into(), Op::Upsert),
                ("replay2".into(), Op::Upsert),
                ("replay1".into(), Op::Delete)
            ]
        );
    }

    #[test]
    fn replay_handles_range_limits() {
        let mut w = Wal::new();
        for i in 1..=5 {
            w.append(wal_event(&format!("range_test_{i}"), Op::Upsert), T0, None);
        }
        let mut n = 0;
        let r = w.replay(1, Some(3), |_| n += 1);
        assert_eq!((r.from, r.to, r.count, n), (1, 3, 3, 3));
    }

    #[test]
    fn replay_handles_empty_range_gracefully() {
        let mut w = Wal::new();
        w.append(wal_event("x", Op::Upsert), T0, None);
        let future = w.last_seq() + 100;
        let r = w.replay(future, None, |_| panic!("unexpected event"));
        assert_eq!((r.from, r.to, r.count), (future, future, 0));
    }

    #[test]
    fn last_seq_returns_current_sequence_number() {
        let mut w = Wal::new();
        let before = w.last_seq();
        let s = w.append(wal_event("seq_test", Op::Upsert), T0, None);
        assert_eq!(w.last_seq(), s);
        assert!(s > before);
    }

    #[test]
    fn snapshot_creates_snapshot_metadata() {
        let mut w = Wal::new();
        w.append(wal_event("a", Op::Upsert), T0, None);
        let s = w.snapshot();
        assert_eq!(s["cutover_seq"], 1);
        assert_eq!(s["created_at"], T0);
        assert!(s["bytes"].as_u64().unwrap() > 0);
    }

    #[test]
    fn integrity_check_reports_system_as_healthy() {
        let mut w = Wal::new();
        w.append(wal_event("a", Op::Upsert), T0, None);
        let i = w.integrity();
        assert!(i.ok);
        assert_eq!(i.last_good_seq, 1);
    }

    #[test]
    fn describe_returns_wal_information() {
        let d = Wal::new().describe(":memory");
        assert_eq!(d["path"], ":memory");
        assert_eq!(d["last_seq"], 0);
        assert!(d["engine"].is_string());
    }

    #[test]
    fn idempotency_key_returns_the_original_sequence() {
        let mut w = Wal::new();
        let a = w.append(wal_event("a", Op::Upsert), T0, Some("k1"));
        let b = w.append(wal_event("a", Op::Upsert), T0, Some("k1"));
        assert_eq!((a, b, w.last_seq()), (1, 1, 1));
        let (back, _) = Wal::parse(&w.to_jsonl());
        let mut back = back;
        assert_eq!(
            back.append(wal_event("a", Op::Upsert), T0, Some("k1")),
            1,
            "keys survive a reload"
        );
    }

    #[test]
    fn jsonl_round_trips_and_detects_tampering() {
        let mut w = Wal::new();
        for i in 1..=3 {
            w.append(wal_event(&format!("d{i}"), Op::Upsert), T0 + i, None);
        }
        let text = w.to_jsonl();
        let (back, report) = Wal::parse(&text);
        assert!(report.ok);
        assert_eq!(back.head(), w.head());

        let tampered = text.replacen("\"d2\"", "\"dX\"", 1);
        let (kept, report) = Wal::parse(&tampered);
        assert!(!report.ok);
        assert_eq!((kept.last_seq(), report.last_good_seq), (1, 1));
        assert_eq!(report.errors[0]["reason"], "checksum_mismatch");

        let dropped: String = text
            .lines()
            .enumerate()
            .filter(|(i, _)| *i != 1)
            .map(|(_, l)| format!("{l}\n"))
            .collect();
        assert_eq!(Wal::parse(&dropped).1.errors[0]["reason"], "sequence_gap");

        let torn = &text[..text.len() - 10];
        let (kept, report) = Wal::parse(torn);
        assert_eq!(
            (kept.last_seq(), report.errors[0]["reason"].as_str()),
            (2, Some("unparsable"))
        );
    }
}

fn board() -> Board {
    Board::default()
}

/// test/blackboard/core_test.exs, describe "Blackboard.Core.Ets orchestration"
mod core_orchestration {
    use super::*;

    #[test]
    fn hydrate_performs_snapshot_and_wal_replay() {
        let mut b = board();
        b.put(&json!({"bb_id": "t", "value": {"a": 1}}), "x", Some(T0))
            .unwrap();
        let r = b.rebuild();
        assert_eq!((r.from, r.to, r.count), (0, 1, 1));
    }

    #[test]
    fn describe_returns_system_information() {
        let s = board().stats();
        assert_eq!(s["engine"], "memory+wal");
        assert_eq!(s["wal"]["last_seq"], 0);
    }
}

/// test/blackboard/core_test.exs, describe "property-based testing" (deterministic sweeps)
mod core_properties {
    use super::*;

    #[test]
    fn envelope_round_trip_serialization_preserves_data() {
        for (i, text) in ["", "a", "Héllo 你好 🌍", "\"quoted\"\n\t", &"x".repeat(500)]
            .iter()
            .enumerate()
        {
            let e = Envelope::create(
                &format!("id{i}"),
                &format!("bb{i}"),
                json!({"text": text}),
                Value::Null,
                T0,
            );
            let back: Envelope = serde_json::from_str(&serde_json::to_string(&e).unwrap()).unwrap();
            assert_eq!(
                (back.id, back.blackboard_id, back.value["text"].clone()),
                (e.id, e.blackboard_id, json!(text))
            );
        }
    }

    #[test]
    fn storage_operations_are_consistent() {
        let mut s = MemoryStore::new();
        for i in 0..50 {
            let text = format!("text {i} {}", "ü".repeat(i));
            let id = format!("prop_test_{i}");
            s.upsert_value(
                &stored(&id, "property_test", "msg", json!({"text": text})),
                T0,
            )
            .unwrap();
            assert_eq!(s.read(&id, T0, false).unwrap().value["text"], json!(text));
            assert!(s.delete(&id));
        }
    }

    #[test]
    fn wal_sequence_numbers_are_monotonic() {
        let mut w = Wal::new();
        let seqs: Vec<u64> = (0..20)
            .map(|i| w.append(wal_event(&format!("e{}", i % 3), Op::Upsert), T0, None))
            .collect();
        let mut sorted = seqs.clone();
        sorted.sort();
        sorted.dedup();
        assert_eq!(seqs, sorted);
    }

    #[test]
    fn encodable_round_trip_and_canonical_bytes_determinism() {
        use sig_blackboard::project::{canonical, content_hash, decode};
        for v in [
            json!(42),
            json!("bin"),
            json!(true),
            json!({"b": [1, {"y": 2, "x": 1}], "a": null}),
        ] {
            let bytes = canonical(&v);
            let back = decode(&bytes).unwrap();
            assert_eq!(back, v);
            assert_eq!(canonical(&back), bytes);
        }
        assert_eq!(
            content_hash(&json!({"a": 1, "b": 2})),
            content_hash(&json!({"b": 2, "a": 1}))
        );
    }
}

/// test/blackboard/core_test.exs, describe "error conditions and edge cases"
mod core_errors {
    use super::*;

    #[test]
    fn envelope_with_nil_ids_fails_validation() {
        assert_eq!(
            envelope::validate(
                &json!({"id": null, "blackboard_id": "board", "meta": {}, "value": {}})
            ),
            Err("missing_id")
        );
        assert_eq!(
            envelope::validate(
                &json!({"id": "id", "blackboard_id": null, "meta": {}, "value": {}})
            ),
            Err("missing_blackboard_id")
        );
    }

    #[test]
    fn storage_handles_invalid_document_structures_gracefully() {
        let mut s = MemoryStore::new();
        assert!(
            s.upsert_value(&json!({"id": "test"}), T0).is_ok(),
            "a document with an id is stored"
        );
        for bad in [json!({}), json!("not_a_map"), Value::Null] {
            let e = s.upsert_value(&bad, T0).unwrap_err();
            assert_eq!(
                (e.error, e.ctx["reason"].as_str()),
                (Code::Invalid, Some("missing_id"))
            );
        }
    }

    #[test]
    fn large_document_handling() {
        let mut s = MemoryStore::new();
        let numbers: Vec<i32> = (1..=1000).collect();
        let v = json!({"text": "x".repeat(10_000), "numbers": numbers,
                       "nested": {"deep": {"structure": {"with": {"many": {"levels": "end"}}}}}});
        s.upsert_value(&stored("large_doc", "test", "large", v), T0)
            .unwrap();
        let d = s.read("large_doc", T0, false).unwrap();
        assert_eq!(d.value["text"].as_str().unwrap().len(), 10_000);
        assert_eq!(d.value["numbers"].as_array().unwrap().len(), 1000);
    }

    #[test]
    fn utf8_and_special_character_handling() {
        let mut s = MemoryStore::new();
        let v = json!({"emoji": "🚀🎯🔥💡", "unicode": "Héllo Wörld! 你好世界 🌍",
                       "special": "!@#$%^&*()_+-=[]{}|;':\",./<>?", "newlines": "line1\nline2\r\nline3"});
        s.upsert_value(&stored("unicode_test", "unicode", "special_chars", v), T0)
            .unwrap();
        let d = s.read("unicode_test", T0, false).unwrap();
        assert_eq!(d.value["emoji"], "🚀🎯🔥💡");
        assert_eq!(d.value["unicode"], "Héllo Wörld! 你好世界 🌍");
    }
}

/// test/blackboard/integration_test.exs
mod integration {
    use super::*;

    fn put(b: &mut Board, doc: Value) -> Doc {
        b.put(&doc, "anonymous", None).unwrap().doc
    }

    #[test]
    fn system_survives_restart_by_replaying_the_wal() {
        let mut b = board();
        let m = b
            .post_message(
                "test_board",
                json!({"text": "Persistence test", "important": true}),
                &PostOpts::default(),
                Some(T0),
            )
            .unwrap()
            .doc;
        let (mut back, report) =
            Board::from_wal(MemoryStore::new(), None, Wal::parse(&b.wal.to_jsonl()).0);
        assert_eq!(report.count, 1);
        let got = back.get(&m.id, "x", None).unwrap().unwrap();
        assert_eq!(got.value["text"], "Persistence test");
        assert_eq!((got.seq, got.inserted_at), (m.seq, m.inserted_at));
    }

    #[test]
    fn system_provides_health_statistics() {
        let mut b = board();
        put(&mut b, json!({"value": 1}));
        assert_eq!(b.stats()["docs"], 1);
    }

    #[test]
    fn put_operation_creates_document_with_proper_envelope() {
        let mut b = board();
        let d = b
            .put(
                &json!({"bb_id": "test_board", "ns": "test_namespace", "kind": "test_message",
                               "value": {"text": "Hello World", "priority": "high"},
                               "indexes": {"sender": "alice", "category": "greeting"}}),
                "a",
                Some(T0),
            )
            .unwrap()
            .doc;
        assert!(!d.id.is_empty());
        assert_eq!(
            (d.bb_id.as_str(), d.ns.as_str(), d.kind.as_str()),
            ("test_board", "test_namespace", "test_message")
        );
        assert_eq!(d.value["text"], "Hello World");
        assert_eq!(d.indexes["sender"], "alice");
        assert_eq!(d.meta.rev, 0);
        assert_eq!((d.meta.created_at, d.meta.updated_at), (T0, T0));
    }

    #[test]
    fn get_operation_retrieves_document_correctly() {
        let mut b = board();
        let d = put(
            &mut b,
            json!({"bb_id": "test", "ns": "test", "kind": "message", "value": {"data": "test"}}),
        );
        let got = b.get(&d.id, "a", None).unwrap().unwrap();
        assert_eq!((got.id, got.value["data"].clone()), (d.id, json!("test")));
    }

    #[test]
    fn get_operation_returns_not_found_for_non_existent_document() {
        assert!(board().get("non_existent_id", "a", None).unwrap().is_none());
    }

    #[test]
    fn update_operation_modifies_document_and_increments_revision() {
        let mut b = board();
        let d = b
            .put(
                &json!({"value": {"counter": 1, "status": "initial"}}),
                "a",
                Some(T0),
            )
            .unwrap()
            .doc;
        let u = b
            .update(
                &d.id,
                &json!({"value": {"counter": 2, "status": "updated"}}),
                None,
                "a",
                Some(T0 + 2),
            )
            .unwrap()
            .doc;
        assert_eq!(
            (u.value["counter"].clone(), u.value["status"].clone()),
            (json!(2), json!("updated"))
        );
        assert_eq!(u.meta.rev, d.meta.rev + 1);
        assert!(u.meta.updated_at > d.meta.updated_at);
    }

    #[test]
    fn update_with_cas_prevents_concurrent_modifications() {
        let mut b = board();
        let d = put(&mut b, json!({"value": {"counter": 1}}));
        let patch = json!({"value": {"counter": 2}});
        let u = b
            .update(&d.id, &patch, Some(d.meta.rev), "a", None)
            .unwrap()
            .doc;
        assert_eq!(u.meta.rev, d.meta.rev + 1);
        let e = b
            .update(&d.id, &patch, Some(d.meta.rev), "a", None)
            .unwrap_err();
        assert_eq!(e.error, Code::Conflict);
        assert_eq!(e.ctx, json!({"expected": 1, "got": 0}));
    }

    #[test]
    fn delete_operation_removes_document() {
        let mut b = board();
        let d = put(&mut b, json!({"value": {"data": "to_delete"}}));
        assert!(b.delete(&d.id, "a", None).unwrap().is_some());
        assert!(b.get(&d.id, "a", None).unwrap().is_none());
    }

    #[test]
    fn delete_operation_returns_not_found_for_non_existent_document() {
        assert!(board().delete("non_existent", "a", None).unwrap().is_none());
    }

    /// describe "pattern matching and filtering": the five documents of its setup.
    fn matching_board() -> Board {
        let mut b = board();
        for d in [
            json!({"bb_id": "chat", "ns": "messages", "kind": "text", "value": {"content": "Hello"}, "indexes": {"author": "alice", "priority": 1}}),
            json!({"bb_id": "chat", "ns": "messages", "kind": "text", "value": {"content": "World"}, "indexes": {"author": "bob", "priority": 2}}),
            json!({"bb_id": "tasks", "ns": "work", "kind": "task", "value": {"title": "Review"}, "indexes": {"assignee": "alice", "status": "pending"}}),
            json!({"bb_id": "tasks", "ns": "work", "kind": "task", "value": {"title": "Deploy"}, "indexes": {"assignee": "bob", "status": "complete"}}),
            json!({"bb_id": "system", "ns": "logs", "kind": "error", "value": {"message": "Failed"}, "indexes": {"level": "error", "component": "db"}}),
        ] {
            put(&mut b, d);
        }
        b
    }

    fn find(b: &mut Board, filters: &[Filter], limit: Option<usize>) -> Vec<Doc> {
        b.find(filters, limit, "anonymous", None)
    }

    #[test]
    fn filters_by_namespace() {
        let r = find(
            &mut matching_board(),
            &[Filter::Ns("messages".into())],
            None,
        );
        assert_eq!(r.len(), 2);
        assert!(r.iter().all(|d| d.ns == "messages"));
    }

    #[test]
    fn filters_by_kind() {
        let r = find(&mut matching_board(), &[Filter::Kind("task".into())], None);
        assert_eq!(r.len(), 2);
    }

    #[test]
    fn filters_by_index_value() {
        let r = find(
            &mut matching_board(),
            &[Filter::Index("author".into(), json!("alice"))],
            None,
        );
        assert_eq!(r.len(), 1);
        assert_eq!(r[0].indexes["author"], "alice");
    }

    #[test]
    fn filters_by_index_in_list() {
        let r = find(
            &mut matching_board(),
            &[Filter::IndexIn(
                "status".into(),
                vec![json!("pending"), json!("complete")],
            )],
            None,
        );
        assert_eq!(r.len(), 2);
    }

    #[test]
    fn combines_multiple_filters_and_logic() {
        let r = find(
            &mut matching_board(),
            &[
                Filter::Ns("work".into()),
                Filter::Index("assignee".into(), json!("alice")),
            ],
            None,
        );
        assert_eq!(r.len(), 1);
        assert_eq!(r[0].value["title"], "Review");
    }

    #[test]
    fn respects_limit_parameter() {
        assert_eq!(find(&mut matching_board(), &[], Some(2)).len(), 2);
    }

    #[test]
    fn handles_empty_filter_list() {
        assert_eq!(find(&mut matching_board(), &[], None).len(), 5);
    }

    #[test]
    fn post_message_creates_properly_structured_message() {
        let mut b = board();
        let m = b
            .post_message(
                "chat_room",
                json!({"text": "Hello from API", "sender": "test_user"}),
                &PostOpts::default(),
                Some(T0),
            )
            .unwrap()
            .doc;
        assert_eq!(
            (m.bb_id.as_str(), m.ns.as_str(), m.kind.as_str()),
            ("chat_room", "default", "message")
        );
        assert_eq!(m.value["sender"], "test_user");
        assert_eq!(m.meta.provenance["origin"], "blackboard_api");
    }

    #[test]
    fn post_message_with_custom_options() {
        let mut b = board();
        let opts = PostOpts {
            namespace: Some("tasks".into()),
            kind: Some("urgent_task".into()),
            tags: vec!["urgent".into(), "deadline".into()],
            ..Default::default()
        };
        let m = b
            .post_message(
                "work_board",
                json!({"title": "Important Task"}),
                &opts,
                None,
            )
            .unwrap()
            .doc;
        assert_eq!((m.ns.as_str(), m.kind.as_str()), ("tasks", "urgent_task"));
        assert_eq!(m.meta.tags, vec!["urgent", "deadline"]);
    }

    #[test]
    fn a_message_posted_with_a_kind_tags_and_indexes_is_found_by_each_of_them() {
        let mut b = board();
        let mut indexes = serde_json::Map::new();
        indexes.insert("owner".into(), json!("owner_1"));
        let opts = PostOpts {
            namespace: Some("kinds".into()),
            kind: Some("finding_1".into()),
            tags: vec!["tag_1".into()],
            indexes,
            ..Default::default()
        };
        let posted = b
            .post_message(
                "kind_board",
                json!({"text": "kind round trip"}),
                &opts,
                None,
            )
            .unwrap()
            .doc;
        let other = PostOpts {
            namespace: Some("kinds".into()),
            kind: Some("other_1".into()),
            ..Default::default()
        };
        b.post_message("kind_board", json!({"text": "another kind"}), &other, None)
            .unwrap();
        for filters in [
            vec![Filter::Kind("finding_1".into())],
            vec![Filter::Ns("kinds".into()), Filter::Kind("finding_1".into())],
            vec![Filter::TagsIn(vec!["tag_1".into()])],
            vec![Filter::Index("owner".into(), json!("owner_1"))],
            vec![
                Filter::BbId("kind_board".into()),
                Filter::IndexIn("owner".into(), vec![json!("owner_1"), json!("nobody")]),
            ],
        ] {
            let r = find(&mut b, &filters, None);
            assert_eq!(r.len(), 1, "{filters:?}");
            assert_eq!(
                (r[0].id.as_str(), r[0].kind.as_str()),
                (posted.id.as_str(), "finding_1")
            );
        }
        assert_eq!(
            b.get(&posted.id, "a", None).unwrap().unwrap().kind,
            "finding_1"
        );
    }

    #[test]
    fn find_messages_honours_limit_and_since_seq() {
        let mut b = board();
        let seqs: Vec<u64> = (1..=5)
            .map(|i| {
                b.post_message(
                    "paging",
                    json!({"i": i}),
                    &PostOpts::ns("paging_ns"),
                    Some(T0 + i),
                )
                .unwrap()
                .doc
                .seq
            })
            .collect();
        assert_eq!(seqs, vec![1, 2, 3, 4, 5]);
        let is = |docs: Vec<Doc>| {
            docs.iter()
                .map(|d| d.value["i"].as_i64().unwrap())
                .collect::<Vec<_>>()
        };
        assert_eq!(
            is(find(&mut b, &[Filter::Ns("paging_ns".into())], Some(2))),
            vec![4, 5]
        );
        assert_eq!(
            is(find(
                &mut b,
                &[Filter::Ns("paging_ns".into()), Filter::SinceSeq(Some(2))],
                Some(2)
            )),
            vec![3, 4]
        );
    }

    #[test]
    fn post_task_creates_task_with_proper_defaults() {
        let mut b = board();
        let t = b
            .post_task(
                "work_queue",
                json!({"type": "data_processing", "priority": "high"}),
                &PostOpts::default(),
                Some(T0),
            )
            .unwrap()
            .doc;
        assert_eq!(t.kind, "task");
        assert_eq!(t.value["status"], "pending");
        assert_eq!(t.value["assigned_to"], Value::Null);
        assert_eq!(t.value["created_at"], T0);
        assert_eq!(t.value["type"], "data_processing");
    }

    #[test]
    fn claim_task_updates_task_assignment() {
        let mut b = board();
        let t = b
            .post_task(
                "work_queue",
                json!({"type": "file_processing"}),
                &PostOpts::default(),
                Some(T0),
            )
            .unwrap()
            .doc;
        let c = b.claim_task(&t.id, "worker_1", Some(T0 + 5)).unwrap().doc;
        assert_eq!(c.value["status"], "in_progress");
        assert_eq!(c.value["assigned_to"], "worker_1");
        assert_eq!(c.value["claimed_at"], T0 + 5);
        assert_eq!(c.meta.rev, t.meta.rev + 1);
    }

    #[test]
    fn get_message_retrieves_by_id() {
        let mut b = board();
        let m = b
            .post_message(
                "test_board",
                json!({"content": "Test message"}),
                &PostOpts::default(),
                None,
            )
            .unwrap()
            .doc;
        assert_eq!(
            b.get(&m.id, "a", None).unwrap().unwrap().value["content"],
            "Test message"
        );
    }

    #[test]
    fn get_message_returns_not_found_for_invalid_id() {
        assert!(board().get("invalid_id", "a", None).unwrap().is_none());
    }

    #[test]
    fn find_messages_with_filters() {
        let mut b = board();
        for level in ["warning", "error", "info"] {
            b.post_message("test", json!({"level": level}), &PostOpts::default(), None)
                .unwrap();
        }
        assert_eq!(
            find(&mut b, &[Filter::Kind("message".into())], None).len(),
            3
        );
    }

    #[test]
    fn agent_status_management() {
        let mut b = board();
        let s = b
            .update_agent_status(
                "test_agent",
                json!({"status": "active", "cpu_usage": 45.2}),
                None,
                None,
            )
            .unwrap()
            .doc;
        assert_eq!(
            (s.ns.as_str(), s.kind.as_str(), s.id.as_str()),
            ("agent_status", "agent_status", "agent_status_test_agent")
        );
        assert_eq!(s.value["agent_id"], "test_agent");
        let agents = b.active_agents(None, "x", None);
        assert!(agents.iter().any(|a| a["agent_id"] == "test_agent"));
    }

    #[test]
    fn system_statistics() {
        let s = board().stats();
        assert!(s["docs"].is_u64() && s["memory_bytes"].is_u64() && s["engine"].is_string());
    }

    #[test]
    fn subscribe_to_blackboard_events() {
        let mut b = board();
        let sub = b
            .subscribe(sig_blackboard::bus::Scope::topic("test_board"), "a")
            .unwrap();
        let d = put(
            &mut b,
            json!({"bb_id": "test_board", "ns": "test", "value": {"text": "Event test"}}),
        );
        put(&mut b, json!({"bb_id": "elsewhere", "value": 1}));
        let got = b.bus.drain(sub, 10).unwrap().events;
        assert_eq!(got.len(), 1);
        assert_eq!(
            (got[0].op, got[0].doc.id.as_str(), got[0].wal_seq),
            (Op::Upsert, d.id.as_str(), 1)
        );
    }

    #[test]
    fn task_coordination_workflow() {
        let mut b = board();
        let t = b
            .post_task(
                "coordination_board",
                json!({"type": "data_analysis"}),
                &PostOpts::default(),
                None,
            )
            .unwrap()
            .doc;
        assert_eq!(
            (t.value["status"].as_str(), t.value["assigned_to"].clone()),
            (Some("pending"), Value::Null)
        );
        let c = b.claim_task(&t.id, "analyst_agent", None).unwrap().doc;
        assert_eq!(c.value["assigned_to"], "analyst_agent");
        let mut progress = c.value.clone();
        progress["progress"] = json!(50.0);
        progress["current_step"] = json!("feature_extraction");
        let u = b
            .update(
                &t.id,
                &json!({"value": progress}),
                None,
                "analyst_agent",
                None,
            )
            .unwrap()
            .doc;
        assert_eq!(
            (u.value["progress"].clone(), u.value["current_step"].clone()),
            (json!(50.0), json!("feature_extraction"))
        );
    }

    #[test]
    fn knowledge_sharing_between_agents() {
        let mut b = board();
        let opts = PostOpts {
            namespace: Some("knowledge".into()),
            kind: Some("insight".into()),
            ..Default::default()
        };
        let k = b
            .post_message(
                "knowledge_base",
                json!({"topic": "machine_learning", "confidence": 0.95}),
                &opts,
                None,
            )
            .unwrap()
            .doc;
        let r = find(
            &mut b,
            &[
                Filter::Ns("knowledge".into()),
                Filter::Kind("insight".into()),
            ],
            None,
        );
        assert!(r
            .iter()
            .any(|d| d.id == k.id && d.value["topic"] == "machine_learning"));
    }

    #[test]
    fn agent_status_monitoring() {
        let mut b = board();
        for (i, a) in ["worker_1", "worker_2", "supervisor_1"].iter().enumerate() {
            let status = if i % 2 == 0 { "active" } else { "idle" };
            b.update_agent_status(
                a,
                json!({"status": status, "tasks_completed": i * 3}),
                None,
                None,
            )
            .unwrap();
        }
        let agents = b.active_agents(None, "x", None);
        assert_eq!(agents.len(), 3);
        assert!(agents.iter().all(|a| a["agent_id"].is_string()
            && ["active", "idle"].contains(&a["status"].as_str().unwrap())));
    }

    #[test]
    fn handles_malformed_documents_gracefully() {
        let mut b = board();
        assert_eq!(
            b.put(&json!("not_a_map"), "a", None).unwrap_err().error,
            Code::Invalid
        );
        let e = b.put(&json!({"incomplete": true}), "a", None).unwrap_err();
        assert_eq!(
            (e.error, e.ctx["reason"].as_str()),
            (Code::Invalid, Some("missing_value"))
        );
        assert_eq!(b.wal.last_seq(), 0, "nothing refused reaches the WAL");
    }

    #[test]
    fn handles_invalid_updates() {
        let mut b = board();
        let d = put(&mut b, json!({"value": {"data": "test"}}));
        let e = b
            .update(&d.id, &json!("not_a_map"), None, "a", None)
            .unwrap_err();
        assert_eq!(
            (e.error, e.ctx["reason"].as_str()),
            (Code::Invalid, Some("bad_patch"))
        );
    }

    #[test]
    fn handles_storage_failures_gracefully() {
        assert!(board().get("", "a", None).unwrap().is_none());
        let e = board()
            .put(&json!({"id": "", "value": 1}), "a", None)
            .unwrap_err();
        assert_eq!(e.ctx["reason"], "missing_id");
    }

    #[test]
    fn prevents_envelope_validation_bypass() {
        assert_eq!(envelope::validate(&json!({})), Err("invalid_envelope"));
        assert_eq!(
            board()
                .put(&json!({"invalid": "envelope"}), "a", None)
                .unwrap_err()
                .error,
            Code::Invalid
        );
    }

    #[test]
    fn prevents_revision_tracking_overflow() {
        let mut b = board();
        let d = put(&mut b, json!({"value": {"counter": 0}}));
        let mut cur = d.clone();
        for i in 1..=100 {
            let u = b
                .update(&cur.id, &json!({"value": {"counter": i}}), None, "a", None)
                .unwrap()
                .doc;
            assert_eq!(
                (u.meta.rev, u.value["counter"].clone()),
                (cur.meta.rev + 1, json!(i))
            );
            cur = u;
        }
        assert_eq!(cur.meta.rev, d.meta.rev + 100);
    }

    #[test]
    fn prevents_memory_leaks_in_storage() {
        let mut b = board();
        let before = b.stats()["docs"].as_u64().unwrap();
        let ids: Vec<String> = (1..=50)
            .map(|i| {
                put(
                    &mut b,
                    json!({"ns": "cleanup", "kind": "temp", "value": {"id": i}}),
                )
                .id
            })
            .collect();
        for id in &ids {
            assert!(b.delete(id, "a", None).unwrap().is_some());
        }
        assert_eq!(b.stats()["docs"].as_u64().unwrap(), before);
    }

    #[test]
    fn concurrent_updates_with_cas_conflict_instead_of_corrupting() {
        // The Elixir test races ten processes; here ten writers all hold rev 0: one wins.
        let mut b = board();
        let d = put(&mut b, json!({"value": {"counter": 0}}));
        let results: Vec<_> = (1..=10)
            .map(|i| b.update(&d.id, &json!({"value": {"counter": i}}), Some(0), "a", None))
            .collect();
        assert_eq!(results.iter().filter(|r| r.is_ok()).count(), 1);
        assert!(results
            .iter()
            .filter_map(|r| r.as_ref().err())
            .all(|e| e.error == Code::Conflict));
    }

    #[test]
    fn handles_large_number_of_documents_efficiently() {
        let mut b = board();
        for i in 1..=1000 {
            put(
                &mut b,
                json!({"bb_id": "perf_test", "ns": "bulk", "kind": "test_doc",
                                "value": {"id": i}, "indexes": {"batch": "performance_test", "sequence": i}}),
            );
        }
        assert_eq!(
            find(&mut b, &[Filter::Ns("bulk".into())], Some(1000)).len(),
            1000
        );
    }
}

/// test/sig/blackboard_keyed_api_test.exs, test/sig/blackboard_property_test.exs,
/// test/sig/blackboard/message_log_test.exs
mod message_log {
    use serde_json::json;
    use sig_blackboard::log::MessageLog;

    const T0: i64 = super::T0;

    #[test]
    fn read_of_a_key_never_posted_is_not_found() {
        assert_eq!(MessageLog::new().read("keyed-test:1"), None);
    }

    #[test]
    fn post_then_read_returns_the_value() {
        let mut l = MessageLog::new();
        l.write("k", json!({"status": "active"}), T0);
        assert_eq!(l.read("k"), Some(json!({"status": "active"})));
    }

    #[test]
    fn the_latest_post_wins() {
        let mut l = MessageLog::new();
        l.write("k", json!(1), T0);
        l.write("k", json!(2), T0);
        assert_eq!(l.read("k"), Some(json!(2)));
    }

    #[test]
    fn delete_makes_the_key_not_found() {
        let mut l = MessageLog::new();
        l.write("k", json!("value"), T0);
        l.delete("k", T0);
        assert_eq!(l.read("k"), None);
    }

    #[test]
    fn ordering_is_monotonic_and_no_duplicates_per_topic() {
        let mut l = MessageLog::new();
        for i in 0..30 {
            l.emit(
                "prop",
                "order",
                json!({ format!("k{i}"): i }),
                0,
                json!(null),
                T0,
            );
        }
        let (items, next) = l.fetch("prop", "order", None, Some(1000));
        let seqs: Vec<u64> = items.iter().map(|m| m.seq).collect();
        assert_eq!(seqs, (1..=30).collect::<Vec<_>>());
        assert_eq!(next, 31);
    }

    #[test]
    fn sequence_numbers_are_monotonic_and_unique_per_topic() {
        let mut l = MessageLog::new();
        let seqs: Vec<u64> = (1..=5)
            .map(|i| l.emit("log", "t", json!({"i": i}), 0, json!(null), T0).seq)
            .collect();
        assert_eq!(seqs, vec![1, 2, 3, 4, 5]);
        assert_eq!(l.emit("log", "other", json!(0), 0, json!(null), T0).seq, 1);
    }

    #[test]
    fn fetch_returns_messages_after_since_seq_or_the_latest_from_the_hot_cache() {
        let mut l = MessageLog::new();
        for i in 1..=5 {
            l.emit("log", "t", json!({"i": i}), 0, json!(null), T0);
        }
        let (after_two, next) = l.fetch("log", "t", Some(2), Some(2));
        assert_eq!(
            after_two
                .iter()
                .map(|m| m.payload["i"].clone())
                .collect::<Vec<_>>(),
            vec![json!(3), json!(4)]
        );
        assert_eq!(next, 6);
        let (latest, _) = l.fetch("log", "t", None, Some(2));
        assert_eq!(
            latest
                .iter()
                .map(|m| m.payload["i"].clone())
                .collect::<Vec<_>>(),
            vec![json!(4), json!(5)]
        );
    }

    #[test]
    fn hot_cache_keeps_the_newest_200_and_fetch_caps_at_500() {
        let mut l = MessageLog::new();
        for i in 0..600 {
            l.emit("log", "big", json!(i), 0, json!(null), T0);
        }
        assert_eq!(l.fetch("log", "big", None, Some(1000)).0.len(), 200);
        assert_eq!(l.fetch("log", "big", Some(0), Some(1000)).0.len(), 500);
    }

    #[test]
    fn expired_messages_leave_the_log_and_the_hot_cache() {
        let mut l = MessageLog::new();
        let short = l.emit("log", "t", json!({"short": true}), 1, json!(null), T0);
        let kept = l.emit("log", "t", json!({"kept": true}), 0, json!(null), T0);
        assert!(l.collect(T0 + 5) >= 1);
        for items in [
            l.fetch("log", "t", Some(0), None).0,
            l.fetch("log", "t", None, None).0,
        ] {
            let ids: Vec<&str> = items.iter().map(|m| m.id.as_str()).collect();
            assert!(!ids.contains(&short.id.as_str()) && ids.contains(&kept.id.as_str()));
        }
    }
}

/// test/blackboard_regression_test.exs: every option shape finds and reads a posted message.
mod regression {
    use super::*;
    use sig_blackboard::ops::{eval, Boards};

    #[test]
    fn post_and_find_message_with_various_opts_formats() {
        let mut boards = Boards::new();
        let posted = eval(&mut boards, &json!({"op": "bb.put", "board": "reg", "doc": {"bb_id": "test", "ns": "regression_test", "kind": "test_message", "value": {"text": "Test message for regression"}}})).unwrap();
        let id = posted["doc"]["id"].as_str().unwrap();
        for extra in [json!({}), json!({"limit": 10}), json!({"limit": null})] {
            let mut req =
                json!({"op": "bb.match", "board": "reg", "filters": [{"ns": "regression_test"}]});
            req.as_object_mut()
                .unwrap()
                .extend(extra.as_object().unwrap().clone());
            let found = eval(&mut boards, &req).unwrap();
            assert_eq!(found["items"].as_array().unwrap().len(), 1);
            assert_eq!(found["items"][0]["id"], id);
            assert_eq!(found["items"][0]["kind"], "test_message");
        }
        let got = eval(
            &mut boards,
            &json!({"op": "bb.get", "board": "reg", "id": id, "timeout": 1000}),
        )
        .unwrap();
        assert_eq!(got["doc"]["value"]["text"], "Test message for regression");
    }

    #[test]
    fn unknown_filters_and_opts_are_ignored() {
        let mut boards = Boards::new();
        eval(
            &mut boards,
            &json!({"op": "bb.put", "board": "reg2", "doc": {"value": 1}}),
        )
        .unwrap();
        let r = eval(&mut boards, &json!({"op": "bb.match", "board": "reg2", "filters": [{"nonsense": 1}, "x"], "sort": "desc"})).unwrap();
        assert_eq!(r["items"].as_array().unwrap().len(), 1);
    }
}
