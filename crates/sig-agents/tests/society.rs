//! Parity of agent societies and OSINT agents with `Sig.Orchestration.AgentSocietyCoordinator`
//! (test/sig/orchestration/agent_society_coordinator_test.exs),
//! `Sig.Persistence.SocietyPersistence` (test/sig/persistence/society_persistence_test.exs)
//! and `Sig.OSINT.AgentIntegration` (test/sig/osint/agent_integration_test.exs), on an
//! in-memory Blackboard. The OSINT search answers are given, as the host's would be.

use serde_json::{json, Value};
use sig_agents::osint_agents as oa;
use sig_agents::prompts::Library;
use sig_agents::society::{self as so, Config, MessageOpts, Spec, SpecOptions};
use sig_blackboard::board::Board;
use sig_blackboard::doc::Filter;
use sig_blackboard::store::MemoryStore;

const QUERY: &str = "Acme AI s.r.o. investigation";
const OWNER: &str = "owner";

fn board() -> Board<MemoryStore> {
    Board::new(MemoryStore::new(), None)
}

fn new_society(
    b: &mut Board<MemoryStore>,
    id: &str,
    t: &str,
    providers: Option<Vec<&str>>,
) -> so::Society {
    let cfg = Config::builtin();
    let o = SpecOptions {
        society_type: Some(t.into()),
        priority: Some("high".into()),
        providers: providers.map(|p| p.iter().map(|s| s.to_string()).collect()),
        semantic_search: None,
    };
    so::create(
        b,
        &cfg,
        &Library::builtin(),
        Spec::new(&cfg, QUERY, &o),
        id,
        OWNER,
        1,
    )
    .unwrap()
}

fn recorded(b: &mut Board<MemoryStore>, society: &str) -> Vec<Value> {
    let mut m: Vec<Value> = b
        .find(
            &[
                Filter::Ns(so::MESSAGES_NS.into()),
                Filter::BbId(society.into()),
            ],
            Some(1000),
            OWNER,
            Some(100),
        )
        .into_iter()
        .map(|d| d.value)
        .collect();
    m.sort_by_key(|v| {
        v["message_id"].as_str().unwrap()[4..]
            .parse::<u64>()
            .unwrap()
    });
    m
}

// ---- AgentSocietyCoordinator: society creation ----

#[test]
fn creates_an_osint_investigation_society_with_its_structure_and_persists_it() {
    let mut b = board();
    let s = new_society(
        &mut b,
        "osint_investigation_1",
        "osint_investigation",
        Some(vec!["ares", "isir"]),
    );
    assert!(s.society_id.starts_with("osint_investigation_"));
    let spec = &s.investigation_spec;
    assert_eq!(
        (spec.query.as_str(), spec.priority.as_str()),
        (QUERY, "high")
    );
    assert_eq!(spec.providers, ["ares", "isir"]);
    assert!(spec.semantic_search && spec.real_time_coordination);
    let types: Vec<&str> = s.agents.iter().map(|a| a.agent_type.as_str()).collect();
    assert_eq!(
        types,
        [
            "coordinator",
            "intelligence_gatherer",
            "semantic_analyzer",
            "reporter"
        ]
    );
    let names: Vec<&str> = s
        .irc_channels
        .iter()
        .map(|c| c.channel_name.as_str())
        .collect();
    assert_eq!(
        names,
        [
            "#osint_investigation_1_coordination",
            "#osint_investigation_1_intelligence",
            "#osint_investigation_1_analysis",
            "#osint_investigation_1_reporting"
        ]
    );
    assert_eq!(
        s.irc_channels[1].purpose,
        "Intelligence sharing and validation"
    );
    assert_eq!(s.semantic_context["query_embedding_dimensions"], 768);
    assert_eq!(s.semantic_context["semantic_threshold"], 0.75);
    assert_eq!(s.semantic_context["similarity_boost"], 1.2);
    assert_eq!(
        (s.coordination_state.as_str(), s.blackboard_id.as_str()),
        ("initialized", s.society_id.as_str())
    );
    assert!(s.agents[0].prompt_library["system_prompt"]
        .as_str()
        .unwrap()
        .contains("Coordinator"));

    let cfg = Config::builtin();
    let p = so::restore(&mut b, &cfg, &s.society_id, OWNER, 2).unwrap();
    assert_eq!(p["name"], "OSINT Investigation Society");
    assert_eq!(p["coordination_state"], "initialized");
    assert_eq!(p["investigation_spec"]["query"], QUERY);
    let coordinator = p["agents"]
        .as_array()
        .unwrap()
        .iter()
        .find(|a| a["agent_id"] == "osint_investigation_1_coordinator")
        .unwrap();
    assert_eq!(coordinator["agent_type"], "coordinator");
    assert_eq!(coordinator["capabilities"][0], "task_assignment");
    let channels = p["irc_channels"].as_array().unwrap();
    assert_eq!(channels.len(), 4);
    assert!(channels
        .iter()
        .all(|c| c["participants"].as_array().unwrap().len() == 4));
    // the investigation context is the society's first post
    assert_eq!(p["blackboard_context"][0]["kind"], "investigation_context");
    assert_eq!(
        p["blackboard_context"][0]["value"]["blackboard_schema"],
        "osint_investigation_v1"
    );
}

