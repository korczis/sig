//! What the port adds beyond the Elixir suites, or what Elixir declared and never built:
//! policies as data (the shipped `share/blackboard/policy.yaml`), bus scoping and delivery,
//! TTL expiry, search, projections (the shipped `projections.yaml`), id forms, and WAL replay
//! reproducing a board exactly.

use serde_json::{json, Value};
use sig_blackboard::board::Board;
use sig_blackboard::bus::{Scope, INBOX_CAP};
use sig_blackboard::doc::Filter;
use sig_blackboard::facade::PostOpts;
use sig_blackboard::policy::{Action, Effect, Policy, Resource};
use sig_blackboard::project::{self, ids, Projection};
use sig_blackboard::store::{MemoryStore, Store};
use sig_blackboard::wal::{Op, Wal};
use sig_blackboard::Code;

const T0: i64 = 1_765_000_000_000;

fn share(file: &str) -> String {
    std::fs::read_to_string(format!(
        "{}/../../share/blackboard/{file}",
        env!("CARGO_MANIFEST_DIR")
    ))
    .unwrap()
}

fn shipped_policy() -> Policy {
    let p: Policy = serde_yaml::from_str(&share("policy.yaml")).unwrap();
    p.validate().unwrap();
    p
}

fn res<'a>(ns: &'a str, bb: &'a str) -> Resource<'a> {
    Resource {
        ns: Some(ns),
        bb: Some(bb),
    }
}

#[test]
fn the_shipped_policy_lets_the_owner_do_everything_and_agents_write_only_their_namespace() {
    let p = shipped_policy();
    for a in Action::ALL {
        assert_eq!(p.decide(a, "owner", res("any", "b")).effect, Effect::Allow);
    }
    let agent = |a, ns| p.decide(a, "agent:w1", res(ns, "b"));
    assert_eq!(agent(Action::Put, "agent:w1").reason, "agent-own-namespace");
    assert_eq!(agent(Action::Put, "agent_status").effect, Effect::Allow);
    assert_eq!(agent(Action::Put, "agent:w2").effect, Effect::Deny);
    assert_eq!(agent(Action::Update, "tasks").reason, "agents-claim-tasks");
    assert_eq!(agent(Action::Delete, "tasks").reason, "default");
    assert_eq!(
        p.decide(Action::Get, "anyone", res("x", "y")).reason,
        "read-all"
    );
    assert_eq!(
        p.decide(Action::Put, "anyone", res("x", "y")).effect,
        Effect::Deny
    );
}

#[test]
fn an_unnamed_part_matches_only_a_star_pattern() {
    let p: Policy = serde_json::from_value(json!({"default": "deny", "rules": [
        {"name": "chat-only", "actions": ["subscribe"], "ns": ["chat"], "effect": "allow"}]}))
    .unwrap();
    assert_eq!(
        p.decide(
            Action::Subscribe,
            "s",
            Resource {
                ns: Some("chat"),
                bb: None
            }
        )
        .effect,
        Effect::Allow
    );
    assert_eq!(
        p.decide(Action::Subscribe, "s", Resource { ns: None, bb: None })
            .effect,
        Effect::Deny
    );
}

#[test]
fn a_policy_with_an_unknown_action_is_refused_when_loaded() {
    let p: Policy = serde_json::from_value(
        json!({"rules": [{"name": "r", "actions": ["write"], "effect": "allow"}]}),
    )
    .unwrap();
    assert!(p.validate().unwrap_err().contains("unknown action write"));
}

#[test]
fn a_board_with_a_policy_refuses_before_the_wal_and_shapes_matches() {
    let mut b = Board::new(MemoryStore::new(), Some(shipped_policy()));
    b.put(
        &json!({"id": "a", "ns": "agent:w1", "value": 1}),
        "agent:w1",
        Some(T0),
    )
    .unwrap();
    let e = b
        .put(
            &json!({"id": "b", "ns": "talk", "value": 1}),
            "agent:w1",
            None,
        )
        .unwrap_err();
    assert_eq!(
        (e.error, e.ctx["reason"].as_str()),
        (Code::Forbidden, Some("default"))
    );
    assert_eq!(b.wal.last_seq(), 1);

    let private: Policy = serde_json::from_value(json!({"default": "allow", "rules": [
        {"name": "secret-owner-only", "subjects": ["owner"], "ns": ["secret"], "effect": "allow"},
        {"name": "secret-hidden", "ns": ["secret"], "effect": "deny"}]}))
    .unwrap();
    let mut b = Board::new(MemoryStore::new(), Some(private));
    b.put(
        &json!({"id": "s", "ns": "secret", "value": 1}),
        "owner",
        None,
    )
    .unwrap();
    b.put(
        &json!({"id": "p", "ns": "public", "value": 1}),
        "owner",
        None,
    )
    .unwrap();
    assert_eq!(b.find(&[], None, "owner", None).len(), 2);
    let seen: Vec<String> = b
        .find(&[], None, "guest", None)
        .into_iter()
        .map(|d| d.id)
        .collect();
    assert_eq!(seen, vec!["p"], "shaped, never broadened");
    assert_eq!(
        b.get("s", "guest", None).unwrap_err().error,
        Code::Forbidden
    );
    assert_eq!(
        b.list(&[], None, None, "guest", None).pagination["total_count"],
        1
    );
}

