//! `sig ask`: the top facts for a question, each with the file it comes from, read only from the
//! layers whose domain may flow to the audience (ADR 0006).
//!
//! A layer is admitted when its domain is declared, lists the audience in `flows_to` and, for
//! an intent, is one the owner's grant lets it read. Every other layer is refused and reported
//! with its reason and counts, never silently dropped. A client domain that is not the
//! audience is reported by its class, `client`, so an answer never names one client to anyone
//! else. The ranking is `sig-core`'s `know.search` (BM25), the same natively and in wasm32.

use super::domains::is_client;
use super::index::{Entry, Index, Layer};
use serde::Serialize;
use serde_json::{json, Value};
use sig_core::know::Record;
use sig_core::policy::Domains;
use std::collections::{BTreeMap, BTreeSet};

pub const DEFAULT_AUDIENCE: &str = "public";
pub const DEFAULT_LIMIT: usize = 5;
pub const MAX_LIMIT: usize = 50;

/// Who the answer is for, and what may be read for them.
pub struct Bound<'a> {
    pub domains: &'a Domains,
    pub audience: &'a str,
    /// The domains an intent may read under the owner's grant; `None` for the owner's own ask.
    pub readable: Option<&'a [String]>,
}

/// One fact of an answer: what it says and the file it comes from.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Fact {
    pub rank: usize,
    /// The record's summary, else its title.
    pub fact: String,
    /// The repository's path under its root, then the file's path in the repository.
    pub path: String,
    pub root: String,
    pub repo: String,
    pub domain: String,
    pub kind: String,
    pub id: String,
    pub title: String,
    pub score: f64,
    pub matched: Vec<String>,
}

/// Layers that were not read, by domain and reason.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Refused {
    /// The domain, or `client` for a client domain that is not the audience.
    pub domain: String,
    pub reason: String,
    pub layers: usize,
    pub records: usize,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Answer {
    pub question: String,
    pub audience: String,
    /// The digest of the index the answer was read from.
    pub index: String,
    /// The domains whose layers were read.
    pub read: Vec<String>,
    pub facts: Vec<Fact>,
    pub refused: Vec<Refused>,
}

/// A limit given as text: a whole number from 1 to [`MAX_LIMIT`].
pub fn limit(text: Option<&str>) -> Result<usize, String> {
    match text.map(str::parse::<usize>) {
        Some(Ok(n)) if (1..=MAX_LIMIT).contains(&n) => Ok(n),
        _ => Err(format!("--limit needs a number from 1 to {MAX_LIMIT}")),
    }
}

impl Bound<'_> {
    /// The audience must be a domain the private config declares.
    pub fn check(&self) -> Result<(), String> {
        if self.domains.contains_key(self.audience) {
            Ok(())
        } else {
            Err(format!(
                "unknown_audience: `{}` is not a domain the private config declares",
                self.audience
            ))
        }
    }

    pub fn shown(&self, domain: &str) -> String {
        if domain != self.audience && is_client(self.domains, domain) {
            "client".into()
        } else {
            domain.into()
        }
    }

    /// Why a layer in `domain` is not read for this audience, or `None` when it is.
    pub fn refusal(&self, domain: &str) -> Option<String> {
        let shown = self.shown(domain);
        match self.domains.get(domain) {
            None => Some(format!("domain_undeclared: {shown} is not declared")),
            Some(d) if !d.flows_to.iter().any(|t| t == self.audience) => Some(format!(
                "flow_denied: {shown} may not flow to {}",
                self.audience
            )),
            _ if self
                .readable
                .is_some_and(|r| !r.iter().any(|x| x == domain)) =>
            {
                Some(format!("read_denied: {shown} is not granted"))
            }
            _ => None,
        }
    }

    /// The layers that may be read, and the refused ones counted by domain and reason.
    pub fn partition<'i>(&self, idx: &'i Index) -> (Vec<&'i Layer>, Vec<Refused>) {
        let mut admitted = vec![];
        let mut refused: BTreeMap<(String, String), (usize, usize)> = BTreeMap::new();
        for l in &idx.body.layers {
            match self.refusal(&l.domain) {
                None => admitted.push(l),
                Some(reason) => {
                    let c = refused.entry((self.shown(&l.domain), reason)).or_default();
                    c.0 += 1;
                    c.1 += l.records.len();
                }
            }
        }
        let refused = refused
            .into_iter()
            .map(|((domain, reason), (layers, records))| Refused {
                domain,
                reason,
                layers,
                records,
            })
            .collect();
        (admitted, refused)
    }
}

/// The file a record comes from: the repository's path under its root, then the record's.
fn cite(l: &Layer, e: &Entry) -> String {
    if l.repo == "." {
        e.record.path.clone()
    } else {
        format!("{}/{}", l.repo, e.record.path)
    }
}