#[test]
fn creates_threat_and_compliance_societies_and_refuses_an_unknown_type() {
    let mut b = board();
    let t = new_society(&mut b, "threat_analysis_1", "threat_analysis", None);
    let types: Vec<&str> = t.agents.iter().map(|a| a.agent_type.as_str()).collect();
    assert_eq!(
        types,
        [
            "coordinator",
            "threat_hunter",
            "risk_assessor",
            "incident_responder"
        ]
    );
    assert_eq!(
        t.investigation_spec.providers,
        ["ares", "uk_companies_house", "sec_edgar"]
    );
    let c = new_society(
        &mut b,
        "compliance_monitoring_1",
        "compliance_monitoring",
        None,
    );
    assert_eq!(c.agents[1].agent_type, "compliance_auditor");
    // an agent type without capabilities of its own gets the general ones
    assert_eq!(
        c.agents[1].capabilities,
        ["general_analysis", "information_processing"]
    );
    let cfg = Config::builtin();
    let o = SpecOptions {
        society_type: Some("nope".into()),
        ..Default::default()
    };
    let err = so::create(
        &mut b,
        &cfg,
        &Library::builtin(),
        Spec::new(&cfg, QUERY, &o),
        "x",
        OWNER,
        1,
    )
    .unwrap_err();
    assert_eq!(err, "Unknown society type: nope");
    assert!(so::society(&mut b, "x", OWNER, 1).is_err());
}

#[test]
fn assigns_each_agent_type_its_capabilities() {
    let cfg = Config::builtin();
    for (t, first) in [
        ("coordinator", "task_assignment"),
        ("intelligence_gatherer", "osint_search"),
        ("semantic_analyzer", "semantic_analysis"),
        ("reporter", "report_generation"),
        ("threat_hunter", "threat_detection"),
        ("risk_assessor", "risk_analysis"),
        ("incident_responder", "incident_analysis"),
        ("other", "general_analysis"),
    ] {
        assert_eq!(cfg.agent_capabilities(t)[0], first, "{t}");
    }
}

// ---- AgentSocietyCoordinator: investigations ----

#[test]
fn an_investigation_posts_and_announces_its_progress_and_report() {
    let mut b = board();
    let s = new_society(
        &mut b,
        "osint_investigation_2",
        "osint_investigation",
        Some(vec!["ares", "isir"]),
    );
    let plan =
        json!({"phases": ["intelligence_gathering", "reporting"], "real_time_updates": true});
    let r = so::investigate(&mut b, &s, &plan, Ok(json!({"results": []})), 12, OWNER, 5).unwrap();
    assert_eq!(r["society_id"], s.society_id.as_str());
    assert_eq!(r["investigation_query"], QUERY);
    assert_eq!(
        r["intelligence_summary"],
        json!({"providers_queried": 2, "results_found": 0,
                                                 "semantic_matches": 0, "search_error": null})
    );
    assert_eq!(r["key_findings"], json!([]));
    assert_eq!(r["performance_metrics"]["investigation_duration_ms"], 12);
    let m = recorded(&mut b, &s.society_id);
    assert_eq!(m.len(), 2);
    assert_eq!(m[0]["channel_name"], "#osint_investigation_2_coordination");
    assert_eq!(
        m[0]["content"],
        "Investigation update: intelligence gathering returned 0 results"
    );
    assert_eq!(m[0]["sender_type"], "system");
    assert_eq!(m[1]["channel_name"], "#osint_investigation_2_reporting");
    assert_eq!(
        m[1]["content"],
        "Investigation completed. Final report generated."
    );
    let cfg = Config::builtin();
    let ctx: Vec<Value> = so::board_context(&mut b, &cfg, &s.society_id, OWNER, 6)
        .into_iter()
        .map(|d| d.value)
        .collect();
    assert!(ctx.iter().any(|v| v["plan"] == plan));
    assert!(ctx.iter().any(|v| v["match_count"] == 0));
    assert!(ctx.iter().any(|v| v["key_findings"] == json!([])));
}

