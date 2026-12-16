//! The host end to end with the stand-ins of `tests/support` in place of Majordomus and
//! AlgoGlyph: `sig setup`, `check`, `run` of both intents, `record`, `evidence`, a governed
//! `sig dev scan` and `sig dev verify`, and every refusal on the way: a wrong or missing order,
//! a tampered install, a refused start, finish or ledger, an unreadable source, a flow the
//! policy denies, a malformed intent. These run everywhere; `tests/e2e.rs` runs the intents
//! against the real capabilities where they are installed.

#![cfg(unix)]

mod support;

use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::process::Command;
use support::{Fakes, SHARE};

struct Home {
    _tmp: tempfile::TempDir,
    base: PathBuf,
    home: PathBuf,
    fakes: Fakes,
    gitconfig: PathBuf,
    log: PathBuf,
}

/// A SIG home whose configuration points at the stand-ins, with the example templates; no
/// ledger yet (`sig setup` or the first run creates it).
fn home() -> Home {
    let tmp = tempfile::tempdir().unwrap();
    let base = std::fs::canonicalize(tmp.path()).unwrap();
    let home = base.join("home");
    let fakes = support::install(&base.join("bin"));
    std::fs::create_dir_all(home.join("templates")).unwrap();
    std::fs::write(home.join("config.yaml"), support::config(&fakes)).unwrap();
    for kind in ["slack.proposal", "receptionist.answer"] {
        std::fs::copy(
            Path::new(SHARE).join(format!("templates/{kind}.example.md")),
            home.join(format!("templates/{kind}.md")),
        )
        .unwrap();
    }
    let gitconfig = base.join("gitconfig");
    std::fs::write(&gitconfig, "").unwrap();
    Home {
        _tmp: tmp,
        log: base.join("majordomus.log"),
        base,
        home,
        fakes,
        gitconfig,
    }
}

impl Home {
    fn config(&self) -> String {
        std::fs::read_to_string(self.home.join("config.yaml")).unwrap()
    }

    fn set_config(&self, text: &str) {
        std::fs::write(self.home.join("config.yaml"), text).unwrap();
    }

    /// The configuration with `from` replaced by `to`; `from` must occur.
    fn edit_config(&self, from: &str, to: &str) {
        let text = self.config();
        assert!(text.contains(from), "no {from:?} in the configuration");
        self.set_config(&text.replacen(from, to, 1));
    }

    /// `sig <args>` with the environment `env`: exit code, stdout as JSON (null when it is
    /// none), stderr.
    fn sig(&self, args: &[&str], env: &[(&str, &str)]) -> (i32, Value, String) {
        let o = Command::new(env!("CARGO_BIN_EXE_sig"))
            .args(args)
            .env("SIG_HOME", &self.home)
            .env("GIT_CONFIG_GLOBAL", &self.gitconfig)
            .env("GIT_CONFIG_NOSYSTEM", "1")
            .env("FAKE_MJ_LOG", &self.log)
            .env_remove("FAKE_MJ_REFUSE")
            .env_remove("FAKE_ALGOGLYPH")
            .envs(env.iter().copied())
            .output()
            .unwrap();
        let stdout = String::from_utf8_lossy(&o.stdout);
        (
            o.status.code().unwrap_or(-1),
            serde_json::from_str(&stdout).unwrap_or(Value::Null),
            String::from_utf8_lossy(&o.stderr).into_owned(),
        )
    }

    fn run(&self, kind: &str, text: &str, env: &[(&str, &str)]) -> (i32, Value, String) {
        self.sig(&["run", kind, "--text", text], env)
    }

    /// The evidence of `run`, or of the only run there is when `run` is `None` (a run that
    /// failed before its summary).
    fn evidence(&self, run: Option<&str>) -> Vec<Value> {
        let dir = self.home.join("evidence");
        let path = match run {
            Some(r) => dir.join(format!("{r}.jsonl")),
            None => {
                let files: Vec<PathBuf> = std::fs::read_dir(&dir)
                    .unwrap()
                    .map(|e| e.unwrap().path())
                    .collect();
                assert_eq!(files.len(), 1, "{files:?}");
                files[0].clone()
            }
        };
        std::fs::read_to_string(path)
            .unwrap()
            .lines()
            .map(|l| serde_json::from_str(l).unwrap())
            .collect()
    }

    /// Every call the stand-in Majordomus got, one line of arguments each.
    fn majordomus_calls(&self) -> Vec<String> {
        std::fs::read_to_string(&self.log)
            .unwrap_or_default()
            .lines()
            .map(String::from)
            .collect()
    }
}

fn step<'a>(ev: &'a [Value], name: &str) -> Vec<&'a Value> {
    ev.iter().filter(|e| e["step"] == name).collect()
}

fn git_log(dir: &Path) -> String {
    let o = Command::new("git")
        .args(["log", "--format=%s"])
        .current_dir(dir)
        .output()
        .unwrap();
    String::from_utf8_lossy(&o.stdout).into_owned()
}

