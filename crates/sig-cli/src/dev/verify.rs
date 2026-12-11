//! Verification: each capability is checked by its declared method, in an order AlgoGlyph's
//! topological sort computes over the capability dependency graph, re-checked independently
//! by `sig_core::plan::verify`. A dependency that failed blocks what depends on it. VERIFIED
//! comes only from here, never from configuration.

use super::registry::{self, on_path, Registry, Verification};
use super::spec::Spec;
use crate::host;
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};

/// A check that ran but cannot decide (Majordomus' "cannot tell" exit): the capability is
/// neither verified nor failed, and what depends on it is not blocked.
const CANNOT_TELL: i32 = 12;
use std::process::{Command, Stdio};

/// The capabilities to verify: one capability (an id such as `provider:keychain`) or one
/// repository's activation, with everything it needs; or all.
pub fn selection(reg: &Registry, repo: Option<&str>) -> Result<Vec<String>, String> {
    let caps = &reg.body.capabilities;
    let mut picked = BTreeSet::new();
    let mut todo: Vec<String> = match repo {
        Some(id) if id.contains(':') => {
            if !caps.contains_key(id) {
                return Err(format!("unknown capability: {id}"));
            }
            vec![id.to_string()]
        }
        Some(r) => {
            let id = format!("repository:{r}");
            if !caps.contains_key(&id) {
                return Err(format!("unknown repository: {r}"));
            }
            vec![id]
        }
        None => caps
            .keys()
            .filter(|k| !k.starts_with("repository:") && !k.starts_with("integration:"))
            .cloned()
            .collect(),
    };
    while let Some(id) = todo.pop() {
        if picked.insert(id.clone()) {
            if let Some(c) = caps.get(&id) {
                todo.extend(
                    c.dependencies
                        .iter()
                        .filter(|d| caps.contains_key(*d))
                        .cloned(),
                );
            }
        }
    }
    Ok(picked.into_iter().collect())
}

pub fn edges(reg: &Registry, nodes: &[String]) -> Vec<[usize; 2]> {
    let index: BTreeMap<&str, usize> = nodes
        .iter()
        .enumerate()
        .map(|(i, n)| (n.as_str(), i))
        .collect();
    let mut e = vec![];
    for (i, n) in nodes.iter().enumerate() {
        for d in &reg.body.capabilities[n].dependencies {
            if let Some(&j) = index.get(d.as_str()) {
                e.push([j, i]);
            }
        }
    }
    e
}

/// Order through AlgoGlyph, checked independently. `order_fn` is the AlgoGlyph call (injected
/// so a test can prove the independent check refuses a wrong order).
pub fn order(
    nodes: &[String],
    edges: &[[usize; 2]],
    order_fn: impl Fn(&Value) -> Result<Value, String>,
) -> Result<(Vec<usize>, Value), String> {
    let request = json!({"vertices": nodes.len(), "edges": edges});
    let result = order_fn(&request)?;
    if result["acyclic"] == json!(false) {
        return Err(format!(
            "capability dependencies form a cycle: {}",
            result["cycle"]
        ));
    }
    let order: Vec<usize> = result["order"]
        .as_array()
        .ok_or("algoglyph: no order")?
        .iter()
        .filter_map(|v| v.as_u64().map(|n| n as usize))
        .collect();
    sig_core::plan::verify(&order, nodes.len(), edges)?;
    Ok((
        order,
        json!({"request_sha256": sig_core::sha256_hex(request.to_string().as_bytes()),
        "result_sha256": sig_core::sha256_hex(result.to_string().as_bytes()), "independent_check": "pass"}),
    ))
}

fn probe(argv: &[String]) -> i32 {
    match Command::new(&argv[0])
        .args(&argv[1..])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status()
    {
        Ok(s) => s.code().unwrap_or(-1),
        Err(_) => 127,
    }
}