#[test]
fn an_investigation_reports_the_entities_and_their_semantic_matches() {
    let mut b = board();
    let s = new_society(&mut b, "osint_investigation_3", "osint_investigation", None);
    let results = json!({"results": [
        {"id": "entity_1", "name": "Acme AI s.r.o.", "semantic_score": 0.92},
        {"id": "entity_weak", "name": "Weak", "_semanticScore": 0.2},
        {"id": "entity_no_name"}]});
    let r = so::investigate(&mut b, &s, &json!({}), Ok(results), 0, OWNER, 5).unwrap();
    assert_eq!(r["intelligence_summary"]["results_found"], 3);
    assert_eq!(r["intelligence_summary"]["semantic_matches"], 1);
    assert_eq!(
        r["key_findings"],
        json!(["Acme AI s.r.o.", "Weak", "entity_no_name"])
    );
    assert_eq!(
        recorded(&mut b, &s.society_id)[0]["content"],
        "Investigation update: intelligence gathering returned 3 results"
    );
}

#[test]
fn a_failed_search_is_reported_and_unrecordable_announcements_fail() {
    let mut b = board();
    let s = new_society(&mut b, "osint_investigation_4", "osint_investigation", None);
    let r = so::investigate(
        &mut b,
        &s,
        &json!({}),
        Err("econnrefused".into()),
        0,
        OWNER,
        5,
    )
    .unwrap();
    assert_eq!(r["intelligence_summary"]["search_error"], "econnrefused");
    assert_eq!(r["intelligence_summary"]["results_found"], 0);
    assert_eq!(r["key_findings"], json!([]));
    // without its channel records the society's messages have nowhere to be recorded
    for c in &s.irc_channels {
        b.delete(
            &format!("society_channel:{}", c.channel_name),
            OWNER,
            Some(6),
        )
        .unwrap();
    }
    let err = so::investigate(
        &mut b,
        &s,
        &json!({}),
        Ok(json!({"results": []})),
        0,
        OWNER,
        7,
    )
    .unwrap_err();
    assert!(
        err.contains("#osint_investigation_4_coordination does not exist"),
        "{err}"
    );
}

// ---- AgentSocietyCoordinator: communication and cross-system search ----

#[test]
fn communication_reaches_each_channel_and_records_type_and_priority() {
    let mut b = board();
    let s = new_society(&mut b, "osint_investigation_5", "osint_investigation", None);
    let ch = vec!["coordination".to_string(), "intelligence".to_string()];
    let m = so::communicate(
        &mut b,
        &s,
        "Focus on directors",
        &ch,
        "alert",
        "critical",
        OWNER,
        3,
    )
    .unwrap();
    assert_eq!(m.len(), 2);
    assert_eq!(m[1]["channel_name"], "#osint_investigation_5_intelligence");
    assert_eq!(m[0]["sender_id"], "osint_investigation_5_coordinator");
    assert_eq!(m[0]["sender_type"], "agent");
    assert_eq!(m[0]["message_type"], "alert");
    assert_eq!(m[0]["metadata"]["priority"], "critical");
    let err = so::communicate(
        &mut b,
        &s,
        "x",
        &["gossip".into()],
        "coordination",
        "medium",
        OWNER,
        4,
    )
    .unwrap_err();
    assert!(err.contains("has no [\"gossip\"] channels"));
    let cfg = Config::builtin();
    let ch = &so::restore(&mut b, &cfg, &s.society_id, OWNER, 5).unwrap()["irc_channels"];
    let coord = ch
        .as_array()
        .unwrap()
        .iter()
        .find(|c| c["channel_name"] == "#osint_investigation_5_coordination")
        .unwrap();
    assert_eq!(coord["message_count"], 1);
    assert_eq!(coord["last_activity"], 3);
}

#[test]
fn cross_system_search_finds_recorded_messages_by_meaning_and_checks_sources() {
    let mut b = board();
    let cfg = Config::builtin();
    let s1 = new_society(
        &mut b,
        "osint_investigation_6",
        "osint_investigation",
        Some(vec!["ares"]),
    );
    let s2 = new_society(
        &mut b,
        "osint_investigation_7",
        "osint_investigation",
        Some(vec!["isir", "ares"]),
    );
    let o = MessageOpts::default();
    so::record_message(
        &mut b,
        "#osint_investigation_6_analysis",
        "ann",
        "shell company in Prague",
        &o,
        OWNER,
        2,
    )
    .unwrap();
    so::record_message(
        &mut b,
        "#osint_investigation_7_analysis",
        "bob",
        "zzzz",
        &o,
        OWNER,
        3,
    )
    .unwrap();
    let found = so::search_recorded(
        &mut b,
        &cfg,
        "shell company in Prague",
        &[],
        0.7,
        20,
        OWNER,
        4,
    );
    assert_eq!(found[0]["message"]["content"], "shell company in Prague");
    assert!((found[0]["similarity"].as_f64().unwrap() - 1.0).abs() < 1e-12);
    let only7 = so::search_recorded(
        &mut b,
        &cfg,
        "shell company in Prague",
        std::slice::from_ref(&s2.society_id),
        0.99,
        20,
        OWNER,
        4,
    );
    assert!(only7.is_empty());
    assert_eq!(
        so::providers_of(
            &mut b,
            &[s1.society_id.clone(), s2.society_id.clone(), "gone".into()],
            OWNER,
            4
        ),
        ["ares", "isir"]
    );
    assert_eq!(
        so::sources(&cfg, None).unwrap(),
        ["irc_messages", "osint_data"]
    );
    let err = so::sources(&cfg, Some(&["irc_messages".into(), "email".into()])).unwrap_err();
    assert_eq!(
        err,
        "Cannot search [\"email\"]; searchable: [\"irc_messages\", \"osint_data\"]"
    );
}

