//! Parity with the Elixir suites where the behaviour survives the port:
//! `test/sig/agents/coordination_engine_test.exs`, `test/sig/chat_test.exs`,
//! `test/sig/chat/regression/gen_server_handling_test.exs`, plus the engine's, the trait
//! engine's and the lifecycle's semantics read from the Elixir modules. No network: the chat's
//! LLM answers through a recording host.

use serde_json::{json, Map, Value};
use sig_agents::chat::{self, dm_channel, server, Chat, SendOpts};
use sig_agents::engine::{self, Decomposition, Engine, Options, Strategy, Tables, Task};
use sig_agents::lifecycle;
use sig_agents::registry::{Agent, Performance, Personality, Registry, Status, Templates};
use sig_agents::traits::{Catalog, Experience, Profile};
use sig_blackboard::board::Board;
use sig_blackboard::policy::Policy;
use sig_blackboard::store::{MemoryStore, Store};
use sig_llm::breaker::Breakers;
use sig_llm::client::{Client, ClientConfig, Host};
use sig_llm::http::HttpRequest;
use std::collections::{BTreeMap, VecDeque};

fn caps(c: &[&str]) -> Vec<String> {
    c.iter().map(|s| s.to_string()).collect()
}

fn traits(t: &[(&str, f64)]) -> Personality {
    Personality {
        traits: t.iter().map(|(k, v)| (k.to_string(), *v)).collect(),
    }
}

fn task(v: Value) -> Task {
    serde_json::from_value(v).unwrap()
}

// --- coordination_engine_test.exs ----------------------------------------------------------

#[test]
fn a_task_naming_registered_agents_is_assigned_exactly_those_agents() {
    let t = Tables::builtin();
    let mut e = Engine::default();
    let ids = ["named_agent_1", "named_agent_2"];
    for id in ids {
        e.register_agent(
            id,
            caps(&["crisis_communication"]),
            Personality::default(),
            0,
        );
    }
    // an agent that would suit the task better is not taken: the task named its agents
    e.register_agent(
        "bystander",
        caps(&["general_reasoning", "communication"]),
        Personality::default(),
        0,
    );
    let c = e
        .coordinate(
            &t,
            "coord_1",
            task(json!({"type": "crisis_response", "description": "named agents", "agents": ids})),
            &Options::default(),
            1,
        )
        .unwrap();
    let mut got = c.agents.clone();
    got.sort();
    assert_eq!(got, ids);
    assert_eq!(c.status, "planning");
}

#[test]
fn a_task_naming_an_agent_the_engine_does_not_know_is_refused() {
    let t = Tables::builtin();
    let mut e = Engine::default();
    e.register_agent(
        "named_agent",
        caps(&["communication"]),
        Personality::default(),
        0,
    );
    let err = e
        .coordinate(
            &t,
            "c",
            task(
                json!({"type": "crisis_response", "description": "one unknown agent",
                        "agents": ["named_agent", "unknown_agent"]}),
            ),
            &Options::default(),
            1,
        )
        .unwrap_err();
    assert_eq!(
        err,
        "Agents not registered with the coordination engine: unknown_agent"
    );
    assert!(e.coordinations.is_empty());
}

#[test]
fn a_named_agent_that_is_not_available_is_refused_too() {
    let t = Tables::builtin();
    let mut e = Engine::default();
    e.register_agent("a", caps(&[]), Personality::default(), 0);
    e.register_agent("b", caps(&[]), Personality::default(), 0);
    e.pool.set_status("b", Status::Busy).unwrap();
    let err = e
        .coordinate(
            &t,
            "c",
            task(json!({"agents": ["b", "a", "x"]})),
            &Options::default(),
            0,
        )
        .unwrap_err();
    assert_eq!(
        err,
        "Agents not registered with the coordination engine: b, x"
    );
    assert!(e.pool.set_status("nobody", Status::Busy).is_err());
}

// --- the engine's selection, requirements and plans (coordination_engine.ex) ---------------

#[test]
fn an_unnamed_task_takes_the_suitable_available_agents_best_first_up_to_max_agents() {
    let t = Tables::builtin();
    let mut pool = Registry::default();
    let analysis = [
        "analytical_thinking",
        "data_processing",
        "report_generation",
    ];
    pool.register(Agent::new(
        "full",
        caps(&analysis),
        Personality::default(),
        0,
    ));
    pool.register(Agent::new(
        "third",
        caps(&analysis[..1]),
        Personality::default(),
        0,
    ));
    pool.register(Agent::new(
        "none",
        caps(&["cooking"]),
        Personality::default(),
        0,
    ));
    let mut busy = Agent::new("busy", caps(&analysis), Personality::default(), 0);
    busy.status = Status::Busy;
    pool.register(busy);
    let tk = task(json!({"type": "analysis", "description": "quarterly report"}));
    let req = engine::requirements(&t, &tk);
    assert_eq!(req.capabilities, caps(&analysis));
    let got = engine::select_agents(&t, &tk, &req, &pool, 5).unwrap();
    // full: 1*0.5 + 0.5*0.3 + 0.5*0.2 = 0.75; third: 0.1667 + 0.25 = 0.4167; none: 0.25
    let ids: Vec<&str> = got.iter().map(|a| a.id.as_str()).collect();
    assert_eq!(ids, ["full", "third"]);
    assert!((got[0].suitability_score - 0.75).abs() < 1e-9);
    assert!((got[1].suitability_score - (0.5 / 3.0 + 0.25)).abs() < 1e-9);
    assert_eq!(
        engine::select_agents(&t, &tk, &req, &pool, 1)
            .unwrap()
            .len(),
        1
    );
    let empty = engine::plan(&t, &tk, &Options::default(), &Registry::default()).unwrap_err();
    assert_eq!(empty, "No suitable agents available for task requirements");
}

