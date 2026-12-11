//! Process I/O for the host: evidence, commands, Majordomus and the AlgoGlyph MCP client.

use serde_json::{json, Value};
use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::mpsc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

/// UTC `YYYY-MM-DDTHH:MM:SSZ` and the compact `YYYYMMDDTHHMMSSZ`, without a time crate.
pub fn now() -> (String, String) {
    let secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    let (days, rem) = ((secs / 86_400) as i64, secs % 86_400);
    let (h, m, s) = (rem / 3600, rem % 3600 / 60, rem % 60);
    // Civil date from days since 1970-01-01 (Howard Hinnant's algorithm).
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let mo = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + i64::from(mo <= 2);
    (
        format!("{y:04}-{mo:02}-{d:02}T{h:02}:{m:02}:{s:02}Z"),
        format!("{y:04}{mo:02}{d:02}T{h:02}{m:02}{s:02}Z"),
    )
}

pub fn run_id() -> String {
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let seed = format!("{nanos}-{}", std::process::id());
    format!(
        "sig-{}-{}",
        now().1,
        &sig_core::sha256_hex(seed.as_bytes())[..6]
    )
}

/// Append-only, redacted JSON Lines: `$SIG_HOME/evidence/<run>.jsonl`.
#[derive(Debug, Clone)]
pub struct Evidence {
    pub path: PathBuf,
    pub run: String,
}

impl Evidence {
    pub fn open(home: &Path, run: &str) -> Self {
        let path = home.join("evidence").join(format!("{run}.jsonl"));
        let _ = std::fs::create_dir_all(path.parent().unwrap());
        Evidence {
            path,
            run: run.into(),
        }
    }

    pub fn record(&self, mut entry: Value) -> Value {
        if let Value::Object(o) = &mut entry {
            o.insert("run".into(), json!(self.run));
            o.insert("at".into(), json!(now().0));
        }
        let home = std::env::var("HOME").ok();
        let line = sig_core::redact::value(&entry, home.as_deref());
        let mut f = std::fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(&self.path)
            .expect("evidence file");
        writeln!(f, "{line}").expect("evidence write");
        line
    }

    pub fn read(&self) -> Vec<Value> {
        std::fs::read_to_string(&self.path)
            .unwrap_or_default()
            .lines()
            .filter_map(|l| serde_json::from_str(l).ok())
            .collect()
    }
}

/// One finished process: what ran, its exit status and its combined output.
#[derive(Debug, Clone)]
pub struct Ran {
    pub args: Vec<String>,
    pub exit: i32,
    pub output: String,
}

impl Ran {
    pub fn ok(&self) -> bool {
        self.exit == 0
    }
    /// The evidence form: the output is digested, and its last lines are kept only on failure.
    pub fn evidence(&self) -> Value {
        let tail: Vec<&str> = self.output.lines().rev().take(6).collect();
        let mut v = json!({
            "args": self.args,
            "exit": self.exit,
            "output_sha256": sig_core::sha256_hex(self.output.as_bytes()),
        });
        if !self.ok() {
            v["output_tail"] = json!(tail.into_iter().rev().collect::<Vec<_>>());
        }
        v
    }
}

pub fn run(cmd: &str, args: &[String], dir: &Path) -> Ran {
    let shown = std::iter::once(base(cmd))
        .chain(args.iter().cloned())
        .collect();
    match Command::new(cmd)
        .args(args)
        .current_dir(dir)
        .stdin(Stdio::null())
        .output()
    {
        Ok(o) => Ran {
            args: shown,
            exit: o.status.code().unwrap_or(-1),
            output: format!(
                "{}{}",
                String::from_utf8_lossy(&o.stdout),
                String::from_utf8_lossy(&o.stderr)
            ),
        },
        Err(e) => Ran {
            args: shown,
            exit: 127,
            output: format!("spawn failed: {e}"),
        },
    }
}

fn base(cmd: &str) -> String {
    Path::new(cmd)
        .file_name()
        .map(|f| f.to_string_lossy().into_owned())
        .unwrap_or_default()
}

pub fn strs(v: &[&str]) -> Vec<String> {
    v.iter().map(|s| s.to_string()).collect()
}

pub mod majordomus {
    //! Majordomus over its real CLI, in SIG's private ledger repository.

    use super::{run, strs, Ran};
    use std::path::Path;

    const GIT_ID: [&str; 4] = ["-c", "user.name=SIG", "-c", "user.email=sig@localhost"];

    fn git(args: &[&str], ledger: &Path) -> Ran {
        let all: Vec<String> = GIT_ID.iter().chain(args).map(|s| s.to_string()).collect();
        run("git", &all, ledger)
    }

    /// Create `ledger/` as a git repository with a Majordomus layer, once.
    pub fn ensure_ledger(exe: &str, ledger: &Path) -> Result<Vec<Ran>, Ran> {
        if ledger.join(".ai/manifest.yaml").exists() {
            return Ok(vec![]);
        }
        std::fs::create_dir_all(ledger).map_err(|e| Ran {
            args: strs(&["mkdir"]),
            exit: 1,
            output: e.to_string(),
        })?;
        let mut done = Vec::new();
        for step in [
            git(&["init", "-q", "-b", "main"], ledger),
            git(&["commit", "-q", "--allow-empty", "-m", "init"], ledger),
            run(exe, &strs(&["init"]), ledger),
            keep(ledger),
            git(&["add", "-A"], ledger),
            git(&["commit", "-q", "-m", "chore: majordomus layer"], ledger),
        ] {
            if !step.ok() {
                return Err(step);
            }
            done.push(step);
        }
        Ok(done)
    }

