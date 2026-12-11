//! The host's OSINT commands over providers as data and a transport that never leaves the
//! process. The coordinator cases port `test/sig/osint/coordinator_test.exs` (its stub
//! modules become provider definitions whose hosts the transport answers), the report cases
//! `test/sig/osint/unified_search_test.exs`, the health cases
//! `test/sig/osint/provider_registry_test.exs`.

use super::*;
use std::sync::Mutex as StdMutex;

fn share() -> std::path::PathBuf {
    concat!(env!("CARGO_MANIFEST_DIR"), "/../../share").into()
}

fn a(v: &[&str]) -> Vec<String> {
    v.iter().map(|x| x.to_string()).collect()
}

const FIELDS: [&str; 8] = [
    "id",
    "ico",
    "name",
    "type",
    "document_type",
    "source",
    "target",
    "relationships",
];

/// A provider whose search asks `https://<id>.test/search` and whose entity lookup asks
/// `https://<id>.test/entity/<id>`; both read `items`.
fn provider(id: &str, primary: bool, priority: i64, types: &[&str], extra: Value) -> Value {
    let fields: serde_json::Map<String, Value> =
        FIELDS.iter().map(|f| (f.to_string(), json!(f))).collect();
    let op = |path: &str| {
        json!({"timeout_ms": 10_000,
               "errors": [{"status": 503, "error": "service_unavailable"}],
               "routes": [{"id": "all",
                           "request": {"url": format!("https://{id}.test/{path}")},
                           "response": {"items": "items", "fields": fields}}]})
    };
    let mut v = json!({"id": id, "name": id, "country": "CZ", "live": true,
        "primary": primary, "priority": priority, "data_types": types,
        "search": op("search?q={$query}"), "entity": op("entity/{$query}")});
    if let (Value::Object(m), Value::Object(x)) = (&mut v, extra) {
        m.extend(x);
    }
    v
}

fn registry() -> Registry {
    let e = &["entity"];
    Registry::from_values(vec![
        provider("registry", true, 10, e, json!({})),
        provider("mirror", false, 5, e, json!({})),
        provider("documents", false, 3, &["document"], json!({})),
        provider("relationships", false, 2, &["relationship"], json!({})),
        provider("failing", false, 1, e, json!({})),
        provider("empty", true, 1, e, json!({})),
        provider("delayed", false, 1, e, json!({})),
        provider("slow", false, 1, e, json!({})),
        provider("raising", false, 1, e, json!({})),
        provider("many", false, 1, e, json!({})),
        provider(
            "czech",
            false,
            1,
            &["entity", "document", "relationship"],
            json!({"region": "czech_republic", "category": "business",
                   "features": ["ico_search", "email_search"]}),
        ),
        provider(
            "czech_stub",
            false,
            1,
            e,
            json!({"region": "czech_republic", "live": false}),
        ),
    ])
    .unwrap()
}

fn items(v: Value) -> (u16, String) {
    (200, json!({"items": v}).to_string())
}

/// What each test host answers, and the searches it saw (`provider:query`), in order.
fn transport(log: Arc<StdMutex<Vec<String>>>) -> Transport {
    Arc::new(move |req: &HttpRequest| {
        let host = net_host(&req.url);
        let path = req.url.split(".test/").nth(1).unwrap_or("").to_string();
        let query = path.split("q=").nth(1).unwrap_or("").to_string();
        log.lock().unwrap().push(format!("{host}:{path}"));
        match (host.as_str(), path.starts_with("entity/")) {
            ("czech", true) if path == "entity/27074358" => {
                let rels: Vec<Value> = (1..=6)
                    .map(|n| {
                        let kind = ["ownership", "management", "other"][n % 3];
                        json!({"id": format!("rel_{n}"), "from_entity": "27074358",
                               "to_entity": format!("person_{n}"),
                               "relationship_type": kind, "strength": 0.5})
                    })
                    .collect();
                items(json!([{"ico": "27074358", "relationships": rels}]))
            }
            (_, true) => items(json!([])),
            ("registry", _) => items(json!([
                {"id": "1", "name": "Example Company", "ico": "12345678"},
                {"id": "2", "name": "Second Company", "ico": "87654321"},
                {"id": "1", "name": "Example Company", "ico": "12345678"}])),
            ("mirror", _) => items(json!([{"id": "1", "name": "Example Company"}, {"id": "3"}])),
            ("documents", _) => {
                items(json!([{"id": "d1", "type": "document", "document_type": "annual_report"}]))
            }
            ("relationships", _) => {
                items(json!([{"source": "1", "target": "2", "type": "ownership"}]))
            }
            ("failing", _) => (503, "busy".into()),
            ("empty", _) => items(json!([])),
            ("delayed", _) => {
                std::thread::sleep(Duration::from_millis(100));
                items(json!([{"id": "delayed"}]))
            }
            ("slow", _) => {
                std::thread::sleep(Duration::from_millis(1_500));
                items(json!([{"id": "slow"}]))
            }
            ("raising", _) => panic!("provider exploded"),
            ("many", _) => items(json!((1..=20)
                .map(|n| json!({"id": format!("many_{n}")}))
                .collect::<Vec<_>>())),
            ("czech", _) if query == "many" => items(json!((1..=11)
                .map(
                    |n| json!({"id": format!("company_{n}"), "name": format!("Company {n}"),
                                "type": "company"})
                )
                .collect::<Vec<_>>())),
            ("czech", _) => items(json!([
                {"ico": "27074358", "name": "Example a.s.", "type": "company"},
                {"ico": "27074358", "name": "Example a.s.", "type": "company"},
                {"id": "person_1", "name": "Jan Novák", "type": "person"}])),
            _ => (0, "unknown host".into()),
        }
    })
}