#[test]
fn suitability_weighs_capabilities_personality_by_complexity_and_recent_performance() {
    let t = Tables::builtin();
    let tk = task(
        json!({"description": "x", "subtasks": ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j"]}),
    );
    let req = engine::requirements(&t, &tk);
    assert_eq!(req.complexity, "very_complex");
    let mut a = Agent::new(
        "a",
        caps(&["general_reasoning"]),
        traits(&[("strategic_thinking", 0.9), ("leadership", 0.8)]),
        0,
    );
    // capped at 1.0 for the sum of the two traits; the last five performances averaged
    for r in [0.0, 1.0, 1.0, 1.0, 1.0, 0.5] {
        a.performance_history.push(Performance {
            success_rate: r,
            rest: BTreeMap::new(),
        });
    }
    let s = engine::suitability(&t, &a, &req);
    assert!(
        (s - (0.5 * 0.5 + 1.0 * 0.3 + 0.9 * 0.2)).abs() < 1e-9,
        "{s}"
    );
    a.capabilities = None;
    let s = engine::suitability(&t, &a, &req);
    assert!((s - (0.5 * 0.5 + 0.3 + 0.18)).abs() < 1e-9, "{s}");
}

#[test]
fn requirements_read_type_keywords_complexity_duration_and_resources() {
    let t = Tables::builtin();
    let tk = task(
        json!({"type": "research", "subtasks": ["a", "b", "c"], "dependencies": [1],
        "description": "search the web database and explain the api statistics, a creative design"}),
    );
    let r = engine::requirements(&t, &tk);
    assert_eq!(
        r.capabilities,
        caps(&[
            "information_gathering",
            "source_validation",
            "synthesis",
            "communication",
            "creativity",
            "data_analysis"
        ])
    );
    // 75 chars / 100 + 3 * 10 + 1 * 15 = 45.75 -> moderate; 45 + 3 * 10 minutes
    assert_eq!(r.complexity, "moderate");
    assert_eq!(r.estimated_duration, 75);
    assert_eq!(r.suggested_strategy, Strategy::Hierarchical);
    assert_eq!(
        r.resource_requirements,
        json!({"memory_intensive": false, "computation_heavy": false,
               "external_resources": ["api_access", "database_access", "web_access"],
               "collaboration_level": "medium"})
    );
    let s = |v: Value| engine::suggest_strategy(&task(v));
    assert_eq!(
        s(json!({"requires_consensus": true, "type": "creative"})),
        Strategy::Consensus
    );
    assert_eq!(s(json!({"type": "creative"})), Strategy::Swarm);
    assert_eq!(
        s(json!({"subtasks": ["a", "b", "c", "d"]})),
        Strategy::Pipeline
    );
    assert_eq!(s(json!({"type": "analysis"})), Strategy::Specialist);
    // 2000 characters score exactly 20: moderate; 6000 score 60: complex
    assert_eq!(
        engine::complexity(&t, &task(json!({"description": "x".repeat(2000)}))),
        "moderate"
    );
    assert_eq!(
        engine::complexity(&t, &task(json!({"description": "x".repeat(6000)}))),
        "complex"
    );
    assert_eq!(
        engine::complexity(&t, &task(json!({"dependencies": [1, 2, 3, 4, 5, 6, 7]}))),
        "very_complex"
    );
}

fn pool3() -> Registry {
    let mut p = Registry::default();
    p.register(Agent::new(
        "ann",
        caps(&["data_processing"]),
        traits(&[("leadership", 0.4)]),
        0,
    ));
    p.register(Agent::new(
        "bob",
        caps(&["analytical_thinking", "report_generation"]),
        traits(&[("leadership", 0.9)]),
        0,
    ));
    p.register(Agent::new(
        "cid",
        caps(&[]),
        traits(&[("leadership", 0.9)]),
        0,
    ));
    p
}

fn plan_with(strategy: Strategy, v: Value) -> engine::Plan {
    let mut v = v;
    v["agents"] = json!(["ann", "bob", "cid"]);
    engine::plan(
        &Tables::builtin(),
        &task(v),
        &Options {
            strategy: Some(strategy),
            ..Default::default()
        },
        &pool3(),
    )
    .unwrap()
}

#[test]
fn hierarchical_plans_lead_with_the_first_strongest_leader_and_deal_subtasks_round_robin() {
    let p = plan_with(
        Strategy::Hierarchical,
        json!({"description": "d", "subtasks": ["urgent fix", "b", "c", "d"]}),
    );
    let Decomposition::TopDown { leader, subtasks } = &p.task_decomposition else {
        panic!()
    };
    assert_eq!(leader, "bob");
    let got: Vec<(&str, &str, &str)> = subtasks
        .iter()
        .map(|s| {
            (
                s.id.as_str(),
                s.assigned_agent.as_str(),
                s.priority.as_str(),
            )
        })
        .collect();
    assert_eq!(
        got,
        [
            ("subtask_0", "ann", "high"),
            ("subtask_1", "bob", "medium"),
            ("subtask_2", "cid", "low"),
            ("subtask_3", "ann", "high")
        ]
    );
    assert_eq!(p.escalation_rules.len(), 3);
    assert_eq!(p.communication_plan["reporting_schedule"], "hourly");
    // without subtasks the description is the one subtask
    let p = plan_with(Strategy::Hierarchical, json!({"description": "only this"}));
    let Decomposition::TopDown { subtasks, .. } = &p.task_decomposition else {
        panic!()
    };
    assert_eq!(subtasks[0].description, "only this");
}

#[test]
fn specialist_plans_give_each_capability_to_the_first_agent_holding_it() {
    let p = plan_with(
        Strategy::Specialist,
        json!({"type": "analysis", "description": "sales"}),
    );
    let Decomposition::PeerToPeer {
        specialist_assignments: a,
    } = &p.task_decomposition
    else {
        panic!()
    };
    let got: Vec<(&str, &str)> = a
        .iter()
        .map(|x| (x.capability.as_str(), x.assigned_agent.as_str()))
        .collect();
    assert_eq!(
        got,
        [
            ("analytical_thinking", "bob"),
            ("data_processing", "ann"),
            ("report_generation", "bob")
        ]
    );
    assert_eq!(
        a[0].responsibility,
        "Analyze sales using systematic reasoning"
    );
    assert_eq!(a[1].responsibility, "Process and structure data from sales");
    assert_eq!(
        a[2].responsibility,
        "Apply report_generation expertise to sales"
    );
    assert_eq!(p.escalation_rules[0].condition, "consensus_failure");
    assert_eq!(p.communication_plan["coordination_frequency"], "frequent");
    assert_eq!(p.monitoring_plan["progress_checkpoints"], 1);
    assert_eq!(
        p.success_criteria["completion_criteria"],
        json!(["Task completed"])
    );
}

#[test]
fn consensus_swarm_and_pipeline_plans() {
    let p = plan_with(
        Strategy::Consensus,
        json!({"type": "research", "description": "which source"}),
    );
    let Decomposition::Democratic {
        consensus_tasks,
        voting_mechanism,
    } = &p.task_decomposition
    else {
        panic!()
    };
    assert_eq!(voting_mechanism, "majority");
    assert_eq!(consensus_tasks[0].options.len(), 5);
    assert_eq!(consensus_tasks[0].options[3], "literature review");
    assert_eq!(p.work_items().len(), 3);
    let p = plan_with(Strategy::Swarm, json!({"description": "explore"}));
    let Decomposition::Emergent { autonomous_tasks } = &p.task_decomposition else {
        panic!()
    };
    assert_eq!(
        autonomous_tasks[2].description,
        "explore - autonomous exploration 3"
    );
    let p = plan_with(
        Strategy::Pipeline,
        json!({"description": "x", "subtasks": ["collect data", "write"]}),
    );
    let Decomposition::Sequential { pipeline_stages } = &p.task_decomposition else {
        panic!()
    };
    assert_eq!(pipeline_stages[0].next_agent.as_deref(), Some("bob"));
    assert_eq!(pipeline_stages[1].next_agent, None);
    assert_eq!(pipeline_stages[0].handoff_criteria[2], "data validated");
    assert_eq!(pipeline_stages[1].handoff_criteria[2], "deliverable ready");
    let w = p.work_items();
    assert_eq!(w[1].after.as_deref(), Some("stage_0"));
}

#[test]
fn announcements_start_with_the_strategy_and_post_the_coordination() {
    let t = Tables::builtin();
    let p = plan_with(
        Strategy::Hierarchical,
        json!({"description": "d", "subtasks": ["a", "b"]}),
    );
    let (m, posts) = engine::announcements(&t, "coord_x", &p, 7);
    assert!(m[0].text.contains("**Strategy**: HIERARCHICAL"));
    assert!(m[0].text.contains("**Agents**: ann, bob, cid"));
    assert!(m[1]
        .text
        .starts_with("@bob You are the **coordination leader** for task coord_x."));
    assert!(m[1].text.contains("- **subtask_1**: b (assigned to bob)"));
    assert_eq!(m.len(), 4);
    assert!(m
        .iter()
        .all(|x| x.channel == "#agents" && x.sender == "CoordinationEngine"));
    assert_eq!(posts[0].key, "active_coordinations:coord_x");
    assert_eq!(posts[2].key, "coordination_tasks:coord_x:subtask_1");
    let p = plan_with(Strategy::Consensus, json!({"description": "pick"}));
    let (m, posts) = engine::announcements(&t, "c", &p, 0);
    assert!(m[1].text.contains("**Minimum Agreement**: 70%"));
    assert_eq!(posts[1].key, "consensus_voting:c");
    let p = plan_with(
        Strategy::Pipeline,
        json!({"description": "x", "subtasks": ["one", "two"]}),
    );
    let (m, _) = engine::announcements(&t, "c", &p, 0);
    assert!(m[1].text.contains("- **Stage 1**: bob -> END"));
    assert!(m[2].text.contains("**Next Agent**: bob"));
    for s in [Strategy::Specialist, Strategy::Swarm] {
        let p = plan_with(s, json!({"description": "x"}));
        let (m, _) = engine::announcements(&t, "c", &p, 0);
        assert!(m.len() > 2);
    }
}

#[test]
fn conflicts_go_to_a_human_and_metrics_count() {
    let t = Tables::builtin();
    let mut e = Engine::default();
    e.register_agent(
        "a",
        caps(&["general_reasoning", "communication"]),
        Personality::default(),
        0,
    );
    e.coordinate(
        &t,
        "c1",
        task(json!({"description": "x"})),
        &Options::default(),
        0,
    )
    .unwrap();
    let r = e.resolve_conflict("c1", "conflict_1", &json!({})).unwrap();
    assert!(!r.resolved);
    assert_eq!(r.resolution, "escalated_to_human");
    assert_eq!(e.status("c1").unwrap().status, "conflict");
    assert_eq!(
        e.resolve_conflict("nope", "x", &json!({})).unwrap_err(),
        "coordination_not_found"
    );
    e.set_status("c1", "completed").unwrap();
    e.set_status("c1", "completed").unwrap();
    assert_eq!(e.metrics["coordinations_started"], 1);
    assert_eq!(e.metrics["coordinations_completed"], 1);
    assert!(e.set_status("nope", "active").is_err());
}

// --- the task lifecycle on the Blackboard ----------------------------------------------------

#[test]
fn a_coordination_runs_on_the_blackboard_under_its_policy() {
    let t = Tables::builtin();
    let policy: Policy =
        serde_yaml::from_str(include_str!("../../../share/blackboard/policy.yaml")).unwrap();
    let mut board: Board<MemoryStore> = Board::new(MemoryStore::new(), Some(policy));
    let mut e = Engine {
        pool: pool3(),
        ..Default::default()
    };
    let opts = Options {
        strategy: Some(Strategy::Pipeline),
        ..Default::default()
    };
    let c = e
        .coordinate(&t, "c9", task(json!({"description": "x", "subtasks": ["collect", "write"], "agents": ["ann", "bob"]})), &opts, 10)
        .unwrap()
        .clone();
    let ids = lifecycle::start(&mut board, &t, &c, "owner", 10).unwrap();
    assert_eq!(ids, ["c9:stage_0", "c9:stage_1"]);
    assert_eq!(
        lifecycle::status(&mut board, "c9", "owner", 11)["status"],
        "executing"
    );
    // the waiting stage cannot be claimed; only the assignee claims; agents act as themselves
    assert!(
        lifecycle::claim(&mut board, "c9:stage_1", "bob", "agent:bob", 12)
            .unwrap_err()
            .contains("waiting")
    );
    assert!(
        lifecycle::claim(&mut board, "c9:stage_0", "bob", "agent:bob", 12)
            .unwrap_err()
            .contains("assigned to ann")
    );
    assert!(
        lifecycle::claim(&mut board, "c9:nope", "ann", "agent:ann", 12)
            .unwrap_err()
            .contains("unknown task")
    );
    lifecycle::claim(&mut board, "c9:stage_0", "ann", "agent:ann", 13).unwrap();
    assert_eq!(
        lifecycle::status(&mut board, "c9", "owner", 14)["status"],
        "active"
    );
    lifecycle::complete(
        &mut board,
        "c9:stage_0",
        "ann",
        json!({"rows": 3}),
        "agent:ann",
        15,
    )
    .unwrap();
    let st = lifecycle::status(&mut board, "c9", "owner", 16);
    assert_eq!(st["tasks"][1]["status"], "assigned");
    lifecycle::claim(&mut board, "c9:stage_1", "bob", "agent:bob", 17).unwrap();
    lifecycle::complete(
        &mut board,
        "c9:stage_1",
        "bob",
        json!("ok"),
        "agent:bob",
        18,
    )
    .unwrap();
    let st = lifecycle::status(&mut board, "c9", "owner", 19);
    assert_eq!(st["status"], "completed");
    assert_eq!(st["counts"], json!({"done": 2}));
    // an agent cannot write the coordination's chat (policy): the owner announced it
    let chat = board.find(
        &[sig_blackboard::doc::Filter::Ns("chat".into())],
        None,
        "owner",
        Some(20),
    );
    assert_eq!(chat.len(), 3);
    // a complete without a claim is refused, a failure is recorded
    let c2 = e
        .coordinate(
            &t,
            "c10",
            task(json!({"description": "y", "agents": ["cid"]})),
            &Options::default(),
            30,
        )
        .unwrap()
        .clone();
    let ids = lifecycle::start(&mut board, &t, &c2, "owner", 30).unwrap();
    assert!(lifecycle::complete(&mut board, &ids[0], "cid", json!(null), "agent:cid", 31).is_err());
    lifecycle::claim(&mut board, &ids[0], "cid", "agent:cid", 32).unwrap();
    lifecycle::fail(&mut board, &ids[0], "cid", "no data", "agent:cid", 33).unwrap();
    assert_eq!(
        lifecycle::status(&mut board, "c10", "owner", 34)["status"],
        "failed"
    );
    // the whole run replays from the WAL
    let (replayed, _) = Board::from_wal(MemoryStore::new(), None, board.wal.clone());
    assert_eq!(replayed.store.len(), board.store.len());
    // a subject the policy refuses cannot start a coordination
    assert!(lifecycle::start(&mut board, &t, &c2, "agent:cid", 40).is_err());
}

// --- traits (Sig.Traits.Engine) ---------------------------------------------------------------

fn exp(kind: &str) -> Experience {
    Experience {
        kind: kind.into(),
        data: Value::Null,
    }
}

#[test]
fn traits_start_at_their_defaults_evolve_by_experience_and_refuse_bad_sets() {
    let c = Catalog::builtin();
    let mut p = Profile::new(&c, "agent_1", 100);
    assert_eq!(p.get("charisma"), 0.4);
    assert_eq!(p.get("not_a_trait"), 0.5);
    p.evolve(
        &c,
        &[exp("social_success"), exp("social_success"), exp("unknown")],
        101,
    );
    assert!((p.get("charisma") - 0.44).abs() < 1e-9);
    assert!((p.get("social_anxiety") - 0.38).abs() < 1e-9);
    assert_eq!(p.evolution_history.len(), 1);
    assert_eq!(
        p.set(&c, "charisma", 1.2).unwrap_err(),
        "invalid_trait_or_score"
    );
    assert_eq!(
        p.set(&c, "leadership", 0.5).unwrap_err(),
        "invalid_trait_or_score"
    );
    p.set(&c, "charisma", 1.0).unwrap();
    p.evolve(&c, &[exp("social_success")], 102);
    assert_eq!(p.get("charisma"), 1.0);
    for i in 0..150 {
        p.evolve(&c, &[exp("failure")], 200 + i);
    }
    assert_eq!(p.evolution_history.len(), 100);
    assert_eq!(p.evolution_history[0].at, 349);
    assert_eq!(p.get("stress_resilience"), 1.0);
    let s = p.summary(&c);
    assert_eq!(s["evolution_count"], 100);
    assert_eq!(s["last_evolution"], 349);
    assert_eq!(s["categories"]["social"].as_object().unwrap().len(), 22);
}

#[test]
fn tabula_rasa_starts_every_trait_at_one_half() {
    let c = Catalog::builtin();
    let mut p = Profile::new(&c, "a", 0);
    p.tabula_rasa(&c, &[exp("learning_achievement")], 5);
    assert_eq!(p.get("bias_awareness"), 0.5);
    assert!((p.get("learning_speed") - 0.52).abs() < 1e-9);
    assert_eq!(p.evolution_history[0].event, "tabula_rasa_initialization");
    p.tabula_rasa(&c, &[], 6);
    assert_eq!(p.get("learning_speed"), 0.5);
}

#[test]
fn emergent_behaviours_follow_the_dominant_traits() {
    let c = Catalog::builtin();
    let mut p = Profile::new(&c, "a", 0);
    let e = p.emergent(&c, &json!("meeting"));
    assert_eq!(e["empathic_overwhelm"], 0.2);
    assert_eq!(e["primary_traits"], json!([]));
    p.set(&c, "empathic_resonance", 0.9).unwrap();
    p.set(&c, "social_anxiety", 0.8).unwrap();
    p.set(&c, "charisma", 0.95).unwrap();
    let e = p.emergent(&c, &json!("meeting"));
    assert_eq!(e["empathic_overwhelm"], 0.8);
    assert_eq!(e["primary_traits"][0], json!(["charisma", 0.95]));
    assert_eq!(
        e["behavioral_predictions"][0]["predicted_behaviors"][1]["behavior"],
        "social influence"
    );
    assert_eq!(
        e["behavioral_predictions"][2]["predicted_behaviors"][0]["behavior"],
        "general behavior patterns"
    );
    assert_eq!(e["situation_context"], "meeting");
}

#[test]
fn templates_compose_agents_from_traits() {
    let t = Templates::builtin();
    let extra: BTreeMap<String, f64> = [("leadership".to_string(), 0.3)].into_iter().collect();
    let a = t
        .compose(
            "coordinator",
            "c1",
            &caps(&["planning", "negotiation"]),
            &extra,
            5,
        )
        .unwrap();
    assert_eq!(a.trait_value("leadership"), Some(0.3));
    assert_eq!(
        a.capabilities.as_ref().unwrap().last().unwrap(),
        "negotiation"
    );
    assert_eq!(
        a.capabilities
            .as_ref()
            .unwrap()
            .iter()
            .filter(|c| *c == "planning")
            .count(),
        1
    );
    assert!(t.compose("nope", "x", &[], &BTreeMap::new(), 0).is_err());
    let bad: BTreeMap<String, f64> = [("x".to_string(), 2.0)].into_iter().collect();
    assert!(t.compose("analyst", "x", &[], &bad, 0).is_err());
    assert!(Templates::from_yaml("schema: x/v1\ntemplates: {}").is_err());
    let bad =
        sig_agents::registry::TEMPLATES.replace("analytical_rigor: 0.9", "analytical_rigor: 9");
    assert!(Templates::from_yaml(&bad).is_err());
    let mut t2 = Templates::builtin();
    t2.extend(
        Templates::from_yaml(
            "schema: sig.agents.templates/v1\ntemplates: {scout: {capabilities: [search]}}",
        )
        .unwrap(),
    );
    assert!(t2.templates.contains_key("scout"));
}

// --- chat_test.exs, gen_server_handling_test.exs --------------------------------------------

fn chat() -> (chat::Spec, Chat) {
    let s = chat::Spec::builtin();
    let c = Chat::new(&s, 1_000);
    (s, c)
}

#[test]
fn sends_a_message_and_returns_a_channels_latest_in_order() {
    let (_, mut c) = chat();
    let m = c.send_message(
        "m1",
        "user",
        "Hello world",
        "#general",
        &SendOpts::default(),
        2_000,
    );
    assert_eq!(
        (
            m.sender.as_str(),
            m.content.as_str(),
            m.channel.as_str(),
            m.kind.as_str()
        ),
        ("user", "Hello world", "#general", "message")
    );
    c.send_message("m2", "u", "Second", "#general", &SendOpts::default(), 3_000);
    c.send_message(
        "m3",
        "u",
        "Elsewhere",
        "#random",
        &SendOpts::default(),
        4_000,
    );
    for i in 0..3 {
        c.send_message(
            &format!("x{i}"),
            "u",
            "more",
            "#general",
            &SendOpts::default(),
            5_000 + i,
        );
    }
    let got = c.messages("#general", 50);
    assert_eq!(got.len(), 5);
    assert!(got.iter().all(|m| m.channel == "#general"));
    assert!(got[0].timestamp < got[1].timestamp);
    assert_eq!(c.messages("#general", 3).len(), 3);
    assert_eq!(c.messages("#general", 3)[2].id, "x2");
}

#[test]
fn message_types_follow_the_options_and_the_content() {
    let o = SendOpts::default();
    assert_eq!(chat::message_type("/help", &o), "command");
    assert_eq!(chat::message_type("hi @bob", &o), "mention");
    let llm = SendOpts {
        llm_backend: Some("anthropic".into()),
        tokens_used: Some(7),
        ..Default::default()
    };
    assert_eq!(chat::message_type("hi", &llm), "llm_response");
    let m = chat::process_message("i", "s", "hi", "#c", &llm, 0);
    assert_eq!(m.metadata.unwrap()["tokens_used"], 7);
    let typed = SendOpts {
        kind: Some("user_message".into()),
        ..llm
    };
    assert_eq!(chat::message_type("/x", &typed), "user_message");
}

#[test]
fn agents_go_online_and_offline_sorted_by_name() {
    let (_, mut c) = chat();
    let mut meta = Map::new();
    meta.insert("role".into(), json!("tester"));
    c.agent_status("zebra-agent", "online", Map::new(), None, 1);
    c.agent_status("alpha-agent", "online", meta, None, 2);
    let online = c.online_agents();
    assert_eq!(
        online
            .iter()
            .map(|a| a["name"].as_str().unwrap())
            .collect::<Vec<_>>(),
        ["alpha-agent", "zebra-agent"]
    );
    assert_eq!(online[0]["meta"], json!({"role": "tester"}));
    c.agent_status("zebra-agent", "offline", Map::new(), None, 3);
    assert_eq!(c.online_agents().len(), 1);
    assert_eq!(c.list_agents().len(), 2);
    for i in 0..10 {
        c.agent_status(&format!("agent-{i}"), "online", Map::new(), None, 4);
    }
    assert_eq!(c.list_agents().len(), 12);
}

#[test]
fn a_session_tie_takes_the_agent_offline_when_it_ends_or_moves() {
    let (_, mut c) = chat();
    let e = c.agent_status("demo-agent", "online", Map::new(), Some("s1"), 1);
    assert_eq!(e.len(), 1);
    let e = c.agent_status("demo-agent2", "online", Map::new(), Some("s1"), 2);
    assert_eq!(
        e.iter()
            .map(|x| (x.name.as_str(), x.status.as_str()))
            .collect::<Vec<_>>(),
        [("demo-agent2", "online"), ("demo-agent", "offline")]
    );
    // the same name again is no move
    let e = c.agent_status("demo-agent2", "busy", Map::new(), Some("s1"), 3);
    assert_eq!(e.len(), 1);
    let e = c.session_ended("s1", 4);
    assert_eq!(
        e.iter().map(|x| x.name.as_str()).collect::<Vec<_>>(),
        ["demo-agent2"]
    );
    assert!(c.online_agents().is_empty());
    assert!(c.session_ended("s1", 5).is_empty());
}

#[test]
fn channels_are_the_defaults_sorted_plus_the_joined_ones() {
    let (_, mut c) = chat();
    let ch = c.list_channels();
    assert!(ch.iter().any(|x| *x == "#general") && ch.iter().any(|x| *x == "#agents"));
    let mut sorted = ch.clone();
    sorted.sort();
    assert_eq!(ch, sorted);
    c.send_message(
        "m",
        "user",
        "Message",
        "#chat-test-unjoined",
        &SendOpts::default(),
        2,
    );
    c.join_channel("user", "#chat-test-joined", 3);
    let ch = c.list_channels();
    assert!(ch.iter().any(|x| *x == "#chat-test-joined"));
    assert!(!ch.iter().any(|x| *x == "#chat-test-unjoined"));
    c.join_channel("user", "#general", 9);
    assert_eq!(c.channels["#general"], 1_000);
}

#[test]
fn direct_messages_have_one_channel_per_pair_and_list_latest_first() {
    let (_, mut c) = chat();
    assert_eq!(dm_channel("zed", "amy"), "dm:amy:zed");
    c.send_direct_message("1", "amy", "zed", "hi", 10);
    c.send_direct_message("2", "zed", "amy", "yo", 11);
    c.send_direct_message("3", "amy", "bob", "hey", 12);
    let conv = c.dm_conversations("amy");
    assert_eq!(conv.len(), 2);
    assert_eq!(conv[0]["other_participant"], "bob");
    assert_eq!(conv[1]["message_count"], 2);
    assert_eq!(c.messages("dm:amy:zed", 10)[0].kind, "direct_message");
    assert!(c.dm_conversations("nobody").is_empty());
}

#[test]
fn the_llm_answers_only_in_its_channels_and_never_itself() {
    let (s, c) = chat();
    let o = SendOpts::default();
    assert_eq!(
        c.answering_backend(&s, "#claude", "alice", &o),
        Some("anthropic")
    );
    assert_eq!(
        c.answering_backend(&s, "#lm-studio", "alice", &o),
        Some("lm_studio")
    );
    assert_eq!(c.answering_backend(&s, "#general", "alice", &o), None);
    assert_eq!(
        c.answering_backend(&s, "#claude", "anthropic-assistant", &o),
        None
    );
    let reply = SendOpts {
        llm_backend: Some("anthropic".into()),
        ..Default::default()
    };
    assert_eq!(c.answering_backend(&s, "#claude", "alice", &reply), None);
}

#[test]
fn the_channel_prompt_carries_the_last_five_messages() {
    let (s, mut c) = chat();
    for i in 0..7 {
        c.send_message(
            &format!("{i}"),
            "bob",
            &format!("line {i}"),
            "#claude",
            &SendOpts::default(),
            3_600_000 * 13 + 60_000 * i,
        );
    }
    let p = c.channel_prompt(&s, "#claude", "and now?");
    assert!(p.starts_with("You are participating in a chat room: #claude\n"));
    assert!(p.contains("[13:02] bob: line 2\n"));
    assert!(!p.contains("line 1"));
    assert!(p.contains("Current user message: and now?"));
    let d = c.dm_prompt(&s, "#claude", "amy", "hi");
    assert!(d.starts_with("You are having a private conversation with amy."));
}

#[test]
fn chat_server_joins_sends_leaves_and_lists() {
    let (_, mut c) = chat();
    assert_eq!(
        server::join_channel(&mut c, "#ops", "a1", 5),
        "joined_#ops_a1"
    );
    assert_eq!(
        server::join_channel(&mut c, "#ops", "a2", 6),
        "joined_#ops_a2"
    );
    assert_eq!(
        server::send_message(&mut c, "m", "#ops", "a1", "hello", 7),
        "sent_#ops_a1_5"
    );
    assert_eq!(server::channel_members(&c, "#ops"), ["a1", "a2"]);
    assert_eq!(server::leave_channel(&mut c, "#ops", "a1"), "left_#ops_a1");
    assert_eq!(server::channel_members(&c, "#ops"), ["a2"]);
    assert_eq!(
        server::leave_channel(&mut c, "#none", "a1"),
        "left_#none_a1"
    );
    assert!(server::channel_members(&c, "#none").is_empty());
    assert_eq!(server::message_history(&c, "#ops", 50).len(), 1);
}

// --- chat_with_llm/4 and dm_with_llm/4 over a recording host ---------------------------------

#[derive(Default)]
struct Recorder {
    replies: VecDeque<(u16, Value)>,
    sent: Vec<HttpRequest>,
    now: u64,
}

impl Host for Recorder {
    fn now_ms(&mut self) -> u64 {
        self.now += 5;
        self.now
    }
    fn send(&mut self, r: &HttpRequest) -> Result<(u16, Value), sig_llm::Error> {
        self.sent.push(r.clone());
        self.replies
            .pop_front()
            .ok_or_else(|| sig_llm::Error::new("no_reply"))
    }
    fn key(&self, env: &str) -> Option<String> {
        (env == "ANTHROPIC_API_KEY").then(|| format!("sk-ant-test-{}", "0".repeat(24)))
    }
}

fn anthropic_reply(text: &str) -> (u16, Value) {
    (
        200,
        json!({"id": "msg_1", "type": "message", "role": "assistant", "model": "claude-sonnet-5-5",
        "content": [{"type": "text", "text": text}], "stop_reason": "end_turn",
        "usage": {"input_tokens": 3, "output_tokens": 4}}),
    )
}

#[test]
fn chat_with_llm_publishes_the_question_and_the_assistants_answer() {
    let (s, mut c) = chat();
    let specs = sig_llm::spec::builtin();
    let config = ClientConfig::default();
    let client = Client::new(&specs, &config);
    let mut host = Recorder {
        now: 1_000_000,
        ..Default::default()
    };
    host.replies
        .push_back(anthropic_reply("Hello from the stub"));
    let mut breakers = Breakers::default();
    let reply = c
        .chat_with_llm(
            &s,
            &client,
            &mut host,
            &mut breakers,
            ("q", "a"),
            "Hello",
            "#claude",
            "anthropic",
            "alice",
        )
        .unwrap();
    assert_eq!(reply.content, "Hello from the stub");
    assert_eq!(reply.sender, "anthropic-assistant");
    assert_eq!(reply.kind, "llm_response");
    assert_eq!(reply.metadata.as_ref().unwrap()["tokens_used"], 7);
    let msgs = c.messages("#claude", 10);
    assert_eq!(
        msgs.iter().map(|m| m.kind.as_str()).collect::<Vec<_>>(),
        ["user_message", "llm_response"]
    );
    let body = host.sent[0].body.as_ref().unwrap();
    let prompt = body["messages"][0]["content"].as_str().unwrap();
    assert!(prompt.contains("alice: Hello") && prompt.contains("chat room: #claude"));
    assert_eq!(body["max_tokens"], 1000);
}

#[test]
fn an_llm_failure_is_published_as_the_assistants_apology_and_returned() {
    let (s, mut c) = chat();
    let specs = sig_llm::spec::builtin();
    let config = ClientConfig::default();
    let client = Client::new(&specs, &config);
    let mut host = Recorder::default();
    host.replies.push_back((
        529,
        json!({"type": "error", "error": {"type": "overloaded_error", "message": "busy"}}),
    ));
    let e = c
        .dm_with_llm(
            &s,
            &client,
            &mut host,
            &mut Breakers::default(),
            ("q", "a"),
            "Hi",
            "bob",
            "anthropic",
        )
        .unwrap_err();
    assert_eq!(e.code, "service_unavailable");
    let ch = dm_channel("bob", "anthropic-assistant");
    let msgs = c.messages(&ch, 10);
    assert_eq!(msgs[0].kind, "direct_message");
    assert_eq!(msgs[0].recipient.as_deref(), Some("anthropic-assistant"));
    assert_eq!(msgs[1].kind, "direct_message_error");
    assert!(msgs[1]
        .content
        .starts_with("Sorry, I encountered an error: service_unavailable"));
    // a successful direct answer
    host.replies.push_back(anthropic_reply("hello bob"));
    let ok = c
        .dm_with_llm(
            &s,
            &client,
            &mut host,
            &mut Breakers::default(),
            ("q2", "a2"),
            "Hi",
            "bob",
            "anthropic",
        )
        .unwrap();
    assert_eq!(ok.kind, "direct_message_llm_response");
    assert_eq!(c.dm_conversations("bob")[0]["message_count"], 4);
}

// --- agents.* operations ----------------------------------------------------------------------

#[test]
fn ops_plan_and_run_a_coordination_in_one_request() {
    let ev = |v: Value| sig_agents::ops::eval(&v).unwrap();
    let pool = json!([{"id": "ann", "template": "analyst"}, {"id": "rex", "template": "researcher"},
                      {"id": "off", "template": "engineer", "status": "offline"}]);
    let a = ev(
        json!({"op": "agents.assign", "pool": pool, "task": {"type": "analysis", "description": "sales data"}}),
    );
    // the researcher matches none of an analysis's capabilities: 0.15 + 0.1 is below 0.3
    assert_eq!(a["agents"], json!(["ann"]));
    let r = ev(
        json!({"op": "agents.run", "pool": pool, "id": "c1", "now": 100,
        "task": {"description": "x", "subtasks": ["one", "two"], "agents": ["ann", "rex"]},
        "options": {"strategy": "pipeline"},
        "events": [{"op": "claim", "item": "stage_0", "agent": "ann"},
                   {"op": "complete", "item": "stage_0", "agent": "ann", "result": 1},
                   {"op": "claim", "item": "stage_1", "agent": "ann"},
                   {"op": "claim", "item": "stage_1", "agent": "rex"},
                   {"op": "complete", "item": "stage_1", "agent": "rex"}]}),
    );
    assert_eq!(r["steps"][3]["ok"], true);
    assert_eq!(r["steps"][2]["ok"], false);
    assert_eq!(r["final"]["status"], "completed");
    assert_eq!(r["metrics"]["coordinations_completed"], 1);
    let bad = ev(json!({"op": "agents.run", "pool": [], "task": {"description": "x"}}));
    assert_eq!(bad["ok"], false);
    assert!(sig_agents::ops::eval(&json!({"op": "agents.nope"})).is_err());
    assert!(sig_agents::ops::eval(&json!({"op": "agents.assign"})).is_err());
}