#[test]
fn subscriptions_scope_by_topic_and_namespace_and_deliver_in_order() {
    let mut b = Board::default();
    let all = b.subscribe(Scope::default(), "s").unwrap();
    let chat = b.subscribe(Scope::topic("chat*"), "s").unwrap();
    let ns = b.subscribe(Scope::ns("agents"), "s").unwrap();
    for (i, (bb, n)) in [("chat_room", "talk"), ("ops", "agents"), ("chat", "agents")]
        .iter()
        .enumerate()
    {
        b.put(
            &json!({"id": format!("d{i}"), "bb_id": bb, "ns": n, "value": i}),
            "s",
            Some(T0),
        )
        .unwrap();
    }
    let ids = |b: &mut Board, sub| {
        b.bus
            .drain(sub, usize::MAX)
            .unwrap()
            .events
            .into_iter()
            .map(|e| e.doc.id)
            .collect::<Vec<_>>()
    };
    assert_eq!(ids(&mut b, all), vec!["d0", "d1", "d2"]);
    assert_eq!(ids(&mut b, chat), vec!["d0", "d2"]);
    assert_eq!(ids(&mut b, ns), vec!["d1", "d2"]);
    assert!(ids(&mut b, all).is_empty(), "drained once");
    assert!(b.bus.unsubscribe(chat));
    assert!(!b.bus.unsubscribe(chat), "idempotent");
    assert!(b.bus.drain(chat, 1).is_none());
}

#[test]
fn an_inbox_keeps_the_newest_events_and_counts_the_dropped() {
    let mut b = Board::default();
    let sub = b.subscribe(Scope::default(), "s").unwrap();
    for i in 0..INBOX_CAP + 5 {
        b.put(&json!({"value": i}), "s", None).unwrap();
    }
    let d = b.bus.drain(sub, 2).unwrap();
    assert_eq!((d.dropped, d.events[0].wal_seq), (5, 6));
    assert_eq!(
        b.bus.drain(sub, usize::MAX).unwrap().events.len(),
        INBOX_CAP - 2
    );
}

#[test]
fn deletes_and_expiry_are_published_and_expired_documents_disappear() {
    let mut b = Board::default();
    let sub = b.subscribe(Scope::default(), "s").unwrap();
    let ttl = T0 / 1000 + 10;
    b.post_message(
        "b",
        json!({"short": true}),
        &PostOpts {
            ttl: Some(ttl),
            ..Default::default()
        },
        Some(T0),
    )
    .unwrap();
    let kept = b
        .post_message("b", json!({"kept": true}), &PostOpts::default(), None)
        .unwrap()
        .doc;
    b.delete(&kept.id, "s", None).unwrap();
    assert_eq!(b.find(&[], None, "s", Some(T0 + 5_000)).len(), 1);
    assert!(
        b.find(&[], None, "s", Some(T0 + 11_000)).is_empty(),
        "past its ttl it is unseen"
    );
    assert_eq!(b.store.len(), 1, "until collected");
    assert_eq!(b.collect_garbage(None), 1);
    assert!(b.store.is_empty());
    let ops: Vec<Op> = b
        .bus
        .drain(sub, usize::MAX)
        .unwrap()
        .events
        .into_iter()
        .map(|e| e.op)
        .collect();
    assert_eq!(ops, vec![Op::Upsert, Op::Upsert, Op::Delete, Op::Expire]);
}

#[test]
fn search_needs_every_term_and_ranks_by_occurrences() {
    let mut b = Board::default();
    for (id, text, tags) in [
        ("a", "deploy the parser", vec!["ops"]),
        ("b", "deploy deploy deploy the parser", vec![]),
        ("c", "review the parser", vec!["ops"]),
    ] {
        let opts = PostOpts {
            tags: tags.into_iter().map(String::from).collect(),
            ..Default::default()
        };
        let w = b
            .post_message("work", json!({"text": text}), &opts, None)
            .unwrap()
            .doc;
        b.update(&w.id, &json!({"value": {"label": id}}), None, "s", None)
            .unwrap();
    }
    let labels = |docs: Vec<sig_blackboard::Doc>| {
        docs.into_iter()
            .map(|d| d.value["label"].as_str().unwrap().to_string())
            .collect::<Vec<_>>()
    };
    assert_eq!(
        labels(b.search("DEPLOY parser", &[], None, "s", None)),
        vec!["b", "a"]
    );
    assert_eq!(
        labels(b.search("ops", &[], None, "s", None)),
        vec!["a", "c"]
    );
    assert_eq!(
        labels(b.search(
            "parser",
            &[Filter::TagsIn(vec!["ops".into()])],
            Some(1),
            "s",
            None
        )),
        vec!["a"]
    );
    assert!(b.search("absent", &[], None, "s", None).is_empty());
}