fn net_host(url: &str) -> String {
    sig_osint::http::domain(url)
        .trim_end_matches(".test")
        .to_string()
}

struct T {
    reg: Registry,
    ctx: Arc<Ctx>,
    log: Arc<StdMutex<Vec<String>>>,
}

fn host_for_tests() -> T {
    let reg = registry();
    let log = Arc::new(StdMutex::new(vec![]));
    let ctx = Ctx::new(&reg, transport(log.clone()), Arc::new(|_: &str| None));
    T { reg, ctx, log }
}

impl T {
    fn search(&self, ids: &[&str], opts: Options) -> Value {
        let named: Vec<String> = ids.iter().map(|s| s.to_string()).collect();
        let ps = coordinator::select(&self.reg, Some(&named), &opts.search_type);
        let max = opts.max_results_per_provider.map(|m| m as u64);
        search_with(&self.ctx, "Example Company", ps, opts, max)
    }
}

fn strategy(s: &str) -> Options {
    Options {
        strategy: s.into(),
        ..Options::default()
    }
}

fn keys(v: &Value) -> Vec<String> {
    v.as_object().unwrap().keys().cloned().collect()
}

#[test]
fn searches_every_named_provider_and_combines_results() {
    let t = host_for_tests();
    let out = t.search(&["registry", "mirror"], strategy("all"));
    assert_eq!(out["query"], "Example Company");
    assert_eq!(keys(&out["providers"]), ["mirror", "registry"]);
    for p in ["mirror", "registry"] {
        let r = &out["providers"][p];
        assert_eq!(r["status"], "ok");
        assert_eq!(r["count"], r["results"].as_array().unwrap().len());
    }
    assert_eq!(out["metadata"]["strategy"], "all");
    let ids: Vec<&str> = out["results"]
        .as_array()
        .unwrap()
        .iter()
        .map(|r| r["id"].as_str().unwrap())
        .collect();
    assert_eq!(ids, ["1", "3", "2"], "deduplicated, providers in order");
    assert!(out["metadata"]["timestamp"].as_i64().unwrap() > 0);
    let raw = t.search(
        &["registry", "mirror"],
        Options {
            deduplicate: false,
            ..strategy("all")
        },
    );
    assert_eq!(raw["results"].as_array().unwrap().len(), 5);
    assert_eq!(raw["metadata"]["deduplicated"], false);
}

#[test]
fn an_unknown_strategy_searches_all_and_unknown_providers_are_skipped() {
    let t = host_for_tests();
    let out = t.search(&["registry", "mirror", "nonexistent"], strategy("unknown"));
    assert_eq!(keys(&out["providers"]), ["mirror", "registry"]);
    assert_eq!(out["metadata"]["strategy"], "unknown");
}

#[test]
fn any_returns_at_the_first_provider_with_results() {
    let t = host_for_tests();
    let start = Instant::now();
    let out = t.search(
        &["registry", "slow"],
        Options {
            timeout_ms: 5_000,
            ..strategy("any")
        },
    );
    assert_eq!(out["providers"]["registry"]["status"], "ok");
    assert_eq!(out["providers"]["slow"]["status"], "timeout");
    assert!(start.elapsed() < Duration::from_millis(1_400));

    let out = t.search(&["empty", "failing", "delayed"], strategy("any"));
    assert_eq!(out["providers"]["empty"]["status"], "ok");
    assert_eq!(out["providers"]["failing"]["status"], "error");
    assert_eq!(out["providers"]["delayed"]["count"], 1);
}

