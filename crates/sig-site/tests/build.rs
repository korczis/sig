//! A whole `sig_site::build` on a copy of this repository's inputs, with stand-ins for the
//! toolchain (`sig_site::fixture`): every page and data file, the link check, the derived
//! numbers against their sources, the port ledger against its JSON, and the failures.

use regex::Regex;
use serde_json::{json, Value};
use sig_site::{facts, fixture, fsutil, link_check};
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

const BASE: &str = "/sig/";

struct Built {
    _tmp: tempfile::TempDir,
    root: PathBuf,
    out: PathBuf,
    docs: PathBuf,
    summary: sig_site::Summary,
}

/// A ledger with two waves, three areas and their modules, in the shape of
/// `sig.port.ledger/v1`.
/// The commit a frozen record counted (`retired.elixir_commit`).
const ELIXIR: &str = "fedcba9876543210fedcba9876543210fedcba98";

/// The repository's port record.
fn record() -> Value {
    let text = std::fs::read_to_string(fixture::repo().join("share/port/ledger.json")).unwrap();
    serde_json::from_str(&text).unwrap()
}

fn ledger() -> Value {
    let counts = |modules: u64, lines: u64, done: f64, ported: f64, dropped: f64| {
        json!({"modules": modules, "files": modules, "lines": lines, "done_percent": done,
               "ported_percent": ported, "dropped_percent": dropped,
               "todo": {"modules": 0, "lines": 0}, "in_progress": {"modules": 0, "lines": 0},
               "ported": {"modules": 0, "lines": 0}, "dropped": {"modules": 0, "lines": 0},
               "unmapped": {"modules": 0, "lines": 0},
               "unreachable": {"modules": 1, "lines": 7}})
    };
    json!({
        "schema": "sig.port.ledger/v1",
        "totals": counts(3, 300, 66.7, 33.3, 33.3),
        "waves": [
            {"wave": 1, "title": "Core", "goal": "g1", "areas": ["alpha", "beta"],
             "counts": counts(2, 200, 50.0, 50.0, 0.0)},
            {"wave": 2, "title": "Rest", "goal": "g2", "areas": ["gamma"],
             "counts": counts(1, 100, 100.0, 0.0, 100.0)}
        ],
        "areas": [
            {"id": "alpha", "title": "Alpha", "wave": 1, "status": "ported", "reason": "r",
             "target_label": "crate sig-alpha", "counts": counts(1, 100, 100.0, 100.0, 0.0)},
            {"id": "beta", "title": "Beta", "wave": 1, "status": "todo", "reason": "r",
             "target_label": "crate sig-beta", "counts": counts(1, 100, 0.0, 0.0, 0.0)},
            {"id": "gamma", "title": "Gamma", "wave": 2, "status": "dropped", "reason": "r",
             "target_label": "drop", "counts": counts(1, 100, 100.0, 0.0, 100.0)}
        ],
        "modules": [
            {"module": "A.One", "file": "lib/a.ex", "line": 1, "lines": 100, "area": "alpha",
             "status": "ported", "reachable": true, "evidence": "crates/sig-alpha/src/lib.rs"},
            {"module": "B.Two", "file": "lib/b.ex", "line": 1, "lines": 100, "area": "beta",
             "status": "todo", "reachable": false},
            {"module": "C.Three", "file": "lib/c.ex", "line": 1, "lines": 100, "area": "gamma",
             "status": "dropped", "reachable": true}
        ],
        "check": {"ok": true, "failures": [], "warnings": ["a warning"]},
        "retired": {"elixir_commit": ELIXIR, "decision": "d.md"},
        // the former routes of the repository's record: the 404 page and redirects use them
        "routes": record()["routes"]
    })
}

fn built() -> &'static Built {
    static BUILT: OnceLock<Built> = OnceLock::new();
    BUILT.get_or_init(|| {
        let tmp = tempfile::tempdir().unwrap();
        let root = fixture::create(tmp.path()).unwrap();
        let out = tmp.path().join("site");
        let docs = tmp.path().join("rustdoc");
        let mut opts = sig_site::Options::new(&root, ledger());
        opts.out = out.clone();
        opts.base = "sig".into();
        opts.docs = docs.clone();
        opts.revision = Some(fixture::REVISION.into());
        opts.api = fixture::api(&ledger());
        let summary = sig_site::build(&opts).unwrap();
        Built {
            _tmp: tmp,
            root,
            out,
            docs,
            summary,
        }
    })
}

