//! `sig port freeze --commit SHA`: the derived ledger written as the port's record
//! (`share/port/ledger.json`) before `lib/` is deleted (ADR 0004, point 5). It refuses a
//! ledger that is not done or does not pass its check, and a commit whose `lib/` is not the
//! tree it counted: the record's module links point at that commit, so it must hold the very
//! files. It adds what the retired application alone knew: the browser routes of the Phoenix
//! router (each former URL, and the module that served it), which the site's 404 page and
//! redirects keep leading to the pages that replaced them.

use serde_json::{json, Value};
use std::path::Path;
use std::process::Command;

/// The Phoenix router and the controller that redirected the old chat URLs.
pub const ROUTER: &str = "lib/sig_web/router.ex";
pub const REDIRECTOR: (&str, &str) = (
    "SigWeb.RedirectController",
    "lib/sig_web/controllers/redirect_controller.ex",
);
/// The decision that retires the application.
pub const DECISION: &str =
    ".ai/repo/adrs/0005-sig-retires-the-phoenix-application-the-port-ledger-becomes-a-record.md";

fn git(root: &Path, args: &[&str]) -> Result<String, String> {
    let o = Command::new("git")
        .args(args)
        .current_dir(root)
        .output()
        .map_err(|e| format!("git: {e}"))?;
    if !o.status.success() {
        return Err(format!(
            "git {}: {}",
            args.join(" "),
            String::from_utf8_lossy(&o.stderr).trim()
        ));
    }
    Ok(String::from_utf8_lossy(&o.stdout).trim().to_string())
}

/// The browser routes of the router under `root`, the redirecting ones led to the route they
/// redirect to (`sig_site::views::redirects`).
pub fn routes(root: &Path) -> Result<Vec<sig_site::views::redirects::Route>, String> {
    use sig_site::views::redirects;
    let read =
        |rel: &str| std::fs::read_to_string(root.join(rel)).map_err(|e| format!("{rel}: {e}"));
    let redirector = read(REDIRECTOR.1).unwrap_or_default();
    Ok(redirects::resolve(
        redirects::routes(&read(ROUTER)?),
        REDIRECTOR.0,
        &redirector,
    ))
}

/// The record: the ledger of `map_file` with `routes` and `retired`.
pub fn freeze(root: &Path, map_file: &Path, commit: &str) -> Result<Value, String> {
    let commit = sig_site::facts::check_revision(commit)?;
    let l = super::status(root, map_file)?;
    if !l.check.ok {
        return Err(format!(
            "the ledger does not pass its check: {}",
            l.check.failures.join("; ")
        ));
    }
    if l.totals.done_percent != 100.0 {
        return Err(format!(
            "the ledger is {}% done; only a done ledger is frozen",
            l.totals.done_percent
        ));
    }
    let elixir = l.sources["elixir"].clone();
    let at_commit = git(root, &["rev-parse", &format!("{commit}:{elixir}")])?;
    let at_head = git(root, &["rev-parse", &format!("HEAD:{elixir}")])?;
    let dirty = git(root, &["status", "--porcelain", "--", &elixir])?;
    if at_commit != at_head || !dirty.is_empty() {
        return Err(format!(
            "{elixir}/ at {commit} is not the tree the ledger counted (HEAD, clean)"
        ));
    }
    let mut v = serde_json::to_value(&l).map_err(|e| e.to_string())?;
    v["routes"] = serde_json::to_value(routes(root)?).map_err(|e| e.to_string())?;
    v["retired"] = json!({"elixir_commit": commit, "decision": DECISION});
    Ok(v)
}