#[test]
fn setup_creates_the_home_once_and_check_reads_every_capability() {
    let h = home();
    std::fs::remove_dir_all(h.home.join("templates")).unwrap();
    let (code, out, err) = h.sig(&["setup"], &[]);
    assert_eq!(code, 0, "{out}{err}");
    // the configuration was already there: only the templates are new
    assert_eq!(
        out["created"],
        json!([
            "templates/slack.proposal.md",
            "templates/receptionist.answer.md"
        ])
    );
    assert_eq!(out["ledger_steps"], 6, "{out}");
    let ledger = h.home.join("ledger");
    assert!(ledger.join(".ai/manifest.yaml").is_file());
    assert!(ledger.join("outbox/.keep").is_file());
    assert_eq!(git_log(&ledger), "chore: majordomus layer\ninit\n");
    // a second setup finds everything in place
    let (code, out, _) = h.sig(&["setup"], &[]);
    assert_eq!(code, 0);
    assert_eq!(
        (out["created"].clone(), out["ledger_steps"].clone()),
        (json!([]), json!(0))
    );
    assert_eq!(h.majordomus_calls(), ["init"]);

    let (code, out, err) = h.sig(&["check"], &[]);
    assert_eq!(code, 0, "{out}{err}");
    assert_eq!(out["majordomus"], "majordomus 0.0.0-fake");
    assert_eq!(out["majordomus_exit"], 0);
    assert_eq!(out["algoglyph_install"]["revision"], "fake");
    assert_eq!(
        out["algoglyph_install"]["files"][0]["name"],
        "algoglyph-mcp"
    );
    let mut intents: Vec<(String, u64, Value)> = out["intents"]
        .as_array()
        .unwrap()
        .iter()
        .map(|i| {
            (
                i["kind"].as_str().unwrap().into(),
                i["steps"].as_u64().unwrap(),
                i["granted"].clone(),
            )
        })
        .collect();
    intents.sort_by(|a, b| a.0.cmp(&b.0));
    assert_eq!(
        intents,
        [
            ("receptionist.answer".into(), 6, json!(["public"])),
            ("slack.proposal".into(), 6, json!(["public", "client"])),
        ]
    );
    assert_eq!(out["domains"], json!(["client", "personal", "public"]));
    // ADR 0009: the example's authority holds, its Delegation is live, and no host function acts
    let auth = &out["authority"];
    assert_eq!(auth["persona"], "Owner Name");
    assert_eq!(auth["capabilities"], 3);
    assert_eq!(
        auth["delegations"],
        json!([{"id": "example.slack-post", "capability": "slack.post", "state": "live"}])
    );
    let effects: Vec<&str> = auth["host_functions"]
        .as_array()
        .unwrap()
        .iter()
        .map(|f| f["effect"].as_str().unwrap())
        .collect();
    assert_eq!(effects.len(), 8);
    assert!(
        effects.iter().all(|e| *e == "read" || *e == "draft"),
        "{effects:?}"
    );
    // a Delegation without an expiry, or towards a domain its facts may not reach, is refused
    // by name before anything else is checked
    h.edit_config("max_per_day: 3, expires: \"2099-12-31\"", "max_per_day: 3");
    let (code, _, err) = h.sig(&["check"], &[]);
    assert_eq!(code, 2);
    assert!(
        err.contains("authority_refused: delegation \"example.slack-post\": expires_missing"),
        "{err}"
    );
    h.edit_config("max_per_day: 3", "max_per_day: 3, expires: \"2099-12-31\"");
    h.edit_config(
        "slack.post, domain: client,",
        "slack.post, domain: personal,",
    );
    let (code, _, err) = h.sig(&["check"], &[]);
    assert_eq!(code, 2);
    assert!(err.contains("flow_widened"), "{err}");
    h.edit_config(
        "slack.post, domain: personal,",
        "slack.post, domain: client,",
    );

    // a tampered server is refused before it could run
    std::fs::write(&h.fakes.algoglyph, "#!/bin/sh\nexit 0\n").unwrap();
    let (code, _, err) = h.sig(&["check"], &[]);
    assert_eq!(code, 2);
    assert!(
        err.contains("algoglyph: digest_mismatch: algoglyph-mcp"),
        "{err}"
    );
    // without a manifest there is nothing to check, and check says so
    h.edit_config(
        &format!("    manifest: \"{}\"\n", h.fakes.manifest.display()),
        "",
    );
    let (code, out, err) = h.sig(&["check"], &[]);
    assert_eq!(code, 0, "{err}");
    assert_eq!(out["algoglyph_install"], "no manifest declared");
}

#[test]
fn setup_in_an_empty_home_copies_the_example_and_creates_the_ledger() {
    let h = home();
    let empty = h.base.join("empty");
    // the example configuration names `majordomus`: the stand-in is the one on PATH
    let path = format!(
        "{}:{}",
        h.fakes.majordomus.parent().unwrap().display(),
        std::env::var("PATH").unwrap()
    );
    let (code, out, err) = h.sig(
        &["setup"],
        &[("SIG_HOME", empty.to_str().unwrap()), ("PATH", &path)],
    );
    assert_eq!(code, 0, "{out}{err}");
    assert_eq!(
        out["created"],
        json!([
            "config.yaml",
            "templates/slack.proposal.md",
            "templates/receptionist.answer.md"
        ])
    );
    assert_eq!(out["ledger_steps"], 6);
    assert!(empty.join("ledger/.ai/manifest.yaml").is_file());
}