/// Check one capability by its declared method. `None`: it has no method (not verifiable).
pub fn check(
    spec: &Spec,
    reg: &Registry,
    root: &std::path::Path,
    id: &str,
) -> Option<(bool, i32, String)> {
    let cap = &reg.body.capabilities[id];
    let (kind, name) = id.split_once(':')?;
    match kind {
        "command" => {
            let found = on_path(name).is_some();
            let method = if found {
                "found on PATH"
            } else {
                "not on PATH"
            };
            Some((found, if found { 0 } else { 127 }, method.into()))
        }
        "provider" => {
            let p = spec.provider(name)?;
            if p.probe.is_empty() {
                return None;
            }
            let exit = probe(&p.probe);
            let reachable = p.ok_exit.contains(&exit);
            let mut method = format!("`{}` exit {exit}", p.probe.join(" "));
            let mut missing: i32 = 0;
            if reachable && !p.probe_reference.is_empty() && !cap.credential_refs.is_empty() {
                for r in &cap.credential_refs {
                    let argv: Vec<String> = p
                        .probe_reference
                        .iter()
                        .map(|a| a.replace("{reference}", r))
                        .collect();
                    if probe(&argv) != 0 {
                        missing += 1;
                    }
                }
                let n = cap.credential_refs.len() as i32;
                method += &format!("; {} of {n} referenced item(s) present", n - missing);
            }
            Some((
                reachable && missing == 0,
                if reachable { missing } else { exit },
                method,
            ))
        }
        "toolchain" => {
            let (tool, version) = name.rsplit_once('@')?;
            // fuzzy only when every pin of it is read by a tool that resolves partial versions
            let pins: Vec<bool> = reg
                .body
                .repos
                .values()
                .filter_map(|r| r.toolchains.get(tool))
                .flatten()
                .filter(|p| p.version == version)
                .map(|p| p.fuzzy)
                .collect();
            let fuzzy = !pins.is_empty() && pins.iter().all(|f| *f);
            let found = registry::resolve_install(spec, tool, version, fuzzy);
            let method = match &found {
                Some(f) if f != version => format!("{tool} {f} install directory (pin {version})"),
                _ => format!("{tool} {version} install directory"),
            };
            Some((found.is_some(), if found.is_some() { 0 } else { 1 }, method))
        }
        "mcp" => {
            let runs: Vec<&str> = reg
                .body
                .repos
                .values()
                .flat_map(|r| r.mcp.iter())
                .filter(|m| m.name == name)
                .map(|m| m.runs.as_str())
                .collect();
            // `runs` is a launcher's base name, or a remote server's host (it has a dot)
            let missing: Vec<&str> = runs
                .iter()
                .copied()
                .filter(|r| !r.contains('.') && on_path(r).is_none())
                .collect();
            if !missing.is_empty() {
                return Some((
                    false,
                    127,
                    format!("launcher not on PATH: {}", missing.join(", ")),
                ));
            }
            // a launcher (npx, uv, mix) on PATH, or a host name, says nothing about the server
            Some((
                false,
                CANNOT_TELL,
                "launcher present; the server itself is not exercised".into(),
            ))
        }
        "repository" => {
            let dir = root.join(if name == "." { "" } else { name });
            let state = if dir.join(".envrc").is_file() {
                super::scan::direnv_state(&dir)
            } else {
                "no-rc".into()
            };
            let ok = state == "allowed" || state == "no-rc";
            Some((ok, if ok { 0 } else { 1 }, format!("direnv: {state}")))
        }
        _ => None,
    }
}