#[test]
fn any_reports_a_provider_that_outlives_the_timeout() {
    let t = host_for_tests();
    let mut opts = Options {
        timeout_ms: 100,
        ..strategy("any")
    };
    opts.provider_timeouts.insert("slow".into(), 5_000);
    let out = t.search(&["slow"], opts);
    assert_eq!(out["providers"]["slow"]["status"], "timeout");
    assert_eq!(out["providers"]["slow"]["error"], "Search timed out");
}

#[test]
fn primary_first_returns_primary_results_or_falls_back() {
    let t = host_for_tests();
    let out = t.search(&["registry", "mirror"], strategy("primary_first"));
    assert_eq!(out["metadata"]["strategy"], "primary_first");
    assert_eq!(keys(&out["providers"]), ["registry"]);
    let out = t.search(&["empty", "mirror"], strategy("primary_first"));
    assert_eq!(keys(&out["providers"]), ["empty", "mirror"]);
}

#[test]
fn prioritized_searches_one_by_one_in_priority_order() {
    let t = host_for_tests();
    let out = t.search(&["mirror", "registry"], strategy("prioritized"));
    assert_eq!(out["metadata"]["strategy"], "prioritized");
    let seen: Vec<String> = t.log.lock().unwrap().clone();
    assert_eq!(
        seen,
        [
            "registry:search?q=Example%20Company",
            "mirror:search?q=Example%20Company"
        ]
    );
}

#[test]
fn respects_the_global_and_per_provider_timeouts() {
    let t = host_for_tests();
    let start = Instant::now();
    let out = t.search(
        &["slow"],
        Options {
            timeout_ms: 100,
            ..strategy("all")
        },
    );
    assert!(start.elapsed() < Duration::from_millis(1_000));
    assert_eq!(out["providers"]["slow"]["status"], "timeout");

    let mut opts = strategy("all");
    opts.provider_timeouts.insert("slow".into(), 50);
    let out = t.search(&["slow", "mirror"], opts);
    assert_eq!(out["providers"]["slow"]["status"], "timeout");
    assert_eq!(
        out["providers"]["slow"]["error"],
        "Provider search timed out after 50ms"
    );
    assert_eq!(out["providers"]["slow"]["execution_time_ms"], 50);
    assert_eq!(out["providers"]["mirror"]["status"], "ok");
}

#[test]
fn caps_every_provider_and_keeps_everything_without_a_cap() {
    let t = host_for_tests();
    let out = t.search(
        &["many", "registry"],
        Options {
            max_results_per_provider: Some(2),
            ..strategy("all")
        },
    );
    assert_eq!(out["providers"]["many"]["count"], 2);
    assert_eq!(
        out["providers"]["many"]["results"]
            .as_array()
            .unwrap()
            .len(),
        2
    );
    let out = t.search(
        &["many"],
        Options {
            max_results_per_provider: None,
            ..strategy("all")
        },
    );
    assert_eq!(out["providers"]["many"]["count"], 20);
}

#[test]
fn search_types_choose_the_providers() {
    let t = host_for_tests();
    let typed = ["registry", "documents", "relationships"];
    let of = |st: &str| {
        t.search(
            &typed,
            Options {
                search_type: st.into(),
                ..strategy("all")
            },
        )
    };
    let e = of("entity");
    assert_eq!(e["metadata"]["search_type"], "entity");
    assert_eq!(keys(&e["providers"]), ["registry"]);
    let d = of("document");
    assert_eq!(d["results"][0]["document_type"], "annual_report");
    assert_eq!(d["results"].as_array().unwrap().len(), 1);
    let r = of("relationship");
    assert_eq!(r["results"][0]["type"], "ownership");
    assert_eq!(keys(&of("all")["providers"]).len(), 3);
}

#[test]
fn metadata_full_or_basic() {
    let t = host_for_tests();
    let out = t.search(&["registry", "failing"], strategy("all"));
    let m = &out["metadata"];
    assert_eq!(m["total_results"], 3);
    assert_eq!(m["provider_count"], 2);
    assert_eq!(m["providers_contacted"], 2);
    assert_eq!(m["providers_successful"], 1);
    assert_eq!(m["providers_failed"], 1);
    assert!(m["total_execution_time_ms"].is_u64());
    assert_eq!(out["providers"]["failing"]["error"], "service_unavailable");
    let basic = t.search(
        &["registry", "mirror"],
        Options {
            include_metadata: false,
            ..strategy("all")
        },
    );
    assert_eq!(
        keys(&basic["metadata"]),
        ["execution_time_ms", "timestamp", "total_results"]
    );
}

