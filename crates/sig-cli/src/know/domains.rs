//! Every layer is in one domain: the first `knowledge.domains` rule (`{glob, domain}`) whose
//! glob matches the repository's path under its root, else `personal`. A domain is one the
//! private config's `domains` declares.
//!
//! A client-class domain (named `client`, or declared with `class: client`) keeps its
//! repositories: a repository a client rule matches is classified to that client and nothing
//! else, so its layer never reaches a public or personal answer (ADR 0006). A configuration
//! that could do otherwise is refused before anything is read.

use crate::config::Config;
use crate::dev::spec::glob;
use sig_core::policy::Domains;

pub const DEFAULT: &str = "personal";

pub fn is_client(domains: &Domains, domain: &str) -> bool {
    domain == "client"
        || domains
            .get(domain)
            .is_some_and(|d| d.class.as_deref() == Some("client"))
}

/// Refuse an unknown domain, and a rule that takes a later client rule's repositories first
/// (judged on the globs themselves: the earlier glob matches the later one's text).
pub fn validate(cfg: &Config) -> Result<(), String> {
    let rules = &cfg.knowledge.domains;
    let declared = |d: &str| cfg.domains.contains_key(d);
    if let Some((i, r)) = rules.iter().enumerate().find(|(_, r)| !declared(&r.domain)) {
        return Err(format!(
            "unknown_domain: knowledge.domains[{i}] names `{}`, which `domains` does not declare",
            r.domain
        ));
    }
    if !declared(DEFAULT) {
        return Err(format!(
            "unknown_domain: the default domain `{DEFAULT}` is not declared in `domains`"
        ));
    }
    for (j, c) in rules.iter().enumerate() {
        if !is_client(&cfg.domains, &c.domain) {
            continue;
        }
        if let Some((i, r)) = rules[..j]
            .iter()
            .enumerate()
            .find(|(_, r)| r.domain != c.domain && glob(&r.glob, &c.glob))
        {
            return Err(format!(
                "client_to_{}: knowledge.domains[{i}] (`{}` -> {}) takes the repositories of \
                 knowledge.domains[{j}] (`{}` -> {}, a client domain) first",
                r.domain, r.glob, r.domain, c.glob, c.domain
            ));
        }
    }
    Ok(())
}

/// The domain of the repository at `repo` (relative to its root), or the refusal when a client
/// rule matches it and the first matching rule names another domain.
pub fn classify(cfg: &Config, repo: &str) -> Result<String, String> {
    let rules = &cfg.knowledge.domains;
    let first = rules
        .iter()
        .find(|r| glob(&r.glob, repo))
        .map_or(DEFAULT, |r| r.domain.as_str());
    if let Some(c) = rules
        .iter()
        .find(|r| is_client(&cfg.domains, &r.domain) && r.domain != first && glob(&r.glob, repo))
    {
        return Err(format!(
            "client_to_{first}: repository {repo} matches `{}` -> {} (a client domain) but an \
             earlier rule classifies it {first}",
            c.glob, c.domain
        ));
    }
    Ok(first.to_string())
}
