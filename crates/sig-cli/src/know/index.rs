//! The knowledge index: `$SIG_HOME/know/index.json`. Deterministic (sorted, no clock in the
//! body), digested over its canonical body, written atomically beside its previous version, as
//! the dev registry is (`dev/registry.rs`, whose private-file and lock helpers it uses).

use crate::dev::registry::{canonical, digest, ensure_private, lock_file, write_private, Lock};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sig_core::know::Record;
use std::path::{Path, PathBuf};

pub const SCHEMA: &str = "sig/know-index/v1";

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct Index {
    pub generated_at: String,
    pub digest: String,
    pub body: Body,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct Body {
    pub schema: String,
    /// The roots read, absolute (redacted to `~` whenever printed).
    pub roots: Vec<String>,
    pub walk: Walk,
    /// Sorted by root, then repository.
    pub layers: Vec<Layer>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct Walk {
    pub dirs: usize,
    pub repositories: usize,
    /// Repositories with `.ai/manifest.yaml`: one layer each.
    pub supervised: usize,
    pub worktrees_skipped: usize,
    pub symlinks_not_followed: usize,
    pub inaccessible: Vec<String>,
}

/// One repository's `.ai/repo` layer.
#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq)]
pub struct Layer {
    pub root: String,
    /// The repository's path relative to its root (`.` for the root itself).
    pub repo: String,
    pub domain: String,
    pub records: Vec<Entry>,
    /// Tracked files not read, with the reason: `secret-name`, `symlink`, `unreadable`.
    pub skipped: Vec<Skip>,
    /// Documents that did not parse, each naming its path.
    pub errors: Vec<String>,
}

/// A record with the domain it belongs to: every record carries one.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Entry {
    pub domain: String,
    #[serde(flatten)]
    pub record: Record,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Skip {
    pub path: String,
    pub reason: String,
}

pub fn dir(home: &Path) -> PathBuf {
    home.join("know")
}

pub fn lock(home: &Path) -> Result<Lock, String> {
    lock_file(&dir(home).join("index.lock"))
}

/// The files derived from the live index: its canonical body and that body's SHA-256, so
/// `shasum -a 256 -c index.sha256` checks it.
fn derived(d: &Path, idx: &Index) -> Result<(), String> {
    write_private(d.join("index.body.json"), canonical(&idx.body))?;
    write_private(
        d.join("index.sha256"),
        format!("{}  index.body.json\n", idx.digest),
    )
}

/// Write the index atomically: the live one is kept as `index.prev.json`, then a rename.
pub fn write(home: &Path, idx: &Index) -> Result<PathBuf, String> {
    let d = dir(home);
    ensure_private(&d)?;
    let live = d.join("index.json");
    let tmp = d.join("index.json.tmp");
    write_private(&tmp, serde_json::to_vec_pretty(idx).unwrap())?;
    if live.exists() {
        std::fs::copy(&live, d.join("index.prev.json")).map_err(|e| e.to_string())?;
    }
    std::fs::rename(&tmp, &live).map_err(|e| e.to_string())?;
    derived(&d, idx)?;
    Ok(live)
}

pub fn read(home: &Path) -> Result<Index, String> {
    let p = dir(home).join("index.json");
    let text = std::fs::read_to_string(&p)
        .map_err(|_| "no index: run `sig know scan` first".to_string())?;
    let idx: Index = serde_json::from_str(&text).map_err(|e| format!("{}: {e}", p.display()))?;
    if digest(&idx.body) != idx.digest {
        return Err(format!(
            "{}: digest mismatch, the index was edited; rescan or roll back",
            p.display()
        ));
    }
    Ok(idx)
}

/// Swap the live index and its previous version back.
pub fn rollback(home: &Path) -> Result<Value, String> {
    let _held = lock(home)?;
    let d = dir(home);
    let (live, prev) = (d.join("index.json"), d.join("index.prev.json"));
    if !prev.exists() {
        return Err("no previous index to roll back to".into());
    }
    let tmp = d.join("index.swap");
    std::fs::rename(&live, &tmp).map_err(|e| e.to_string())?;
    std::fs::rename(&prev, &live).map_err(|e| e.to_string())?;
    std::fs::rename(&tmp, &prev).map_err(|e| e.to_string())?;
    let idx = read(home)?;
    derived(&d, &idx)?;
    Ok(json!({"rolled_back_to": idx.digest, "generated_at": idx.generated_at}))
}