#[test]
fn the_shipped_projections_apply_by_kind_and_namespace() {
    let doc: Value = serde_yaml::from_str(&share("projections.yaml")).unwrap();
    let specs: Vec<Projection> = serde_json::from_value(doc["projections"].clone()).unwrap();
    let mut b = Board::default();
    let t = b
        .post_task(
            "work",
            json!({"title": "Review"}),
            &PostOpts::default(),
            Some(T0),
        )
        .unwrap()
        .doc;
    let t = b.claim_task(&t.id, "agent:w1", None).unwrap().doc;
    let rows: Vec<(String, Value)> = specs
        .iter()
        .filter_map(|p| p.apply(&t).map(|r| (p.name.clone(), r)))
        .collect();
    assert_eq!(rows.len(), 2);
    assert_eq!(rows[0].0, "task-board");
    assert_eq!(
        rows[0].1,
        json!({"id": t.id, "title": "Review", "status": "in_progress", "assignee": "agent:w1", "rev": 1})
    );
    assert_eq!(rows[1].1["seq"], 1);
}

#[test]
fn search_and_graph_projections_are_deterministic_and_reversible() {
    let mut b = Board::default();
    let d = b
        .put(&json!({"id": "msg~bb~acme~chat~1", "bb_id": "bb~acme~chat", "ns": "Chat Room", "value": {"t": "hi", "n": [1, 2]},
                     "indexes": {"author": "ann", "nested": {"no": 1}}, "refs": [{"rel": "reply_to", "id": "m0"}]}), "s", Some(T0))
        .unwrap()
        .doc;
    let m = project::to_meili(&d);
    assert_eq!(
        (m["index"].as_str(), m["id"].as_str()),
        (Some("bb_chat_room"), Some("msg_bb_acme_chat_1"))
    );
    assert_eq!(m["doc"]["author"], "ann");
    assert!(m["doc"].get("nested").is_none(), "scalars only");
    assert_eq!(m["doc"]["text"], "1 2 hi", "leaves in key order");
    assert_eq!(project::to_meili(&d), m);
    assert_eq!(
        project::to_meili_delete(&d),
        json!({"index": "bb_chat_room", "id": "msg_bb_acme_chat_1"})
    );
    let k = project::to_kuzu(&d);
    assert_eq!(k[3], json!(["edge_upsert", "REPLY_TO", d.id, "m0", {}]));
    let del = project::to_kuzu_delete(&d);
    assert_eq!(
        del.last().unwrap(),
        &json!(["node_delete", "Document", d.id])
    );
    assert_eq!(
        del.len(),
        k.len() - 1,
        "every edge and the document node, not the shared board"
    );
}

#[test]
fn id_forms_map_one_to_one() {
    assert_eq!(
        ids::to_slug("msg:bb:acme:chat:01J5"),
        "msg~bb~acme~chat~01J5"
    );
    assert_eq!(ids::to_hier("bb~acme~chat"), "bb:acme:chat");
    assert_eq!(ids::to_hier(&ids::to_slug("bb:acme:chat")), "bb:acme:chat");
    assert!(ids::is_surrogate("msg_ulid_01J5Z8") && !ids::is_surrogate("bb~acme"));
    assert_eq!(ids::to_slug("bb_ulid_X:Y"), "bb_ulid_X:Y");
}

#[test]
fn a_replayed_wal_reproduces_the_board_exactly() {
    let mut b = Board::default();
    for i in 0..20 {
        let w = b
            .put(
                &json!({"ns": format!("n{}", i % 3), "value": {"i": i}}),
                "s",
                Some(T0 + i),
            )
            .unwrap()
            .doc;
        if i % 4 == 0 {
            b.update(&w.id, &json!({"value": {"seen": true}}), None, "s", None)
                .unwrap();
        }
        if i % 5 == 0 {
            b.delete(&w.id, "s", None).unwrap();
        }
    }
    let (wal, report) = Wal::parse(&b.wal.to_jsonl());
    assert!(report.ok);
    let (mut back, replay) = Board::from_wal(MemoryStore::new(), None, wal);
    assert_eq!(replay.count, b.wal.last_seq());
    assert_eq!(back.wal.head(), b.wal.head());
    assert_eq!(
        back.find(&[], Some(1000), "s", None),
        b.find(&[], Some(1000), "s", None)
    );
    assert_eq!(back.now(), b.now());
    let next = back.put(&json!({"value": "after"}), "s", None).unwrap();
    assert_eq!(
        next.wal_seq,
        b.wal.last_seq() + 1,
        "a replayed board continues the chain"
    );
    assert!(back.integrity().ok);
}