#[test]
fn a_missing_or_invalid_configuration_and_a_refused_ledger_are_errors() {
    let h = home();
    let empty = h.base.join("empty");
    let (code, _, err) = h.sig(&["check"], &[("SIG_HOME", empty.to_str().unwrap())]);
    assert_eq!(code, 2);
    assert!(
        err.contains("config_missing") && err.contains("sig setup"),
        "{err}"
    );
    h.set_config("identity: [not, a, mapping]\n");
    let (code, _, err) = h.sig(&["check"], &[]);
    assert_eq!(code, 2);
    assert!(err.contains("config_invalid"), "{err}");

    let h = home();
    let (code, _, err) = h.sig(&["setup"], &[("FAKE_MJ_REFUSE", "init")]);
    assert_eq!(code, 2);
    assert!(err.contains("ledger: init refused"), "{err}");
    let (code, _, err) = h.run("slack.proposal", "x", &[("FAKE_MJ_REFUSE", "init")]);
    assert_eq!(code, 2);
    assert!(err.contains("ledger could not be created"), "{err}");
    let ev = h.evidence(None);
    let ensure = step(&ev, "ledger.ensure");
    assert_eq!(ensure.last().unwrap()["outcome"], "refused");
    assert_eq!(
        ensure.last().unwrap()["args"],
        json!(["majordomus", "init"])
    );
    assert_eq!(
        ensure.last().unwrap()["output_tail"],
        json!(["init refused"])
    );
}

#[test]
fn slack_proposal_completes_and_records_every_step() {
    let h = home();
    let (code, summary, err) = h.run("slack.proposal", "draft the proposal", &[]);
    assert_eq!(code, 0, "{summary}{err}");
    assert_eq!(summary["outcome"], "completed");
    assert_eq!(summary["failure"], Value::Null);
    assert_eq!(summary["majordomus_task"], "t-fake-0001");
    let order = json!([
        "majordomus.start",
        "sources.read",
        "draft.compose",
        "draft.write",
        "majordomus.finish",
        "ledger.commit"
    ]);
    assert_eq!(summary["order"], order);
    let run = summary["run"].as_str().unwrap();
    assert!(run.starts_with("sig-") && run.len() == "sig-20261216T000000Z-abcdef".len());
    let ev = h.evidence(Some(run));

    assert_eq!(step(&ev, "identity")[0]["identity"], "owner");
    assert_eq!(
        step(&ev, "policy.grant")[0]["readable"],
        json!(["public", "client"])
    );
    assert_eq!(step(&ev, "algoglyph.install_verified")[0]["outcome"], "ok");
    let call = step(&ev, "algoglyph.call")[0];
    assert_eq!(call["server"]["name"], "algoglyph-fake");
    assert_eq!(call["independent_check"], "pass");
    assert_eq!(call["order_names"], order);
    assert_eq!(call["result"]["order"], json!([0, 1, 2, 3, 4, 5]));

    // the personal source is denied before retrieval; the version comes from the command
    let sources = step(&ev, "sources.read");
    let by = |id: &str| *sources.iter().find(|s| s["source"] == id).unwrap();
    assert_eq!(by("personal.notes")["outcome"], "denied");
    let version = by("public.majordomus.version");
    assert_eq!(
        (version["outcome"].clone(), version["obtained"].clone()),
        (json!("ok"), json!("command"))
    );
    assert_eq!(version["output_sha256"].as_str().unwrap().len(), 64);
    assert_eq!(by("client.product")["obtained"], "asserted");

    let flow = step(&ev, "policy.flow")[0];
    assert_eq!(flow["decision"]["decision"], "allow");
    assert_eq!(flow["output_domain"], "client");
    for s in ["majordomus.start", "majordomus.finish", "ledger.commit"] {
        assert_eq!(step(&ev, s)[0]["outcome"], "ok", "{s}");
    }
    for s in order.as_array().unwrap() {
        let name = format!("rhai.{}", s.as_str().unwrap());
        assert_eq!(step(&ev, &name)[0]["outcome"], "ok", "{name}");
    }
    assert_eq!(step(&ev, "run")[0]["outcome"], "completed");

    // the draft: never approved, the facts it cites, its digest beside it, committed
    let outbox = h.home.join("ledger/outbox").join(run);
    let bytes = std::fs::read(outbox.join("draft.json")).unwrap();
    let draft: Value = serde_json::from_slice(&bytes).unwrap();
    assert_eq!(draft["approved"], false);
    assert_eq!(draft["domain"], "client");
    assert_eq!(draft["channel_id"], "U00000000");
    let message = draft["message"].as_str().unwrap();
    assert!(message.contains("version 0.0.0-fake"), "{message}");
    assert!(message.contains("Client Product"), "{message}");
    let sum = std::fs::read_to_string(outbox.join("draft.sha256")).unwrap();
    assert_eq!(
        sum,
        format!(
            "{}  outbox/{run}/draft.json\n",
            sig_core::sha256_hex(&bytes)
        )
    );
    assert!(git_log(&h.home.join("ledger")).starts_with(&format!("sig: slack.proposal {run}\n")));
    let calls = h.majordomus_calls();
    assert_eq!(calls[0], "init");
    assert_eq!(
        calls[1],
        format!("start SIG slack.proposal {run}: draft only, nothing sent --scope outbox/{run}")
    );
    // the version source asked the stand-in too, as a command
    assert_eq!(calls[2], "--version");
    let verify = format!("shasum -a 256 -c outbox/{run}/draft.sha256");
    assert!(
        calls[3].starts_with(&format!(
            "finish --outcome completed --verify-command {verify} --note "
        )),
        "{calls:?}"
    );
    assert_eq!(calls.len(), 4, "{calls:?}");
    let note = std::fs::read_to_string(h.home.join(format!("notes/{run}-completed.md"))).unwrap();
    assert!(
        note.starts_with("# Objective\nslack.proposal: Draft"),
        "{note}"
    );

    // an operator-side outcome joins the same evidence, and `sig evidence` prints it
    let (code, out, err) = h.sig(
        &[
            "record",
            run,
            "slack.draft_saved",
            "blocked",
            "reason=test",
            "by=a=b",
        ],
        &[],
    );
    assert_eq!(code, 0, "{err}");
    assert_eq!(
        (
            out["recorded_by"].clone(),
            out["reason"].clone(),
            out["by"].clone()
        ),
        (json!("operator"), json!("test"), json!("a=b"))
    );
    let (code, out, _) = h.sig(&["evidence", run], &[]);
    assert_eq!(code, 0);
    let last = out.as_array().unwrap().last().unwrap();
    assert_eq!(
        (
            last["step"].clone(),
            last["outcome"].clone(),
            last["run"].clone()
        ),
        (json!("slack.draft_saved"), json!("blocked"), json!(run))
    );
    for (args, says) in [
        (&["record", run, "s"][..], "usage: sig record"),
        (&["record", "sig-nope", "s", "o"], "unknown run: sig-nope"),
        (
            &["record", run, "s", "o", "novalue"],
            "not key=value: novalue",
        ),
        (&["evidence"], "usage: sig evidence"),
    ] {
        let (code, _, err) = h.sig(args, &[]);
        assert_eq!(code, 2, "{args:?}");
        assert!(err.contains(says), "{args:?}: {err}");
    }
    // an unknown run has no evidence
    let (code, out, _) = h.sig(&["evidence", "sig-nope"], &[]);
    assert_eq!((code, out), (0, json!([])));
}