// ---- SocietyPersistence ----

fn data(id: &str) -> Value {
    json!({"society_id": id, "society_type": "osint_investigation", "name": "Test Society",
           "investigation_spec": {"query": "q"}, "coordination_state": "active",
           "agents": [{"agent_id": format!("{id}_a1"), "agent_type": "coordinator",
                       "capabilities": ["coordination"]}],
           "irc_channels": [{"channel_name": format!("#{id}_general"), "purpose": "General",
                             "participants": [format!("{id}_a1")]}],
           "investigations": [{"investigation_id": format!("{id}_inv"), "query": "q"}]})
}

#[test]
fn persists_restores_and_updates_a_society_in_place() {
    let mut b = board();
    let cfg = Config::builtin();
    let out = so::persist(&mut b, &data("s1"), OWNER, 1).unwrap();
    assert_eq!(out["agents"][0]["status"], "active");
    assert_eq!(out["irc_channels"][0]["message_count"], 0);
    assert_eq!(out["investigations"][0]["progress_percentage"], 0.0);
    let mut changed = data("s1");
    changed["name"] = json!("Renamed");
    so::persist(&mut b, &changed, OWNER, 5).unwrap();
    let r = so::restore(&mut b, &cfg, "s1", OWNER, 6).unwrap();
    assert_eq!(r["name"], "Renamed");
    assert_eq!(
        (r["created_at"].as_i64(), r["updated_at"].as_i64()),
        (Some(1), Some(5))
    );
    assert_eq!(r["agents"].as_array().unwrap().len(), 1);
    assert_eq!(r["investigations"][0]["investigation_id"], "s1_inv");
    assert!(so::restore(&mut b, &cfg, "missing", OWNER, 6)
        .unwrap_err()
        .contains("Society not found: missing"));
}

#[test]
fn persistence_is_all_or_nothing_and_requires_its_keys() {
    let mut b = board();
    let mut no_id = data("s2");
    no_id.as_object_mut().unwrap().remove("society_id");
    assert!(so::persist(&mut b, &no_id, OWNER, 1)
        .unwrap_err()
        .contains("society_id can't be blank"));
    for (list, key, what) in [
        ("agents", "agent_type", "agent"),
        ("irc_channels", "channel_name", "irc_channel"),
        ("investigations", "query", "investigation"),
    ] {
        let mut bad = data("s2");
        bad[list][0].as_object_mut().unwrap().remove(key);
        let err = so::persist(&mut b, &bad, OWNER, 1).unwrap_err();
        assert!(err.starts_with(what) && err.contains(key), "{err}");
    }
    // nothing was written
    assert_eq!(b.wal.last_seq(), 0);
    // an agent without capabilities is kept
    let mut no_caps = data("s3");
    no_caps["agents"][0]
        .as_object_mut()
        .unwrap()
        .remove("capabilities");
    assert!(
        so::persist(&mut b, &no_caps, OWNER, 1).unwrap()["agents"][0]["capabilities"].is_null()
    );
}

