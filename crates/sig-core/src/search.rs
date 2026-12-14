//! Deterministic retrieval over knowledge records, the pure part: rank [`Record`]s for a
//! question with BM25 (k1 = 1.2, b = 0.75). No I/O and no state: the same records and the same
//! question give the same hits, natively and in wasm32.
//!
//! A record is one document whose title counts three times, its summary twice and its text
//! once. Tokens are lowercase runs of Unicode letters and digits with Czech and other Latin
//! diacritics folded (`rozhodnutí` is `rozhodnuti`), at least two characters long, stopwords
//! dropped. Ties are broken by path, then by id; scores are rounded to 4 decimals.

use crate::know::Record;
use serde::Serialize;
use std::collections::{BTreeMap, BTreeSet};

/// BM25 term-frequency saturation.
pub const K1: f64 = 1.2;
/// BM25 document-length normalisation.
pub const B: f64 = 0.75;

/// How many times each field of a record counts: title, summary, text.
const WEIGHTS: [usize; 3] = [3, 2, 1];

/// Folded English and Czech function words, sorted (binary search). Single letters are
/// dropped by length already.
const STOPWORDS: [&str; 48] = [
    "ale", "an", "and", "are", "as", "at", "be", "by", "byl", "bylo", "co", "do", "does", "for",
    "from", "how", "in", "is", "it", "jak", "jako", "je", "jsou", "kdo", "ktera", "ktere", "ktery",
    "na", "nebo", "od", "of", "on", "or", "po", "pro", "proc", "se", "si", "tak", "that", "the",
    "this", "to", "was", "what", "who", "why", "with",
];

/// One ranked record: where it lives, what it is, its score and the query terms it matched.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Hit {
    pub path: String,
    pub id: String,
    pub kind: String,
    pub title: String,
    pub summary: String,
    pub score: f64,
    /// The query's terms found in the record, folded, in the query's order.
    pub matched: Vec<String>,
}

/// The best `limit` records for `query`, best first. A query with no term left after
/// tokenising (empty, all stopwords) matches nothing.
pub fn search(records: &[Record], query: &str, limit: usize) -> Vec<Hit> {
    let mut seen = BTreeSet::new();
    let terms: Vec<String> = tokens(query)
        .into_iter()
        .filter(|t| seen.insert(t.clone()))
        .collect();
    let docs: Vec<(BTreeMap<String, usize>, usize)> = records.iter().map(document).collect();
    let n = docs.len() as f64;
    let avgdl = docs.iter().map(|(_, len)| len).sum::<usize>() as f64 / n.max(1.0);
    let idf: Vec<f64> = terms
        .iter()
        .map(|t| {
            let df = docs.iter().filter(|(tf, _)| tf.contains_key(t)).count() as f64;
            (1.0 + (n - df + 0.5) / (df + 0.5)).ln()
        })
        .collect();
    let mut hits: Vec<Hit> = records
        .iter()
        .zip(&docs)
        .filter_map(|(r, (tf, len))| {
            let mut score = 0.0;
            let mut matched = vec![];
            for (t, idf) in terms.iter().zip(&idf) {
                let Some(&f) = tf.get(t) else { continue };
                let f = f as f64;
                score += idf * f * (K1 + 1.0) / (f + K1 * (1.0 - B + B * *len as f64 / avgdl));
                matched.push(t.clone());
            }
            (!matched.is_empty()).then(|| Hit {
                path: r.path.clone(),
                id: r.id.clone(),
                kind: r.kind.clone(),
                title: r.title.clone(),
                summary: r.summary.clone(),
                score: (score * 10_000.0).round() / 10_000.0,
                matched,
            })
        })
        .collect();
    hits.sort_by(|a, b| {
        b.score
            .total_cmp(&a.score)
            .then_with(|| a.path.cmp(&b.path))
            .then_with(|| a.id.cmp(&b.id))
    });
    hits.truncate(limit);
    hits
}

/// A record's weighted term frequencies and its weighted length.
fn document(r: &Record) -> (BTreeMap<String, usize>, usize) {
    let mut tf = BTreeMap::new();
    let mut len = 0;
    for (field, weight) in [&r.title, &r.summary, &r.text].into_iter().zip(WEIGHTS) {
        for t in tokens(field) {
            *tf.entry(t).or_insert(0) += weight;
            len += weight;
        }
    }
    (tf, len)
}

