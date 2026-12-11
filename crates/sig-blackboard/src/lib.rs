//! SIG's Blackboard, ported from the Elixir `Blackboard.*` modules (ADR-0010, ADR-0058).
//!
//! Pure: no I/O, no clock, no randomness. Every operation that needs the time takes it
//! (`now`, Unix milliseconds) from its caller, so the same requests give the same answers
//! natively, in wasm32 and on a WAL replay.
//!
//! * [`envelope`]: `Blackboard.Envelope` (id, blackboard id, meta, value; revision, TTL,
//!   address, tags, validation).
//! * [`doc`]: the stored document (`Blackboard.Types.document`): ns, id, seq, kind, value,
//!   meta, indexes, refs; normalisation of a written map and the in-core filters.
//! * [`store`]: the `Blackboard.Storage` contract as a trait, and [`store::MemoryStore`], the
//!   semantics of the ETS document store (upsert, read, bounded match, sequence numbers).
//! * [`log`]: the ETS message log (`emit`/`fetch`, hot cache, TTL) and the keyed values of
//!   `Sig.Blackboard` (`write`, `read`, `delete`).
//! * [`wal`]: the write-ahead log, append-only, hash-chained, replayable.
//! * [`bus`]: subscriptions by topic pattern or namespace, per-subscriber FIFO delivery.
//! * [`policy`]: who may do which action on which namespace and board, as data.
//! * [`project`]: `Encodable` (canonical JSON, content hash), `Searchable`, `Projectable`
//!   (search and graph projections, data-driven projection specs), `Identifiable` (id forms).
//! * [`board`]: `Blackboard.Core.Ets`: policy, then WAL, then store, then bus.
//! * [`facade`]: the `Blackboard` module's helpers (messages, tasks, agent status).
//! * [`ops`]: the whole blackboard behind one JSON request/answer (`bb.*`), which sig-core's
//!   `eval` routes to, so a browser runs a live blackboard in-tab.

use serde::Serialize;
use serde_json::Value;
use sha2::{Digest, Sha256};

pub mod board;
pub mod bus;
pub mod doc;
pub mod envelope;
pub mod facade;
pub mod log;
pub mod ops;
pub mod policy;
pub mod project;
pub mod store;
pub mod wal;

pub use board::Board;
pub use doc::{Doc, Filter, Meta};
pub use store::{MemoryStore, Store};
pub use wal::{Op, Wal};

/// The canonical error codes of `Blackboard.Types.error_code`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Code {
    NotFound,
    Conflict,
    Invalid,
    Forbidden,
    Unsupported,
    Internal,
}

/// `{:error, code, ctx}`: a code and a small context map, never a secret.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Error {
    pub error: Code,
    pub ctx: Value,
}

impl Error {
    pub fn new(error: Code, ctx: Value) -> Self {
        Error { error, ctx }
    }
    pub fn invalid(reason: &str) -> Self {
        Error::new(Code::Invalid, serde_json::json!({ "reason": reason }))
    }
    pub fn not_found(id: &str) -> Self {
        Error::new(Code::NotFound, serde_json::json!({ "id": id }))
    }
}

impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let code = serde_json::to_value(self.error).unwrap_or_default();
        write!(f, "{}: {}", code.as_str().unwrap_or("error"), self.ctx)
    }
}

/// Lowercase hex SHA-256.
pub fn sha256_hex(bytes: &[u8]) -> String {
    Sha256::digest(bytes)
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect()
}

/// Base 36, lowercase: the compact time and counter parts of generated ids.
pub fn base36(mut n: u64) -> String {
    const DIGITS: &[u8] = b"0123456789abcdefghijklmnopqrstuvwxyz";
    if n == 0 {
        return "0".into();
    }
    let mut out = Vec::new();
    while n > 0 {
        out.push(DIGITS[(n % 36) as usize]);
        n /= 36;
    }
    out.reverse();
    String::from_utf8(out).expect("ascii digits")
}

/// Glob match: `*` is any run of characters (none included), `?` exactly one. A pattern
/// without either is an exact match.
pub fn glob(pattern: &str, text: &str) -> bool {
    let p: Vec<char> = pattern.chars().collect();
    let t: Vec<char> = text.chars().collect();
    let (mut pi, mut ti) = (0usize, 0usize);
    let (mut star, mut mark) = (None::<usize>, 0usize);
    while ti < t.len() {
        if pi < p.len() && (p[pi] == '?' || p[pi] == t[ti]) {
            pi += 1;
            ti += 1;
        } else if pi < p.len() && p[pi] == '*' {
            star = Some(pi);
            mark = ti;
            pi += 1;
        } else if let Some(s) = star {
            pi = s + 1;
            mark += 1;
            ti = mark;
        } else {
            return false;
        }
    }
    while pi < p.len() && p[pi] == '*' {
        pi += 1;
    }
    pi == p.len()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn glob_matches_stars_and_marks() {
        assert!(glob("chat", "chat"));
        assert!(!glob("chat", "chats"));
        assert!(glob("chat*", "chat_room"));
        assert!(glob("*", ""));
        assert!(glob("a*c?e", "abbbcde"));
        assert!(!glob("a*c?e", "abbbce"));
        assert!(glob("agent:*", "agent:w1"));
    }

    #[test]
    fn base36_is_compact() {
        assert_eq!(base36(0), "0");
        assert_eq!(base36(35), "z");
        assert_eq!(base36(36), "10");
    }
}
