//! Globs over dotted module names (`Sig.OSINT.**`), as port markers use them.
//!
//! A pattern is split on `.`. A `**` segment matches zero or more whole segments,
//! so `Sig.OSINT.**` matches `Sig.OSINT` and every module under it; a `*` inside a segment
//! matches any run of characters within that segment, so `Sig.*Live` matches `Sig.ChatLive`
//! but not `Sig.Chat.Live`.

/// Does the module name `name` match `pattern`?
pub fn module(pattern: &str, name: &str) -> bool {
    let p: Vec<&str> = pattern.split('.').collect();
    let n: Vec<&str> = name.split('.').collect();
    segments(&p, &n)
}

fn segments(p: &[&str], n: &[&str]) -> bool {
    match p.split_first() {
        None => n.is_empty(),
        Some((&"**", rest)) => (0..=n.len()).any(|i| segments(rest, &n[i..])),
        Some((head, rest)) => match n.split_first() {
            Some((first, tail)) => segment(head, first) && segments(rest, tail),
            None => false,
        },
    }
}

/// `*` matches any run of characters (possibly empty) within one segment.
fn segment(p: &str, s: &str) -> bool {
    let parts: Vec<&str> = p.split('*').collect();
    if parts.len() == 1 {
        return p == s;
    }
    let (first, last) = (parts[0], parts[parts.len() - 1]);
    if !s.starts_with(first) || s.len() < first.len() + last.len() || !s.ends_with(last) {
        return false;
    }
    let mut rest = &s[first.len()..s.len() - last.len()];
    for mid in &parts[1..parts.len() - 1] {
        match rest.find(mid) {
            Some(i) => rest = &rest[i + mid.len()..],
            None => return false,
        }
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn double_star_matches_the_root_and_every_descendant() {
        assert!(module("Sig.OSINT.**", "Sig.OSINT"));
        assert!(module("Sig.OSINT.**", "Sig.OSINT.Providers.Ares"));
        assert!(!module("Sig.OSINT.**", "Sig.OSINTX"));
        assert!(!module("Sig.OSINT.**", "Sig"));
        assert!(module("**", "Anything.At.All"));
        assert!(module("Sig.**.Index", "Sig.Labs.Live.Index"));
        assert!(module("Sig.**.Index", "Sig.Index"));
    }

    #[test]
    fn single_star_stays_within_a_segment() {
        assert!(module("Sig.*Live", "Sig.ChatLive"));
        assert!(module("Sig.*Live", "Sig.Live"));
        assert!(!module("Sig.*Live", "Sig.Chat.Live"));
        assert!(module("Sig.*", "Sig.Chat"));
        assert!(!module("Sig.*", "Sig"));
        assert!(module("Mix.Tasks.Adr*", "Mix.Tasks.Adr"));
        assert!(module("A*B*C", "AxxBxxC"));
        assert!(!module("A*B*C", "AxxC"));
        assert!(!module("AB*BA", "ABA"));
    }

    #[test]
    fn exact_patterns() {
        assert!(module("Sig.Application", "Sig.Application"));
        assert!(!module("Sig.Application", "Sig.Application.Child"));
    }
}