pub fn run(
    spec: &Spec,
    reg: &Registry,
    root: &std::path::Path,
    home: &std::path::Path,
    repo: Option<&str>,
    order_fn: impl Fn(&Value) -> Result<Value, String>,
) -> Result<Value, String> {
    let nodes = selection(reg, repo)?;
    let e = edges(reg, &nodes);
    let (ord, plan_evidence) = order(&nodes, &e, order_fn)?;
    // this run's outcomes, merged under the lock into verifications.json as it stands then
    let mut updates: BTreeMap<String, Option<Verification>> = BTreeMap::new();
    let at = host::now().1;
    let mut failed: BTreeSet<usize> = BTreeSet::new();
    let mut results = vec![];
    for &i in &ord {
        let id = &nodes[i];
        let blocked: Vec<&String> = e
            .iter()
            .filter(|[d, t]| *t == i && failed.contains(d))
            .map(|[d, _]| &nodes[*d])
            .collect();
        if !blocked.is_empty() {
            failed.insert(i);
            results.push(json!({"id": id, "result": "blocked", "by": blocked}));
            continue;
        }
        match check(spec, reg, root, id) {
            None => results.push(json!({"id": id, "result": "not-verifiable"})),
            Some((false, CANNOT_TELL, how)) => {
                // neither verified nor failed: an earlier VERIFIED for it no longer stands
                updates.insert(id.clone(), None);
                results.push(
                    json!({"id": id, "result": "not-verified", "exit": CANNOT_TELL, "method": how}),
                );
            }
            Some((passed, exit, how)) => {
                if !passed {
                    failed.insert(i);
                }
                updates.insert(
                    id.clone(),
                    Some(Verification {
                        passed,
                        at: at.clone(),
                        exit,
                    }),
                );
                results.push(json!({"id": id, "result": if passed { "passed" } else { "failed" }, "exit": exit, "method": how}));
            }
        }
    }
    {
        let _held = registry::lock(home)?;
        let mut verifs = registry::read_verifications(home);
        for (id, v) in updates {
            match v {
                Some(v) => verifs.insert(id, v),
                None => verifs.remove(&id),
            };
        }
        registry::write_verifications(home, &verifs)?;
    }
    let passed = results.iter().filter(|r| r["result"] == "passed").count();
    let undecided = results
        .iter()
        .filter(|r| r["result"] == "not-verified")
        .count();
    Ok(json!({
        "outcome": if failed.is_empty() { "completed" } else { "failed" },
        "verified": passed,
        "not_verified": undecided,
        "failed_or_blocked": failed.len(),
        "order": ord.iter().map(|&i| &nodes[i]).collect::<Vec<_>>(),
        "plan": plan_evidence,
        "results": results,
    }))
}

#[cfg(test)]
mod tests {
    use super::super::registry::Capability;
    use super::*;

    fn nodes() -> (Vec<String>, Vec<[usize; 2]>) {
        (
            vec![
                "command:git".into(),
                "provider:majordomus".into(),
                "repository:x".into(),
            ],
            vec![[0, 1], [1, 2]],
        )
    }

    #[test]
    fn a_correct_order_passes_the_independent_check() {
        let (n, e) = nodes();
        let (ord, ev) =
            order(&n, &e, |_| Ok(json!({"order": [0, 1, 2], "acyclic": true}))).unwrap();
        assert_eq!(ord, [0, 1, 2]);
        assert_eq!(ev["independent_check"], "pass");
    }

    #[test]
    fn a_wrong_order_from_the_provider_is_refused() {
        let (n, e) = nodes();
        assert!(order(&n, &e, |_| Ok(json!({"order": [2, 1, 0], "acyclic": true}))).is_err());
        assert!(
            order(&n, &e, |_| Ok(json!({"order": [0, 1], "acyclic": true}))).is_err(),
            "not a permutation"
        );
    }

    #[test]
    fn one_capability_is_selected_with_its_dependencies_only() {
        let mut reg = Registry::default();
        for (id, deps) in [
            ("provider:asdf", vec!["command:asdf"]),
            ("command:asdf", vec![]),
            ("command:gh", vec![]),
        ] {
            let c = Capability {
                id: id.into(),
                dependencies: deps.into_iter().map(String::from).collect(),
                ..Default::default()
            };
            reg.body.capabilities.insert(id.into(), c);
        }
        assert_eq!(
            selection(&reg, Some("provider:asdf")).unwrap(),
            vec!["command:asdf", "provider:asdf"]
        );
        assert_eq!(
            selection(&reg, Some("provider:nope")).unwrap_err(),
            "unknown capability: provider:nope"
        );
    }

    #[test]
    fn a_cycle_is_reported() {
        let (n, _) = nodes();
        let err = order(&n, &[[0, 1], [1, 0]], |_| {
            Ok(json!({"acyclic": false, "cycle": [0, 1]}))
        })
        .unwrap_err();
        assert!(err.contains("cycle"));
    }

    #[test]
    fn a_provider_failure_is_an_error_not_a_guess() {
        let (n, e) = nodes();
        assert!(order(&n, &e, |_| Err("algoglyph unavailable".into())).is_err());
    }
}