/// Invented `.ai` layers under `root`: `public-site` (public by the example configuration's
/// rule), `notes` (personal) and `clients/x` (client), each with its own marker.
fn layers(h: &Home, root: &Path) {
    for (rel, marker) in [
        ("public-site", "publicmarker"),
        ("notes", "personalmarker"),
        ("clients/x", "clientmarker"),
    ] {
        let d = root.join(rel);
        let doc = format!(
            "---\nid: {marker}\nkind: context\ntitle: The receptionist {marker}\n\
             description: The receptionist answers visitors with {marker}.\n---\n"
        );
        std::fs::create_dir_all(d.join(".ai/repo/knowledge/curated")).unwrap();
        std::fs::write(d.join(".ai/manifest.yaml"), "schema: ai-repository/v1\n").unwrap();
        std::fs::write(d.join(".ai/repo/knowledge/curated/answer.md"), doc).unwrap();
        for args in [
            &["init", "-q"][..],
            &["add", "-A"],
            &["commit", "-q", "-m", "fixture"],
        ] {
            let o = Command::new("git")
                .args(["-c", "user.name=t", "-c", "user.email=t@example.invalid"])
                .args(args)
                .current_dir(&d)
                .env("GIT_CONFIG_GLOBAL", &h.gitconfig)
                .env("GIT_CONFIG_NOSYSTEM", "1")
                .output()
                .unwrap();
            assert!(o.status.success(), "{}", String::from_utf8_lossy(&o.stderr));
        }
    }
}

