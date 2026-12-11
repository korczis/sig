//! What a query is: an IČO (with its mod-11 check digit), a Czech VAT number (DIČ), an
//! e-mail, a URL, a phone number, an address or a name. The classification of
//! `Sig.OSINT.UnifiedSearch` (`detect_and_normalize_input/1`), plus the IČO checksum.

use regex::Regex;
use serde::Serialize;

/// The class of a query and what it carries.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Normalized {
    /// `ico`, `dic`, `email`, `url`, `phone`, `address`, `name` or `empty`.
    #[serde(rename = "type")]
    pub kind: String,
    /// The trimmed query.
    pub value: String,
    /// `CZ` for an IČO or a DIČ.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub region: Option<String>,
    /// The IČO an IČO or a legal person's DIČ names.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub ico: Option<String>,
    /// Whether that IČO's check digit is right.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub ico_checksum: Option<bool>,
}

/// Whether `ico` is 8 digits (what ARES accepts).
pub fn ico_format(ico: &str) -> bool {
    ico.len() == 8 && ico.bytes().all(|b| b.is_ascii_digit())
}

/// Whether the eighth digit of an 8-digit IČO is its check digit: the weighted sum of the
/// first seven (weights 8 down to 2) modulo 11 gives `(11 - r) % 10`.
pub fn ico_checksum(ico: &str) -> bool {
    if !ico_format(ico) {
        return false;
    }
    let d: Vec<u32> = ico.bytes().map(|b| (b - b'0') as u32).collect();
    let sum: u32 = (0..7).map(|i| d[i] * (8 - i as u32)).sum();
    (11 - sum % 11) % 10 == d[7]
}

/// Classify a query, as `Sig.OSINT.UnifiedSearch` does, in its order.
pub fn normalize(query: &str) -> Normalized {
    let value = query.trim().to_string();
    let re = |p: &str| Regex::new(p).expect("a query pattern");
    let mut n = Normalized {
        kind: String::new(),
        value: value.clone(),
        region: None,
        ico: None,
        ico_checksum: None,
    };
    let with_ico = |n: &mut Normalized, ico: &str| {
        n.region = Some("CZ".into());
        n.ico = Some(ico.to_string());
        n.ico_checksum = Some(ico_checksum(ico));
    };
    n.kind = if value.is_empty() {
        "empty"
    } else if ico_format(&value) {
        with_ico(&mut n, &value);
        "ico"
    } else if re(r"^CZ\d{8,10}$").is_match(&value) {
        n.region = Some("CZ".into());
        if value.len() == 10 {
            with_ico(&mut n, &value[2..]);
        }
        "dic"
    } else if re(r"^[^@\s]+@[^@\s]+\.[^@\s]+$").is_match(&value) {
        "email"
    } else if re(r"^https?://").is_match(&value) {
        "url"
    } else if re(r"^\+?[\d\s\-()]{7,}$").is_match(&value) {
        "phone"
    } else if re(r"(?i)\b(street|st|avenue|ave|road|rd|boulevard|blvd|ulice|náměstí)\b")
        .is_match(&value)
    {
        "address"
    } else {
        "name"
    }
    .into();
    n
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ico_check_digit() {
        for ok in ["00177041", "27074358", "45274649", "25596641"] {
            assert!(ico_checksum(ok), "{ok}");
        }
        for bad in ["12345678", "00177042", "1234567", "abcdefgh", ""] {
            assert!(!ico_checksum(bad), "{bad}");
        }
    }

    #[test]
    fn classifies_like_unified_search() {
        let kind = |q: &str| normalize(q).kind;
        assert_eq!(kind(" 00177041 "), "ico");
        assert_eq!(normalize("00177041").ico_checksum, Some(true));
        assert_eq!(normalize("12345678").ico_checksum, Some(false));
        assert_eq!(kind("CZ00177041"), "dic");
        assert_eq!(normalize("CZ00177041").ico.as_deref(), Some("00177041"));
        assert_eq!(normalize("CZ7103192745").ico, None);
        assert_eq!(kind("a@b.cz"), "email");
        assert_eq!(kind("https://x.cz"), "url");
        assert_eq!(kind("+420 123 456 789"), "phone");
        assert_eq!(kind("Václavské náměstí 1"), "address");
        assert_eq!(kind("Škoda Auto"), "name");
        assert_eq!(kind("  "), "empty");
    }
}