/// The searchable terms of a text, in order: folded alphanumeric runs of two or more
/// characters that are not stopwords. A combining mark (decomposed input) is dropped and does
/// not split the word it sits in.
pub fn tokens(text: &str) -> Vec<String> {
    let mut out = vec![];
    let mut word = String::new();
    for c in text.chars() {
        if c.is_alphanumeric() {
            fold(c, &mut word);
        } else if !('\u{300}'..='\u{36f}').contains(&c) {
            keep(&mut word, &mut out);
        }
    }
    keep(&mut word, &mut out);
    out
}

fn keep(word: &mut String, out: &mut Vec<String>) {
    let w = std::mem::take(word);
    if w.chars().count() >= 2 && STOPWORDS.binary_search(&w.as_str()).is_err() {
        out.push(w);
    }
}

/// One character lowercased, with the diacritics of Latin-1 and Latin Extended-A folded to
/// their base letters (both cases, so `İ` folds before lowercasing could split it).
fn fold(c: char, out: &mut String) {
    let base = match c {
        'À'..='Å' | 'à'..='å' | 'Ā'..='ą' => "a",
        'Æ' | 'æ' => "ae",
        'Ç' | 'ç' | 'Ć'..='č' => "c",
        'Ð' | 'ð' | 'Ď'..='đ' => "d",
        'È'..='Ë' | 'è'..='ë' | 'Ē'..='ě' => "e",
        'Ĝ'..='ģ' => "g",
        'Ĥ'..='ħ' => "h",
        'Ì'..='Ï' | 'ì'..='ï' | 'Ĩ'..='ı' => "i",
        'Ĳ' | 'ĳ' => "ij",
        'Ĵ' | 'ĵ' => "j",
        'Ķ'..='ĸ' => "k",
        'Ĺ'..='ł' => "l",
        'Ñ' | 'ñ' | 'Ń'..='ŋ' => "n",
        'Ò'..='Ö' | 'Ø' | 'ò'..='ö' | 'ø' | 'Ō'..='ő' => "o",
        'Œ' | 'œ' => "oe",
        'Ŕ'..='ř' => "r",
        'Ś'..='š' | 'ſ' => "s",
        'ß' => "ss",
        'Ţ'..='ŧ' => "t",
        'Þ' | 'þ' => "th",
        'Ù'..='Ü' | 'ù'..='ü' | 'Ũ'..='ų' => "u",
        'Ŵ' | 'ŵ' => "w",
        'Ý' | 'ý' | 'ÿ' | 'Ŷ'..='Ÿ' => "y",
        'Ź'..='ž' => "z",
        _ => {
            out.extend(c.to_lowercase());
            return;
        }
    };
    out.push_str(base);
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rec(path: &str, id: &str, title: &str, summary: &str, text: &str) -> Record {
        Record {
            id: id.into(),
            kind: "context".into(),
            title: title.into(),
            summary: summary.into(),
            text: text.into(),
            path: path.into(),
        }
    }

    fn paths(hits: &[Hit]) -> Vec<&str> {
        hits.iter().map(|h| h.path.as_str()).collect()
    }

    fn fixture() -> Vec<Record> {
        vec![
            rec(
                "adrs/0006.md",
                "adr-0006",
                "SIG is the receptionist",
                "It answers from the layers.",
                "The receptionist answers the owner's questions from the .ai layers.",
            ),
            rec(
                "issues/I007.yaml",
                "I007",
                "Deterministic retrieval",
                "Rank knowledge records with BM25.",
                "Retrieval folds Czech diacritics: rozhodnutí.",
            ),
            rec(
                "knowledge/disk.md",
                "disk",
                "Disk space",
                "du misleads on this machine.",
                "Where the space really is, and the receptionist does not know it.",
            ),
            rec(
                "rules/layers.md",
                "layers",
                "Layers",
                "Each layer adds to its ancestors.",
                "Knowledge records come from every layer.",
            ),
            rec("empty.md", "empty", "Empty", "", ""),
        ]
    }

    #[test]
    fn ranks_by_bm25() {
        let hits = search(&fixture(), "receptionist layers", 10);
        assert_eq!(
            paths(&hits),
            ["adrs/0006.md", "rules/layers.md", "knowledge/disk.md"]
        );
        assert_eq!(hits[0].matched, ["receptionist", "layers"]);
        assert_eq!(hits[2].matched, ["receptionist"]);
        assert!(hits[0].score > hits[1].score && hits[1].score > hits[2].score);
        assert_eq!(
            (hits[0].id.as_str(), hits[0].kind.as_str()),
            ("adr-0006", "context")
        );
        assert_eq!(hits[0].title, "SIG is the receptionist");
        assert_eq!(hits[0].summary, "It answers from the layers.");
        // scores carry at most 4 decimals
        for h in &hits {
            assert_eq!((h.score * 10_000.0).round() / 10_000.0, h.score);
        }
        // a repeated query term counts once
        assert_eq!(
            search(&fixture(), "layers LAYERS receptionist", 10)[0]
                .matched
                .len(),
            2
        );
    }

    #[test]
    fn title_outweighs_text() {
        let records = [
            rec("b.md", "b", "Notes", "", "disk space"),
            rec("a.md", "a", "Disk space", "", "notes"),
        ];
        let hits = search(&records, "disk", 10);
        assert_eq!(paths(&hits), ["a.md", "b.md"]);
        assert!(hits[0].score > hits[1].score);
        let summary = [
            rec("t.md", "t", "Other", "", "disk"),
            rec("s.md", "s", "Other", "disk", ""),
        ];
        assert_eq!(paths(&search(&summary, "disk", 10)), ["s.md", "t.md"]);
    }

    #[test]
    fn diacritics_fold() {
        let hits = search(&fixture(), "rozhodnuti", 10);
        assert_eq!(paths(&hits), ["issues/I007.yaml"]);
        let records = [rec("c.md", "c", "Rozhodnuti soudu", "", "")];
        assert_eq!(search(&records, "ROZHODNUTÍ", 10).len(), 1);
        assert_eq!(
            tokens("Příliš žluťoučký kůň úpěl ďábelské ódy"),
            ["prilis", "zlutoucky", "kun", "upel", "dabelske", "ody"]
        );
        assert_eq!(
            tokens("ÀÆÇÐÈĜĤÌĲĴĶĹÑÒŒŔŚßŢÞÙŴÝŹ İstanbul ſ"),
            ["aaecdeghiijjklnooerssstthuwyz", "istanbul"]
        );
        // a decomposed accent stays inside its word; other scripts are only lowercased
        assert_eq!(tokens("rozhodnu\u{301}ti ΣΟΦΙΑ"), ["rozhodnuti", "σοφια"]);
    }

    #[test]
    fn tokens_drop_short_words_and_stopwords() {
        assert_eq!(tokens("a I/O of the k8s-v2 je_to"), ["k8s", "v2"]);
        assert!(STOPWORDS.windows(2).all(|w| w[0] < w[1]));
        assert!(STOPWORDS.iter().all(|w| tokens(w).is_empty()));
    }

    #[test]
    fn ties_break_by_path_then_id() {
        let records = [
            rec("z.md", "1", "Same", "", "words"),
            rec("m.md", "2", "Same", "", "words"),
            rec("m.md", "1", "Same", "", "words"),
        ];
        let hits = search(&records, "same", 10);
        let order: Vec<(&str, &str)> = hits
            .iter()
            .map(|h| (h.path.as_str(), h.id.as_str()))
            .collect();
        assert_eq!(order, [("m.md", "1"), ("m.md", "2"), ("z.md", "1")]);
        assert!(hits.iter().all(|h| h.score == hits[0].score));
    }

    #[test]
    fn limit_caps_the_hits() {
        assert_eq!(search(&fixture(), "receptionist layers", 2).len(), 2);
        assert!(search(&fixture(), "receptionist", 0).is_empty());
    }

    #[test]
    fn an_empty_or_stopword_query_matches_nothing() {
        assert!(search(&fixture(), "", 10).is_empty());
        assert!(search(&fixture(), "  the and, co je? a ", 10).is_empty());
        assert!(search(&fixture(), "nothingmatches", 10).is_empty());
        assert!(search(&[], "receptionist", 10).is_empty());
    }

    #[test]
    fn a_record_with_an_empty_text_is_found_by_its_title() {
        let hits = search(&fixture(), "empty", 10);
        assert_eq!(paths(&hits), ["empty.md"]);
        assert!(hits[0].score > 0.0);
        let blank = [rec("blank.md", "blank", "", "", "")];
        assert!(search(&blank, "anything", 10).is_empty());
    }
}