#[test]
fn receptionist_answer_replies_from_what_the_audience_may_read() {
    let h = home();
    let root = h.base.join("dev");
    layers(&h, &root);
    let (code, out, err) = h.sig(&["know", "scan", "--root", root.to_str().unwrap()], &[]);
    assert_eq!(code, 0, "{out}{err}");
    let question = "What does the receptionist answer visitors?";
    let (code, summary, err) = h.run("receptionist.answer", question, &[]);
    assert_eq!(code, 0, "{summary}{err}");
    assert_eq!(summary["outcome"], "completed");
    let run = summary["run"].as_str().unwrap();
    let ev = h.evidence(Some(run));
    let call = step(&ev, "algoglyph.call")[0];
    assert_eq!(call["order_names"][1], "know.ask");
    let asked = step(&ev, "know.ask")[0];
    assert_eq!(asked["facts"].as_array().unwrap().len(), 1, "{asked}");
    let draft: Value = serde_json::from_slice(
        &std::fs::read(h.home.join("ledger/outbox").join(run).join("draft.json")).unwrap(),
    )
    .unwrap();
    let message = draft["message"].as_str().unwrap();
    assert!(message.contains(question), "{message}");
    assert!(message.contains("publicmarker"), "{message}");
    assert!(!message.contains("personalmarker") && !message.contains("clientmarker"));
    assert_eq!(draft["domain"], "public");

    // a question nothing the audience may read answers fails the run, and closes the task
    let (code, summary, _) = h.run("receptionist.answer", "zzzz qqqq", &[]);
    assert_eq!(code, 10);
    assert!(
        summary["failure"]
            .as_str()
            .unwrap()
            .contains("no fact the audience may read answers the question"),
        "{summary}"
    );
    let ev = h.evidence(summary["run"].as_str());
    assert_eq!(step(&ev, "majordomus.finish")[0]["args"][3], "failed");
}

#[test]
fn a_wrong_or_missing_order_stops_the_run_before_majordomus() {
    for (mode, says, outcome) in [
        ("reversed", "edge_points_backward", "refused"),
        ("cycle", "cycle: []", "refused"),
        ("rpc-error", "rpc_error", "error"),
        ("tool-error", "tool_error", "error"),
        ("exit", "timeout or exit", "error"),
    ] {
        let h = home();
        let (code, _, err) = h.run("slack.proposal", "x", &[("FAKE_ALGOGLYPH", mode)]);
        assert_eq!(code, 2, "{mode}");
        assert!(err.contains(says), "{mode}: {err}");
        let ev = h.evidence(None);
        let call = step(&ev, "algoglyph.call");
        assert_eq!(call[0]["outcome"], outcome, "{mode}: {call:?}");
        assert!(
            h.majordomus_calls().is_empty(),
            "{mode}: nothing ran before the order was verified"
        );
        assert!(!h.home.join("ledger").exists(), "{mode}");
    }
    // a result that arrives as text content is read like structured content
    let h = home();
    let (code, summary, err) = h.run("slack.proposal", "x", &[("FAKE_ALGOGLYPH", "text")]);
    assert_eq!(code, 0, "{summary}{err}");
    // a server that cannot be started
    let h = home();
    h.edit_config(
        &format!("    command: \"{}\"\n", h.fakes.algoglyph.display()),
        "    command: \"/nonexistent/algoglyph-mcp\"\n",
    );
    let (code, _, err) = h.run("slack.proposal", "x", &[]);
    assert_eq!(code, 2);
    assert!(err.contains("spawn algoglyph-mcp"), "{err}");
    // a server whose bytes are not the ones its manifest lists never starts
    let h = home();
    std::fs::write(&h.fakes.algoglyph, "#!/bin/sh\nexit 0\n").unwrap();
    let (code, _, err) = h.run("slack.proposal", "x", &[]);
    assert_eq!(code, 2);
    assert!(err.contains("digest_mismatch: algoglyph-mcp"), "{err}");
    let ev = h.evidence(None);
    assert_eq!(
        step(&ev, "algoglyph.install_verified")[0]["outcome"],
        "refused"
    );
    assert!(step(&ev, "algoglyph.call").is_empty());
}

#[test]
fn a_started_task_is_always_finished_with_what_happened() {
    // Majordomus refuses `completed`: the run fails and the task is closed as failed
    let h = home();
    let (code, summary, _) = h.run(
        "slack.proposal",
        "x",
        &[("FAKE_MJ_REFUSE", "finish-completed")],
    );
    assert_eq!(code, 10, "{summary}");
    assert_eq!(summary["outcome"], "failed");
    assert!(
        summary["failure"]
            .as_str()
            .unwrap()
            .contains("majordomus finish refused (exit 3)"),
        "{summary}"
    );
    let run = summary["run"].as_str().unwrap();
    let ev = h.evidence(Some(run));
    let finish = step(&ev, "majordomus.finish");
    assert_eq!(finish.len(), 2);
    assert_eq!(
        (
            finish[0]["args"][3].clone(),
            finish[0]["exit"].clone(),
            finish[0]["outcome"].clone()
        ),
        (json!("completed"), json!(3), json!("refused"))
    );
    assert_eq!(
        finish[0]["output_tail"],
        json!(["refused: the completed outcome"])
    );
    assert_eq!(
        (finish[1]["args"][3].clone(), finish[1]["exit"].clone()),
        (json!("failed"), json!(0))
    );
    assert!(step(&ev, "ledger.commit").is_empty());
    let note = std::fs::read_to_string(h.home.join(format!("notes/{run}-failed.md"))).unwrap();
    assert!(
        note.contains("# Reason\nfailed: ") && note.contains("majordomus finish refused"),
        "{note}"
    );
    // Majordomus refuses the start: no task, so nothing to finish
    let h = home();
    let (code, summary, _) = h.run("slack.proposal", "x", &[("FAKE_MJ_REFUSE", "start")]);
    assert_eq!(code, 10);
    assert_eq!(summary["majordomus_task"], Value::Null);
    assert!(summary["failure"]
        .as_str()
        .unwrap()
        .contains("majordomus start refused (exit 1)"));
    assert!(!h.majordomus_calls().iter().any(|c| c.starts_with("finish")));
}