/// The best `limit` facts for `question` from the layers `b` admits.
pub fn ask(b: &Bound, idx: &Index, question: &str, limit: usize) -> Result<Answer, String> {
    b.check()?;
    let (admitted, refused) = b.partition(idx);
    // Ranked under the full path, root included, so ties break by where a file lives; the id
    // is the record's position, which leads every hit back to its one record even when two
    // roots reach the same file.
    let mut at = vec![];
    let mut records = vec![];
    for &l in &admitted {
        for e in &l.records {
            records.push(Record {
                path: format!("{}/{}", l.root, cite(l, e)),
                id: format!("{:08}", at.len()),
                ..e.record.clone()
            });
            at.push((l, e));
        }
    }
    let facts = sig_core::search::search(&records, question, limit)
        .into_iter()
        .enumerate()
        .map(|(i, h)| {
            let (l, e) = at[h.id.parse::<usize>().expect("a position")];
            Fact {
                rank: i + 1,
                fact: if h.summary.is_empty() {
                    h.title.clone()
                } else {
                    h.summary
                },
                path: cite(l, e),
                root: l.root.clone(),
                repo: l.repo.clone(),
                domain: l.domain.clone(),
                kind: h.kind,
                id: e.record.id.clone(),
                title: h.title,
                score: h.score,
                matched: h.matched,
            }
        })
        .collect();
    let read: BTreeSet<&str> = admitted.iter().map(|l| l.domain.as_str()).collect();
    Ok(Answer {
        question: question.into(),
        audience: b.audience.into(),
        index: idx.digest.clone(),
        read: read.into_iter().map(String::from).collect(),
        facts,
        refused,
    })
}

/// The layers `b` admits, with their record counts, and the refused ones.
pub fn layers(b: &Bound, idx: &Index) -> Result<Value, String> {
    b.check()?;
    let (admitted, refused) = b.partition(idx);
    let layers: Vec<Value> = admitted
        .iter()
        .map(|l| {
            json!({"root": l.root, "repo": l.repo, "domain": l.domain,
                "records": l.records.len(),
                "kinds": super::counts(l.records.iter().map(|e| e.record.kind.as_str()))})
        })
        .collect();
    Ok(
        json!({"audience": b.audience, "index": idx.digest, "layers": layers,
        "refused": refused}),
    )
}

/// The evidence line of one answer: the question digested, every fact's file and domain, and
/// every refusal.
pub fn evidence(step: &str, a: &Answer) -> Value {
    json!({
        "step": step, "outcome": "ok", "audience": a.audience, "index": a.index,
        "question_sha256": sig_core::sha256_hex(a.question.as_bytes()),
        "read": a.read,
        "facts": a.facts.iter().map(|f| json!({"path": f.path, "domain": f.domain,
            "score": f.score})).collect::<Vec<_>>(),
        "refused": a.refused,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::know::index::Body;
    use sig_core::policy::Domain;

    fn domains() -> Domains {
        let d = |f: &[&str], class: Option<&str>| Domain {
            flows_to: f.iter().map(|s| s.to_string()).collect(),
            class: class.map(String::from),
        };
        [
            ("public", d(&["public", "personal", "acme"], None)),
            ("personal", d(&["personal"], None)),
            ("acme", d(&["acme"], Some("client"))),
        ]
        .into_iter()
        .map(|(k, v)| (k.to_string(), v))
        .collect()
    }

    fn index() -> Index {
        let layer = |repo: &str, domain: &str| Layer {
            root: "/r".into(),
            repo: repo.into(),
            domain: domain.into(),
            records: vec![Entry {
                domain: domain.into(),
                record: sig_core::know::parse(
                    ".ai/repo/README.md",
                    &format!("---\nid: {repo}\ntitle: Receptionist {repo}\n---\n"),
                )
                .unwrap(),
            }],
            ..Default::default()
        };
        Index {
            digest: "d".into(),
            body: Body {
                layers: vec![
                    layer("p", "public"),
                    layer("n", "personal"),
                    layer("c", "acme"),
                ],
                ..Default::default()
            },
            ..Default::default()
        }
    }

    #[test]
    fn an_intent_reads_only_what_its_grant_names() {
        let (d, idx) = (domains(), index());
        let granted = vec!["acme".to_string()];
        let b = Bound {
            domains: &d,
            audience: "acme",
            readable: Some(&granted),
        };
        let a = ask(&b, &idx, "receptionist", 5).unwrap();
        assert_eq!(a.read, ["acme"]);
        assert_eq!(a.facts.len(), 1);
        assert_eq!(
            (a.facts[0].path.as_str(), a.facts[0].id.as_str()),
            ("c/.ai/repo/README.md", "c")
        );
        let reasons: Vec<(&str, &str)> = a
            .refused
            .iter()
            .map(|r| (r.domain.as_str(), r.reason.as_str()))
            .collect();
        assert_eq!(
            reasons,
            [
                ("personal", "flow_denied: personal may not flow to acme"),
                ("public", "read_denied: public is not granted"),
            ]
        );
        let line = evidence("know.ask", &a);
        assert_eq!(line["facts"][0]["path"], "c/.ai/repo/README.md");
        assert_eq!(line["read"], json!(["acme"]));
    }

    #[test]
    fn limits_and_audiences_are_checked() {
        assert_eq!(limit(Some("7")), Ok(7));
        for bad in [None, Some("0"), Some("51"), Some("x"), Some("-1")] {
            assert!(limit(bad).is_err(), "{bad:?}");
        }
        let d = domains();
        let b = Bound {
            domains: &d,
            audience: "nowhere",
            readable: None,
        };
        assert!(ask(&b, &index(), "x", 5)
            .unwrap_err()
            .starts_with("unknown_audience"));
    }
}