#[test]
fn messages_are_counted_threaded_and_refused_on_unknown_channels() {
    let mut b = board();
    so::persist(&mut b, &data("s4"), OWNER, 1).unwrap();
    let o = MessageOpts {
        metadata: Some(json!({"mentioned_agents": ["s4_a2"]})),
        ..Default::default()
    };
    let first = so::record_message(&mut b, "#s4_general", "s4_a1", "hello", &o, OWNER, 2).unwrap();
    assert_eq!(
        (
            first["sender_type"].as_str(),
            first["message_type"].as_str()
        ),
        (Some("human"), Some("chat"))
    );
    assert_eq!(first["metadata"]["mentioned_agents"][0], "s4_a2");
    let reply = MessageOpts {
        reply_to: Some(first["message_id"].as_str().unwrap().into()),
        ..Default::default()
    };
    let second =
        so::record_message(&mut b, "#s4_general", "s4_a3", "hi back", &reply, OWNER, 3).unwrap();
    assert_eq!(
        second["conversation_context"]["thread_id"],
        first["conversation_context"]["thread_id"]
    );
    let other = so::record_message(
        &mut b,
        "#s4_general",
        "s4_a3",
        "new topic",
        &MessageOpts::default(),
        OWNER,
        4,
    )
    .unwrap();
    assert_ne!(
        other["conversation_context"]["thread_id"],
        first["conversation_context"]["thread_id"]
    );
    let err = so::record_message(
        &mut b,
        "#nowhere",
        "x",
        "y",
        &MessageOpts::default(),
        OWNER,
        5,
    )
    .unwrap_err();
    assert!(err.contains("#nowhere does not exist"));
    let cfg = Config::builtin();
    assert_eq!(
        so::restore(&mut b, &cfg, "s4", OWNER, 6).unwrap()["irc_channels"][0]["message_count"],
        3
    );

    // history: by thread, newest first, limited, by channel, by agent (sender or mention)
    let h = so::history(&mut b, "s4", 100, None, None, OWNER, 7);
    assert_eq!(h.values().map(Vec::len).sum::<usize>(), 3);
    assert_eq!(
        h[first["conversation_context"]["thread_id"].as_str().unwrap()][0]["content"],
        "hi back"
    );
    let latest = so::history(&mut b, "s4", 1, None, None, OWNER, 7);
    assert_eq!(latest.values().next().unwrap()[0]["content"], "new topic");
    assert!(so::history(&mut b, "s4", 100, Some("#other"), None, OWNER, 7).is_empty());
    let mentioned = so::history(&mut b, "s4", 100, None, Some("s4_a2"), OWNER, 7);
    assert_eq!(
        mentioned
            .values()
            .flatten()
            .map(|m| m["content"].clone())
            .collect::<Vec<_>>(),
        [json!("hello")]
    );
    assert!(so::history(&mut b, "s5", 100, None, None, OWNER, 7).is_empty());
}

#[test]
fn semantic_search_ranks_filters_and_ignores_a_zero_vector() {
    let mut b = board();
    let cfg = Config::builtin();
    so::persist(&mut b, &data("s6"), OWNER, 1).unwrap();
    so::persist(&mut b, &data("s7"), OWNER, 1).unwrap();
    for (c, t) in [
        ("#s6_general", "alpha beta"),
        ("#s6_general", "alpha betz"),
        ("#s7_general", "alpha beta"),
    ] {
        so::record_message(&mut b, c, "x", t, &MessageOpts::default(), OWNER, 2).unwrap();
    }
    let q = cfg.embedding("alpha beta");
    let all = so::search_conversations(&mut b, &cfg, &q, None, None, 0.0, 20, OWNER, 3);
    assert_eq!(all.len(), 3);
    assert!(all[0]["similarity"].as_f64() >= all[2]["similarity"].as_f64());
    assert_eq!(all[2]["message"]["content"], "alpha betz");
    assert_eq!(
        so::search_conversations(&mut b, &cfg, &q, Some("s6"), None, 0.0, 20, OWNER, 3).len(),
        2
    );
    assert_eq!(
        so::search_conversations(
            &mut b,
            &cfg,
            &q,
            None,
            Some("#s7_general"),
            0.0,
            20,
            OWNER,
            3
        )
        .len(),
        1
    );
    assert_eq!(
        so::search_conversations(&mut b, &cfg, &q, None, None, 0.0, 1, OWNER, 3).len(),
        1
    );
    assert_eq!(
        so::search_conversations(&mut b, &cfg, &q, None, None, 0.999_999_9, 20, OWNER, 3).len(),
        2
    );
    assert!(
        so::search_conversations(&mut b, &cfg, &[0.0; 768], None, None, 0.0, 20, OWNER, 3)
            .iter()
            .all(|r| r["similarity"] == 0.0)
    );
    assert!(
        so::search_conversations(&mut b, &cfg, &[0.0; 768], None, None, 0.1, 20, OWNER, 3)
            .is_empty()
    );
}

#[test]
fn agent_memory_deep_merges_and_relevant_agents_are_the_societys() {
    let mut b = board();
    let cfg = Config::builtin();
    so::persist(&mut b, &data("s8"), OWNER, 1).unwrap();
    so::update_agent_memory(
        &mut b,
        "s8_a1",
        &json!({"facts": {"ico": "1"}, "focus": "a"}),
        OWNER,
        2,
    )
    .unwrap();
    let a = so::update_agent_memory(
        &mut b,
        "s8_a1",
        &json!({"facts": {"name": "Acme"}, "focus": ["b"]}),
        OWNER,
        3,
    )
    .unwrap();
    assert_eq!(
        a["memory_context"],
        json!({"facts": {"ico": "1", "name": "Acme"}, "focus": ["b"]})
    );
    assert_eq!(a["last_active_at"], 3);
    assert_eq!(
        so::update_agent_memory(&mut b, "nobody", &json!({}), OWNER, 3).unwrap_err(),
        "Agent not found: nobody"
    );
    let r = so::relevant_agents(&mut b, &cfg, "s8", OWNER, 4);
    assert_eq!(r.len(), 1);
    assert_eq!(r[0]["agent_id"], "s8_a1");
}