#[test]
fn every_source_is_judged_and_an_unreadable_one_is_evidence() {
    let h = home();
    h.edit_config(
        "sources:\n",
        "sources:\n\
         \x20 - { id: public.fails, domain: public, kind: command, fact: f1,\n\
         \x20     command: [sh, -c, 'exit 4'] }\n\
         \x20 - { id: public.unmatched, domain: public, kind: command, fact: f2,\n\
         \x20     command: [sh, -c, 'echo hello'], pattern: 'bye (\\S+)' }\n\
         \x20 - { id: public.badpattern, domain: public, kind: command, fact: f3,\n\
         \x20     command: [sh, -c, 'echo hello'], pattern: '(' }\n\
         \x20 - { id: public.raw, domain: public, kind: command, fact: f4,\n\
         \x20     command: [sh, -c, 'echo \" raw \"'] }\n\
         \x20 - { id: public.novalue, domain: public, kind: asserted, fact: f5 }\n\
         \x20 - { id: public.nocommand, domain: public, kind: command, fact: f6 }\n\
         \x20 - { id: public.unknown, domain: public, kind: oracle, fact: f7 }\n",
    );
    let (code, summary, err) = h.run("slack.proposal", "x", &[]);
    assert_eq!(code, 0, "{summary}{err}");
    let ev = h.evidence(summary["run"].as_str());
    let reason = |id: &str| {
        let s = step(&ev, "sources.read");
        let e = s.iter().find(|e| e["source"] == id).unwrap();
        (e["outcome"].clone(), e["reason"].clone())
    };
    assert_eq!(
        reason("public.fails"),
        (json!("error"), json!("exit_status 4"))
    );
    assert_eq!(
        reason("public.unmatched"),
        (json!("error"), json!("pattern_not_matched"))
    );
    assert_eq!(reason("public.badpattern").0, json!("error"));
    assert_eq!(reason("public.raw"), (json!("ok"), Value::Null));
    assert_eq!(
        reason("public.novalue"),
        (json!("error"), json!("no value"))
    );
    assert_eq!(
        reason("public.nocommand"),
        (json!("error"), json!("source_kind_invalid: command"))
    );
    assert_eq!(
        reason("public.unknown"),
        (json!("error"), json!("source_kind_invalid: oracle"))
    );
}

#[test]
fn the_policy_and_the_template_can_stop_a_run() {
    // a grant that leaves nothing readable
    let h = home();
    h.edit_config(
        "slack.proposal: [public, client]",
        "slack.proposal: [personal]",
    );
    let (code, summary, _) = h.run("slack.proposal", "x", &[]);
    assert_eq!(code, 10);
    assert!(summary["failure"]
        .as_str()
        .unwrap()
        .contains("no source was readable under the grant"));
    // no grant at all: refused before anything runs
    let h = home();
    h.edit_config("  slack.proposal: [public, client]\n", "");
    let (code, _, err) = h.run("slack.proposal", "x", &[]);
    assert_eq!(code, 2);
    assert!(err.contains("no_grant: slack.proposal"), "{err}");
    assert_eq!(
        step(&h.evidence(None), "policy.grant")[0]["outcome"],
        "denied"
    );
    // client facts may not flow into a personal output
    let h = home();
    h.edit_config(
        "domain: client\n    channel_id",
        "domain: personal\n    channel_id",
    );
    let (code, summary, _) = h.run("slack.proposal", "x", &[]);
    assert_eq!(code, 10);
    assert!(summary["failure"].as_str().unwrap().contains("flow_denied"));
    let ev = h.evidence(summary["run"].as_str());
    assert_eq!(step(&ev, "policy.flow")[0]["decision"]["decision"], "deny");
    assert_eq!(step(&ev, "majordomus.finish")[0]["args"][3], "failed");
    // a template that asks for a fact no source gave
    let h = home();
    std::fs::write(
        h.home.join("templates/slack.proposal.md"),
        "{{client_product}} {{unknown_fact}}",
    )
    .unwrap();
    let (code, summary, _) = h.run("slack.proposal", "x", &[]);
    assert_eq!(code, 10);
    assert!(summary["failure"]
        .as_str()
        .unwrap()
        .contains("facts_missing: unknown_fact"));
    // no template file, no template configured, no output declared
    for (from, to, says) in [
        (
            "slack.proposal: templates/slack.proposal.md",
            "slack.proposal: templates/none.md",
            "template_unreadable",
        ),
        (
            "  slack.proposal: templates/slack.proposal.md\n",
            "",
            "template_missing for slack.proposal",
        ),
        ("  slack:\n", "  slack-gone:\n", "output_undeclared: slack"),
    ] {
        let h = home();
        h.edit_config(from, to);
        let (code, summary, _) = h.run("slack.proposal", "x", &[]);
        assert_eq!(code, 10, "{says}");
        assert!(
            summary["failure"].as_str().unwrap().contains(says),
            "{says}: {summary}"
        );
    }
}