#[test]
fn every_strategy_reports_a_crashed_provider_and_keeps_the_caller() {
    let t = host_for_tests();
    for s in ["all", "any", "primary_first", "prioritized"] {
        let out = t.search(&["raising", "failing"], strategy(s));
        let r = &out["providers"]["raising"];
        assert_eq!(r["status"], "error", "{s}");
        assert_eq!(r["count"], 0);
        assert_eq!(r["error"], "Provider crashed: provider exploded");
        assert_eq!(out["results"], json!([]));
    }
    // the providers that answer are kept next to a crashed one
    let out = t.search(&["raising", "registry"], strategy("all"));
    assert_eq!(out["providers"]["registry"]["status"], "ok");
    assert_eq!(out["metadata"]["providers_successful"], 1);
    assert_eq!(out["metadata"]["providers_failed"], 1);
}

#[test]
fn bulk_keeps_the_queries_order() {
    let qs = a(&["Example Company", "12345678", "third"]);
    for (batch, conc) in [(10, 5), (1, 1), (2, 1)] {
        let out = bulk(&qs, batch, conc, |q| json!({"query": q}));
        let got: Vec<&str> = out.iter().map(|v| v["query"].as_str().unwrap()).collect();
        assert_eq!(got, ["Example Company", "12345678", "third"]);
    }
    assert!(bulk(&[], 10, 5, |q| json!(q)).is_empty());
}

#[test]
fn a_report_with_relationships_from_the_finding_provider() {
    let t = host_for_tests();
    let o = ReportOptions::investigate();
    let r = report(&t.ctx, &t.reg, &json!("27074358"), &o).unwrap();
    assert_eq!(
        r["query"],
        json!({"type": "ico", "value": "27074358", "region": "CZ"})
    );
    assert_eq!(
        r["metadata"]["providers_queried"], 1,
        "the stub is left out"
    );
    let company = &r["entities"][0];
    assert_eq!(company["relationships"].as_array().unwrap().len(), 6);
    assert_eq!(company["documents"], json!([]));
    assert_eq!(r["entities"].as_array().unwrap().len(), 2);
    assert_eq!(r["metadata"]["total_relationships"], 6);
    assert_eq!(r["visualization_data"]["nodes"][0]["size"], 22);
    let lookups: Vec<String> = t
        .log
        .lock()
        .unwrap()
        .iter()
        .filter(|l| l.contains("entity/"))
        .cloned()
        .collect();
    assert_eq!(lookups, ["czech:entity/27074358", "czech:entity/person_1"]);
    assert!(report(&t.ctx, &t.reg, &json!({"color": "blue"}), &o).is_err());
    let s = report(
        &t.ctx,
        &t.reg,
        &json!({"name": "Example", "ico": "27074358"}),
        &ReportOptions::default(),
    )
    .unwrap();
    assert_eq!(s["query"]["type"], "structured");
}

#[test]
fn health_probes_live_providers_and_knows_stubs() {
    let t = host_for_tests();
    let out = health(
        &t.ctx,
        &t.reg,
        a(&["registry", "failing", "raising", "czech_stub"]),
    );
    assert_eq!(out["providers"]["registry"]["status"], "healthy");
    assert_eq!(out["providers"]["failing"]["status"], "degraded");
    assert_eq!(out["providers"]["raising"]["status"], "unhealthy");
    assert_eq!(out["providers"]["czech_stub"]["status"], "stub");
    assert_eq!(out["summary"]["healthy"], 1);
    let seen = t.log.lock().unwrap().clone();
    assert!(seen.contains(&"registry:search?q=test".to_string()));
    assert!(!seen.iter().any(|l| l.starts_with("czech_stub")));
    let r = t.ctx.registry.lock().unwrap();
    assert_eq!(
        r.statistics()["total_searches"],
        0,
        "probes are not searches"
    );
    assert_eq!(r.health_status()["registry"]["status"], "healthy");
}