#[test]
fn the_board_context_is_oldest_first_and_restoring_posts_a_notice() {
    let mut b = board();
    let cfg = Config::builtin();
    so::persist(&mut b, &data("s9"), OWNER, 1).unwrap();
    so::post(&mut b, "s9", "note", "x", json!({"n": 1}), OWNER, 2).unwrap();
    b.put(
        &json!({"bb_id": "s9", "ns": "elsewhere", "value": {"n": 2}}),
        OWNER,
        Some(3),
    )
    .unwrap();
    let ctx = so::board_context(&mut b, &cfg, "s9", OWNER, 4);
    assert_eq!(
        ctx.iter().map(|d| d.value["n"].clone()).collect::<Vec<_>>(),
        [json!(1), json!(2)]
    );
    so::restore(&mut b, &cfg, "s9", OWNER, 5).unwrap();
    let after = so::board_context(&mut b, &cfg, "s9", OWNER, 6);
    assert_eq!(
        after.last().unwrap().value["message"],
        "Society infrastructure reactivated"
    );
}

#[test]
fn the_embedding_is_the_elixir_placeholder() {
    let cfg = Config::builtin();
    let e = cfg.embedding("Ab");
    assert_eq!(e.len(), 768);
    assert_eq!(e[0], (65f64).sin());
    assert_eq!(e[1], (98f64).sin());
    assert_eq!(e[2], 0.1);
    assert_eq!(cfg.embedding(&"x".repeat(1000)).len(), 768);
    assert_eq!(so::cosine(&[1.0, 0.0], &[0.0, 0.0]), 0.0);
    assert!(Config::from_yaml("schema: x")
        .unwrap_err()
        .contains("schema"));
}

// ---- AgentIntegration ----

#[test]
fn osint_agents_are_created_idle_and_registered_with_their_prompt() {
    let mut b = board();
    let lib = Library::builtin();
    let caps =
        oa::platform_capabilities(&["registry".into(), "insolvency".into(), "registry".into()]);
    assert!(caps["intelligence_gathering"]
        .as_array()
        .unwrap()
        .contains(&json!("multi_source_intelligence")));
    assert_eq!(
        caps["provider_integration"],
        json!(["registry", "insolvency"])
    );
    assert!(caps["compliance_monitoring"]
        .as_array()
        .unwrap()
        .contains(&json!("sanctions_screening")));
    let a = oa::create_agent(
        &mut b,
        &lib,
        "osint_semantic_analyzer_1",
        "semantic_analyzer",
        &["semantic_analysis".into()],
        "entity",
        OWNER,
        1,
    )
    .unwrap();
    assert_eq!(a["coordination_state"], "idle");
    assert_eq!(a["registration"]["type"], "osint_specialist");
    assert_eq!(
        a["registration"]["integration_module"],
        "Sig.OSINT.AgentIntegration"
    );
    assert!(a["registration"]["prompt"]["system_prompt"]
        .as_str()
        .unwrap()
        .contains("Semantic"));
    assert_eq!(
        oa::agent(&mut b, "osint_semantic_analyzer_1", OWNER, 2).unwrap()["role"],
        "semantic_analyzer"
    );
}

