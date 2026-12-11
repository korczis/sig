//! The OSINT page (`osint/`): the unified registry search, run in the reader's browser on
//! sig-osint inside `sig_core.wasm` (`assets/js/site/osint.js` drives it).
//!
//! `SigWeb.OsintLive.Index` listed the providers with region and category filters, searched
//! one provider, looked an entity up and showed the activity of the session;
//! `SigWeb.OSINTLive.Search` searched many providers at once with a name, ID and address,
//! chose providers (all, none, primary, by region and category) and exported the results as
//! JSON and CSV. The page does all of that through the `osint.*` operations, the browser
//! making the requests the plans name. What needed the server is left out, with its reason:
//! the health check probed providers from the node (production health is the Playwright
//! check); semantic and hybrid search and their fusion strategies called an embedding model
//! the static site does not have; the PDF export rendered on the server; a provider that
//! needs an API key (UK Companies House) answers `api_key_missing`, as no key belongs in a
//! public page.
//!
//! port: SigWeb.OsintLive.**, SigWeb.OSINTLive.**

use crate::pages::Ctx;
use serde::Serialize;

/// What the page renders from: the catalogue's totals and the values of its filters.
#[derive(Debug, Serialize)]
pub struct View {
    pub total: usize,
    pub live: usize,
    /// `[value, label]` options: the value lowercase, as the script compares it.
    pub regions: Vec<(String, String)>,
    pub categories: Vec<(String, String)>,
}

fn options(values: impl Iterator<Item = String>) -> Vec<(String, String)> {
    let mut v: Vec<String> = values.collect();
    v.sort();
    v.dedup();
    v.into_iter().map(|x| (x.to_lowercase(), x)).collect()
}

pub fn view(ctx: &Ctx) -> View {
    let p = &ctx.facts.providers;
    View {
        total: p.len(),
        live: p.iter().filter(|p| p.live).count(),
        regions: options(p.iter().filter_map(|p| p.region.clone())),
        categories: options(p.iter().filter_map(|p| p.category.clone())),
    }
}