#[test]
fn the_command_line_over_the_test_host() {
    let tmp = tempfile::tempdir().unwrap();
    let share = tmp.path().join("share");
    let dir = share.join("osint/providers");
    std::fs::create_dir_all(&dir).unwrap();
    for (id, p) in registry().providers {
        std::fs::write(
            dir.join(format!("{id}.yaml")),
            serde_yaml::to_string(&p).unwrap(),
        )
        .unwrap();
    }
    let make = |reg: &Registry| {
        let log = Arc::new(StdMutex::new(vec![]));
        Ctx::new(reg, transport(log), Arc::new(|_: &str| None))
    };
    let run = |v: &[&str]| main_with(&share, &a(v), make);
    let out = run(&[
        "search",
        "x",
        "--provider",
        "registry",
        "--provider",
        "slow",
        "--provider-timeout",
        "slow=20",
        "--strategy",
        "any",
        "--type",
        "entity",
        "--max",
        "1",
        "--timeout",
        "3000",
        "--events",
    ])
    .unwrap();
    assert_eq!(out["providers"]["registry"]["count"], 1);
    let kinds: Vec<&str> = out["activities"]
        .as_array()
        .unwrap()
        .iter()
        .map(|a| a["type"].as_str().unwrap())
        .collect();
    assert!(kinds.contains(&"search_started") && kinds.contains(&"search_completed"));
    let b = run(&[
        "bulk",
        "a",
        "b",
        "--provider",
        "mirror",
        "--batch-size",
        "1",
    ])
    .unwrap();
    assert_eq!(b["count"], 2);
    assert_eq!(b["results"][1]["query"], "b");
    let r = run(&["report", "27074358", "--relationships", "--events"]).unwrap();
    assert_eq!(r["metadata"]["total_relationships"], 6);
    assert!(r["activities"]
        .as_array()
        .unwrap()
        .iter()
        .any(|a| a["type"] == "entity_lookup_completed"));
    let q = run(&["report", "many", "--quick"]).unwrap();
    assert_eq!(q["count"], 10);
    let j = run(&[
        "report",
        r#"{"name": "Example"}"#,
        "--investigate",
        "--max",
        "5",
    ])
    .unwrap();
    assert_eq!(j["metadata"]["search_options"]["max_results"], 5);
    let e = run(&["entity", "27074358", "--provider", "czech"]).unwrap();
    assert_eq!(e["ico"], "27074358");
    let rel = run(&["relationships", "1", "--provider", "registry"]).unwrap();
    assert_eq!(rel["count"], 0);
    assert!(run(&["entity", "1", "--provider", "failing"]).is_err());
    let h = run(&["health", "--provider", "mirror", "--events"]).unwrap();
    assert_eq!(h["providers"]["mirror"]["status"], "healthy");
    assert_eq!(h["activities"][0]["type"], "health_check");
    assert!(run(&["health", "--provider", "nope"]).is_err());
    let s = run(&["stats"]).unwrap();
    assert_eq!(s["providers_by_region"]["czech_republic"], 2);
    let listed = run(&[
        "providers",
        "--region",
        "czech_republic",
        "--category",
        "business",
    ])
    .unwrap();
    assert_eq!(listed["count"], 1);
    for bad in [
        &["search", "x", "--strategy", "nope"][..],
        &["search", "x", "--type", "nope"],
        &["search", "x", "--provider-timeout", "slow"],
        &["search", "x", "--provider", "nope"],
        &["search", "x", "--max", "many"],
        &["report"],
        &["nope"],
    ] {
        assert!(run(bad).is_err(), "{bad:?}");
    }
}

#[test]
fn the_share_registry_loads_and_matches_the_embedded_one() {
    let reg = load(&share().join("osint/providers")).unwrap();
    let embedded = Registry::embedded();
    assert_eq!(
        reg.providers.keys().collect::<Vec<_>>(),
        embedded.providers.keys().collect::<Vec<_>>()
    );
    assert!(reg.live().count() >= 1);
    assert_eq!(
        reg.get("cuzk").unwrap().search.as_ref().unwrap().retries,
        3,
        "the providers that used HTTPClient's defaults retry"
    );
}

#[test]
fn the_real_command_line_without_the_network() {
    let s = share();
    let listed = main(&s, &a(&["providers", "--live", "--country", "CZ"])).unwrap();
    assert!(listed["providers"]
        .as_array()
        .unwrap()
        .iter()
        .all(|p| p["live"] == true));
    let n = main(&s, &a(&["normalize", "00177041"])).unwrap();
    assert_eq!(n["ico_checksum"], true);
    assert!(main(&s, &a(&["search"])).is_err());
    assert!(main(&s, &a(&["entity", "00177041"])).is_err());
    assert!(main(&s, &a(&["entity", "x", "--provider", "nope"])).is_err());
    let stats = main(&s, &a(&["stats"])).unwrap();
    assert!(stats["total_providers"].as_u64().unwrap() > 400);
    // a stub answers without a request
    let stub = main(&s, &a(&["health", "--provider", "academy_sciences"])).unwrap();
    assert_eq!(stub["providers"]["academy_sciences"]["status"], "stub");
}