fn read(path: &str) -> String {
    fsutil::read(&built().out.join(path)).unwrap()
}

fn stat(html: &str, label: &str) -> String {
    let re = Regex::new(&format!(r#"data-stat="{label}">([^<]*)</a>"#)).unwrap();
    re.captures(html)
        .unwrap_or_else(|| panic!("no stat {label}"))[1]
        .to_string()
}

#[test]
fn writes_every_page_and_data_file() {
    let b = built();
    for path in [
        "index.html",
        "404.html",
        "providers/index.html",
        "adrs/index.html",
        "api/index.html",
        "api/openapi.json",
        "api/health.json",
        "api/index.json",
        "api/osint/providers.json",
        "api/port.json",
        "wasm/index.html",
        "wasm/sig_core.wasm",
        "wasm/federation.json",
        "blackboard/index.html",
        "port/index.html",
        "docs/api/index.html",
        "docs/api/sig_site/index.html",
        "docs/api/sig/index.html",
        "docs/api/src/sig_core/lib.rs.html",
        "docs/api/static.files/rustdoc.js",
        "assets/site.css",
        "assets/flowbite.min.js",
        "assets/site/site.js",
        "assets/site/sig-core.mjs",
        "assets/site/wasm-demo.js",
        "assets/site/blackboard.js",
        "assets/site/port.js",
        "api/swagger-ui/swagger-ui-bundle.js",
        "osint/index.html",
        "labs/index.html",
        "labs/traits/index.html",
        "quality/index.html",
        "search/index.html",
        "docs/index.html",
        "docs/project/index.html",
        "docs/requirements/index.html",
        "docs/ideas/index.html",
        "docs/garden/index.html",
        "docs/licence/index.html",
        "api/search.json",
        "api/quality.json",
        "assets/site/osint.js",
        "assets/site/labs.js",
        "assets/site/traits.js",
        "assets/site/search.js",
        "assets/site/filter.js",
        "assets/site/licence.js",
        "assets/site/records-board.js",
        "assets/site/not-found.js",
        "assets/site/maximize.js",
        "revision.txt",
        ".nojekyll",
    ] {
        assert!(b.out.join(path).is_file(), "missing {path}");
    }
    assert_eq!(b.summary.base, BASE);
    assert!(b.summary.pages.contains(&"port/index.html".to_string()));
    // the index lists every crate of the workspace and leads to its rustdoc
    let index = read("docs/api/index.html");
    for c in sig_site::rustdoc::crates(&b.root).unwrap() {
        assert!(
            index.contains(&format!(r#"data-crate="{}""#, c.package)),
            "{}",
            c.package
        );
        assert!(index.contains(&format!(r#"href="/sig/docs/api/{}/""#, c.doc)));
    }
}

#[test]
fn every_internal_href_and_src_resolves_under_the_base() {
    let b = built();
    assert_eq!(link_check::run(&b.out, BASE).unwrap(), []);
    let index = read("index.html");
    assert!(!index.contains(r#"href="/assets"#));
    assert!(index.contains(r#"href="/sig/providers/""#));
    assert!(index.contains(r#"href="/sig/port/""#));
}

#[test]
fn revision_txt_is_the_40_hex_commit() {
    assert_eq!(read("revision.txt"), format!("{}\n", fixture::REVISION));
    assert!(read("index.html").contains(&format!("sig site build {}", fixture::REVISION)));
}

#[test]
fn the_api_files_are_written_as_given_and_the_landing_counts_their_operations() {
    let b = built();
    for (path, data) in fixture::api(&ledger()) {
        let text = read(&path);
        assert!(text.ends_with("}\n"), "{path}");
        assert_eq!(
            serde_json::from_str::<Value>(&text).unwrap(),
            data,
            "{path}"
        );
    }
    let spec: Value = serde_json::from_str(&read("api/openapi.json")).unwrap();
    let ops = facts::count_operations(&spec);
    assert_eq!((ops, b.summary.facts.api_operations), (2, 2));
    assert_eq!(b.summary.facts.api_paths, 2);
    assert!(read("api/index.html").contains("openapi.json (2 paths)"));
}

#[test]
fn the_api_must_hold_its_openapi_document_and_stay_under_api() {
    let b = built();
    let tmp = tempfile::tempdir().unwrap();
    let mut opts = sig_site::Options::new(&b.root, Value::Null);
    opts.out = tmp.path().join("x");
    opts.docs = b.docs.clone();
    opts.revision = Some(fixture::REVISION.into());
    assert!(sig_site::build(&opts)
        .unwrap_err()
        .starts_with("no api/openapi.json among the API files"));
    for bad in [
        "api/../index.html",
        "wasm/x.json",
        "api/x.txt",
        "api//x.json",
    ] {
        opts.api = fixture::api(&Value::Null);
        opts.api.insert(bad.into(), json!({}));
        assert_eq!(
            sig_site::build(&opts).unwrap_err(),
            format!("API file {bad:?} is not a .json path under api/")
        );
    }
}

#[test]
fn the_provider_facts_are_the_catalogue_scanned_from_the_sources() {
    let f = &built().summary.facts;
    let catalogue = sig_site::providers::catalogue(&built().root).unwrap();
    let live = catalogue.iter().filter(|p| p.live).count();
    assert_eq!(f.providers, catalogue);
    assert_eq!(
        serde_json::to_value(f.provider_counts).unwrap(),
        json!({"total": catalogue.len(), "live": live, "stub": catalogue.len() - live})
    );
    assert!(live > 0 && live < catalogue.len());
    let ares = catalogue.iter().find(|p| p.id == "ares").unwrap();
    assert!(ares.live);
    assert_eq!(ares.country.as_deref(), Some("CZ"));
    assert_eq!(
        ares.source.as_deref(),
        Some("share/osint/providers/ares.yaml")
    );
    assert!(!built().out.join("api/providers.json").exists());
    assert!(read("providers/index.html").contains("/sig/api/osint/providers.json"));
}

#[test]
fn the_landing_numbers_are_the_derived_values() {
    let b = built();
    let f = &b.summary.facts;
    let html = read("index.html");
    let adrs = sig_site::adrs::discover(&b.root).unwrap();
    for (value, label) in [
        (f.provider_counts.total, "OSINT providers"),
        (f.provider_counts.live, "live providers"),
        (f.provider_counts.stub, "provider stubs"),
        (adrs.len(), "architecture decisions"),
        (f.api_operations, "API operations"),
        (f.rust_tests, "Rust tests declared"),
        (f.crates.len(), "Rust crates"),
    ] {
        assert_eq!(stat(&html, label), value.to_string(), "{label}");
    }
    // the numbers are counted from the copied sources, so they equal the repository's
    let repo = facts::derive_with(&fixture::repo(), Some(fixture::REVISION)).unwrap();
    assert_eq!(f.rust_tests, repo.rust_tests);
    assert_eq!(f.crates, repo.crates);
    assert_eq!(f.provider_counts, repo.provider_counts);
    assert_eq!(
        f.llm_backends,
        ["anthropic", "lm_studio", "ollama", "openai"]
    );
    assert_eq!(f.llm_backends, repo.llm_backends);
    assert!(html.contains(&f.llm_backends.join(", ")));
    assert!(f.provider_counts.live > 0 && f.provider_counts.stub > 0);
}

#[test]
fn the_provider_page_lists_every_provider_with_its_filters() {
    let html = read("providers/index.html");
    let rows = Regex::new(r#"<tr class="[^"]*" data-search="#).unwrap();
    assert_eq!(
        rows.find_iter(&html).count(),
        built().summary.facts.provider_counts.total
    );
    assert!(html.contains(r#"data-status="live""#));
    assert!(html.contains(r#"data-status="stub""#));
    assert!(html.contains(r#"<option value="CZ">CZ</option>"#));
}

#[test]
fn every_adr_has_a_page_and_an_index_entry() {
    let b = built();
    let adrs = sig_site::adrs::discover(&b.root).unwrap();
    let index = read("adrs/index.html");
    let mut collections: Vec<&str> = adrs.iter().map(|a| a.collection.as_str()).collect();
    collections.dedup();
    assert_eq!(collections, ["docs/adrs", ".ai/repo/adrs"]);
    assert!(!adrs.iter().any(|a| a.source == "docs/adrs/adr-0000.md"));
    for adr in &adrs {
        assert!(b.out.join(format!("adrs/{}.html", adr.slug)).is_file());
        assert!(index.contains(&format!("/sig/adrs/{}.html", adr.slug)));
    }
    let ai = read("adrs/ai-0003-sig-moves-to-github-with-a-fresh-history-and-github-pages.html");
    assert!(ai.contains("accepted"));
    assert!(ai.contains("GitHub Pages"));
}

#[test]
fn the_wasm_and_blackboard_pages_name_the_module_they_serve() {
    let wasm = std::fs::read(built().out.join("wasm/sig_core.wasm")).unwrap();
    assert_eq!(wasm, fixture::WASM);
    let sha = sig_site::assets::hex(&<sha2::Sha256 as sha2::Digest>::digest(&wasm));
    for page in ["wasm/index.html", "blackboard/index.html"] {
        let html = read(page);
        assert!(html.contains(&sha), "{page}");
        assert!(html.contains(&format!("{} bytes", wasm.len())), "{page}");
        assert!(html.contains("nothing is uploaded"), "{page}");
    }
    assert!(read("wasm/index.html").contains(r#"id="demo-maximize""#));
    let bb = read("blackboard/index.html");
    for id in [
        "bb",
        "bb-put",
        "bb-search",
        "bb-rows",
        "bb-verify",
        "bb-maximize",
    ] {
        assert!(bb.contains(&format!(r#"id="{id}""#)), "{id}");
    }
    let federation: Value = serde_json::from_str(&read("wasm/federation.json")).unwrap();
    assert!(federation["detectors"]
        .as_array()
        .unwrap()
        .iter()
        .any(|d| d["provider"] == "keychain"));
}

#[test]
fn the_api_page_says_the_site_serves_the_api_and_links_its_files() {
    let html = read("api/index.html");
    assert!(html.contains("A static JSON API, served by this site."));
    assert!(html.contains(&format!(
        "<code class=\"font-mono\">{}</code>",
        &fixture::REVISION[..12]
    )));
    assert!(html.contains(r#"data-spec-url="/sig/api/openapi.json""#));
    for file in ["index.json", "health.json", "osint/providers.json"] {
        assert!(
            html.contains(&format!(r#"href="/sig/api/{file}""#)),
            "{file}"
        );
    }
    assert!(
        !html.contains("Phoenix app."),
        "the page no longer says the API is unserved"
    );
}

#[test]
fn the_port_page_and_the_landing_show_the_ledger_numbers() {
    let l = ledger();
    let published: Value = serde_json::from_str(&read("api/port.json")).unwrap();
    assert_eq!(published, l);
    let landing = read("index.html");
    let page = read("port/index.html");
    let t = &l["totals"];
    for key in [
        "done_percent",
        "ported_percent",
        "dropped_percent",
        "lines",
        "modules",
    ] {
        let want = t[key].to_string();
        assert!(
            landing.contains(&format!(r#"data-port-stat="{key}">{want}<"#)),
            "landing {key} {want}"
        );
        if key != "done_percent" {
            assert!(
                page.contains(&format!(r#"data-port-total="{key}">{want}<"#)),
                "page {key}"
            );
        }
    }
    assert!(page.contains(&format!(
        r#"id="port-done" data-port-total="done_percent">{}<"#,
        t["done_percent"]
    )));
    for w in l["waves"].as_array().unwrap() {
        let tag = format!(
            r#"data-wave-done="{}">{}<"#,
            w["wave"], w["counts"]["done_percent"]
        );
        assert!(landing.contains(&tag) && page.contains(&tag), "{tag}");
    }
    for a in l["areas"].as_array().unwrap() {
        let id = a["id"].as_str().unwrap();
        let row = Regex::new(&format!(
            r#"(?s)<tr [^>]*data-area="{id}" data-status="{}" data-wave="{}".*?data-area-modules>{}<.*?data-area-lines>{}<.*?data-area-done>{}<"#,
            a["status"].as_str().unwrap(),
            a["wave"],
            a["counts"]["modules"],
            a["counts"]["lines"],
            a["counts"]["done_percent"]
        ))
        .unwrap();
        assert!(row.is_match(&page), "area {id}");
        assert!(page.contains(&format!(r#"data-modules-of="{id}""#)));
    }
    assert!(page.contains(r#"data-module="A.One""#));
    // a module of the frozen record links to its file at the commit the record counted, its
    // evidence at the built commit
    assert!(page.contains(&format!(
        "https://github.com/korczis/sig/blob/{ELIXIR}/lib/a.ex#L1"
    )));
    assert!(page.contains(&format!(
        "https://github.com/korczis/sig/blob/{}/crates/sig-alpha/src/lib.rs",
        fixture::REVISION
    )));
    assert!(page.contains(r#"id="port-retired""#));
    assert!(page.contains(&format!("/tree/{ELIXIR}/lib")));
    assert!(landing.contains("then retired"));
    assert!(page.contains("a warning"));
    assert!(!page.contains(r#"id="port-failures""#));
}

#[test]
fn the_views_render_from_the_repository_data() {
    let b = built();
    let f = &b.summary.facts;
    // osint: the catalogue's totals and its filters
    let osint = read("osint/index.html");
    assert!(osint.contains(&format!(
        "{} of {} providers",
        f.provider_counts.live, f.provider_counts.total
    )));
    assert!(osint.contains(r#"<option value="business_registry">business_registry</option>"#));
    // labs: every scenario of share/labs/labs.yaml, with a detail and a start form each
    let labs = read("labs/index.html");
    let cats = sig_site::views::labs::read(&b.root).unwrap();
    let n: usize = cats.iter().map(|c| c.scenarios.len()).sum();
    assert_eq!(labs.matches("data-detail=").count(), n);
    assert_eq!(labs.matches("data-lab-form=").count(), n);
    assert!(labs.contains(
        r#"data-agent="crisis_negotiator" data-capabilities="crisis_communication,de_escalation"#
    ));
    assert!(read("labs/traits/index.html").contains("assets/site/traits.js"));
    // quality: no report in this fixture, said so; the tests declared per place
    let quality = read("quality/index.html");
    assert!(quality.contains(r#"id="quality-no-report""#));
    assert!(quality.contains(r#"data-tests="crates/sig-site" data-kind="Rust""#));
    let q: Value = serde_json::from_str(&read("api/quality.json")).unwrap();
    assert_eq!(q["schema"], "sig.quality/v1");
    assert_eq!(q["coverage"], Value::Null);
    assert_eq!(q["tests"]["rust"], f.rust_tests);
    // search: every page, provider and licence section is a document
    let idx: Value = serde_json::from_str(&read("api/search.json")).unwrap();
    let ids: Vec<&str> = idx["documents"]
        .as_array()
        .unwrap()
        .iter()
        .map(|d| d["id"].as_str().unwrap())
        .collect();
    for id in [
        "page:osint/",
        "page:labs/",
        "page:quality/",
        "page:docs/licence/",
        "provider:ares",
    ] {
        assert!(ids.contains(&id), "no search document {id}");
    }
    assert_eq!(idx["revision"], fixture::REVISION);
    // docs: each collection on the hub, each record with a page
    let hub = read("docs/index.html");
    for c in sig_site::views::docs::discover(&b.root).unwrap() {
        assert!(
            hub.contains(&format!(r#"data-collection="{}""#, c.id)),
            "{}",
            c.id
        );
        for r in &c.records {
            let file = match r.href.strip_suffix('/') {
                Some(dir) => format!("{dir}/index.html"),
                None => r.href.clone(),
            };
            assert!(b.out.join(&file).is_file(), "{file}");
        }
    }
}

#[test]
fn the_quality_page_shows_the_coverage_report_of_the_build() {
    let tmp = tempfile::tempdir().unwrap();
    let root = fixture::create(tmp.path()).unwrap();
    fsutil::write(
        &root.join(sig_site::views::quality::REPORT),
        r#"<coverage><classes><class filename="/w/sig/crates/sig-a/src/a.rs"><lines>
<line number="1" hits="3"/><line number="2" hits="0"/></lines></class></classes></coverage>"#,
    )
    .unwrap();
    let mut opts = sig_site::Options::new(&root, ledger());
    opts.out = tmp.path().join("site");
    opts.docs = built().docs.clone();
    opts.revision = Some(fixture::REVISION.into());
    opts.api = fixture::api(&ledger());
    sig_site::build(&opts).unwrap();
    let html = fsutil::read(&tmp.path().join("site/quality/index.html")).unwrap();
    assert!(html.contains(r#"data-quality="percent">50.0%"#));
    assert!(html.contains(r#"data-file="crates/sig-a/src/a.rs""#));
    assert!(html.contains(r#"data-band="poor""#));
    assert!(html.contains(r#"data-group="crates/sig-a""#));
    let landing = fsutil::read(&tmp.path().join("site/index.html")).unwrap();
    assert!(landing.contains("50% of the Rust lines covered"));
    let q: Value =
        serde_json::from_str(&fsutil::read(&tmp.path().join("site/api/quality.json")).unwrap())
            .unwrap();
    assert_eq!(q["coverage"]["files"][0]["missing"], json!([2]));
}

#[test]
fn a_broken_link_inside_the_rustdoc_output_fails_the_build() {
    let b = built();
    let tmp = tempfile::tempdir().unwrap();
    let docs = tmp.path().join("rustdoc-broken");
    fsutil::copy_tree(&b.docs, &docs).unwrap();
    fsutil::write(
        &docs.join("sig_core/Sig.html"),
        r#"<a href="../root/MISSING.md">x</a>"#,
    )
    .unwrap();
    let mut opts = sig_site::Options::new(&b.root, Value::Null);
    opts.out = tmp.path().join("broken-site");
    opts.docs = docs;
    opts.revision = Some(fixture::REVISION.into());
    opts.api = fixture::api(&Value::Null);
    let e = sig_site::build(&opts).unwrap_err();
    assert_eq!(
        e,
        "1 broken internal link(s):\n  docs/api/sig_core/Sig.html: ../root/MISSING.md"
    );
    // without a ledger the landing has no port section and the port page says nothing false
    let landing = fsutil::read(&tmp.path().join("broken-site/index.html")).unwrap();
    assert!(!landing.contains("port-to-rust"));
    let _ = &b.docs;
}

#[test]
fn a_revision_that_is_not_a_commit_is_refused() {
    let b = built();
    let tmp = tempfile::tempdir().unwrap();
    let mut opts = sig_site::Options::new(&b.root, Value::Null);
    opts.out = tmp.path().join("x");
    opts.docs = b.docs.clone();
    opts.revision = Some("not-a-sha".into());
    opts.api = fixture::api(&Value::Null);
    assert_eq!(
        sig_site::build(&opts).unwrap_err(),
        "not a commit: not-a-sha"
    );
}

/// The real build, with tailwind, the wasm32 module and the yarn packages, when this machine
/// has them (`SIG_SITE_FULL=1` makes their absence a failure); it also drives the built module
/// with `tests/sig_core_harness.mjs`. Not under `cargo llvm-cov`, whose compiler wrapper would
/// instrument the wasm32 module too, a target without a profiler runtime.
#[test]
fn the_real_build_runs_when_the_toolchain_is_here() {
    if std::env::var_os("CARGO_LLVM_COV").is_some() {
        eprintln!("skipped: the real site build does not run under cargo llvm-cov");
        return;
    }
    let repo = fixture::repo();
    let required = std::env::var("SIG_SITE_FULL").as_deref() == Ok("1");
    let docs = repo.join("target/doc");
    let missing: Vec<&str> = [
        (
            "assets/node_modules",
            repo.join("assets/node_modules/swagger-ui-dist").is_dir(),
        ),
        (
            "the rustdoc output",
            docs.join("sig_site/index.html").is_file(),
        ),
        ("node", which("node")),
        ("curl", which("curl")),
    ]
    .into_iter()
    .filter(|(_, ok)| !ok)
    .map(|(what, _)| what)
    .collect();
    if !missing.is_empty() {
        assert!(!required, "SIG_SITE_FULL=1 but missing: {missing:?}");
        eprintln!("skipped: the real site build needs {missing:?}");
        return;
    }
    let tmp = tempfile::tempdir().unwrap();
    let mut opts = sig_site::Options::new(&repo, ledger());
    opts.out = tmp.path().join("site");
    opts.api = fixture::api(&ledger());
    let s = sig_site::build(&opts).unwrap();
    assert!(s.wasm.bytes > 100_000);
    assert!(
        fsutil::read(&opts.out.join("assets/site.css"))
            .unwrap()
            .len()
            > 10_000
    );
    let harness = Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/sig_core_harness.mjs");
    let run = std::process::Command::new("node")
        .arg(harness)
        .arg(opts.out.join("wasm/sig_core.wasm"))
        .arg(opts.out.join("wasm/federation.json"))
        .output()
        .unwrap();
    assert!(
        run.status.success(),
        "{}{}",
        String::from_utf8_lossy(&run.stdout),
        String::from_utf8_lossy(&run.stderr)
    );
}

fn which(cmd: &str) -> bool {
    std::process::Command::new("sh")
        .args(["-c", &format!("command -v {cmd}")])
        .output()
        .is_ok_and(|o| o.status.success())
}