/// A share directory holding one intent `t.x` with the steps and script given.
fn share_with(h: &Home, manifest: &str, script: Option<&str>) -> PathBuf {
    let share = h.base.join("share");
    std::fs::create_dir_all(share.join("intents")).unwrap();
    std::fs::write(share.join("intents/t.x.yaml"), manifest).unwrap();
    if let Some(s) = script {
        std::fs::write(share.join("intents/t.x.rhai"), s).unwrap();
    }
    let cfg = h
        .config()
        .replace("grants:\n", "grants:\n  t.x: [public]\n")
        + &format!("share: \"{}\"\n", share.display());
    h.set_config(&cfg);
    share
}

const INTENT: &str = "kind: t.x\nsummary: s\nread: [public]\noutput: reply\ntask: t\n\
                      scope: [\"outbox/{run}\"]\nscript: t.x.rhai\n\
                      steps:\n  - { id: a.b }\n  - { id: c, requires: [a.b] }\n";

#[test]
fn a_malformed_intent_or_command_line_is_refused() {
    let h = home();
    for (args, says) in [
        (&[][..], "usage:"),
        (&["nope"], "usage:"),
        (&["run"], "usage: sig run"),
        (&["run", "slack.proposal"], "usage: sig run"),
        (&["run", "slack.proposal", "--text"], "--text needs a value"),
        (
            &["run", "../etc", "--text", "x"],
            "intent_kind_invalid: ../etc",
        ),
        (&["run", "nope", "--text", "x"], "intent_unknown: nope"),
    ] {
        let (code, _, err) = h.sig(args, &[]);
        assert_eq!(code, 2, "{args:?}");
        assert!(err.contains(says), "{args:?}: {err}");
    }
    // an intent that declares another kind
    share_with(&h, &INTENT.replace("kind: t.x", "kind: t.y"), None);
    let (code, _, err) = h.run("t.x", "x", &[]);
    assert_eq!(code, 2);
    assert!(err.contains("declares kind t.y"), "{err}");
    let (code, _, err) = h.sig(&["check"], &[]);
    assert_eq!(code, 2);
    assert!(err.contains("declares kind t.y"), "{err}");
    // not YAML of an intent
    let h = home();
    share_with(&h, "kind: [", None);
    let (code, _, err) = h.run("t.x", "x", &[]);
    assert_eq!(code, 2);
    assert!(err.contains("intent_invalid"), "{err}");
    // the script is missing, does not compile, or lacks a step's function
    let h = home();
    share_with(&h, INTENT, None);
    let (code, _, err) = h.run("t.x", "x", &[]);
    assert_eq!(code, 2);
    assert!(err.starts_with("sig: script: "), "{err}");
    let h = home();
    share_with(&h, INTENT, Some("fn a_b(ctx) {"));
    let (code, _, err) = h.run("t.x", "x", &[]);
    assert_eq!(code, 2);
    assert!(err.starts_with("sig: script: "), "{err}");
    let h = home();
    share_with(&h, INTENT, Some("fn a_b(ctx) { ctx }\n"));
    let (code, summary, err) = h.run("t.x", "x", &[]);
    assert_eq!(code, 10, "{err}");
    assert_eq!(summary["failure"], "step c has no Rhai function c");
    assert_eq!(summary["order"], json!(["a.b", "c"]));
    // a check of a share whose intents form a valid graph lists them
    let (code, out, err) = h.sig(&["check"], &[]);
    assert_eq!(code, 0, "{err}");
    assert_eq!(
        out["intents"],
        json!([{"kind": "t.x", "steps": 2, "granted": ["public"]}])
    );
    // a share without intents
    std::fs::remove_dir_all(h.base.join("share/intents")).unwrap();
    let (code, _, err) = h.sig(&["check"], &[]);
    assert_eq!(code, 2);
    assert!(err.contains("share/intents"), "{err}");
}

/// A development root with one repository, for `sig dev`.
fn dev_root(h: &Home) -> PathBuf {
    let root = h.base.join("devroot");
    let repo = root.join("one");
    std::fs::create_dir_all(&repo).unwrap();
    std::fs::write(repo.join(".tool-versions"), "sh system\n").unwrap();
    let o = Command::new("git")
        .args(["init", "-q"])
        .current_dir(&repo)
        .env("GIT_CONFIG_GLOBAL", &h.gitconfig)
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .output()
        .unwrap();
    assert!(o.status.success());
    root
}