    /// `outbox/` exists and is tracked, so a run's untracked `outbox/<run>/` is reported as
    /// itself and stays inside the task's scope (an untracked `outbox/` would not).
    fn keep(ledger: &Path) -> Ran {
        let r = std::fs::create_dir_all(ledger.join("outbox"))
            .and_then(|_| std::fs::write(ledger.join("outbox/.keep"), ""));
        Ran {
            args: strs(&["mkdir", "outbox"]),
            exit: i32::from(r.is_err()),
            output: String::new(),
        }
    }

    pub fn start(exe: &str, ledger: &Path, task: &str, scope: &[String]) -> Ran {
        run(
            exe,
            &[strs(&["start", task, "--scope"]), vec![scope.join(",")]].concat(),
            ledger,
        )
    }

    pub fn finish(exe: &str, ledger: &Path, outcome: &str, verify: &str, note: &Path) -> Ran {
        let note = note.to_string_lossy();
        let args = strs(&[
            "finish",
            "--outcome",
            outcome,
            "--verify-command",
            verify,
            "--note",
            &note,
        ]);
        run(exe, &args, ledger)
    }

    pub fn commit(ledger: &Path, paths: &[String], message: &str) -> Ran {
        let mut add = vec!["add", "--"];
        add.extend(paths.iter().map(|s| s.as_str()));
        let added = git(&add, ledger);
        if !added.ok() {
            return added;
        }
        git(&["commit", "-q", "-m", message], ledger)
    }

    pub fn task_id(r: &Ran) -> Option<String> {
        regex::Regex::new(r"started (t-[0-9a-z-]+)")
            .unwrap()
            .captures(&r.output)
            .map(|c| c[1].to_string())
    }
}

pub mod algoglyph {
    //! A minimal MCP client over stdio: newline-delimited JSON-RPC 2.0, `initialize`,
    //! `notifications/initialized`, `tools/call`.

    use super::*;

    pub const TOPOLOGICAL_SORT: &str = "algoglyph_topological-sort";

    /// Check every file an `algoglyph.install/v1` manifest lists against its SHA-256.
    pub fn verify_install(manifest: &Path) -> Result<Value, String> {
        let text = std::fs::read_to_string(manifest).map_err(|e| format!("manifest: {e}"))?;
        let m: Value = serde_json::from_str(&text).map_err(|e| format!("manifest: {e}"))?;
        let dir = manifest.parent().unwrap_or(Path::new("."));
        let mut files = Vec::new();
        for f in m["files"].as_array().ok_or("manifest: no files")? {
            let name = f["name"].as_str().ok_or("manifest: file without name")?;
            let want = f["sha256"]
                .as_str()
                .ok_or("manifest: file without sha256")?;
            let bytes = std::fs::read(dir.join(name)).map_err(|e| format!("{name}: {e}"))?;
            let have = sig_core::sha256_hex(&bytes);
            if have != want {
                return Err(format!("digest_mismatch: {name}"));
            }
            files.push(json!({"name": name, "sha256": have}));
        }
        Ok(json!({"schema": m["schema"], "revision": m["revision"], "files": files}))
    }

    /// Call one tool; returns the server's identity and the tool's structured result.
    pub fn call(
        cmd: &str,
        args: &[String],
        tool: &str,
        arguments: Value,
    ) -> Result<(Value, Value), String> {
        let mut child = Command::new(cmd)
            .args(args)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .map_err(|e| format!("spawn {}: {e}", base(cmd)))?;
        let mut stdin = child.stdin.take().unwrap();
        let stdout = child.stdout.take().unwrap();
        let (tx, rx) = mpsc::channel::<String>();
        std::thread::spawn(move || {
            for line in BufReader::new(stdout).lines().map_while(Result::ok) {
                if tx.send(line).is_err() {
                    break;
                }
            }
        });
        let mut send = |v: Value| writeln!(stdin, "{v}").map_err(|e| format!("write: {e}"));
        let await_id = |id: i64| -> Result<Value, String> {
            loop {
                let line = rx
                    .recv_timeout(Duration::from_secs(30))
                    .map_err(|_| "timeout or exit")?;
                let Ok(msg) = serde_json::from_str::<Value>(&line) else {
                    continue;
                };
                if msg["id"] == json!(id) {
                    return match (msg.get("result"), msg.get("error")) {
                        (Some(r), _) => Ok(r.clone()),
                        (_, Some(e)) => Err(format!("rpc_error: {e}")),
                        _ => Err("rpc: neither result nor error".into()),
                    };
                }
            }
        };
        let result = (|| {
            send(
                json!({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
                "protocolVersion": "2025-06-18", "capabilities": {},
                "clientInfo": {"name": "sig", "version": env!("CARGO_PKG_VERSION")}}}),
            )?;
            let init = await_id(1)?;
            send(json!({"jsonrpc": "2.0", "method": "notifications/initialized"}))?;
            send(json!({"jsonrpc": "2.0", "id": 2, "method": "tools/call",
                "params": {"name": tool, "arguments": arguments}}))?;
            let res = await_id(2)?;
            Ok((init["serverInfo"].clone(), structured(&res)?))
        })();
        let _ = child.kill();
        let _ = child.wait();
        result
    }

    fn structured(res: &Value) -> Result<Value, String> {
        if res["isError"] == json!(true) {
            return Err(format!("tool_error: {res}"));
        }
        if res["structuredContent"].is_object() {
            return Ok(res["structuredContent"].clone());
        }
        let text = res["content"][0]["text"]
            .as_str()
            .ok_or("tool: no text content")?;
        serde_json::from_str(text).map_err(|e| format!("tool: text is not JSON: {e}"))
    }
}