#[test]
fn investigations_assign_roles_post_their_knowledge_base_and_report_status() {
    let mut b = board();
    let lib = Library::builtin();
    let mut n = 0;
    let mut next = |role: &str| {
        n += 1;
        format!("osint_{role}_{n}")
    };
    let c = oa::start_investigation(
        &mut b,
        &lib,
        "inv_1",
        &json!({"type": "entity_investigation", "ico": "1"}),
        &mut next,
        OWNER,
        1,
    )
    .unwrap();
    assert_eq!(c["status"], "coordinating");
    assert_eq!(c["coordination_channel"], "osint_coordination:inv_1");
    let pairs: Vec<(Value, Value)> = c["agents"]
        .as_array()
        .unwrap()
        .iter()
        .map(|a| (a["role"].clone(), a["status"].clone()))
        .collect();
    assert_eq!(
        pairs,
        [
            (json!("intelligence_gatherer"), json!("created")),
            (json!("semantic_analyzer"), json!("created"))
        ]
    );
    let posted = b
        .get("investigation:inv_1", OWNER, Some(2))
        .unwrap()
        .unwrap()
        .value;
    assert_eq!(posted["coordination_channel"], c["coordination_channel"]);
    assert_eq!(posted["agents"], c["agents"]);
    assert_eq!(
        b.get("investigation_kb:inv_1", OWNER, Some(2))
            .unwrap()
            .unwrap()
            .value["coordination_log"],
        json!([])
    );
    for (t, roles) in [
        (
            "comprehensive_investigation",
            vec![
                "intelligence_gatherer",
                "semantic_analyzer",
                "pattern_recognizer",
                "threat_analyst",
            ],
        ),
        (
            "threat_analysis",
            vec![
                "intelligence_gatherer",
                "threat_analyst",
                "pattern_recognizer",
            ],
        ),
        ("other", vec!["intelligence_gatherer"]),
    ] {
        assert_eq!(oa::required_roles(Some(t)), roles);
    }
    // an idle agent is assigned before a new one is created
    oa::create_agent(
        &mut b,
        &lib,
        "idle_ig",
        "intelligence_gatherer",
        &[],
        "general",
        OWNER,
        3,
    )
    .unwrap();
    let c2 = oa::start_investigation(
        &mut b,
        &lib,
        "inv_2",
        &json!({"type": "other"}),
        &mut next,
        OWNER,
        4,
    )
    .unwrap();
    assert_eq!(
        c2["agents"],
        json!([{"agent_id": "idle_ig", "role": "intelligence_gatherer", "status": "assigned"}])
    );
    assert_eq!(
        oa::agent(&mut b, "idle_ig", OWNER, 5).unwrap()["coordination_state"],
        "investigating"
    );

    let st = oa::investigation_status(&mut b, "inv_1", OWNER, 6).unwrap();
    assert_eq!(st["coordination"], "osint_coordination:inv_1");
    assert_eq!(st["findings"], 0);
    assert!(st["agents"]
        .as_array()
        .unwrap()
        .iter()
        .all(|a| a["state"] == "investigating"));
    // an agent no longer there is unknown
    b.delete("osint_agent:osint_intelligence_gatherer_1", OWNER, Some(7))
        .unwrap();
    let st = oa::investigation_status(&mut b, "inv_1", OWNER, 8).unwrap();
    assert_eq!(
        st["agents"][0],
        json!({"agent_id": "osint_intelligence_gatherer_1", "role": "intelligence_gatherer",
                                        "state": "unknown", "last_activity": null, "performance": {}})
    );
    assert_eq!(
        oa::investigation_status(&mut b, "inv_missing", OWNER, 8).unwrap_err(),
        "not_found"
    );
}

#[test]
fn enhanced_search_analyses_by_role_counts_searches_and_posts_by_md5() {
    let mut b = board();
    let lib = Library::builtin();
    let roles = [
        "intelligence_gatherer",
        "semantic_analyzer",
        "pattern_recognizer",
        "threat_analyst",
        "crisis_negotiator",
    ];
    let ids: Vec<String> = roles.iter().map(|r| format!("osint_{r}")).collect();
    for (id, r) in ids.iter().zip(roles) {
        oa::create_agent(&mut b, &lib, id, r, &[], "general", OWNER, 1).unwrap();
    }
    let answer = json!({"results": [{"id": "1", "name": "Example Company"}], "providers": {"agent_stub": {}}});
    let answers: Vec<Result<Value, String>> = ids.iter().map(|_| Ok(answer.clone())).collect();
    let q = json!("agent search 1");
    let r = oa::enhanced_search(&mut b, &q, &ids, &answers, OWNER, 2).unwrap();
    assert_eq!(r["enhancement_agents"], json!(ids));
    let by_role = |role: &str| {
        r["agent_results"]
            .as_array()
            .unwrap()
            .iter()
            .find(|a| a["role"] == role)
            .unwrap()["analysis"]
            .clone()
    };
    assert_eq!(by_role("intelligence_gatherer")["information_quality"], 0.8);
    assert_eq!(by_role("semantic_analyzer")["semantic_patterns"], json!([]));
    assert_eq!(by_role("pattern_recognizer")["anomalies"], json!([]));
    assert_eq!(by_role("threat_analyst")["threat_level"], "low");
    assert_eq!(
        by_role("crisis_negotiator"),
        json!({"information_quality": 0.8, "completeness": 0.6})
    );
    for id in &ids {
        assert_eq!(
            oa::agent(&mut b, id, OWNER, 3).unwrap()["performance_metrics"]["searches_conducted"],
            1
        );
    }
    // the key is the Elixir one for a string query
    assert_eq!(
        oa::search_key(&json!("abc")),
        "900150983CD24FB0D6963F7D28E17F72"
    );
    let key = format!("search_results:{}", oa::search_key(&q));
    assert_eq!(
        b.get(&key, OWNER, Some(4)).unwrap().unwrap().value["query"],
        q
    );
    assert_eq!(
        oa::search_key(&json!({"ico": "1", "a": 2})),
        oa::search_key(&json!({"a": 2, "ico": "1"}))
    );
}