#[test]
fn a_governed_dev_scan_closes_the_task_it_started_and_only_that() {
    let h = home();
    let root = dev_root(&h);
    let scan =
        |env: &[(&str, &str)]| h.sig(&["dev", "scan", "--root", root.to_str().unwrap()], env);
    // without a ledger the scan is not governed
    let (code, out, err) = scan(&[]);
    assert_eq!(code, 0, "{out}{err}");
    assert!(out["governance"]
        .as_str()
        .unwrap()
        .starts_with("not governed"));
    assert_eq!(h.sig(&["setup"], &[]).0, 0);
    let (code, out, err) = scan(&[]);
    assert_eq!(code, 0, "{out}{err}");
    assert_eq!(out["outcome"], "completed");
    assert_eq!(
        out["governance"],
        json!({"task": "t-fake-0001", "finish_exit": 0})
    );
    let calls = h.majordomus_calls();
    assert!(calls[1].starts_with("start dev.scan sig-"), "{calls:?}");
    assert!(
        calls[2].starts_with("finish --outcome completed --verify-command cd '"),
        "{calls:?}"
    );
    // a refused start: not governed as asked, and no finish
    let (code, out, _) = scan(&[("FAKE_MJ_REFUSE", "start")]);
    assert_eq!(code, 10);
    assert_eq!(out["outcome"], "failed");
    assert_eq!(
        out["governance"],
        json!({"start_refused": "error: another task is active", "start_exit": 1})
    );
    assert_eq!(h.majordomus_calls().len(), 4);
    // a refused `completed`: the task is closed as failed
    let (code, out, _) = scan(&[("FAKE_MJ_REFUSE", "finish-completed")]);
    assert_eq!(code, 10);
    assert_eq!(
        out["governance"],
        json!({"task": "t-fake-0001", "finish_exit": 3, "closed_as_failed_exit": 0})
    );
    let run = out["run"].as_str().unwrap();
    let note = std::fs::read_to_string(h.home.join(format!("notes/{run}-failed.md"))).unwrap();
    assert!(
        note.contains("# Reason\n\nMajordomus refused `completed`: refused: the completed outcome"),
        "{note}"
    );
}

#[test]
fn dev_verify_orders_its_checks_with_algoglyph_and_refuses_a_wrong_order() {
    let h = home();
    let root = dev_root(&h);
    let (code, out, err) = h.sig(&["dev", "scan", "--root", root.to_str().unwrap()], &[]);
    assert_eq!(code, 0, "{out}{err}");
    // the pin depends on provider:asdf: with no asdf on PATH it is blocked, and so is the
    // repository; with one that answers, both pass
    let bare = "/usr/bin:/bin";
    let (code, out, err) = h.sig(&["dev", "verify", "one"], &[("PATH", bare)]);
    assert_eq!(code, 10, "{out}{err}");
    let result = |out: &Value, id: &str| {
        let r = out["results"].as_array().unwrap().iter();
        r.clone().find(|r| r["id"] == id).unwrap()["result"].clone()
    };
    assert_eq!(result(&out, "command:asdf"), "failed");
    assert_eq!(result(&out, "provider:asdf"), "blocked");
    assert_eq!(result(&out, "repository:one"), "blocked");
    assert_eq!(out["failed_or_blocked"], 4);
    let asdf = support::asdf(&h.base.join("asdf-bin"));
    let path = format!("{}:{bare}", asdf.display());
    let (code, out, err) = h.sig(&["dev", "verify", "one"], &[("PATH", &path)]);
    assert_eq!(code, 0, "{out}{err}");
    assert_eq!(out["plan"]["independent_check"], "pass");
    assert_eq!(
        out["order"].as_array().unwrap().last().unwrap(),
        "repository:one"
    );
    let results = out["results"].as_array().unwrap();
    let pin = results
        .iter()
        .find(|r| r["id"] == "toolchain:sh@system")
        .unwrap();
    assert_eq!(pin["result"], "passed", "{pin}");
    let repo = results
        .iter()
        .find(|r| r["id"] == "repository:one")
        .unwrap();
    assert_eq!(
        (repo["result"].clone(), repo["method"].clone()),
        (json!("passed"), json!("direnv: no-rc"))
    );
    let (code, out, err) = h.sig(&["dev", "verify"], &[]);
    assert!(code == 0 || code == 10, "{out}{err}");
    assert_eq!(out["plan"]["independent_check"], "pass");
    // a wrong order from AlgoGlyph is an error, never a guess
    let (code, _, err) = h.sig(&["dev", "verify", "one"], &[("FAKE_ALGOGLYPH", "reversed")]);
    assert_eq!(code, 2);
    assert!(err.contains("edge_points_backward"), "{err}");
    let (code, _, err) = h.sig(&["dev", "verify", "one"], &[("FAKE_ALGOGLYPH", "cycle")]);
    assert_eq!(code, 2);
    assert!(
        err.contains("capability dependencies form a cycle"),
        "{err}"
    );
    let (code, _, err) = h.sig(&["dev", "verify", "nope"], &[]);
    assert_eq!(code, 2);
    assert!(err.contains("unknown repository: nope"), "{err}");
    // without a configuration there is no AlgoGlyph to ask
    std::fs::remove_file(h.home.join("config.yaml")).unwrap();
    let (code, _, err) = h.sig(&["dev", "verify", "one"], &[]);
    assert_eq!(code, 2);
    assert!(
        err.contains("algoglyph needs the SIG configuration"),
        "{err}"
    );
}