#[test]
fn enhanced_search_fails_without_a_success_and_lowers_accuracy() {
    let mut b = board();
    let lib = Library::builtin();
    oa::create_agent(
        &mut b,
        &lib,
        "ig",
        "intelligence_gatherer",
        &[],
        "general",
        OWNER,
        1,
    )
    .unwrap();
    let ids = vec!["ig".to_string(), "unknown_agent".to_string()];
    let err = oa::enhanced_search(
        &mut b,
        &Value::Null,
        &ids,
        &[Err("crash".into()), Ok(json!({}))],
        OWNER,
        2,
    )
    .unwrap_err();
    assert_eq!(err, "no_successful_searches");
    assert_eq!(
        oa::agent(&mut b, "ig", OWNER, 3).unwrap()["performance_metrics"]["accuracy_score"],
        0.9
    );
    for _ in 0..12 {
        let _ = oa::enhanced_search(
            &mut b,
            &Value::Null,
            &ids[..1],
            &[Err("x".into())],
            OWNER,
            4,
        );
    }
    assert_eq!(
        oa::agent(&mut b, "ig", OWNER, 5).unwrap()["performance_metrics"]["accuracy_score"],
        0.1
    );
}

#[test]
fn the_society_op_runs_its_steps_on_one_board() {
    let r = sig_agents::ops::eval(&json!({"op": "agents.society", "now": 10, "steps": [
        {"op": "create", "id": "osint_investigation_1", "query": "Acme", "options": {"providers": ["ares"]}},
        {"op": "communicate", "society": "osint_investigation_1", "message": "go", "channels": ["analysis"]},
        {"op": "investigate", "society": "osint_investigation_1", "search": {"results": [{"name": "Acme"}]}},
        {"op": "investigate", "society": "osint_investigation_1", "error": "down"},
        {"op": "search", "query": "go", "societies": ["osint_investigation_1"]},
        {"op": "search", "sources": ["email"]},
        {"op": "record", "channel": "#osint_investigation_1_analysis", "sender": "ann", "content": "hi"},
        {"op": "history", "society": "osint_investigation_1", "limit": 2},
        {"op": "memory", "agent": "osint_investigation_1_reporter", "update": {"k": 1}},
        {"op": "relevant", "society": "osint_investigation_1"},
        {"op": "restore", "society": "osint_investigation_1"},
        {"op": "persist", "data": {"society_type": "x"}},
        {"op": "osint_agent", "id": "a1", "role": "threat_analyst"},
        {"op": "osint_investigation", "id": "inv", "spec": {"type": "threat_analysis"}},
        {"op": "osint_search", "query": "q", "agents": ["a1"], "answers": [{"ok": {"results": []}}]},
        {"op": "osint_search", "query": "q", "agents": ["a1"], "answers": [{"error": "x"}]},
        {"op": "osint_status", "id": "inv"},
        {"op": "investigate", "society": "nope"}]})).unwrap();
    let s = &r["steps"];
    assert_eq!(s[0]["agents"].as_array().unwrap().len(), 4);
    assert_eq!(s[1][0]["channel_name"], "#osint_investigation_1_analysis");
    assert_eq!(s[2]["key_findings"], json!(["Acme"]));
    assert_eq!(s[3]["intelligence_summary"]["search_error"], "down");
    assert_eq!(s[4]["irc_messages"][0]["message"]["content"], "go");
    assert_eq!(s[4]["osint_providers"], json!(["ares"]));
    assert!(s[5]["error"].as_str().unwrap().contains("Cannot search"));
    assert_eq!(
        s[7].as_object()
            .unwrap()
            .values()
            .map(|v| v.as_array().unwrap().len())
            .sum::<usize>(),
        2
    );
    assert_eq!(s[8]["memory_context"]["k"], 1);
    assert_eq!(s[9].as_array().unwrap().len(), 4);
    assert_eq!(s[10]["name"], "OSINT Investigation Society");
    assert!(s[11]["error"].as_str().unwrap().contains("society_id"));
    assert_eq!(s[13]["agents"].as_array().unwrap().len(), 3);
    assert_eq!(
        s[13]["agents"][1],
        json!({"agent_id": "a1", "role": "threat_analyst", "status": "assigned"})
    );
    assert_eq!(s[14]["agent_results"][0]["role"], "threat_analyst");
    assert_eq!(s[15]["error"], "no_successful_searches");
    assert_eq!(s[16]["findings"], 0);
    assert_eq!(s[17]["error"], "Society not found");
    assert!(
        sig_agents::ops::eval(&json!({"op": "agents.society", "steps": [{"op": "nope"}]})).is_err()
    );
}
