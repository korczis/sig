//! The OSINT provider catalogue: `share/osint/providers/*.yaml`, the providers as data that
//! `sig osint` runs and `crates/sig-osint` embeds (`share/osint/README.md`). One file is one
//! provider; the file name is its id. A provider is live unless it says `live: false`. The
//! catalogue is sorted by id.

use crate::fsutil;
use serde::Serialize;
use serde_json::Value;
use std::path::Path;

/// `generated_from` of `api/providers.json`.
pub const GENERATED_FROM: &str = "share/osint/providers/*.yaml (sig-site)";

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Provider {
    pub id: String,
    pub name: String,
    pub country: Option<String>,
    pub region: Option<String>,
    pub category: Option<String>,
    pub features: Vec<String>,
    pub live: bool,
    pub source: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize)]
pub struct Counts {
    pub total: usize,
    pub live: usize,
    pub stub: usize,
}

/// Totals of the catalogue: all, live and stub providers.
pub fn counts(providers: &[Provider]) -> Counts {
    let live = providers.iter().filter(|p| p.live).count();
    Counts {
        total: providers.len(),
        live,
        stub: providers.len() - live,
    }
}

/// The catalogue of the repository at `root`. A directory without providers is an error: the
/// site never publishes an empty catalogue by accident.
pub fn catalogue(root: &Path) -> Result<Vec<Provider>, String> {
    let dir = root.join("share/osint/providers");
    let mut out = Vec::new();
    for file in fsutil::files(&dir, &|n| n.ends_with(".yaml")) {
        let rel = fsutil::rel(&file, root);
        let p = from_yaml(&fsutil::read(&file)?, &rel)?;
        let stem = file
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or_default();
        if p.id != stem {
            return Err(format!("{rel}: id {} is not the file name", p.id));
        }
        out.push(p);
    }
    if out.is_empty() {
        return Err(format!("no provider in {}", dir.display()));
    }
    out.sort_by(|a, b| a.id.cmp(&b.id));
    Ok(out)
}

/// A provider from a `share/osint/providers/<id>.yaml` file.
pub fn from_yaml(text: &str, source: &str) -> Result<Provider, String> {
    let v: Value = serde_yaml::from_str(text).map_err(|e| format!("{source}: {e}"))?;
    let s = |k: &str| v.get(k).and_then(Value::as_str).map(str::to_string);
    let id = s("id").ok_or_else(|| format!("{source}: no id"))?;
    Ok(Provider {
        name: s("name").unwrap_or_else(|| id.clone()),
        country: s("country"),
        region: s("region"),
        category: s("category"),
        features: v
            .get("features")
            .and_then(Value::as_array)
            .map(|a| {
                a.iter()
                    .filter_map(|f| f.as_str().map(str::to_string))
                    .collect()
            })
            .unwrap_or_default(),
        live: v.get("live").and_then(Value::as_bool) != Some(false),
        source: Some(source.into()),
        id,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_live_provider_reads_its_metadata() {
        let p = from_yaml(
            "# a comment\nid: ares\nname: ARES\ncountry: CZ\nregion: Central Europe\n\
             category: business_registry\nfeatures: [entity_search, exact_match]\nlive: true\n\
             search: {routes: []}\n",
            "share/osint/providers/ares.yaml",
        )
        .unwrap();
        assert_eq!(p.id, "ares");
        assert_eq!(p.name, "ARES");
        assert_eq!(p.region.as_deref(), Some("Central Europe"));
        assert_eq!(p.category.as_deref(), Some("business_registry"));
        assert_eq!(p.features, ["entity_search", "exact_match"]);
        assert!(p.live);
        assert_eq!(p.source.as_deref(), Some("share/osint/providers/ares.yaml"));
    }

    #[test]
    fn a_stub_is_not_live_and_a_missing_live_means_live() {
        let stub = from_yaml("id: x\ncountry: CZ\nfeatures:\n- a\nlive: false\n", "x").unwrap();
        assert!(!stub.live);
        assert_eq!(stub.name, "x");
        assert_eq!(stub.region, None);
        assert!(from_yaml("id: y\n", "y").unwrap().live);
    }

    #[test]
    fn a_file_without_an_id_or_with_bad_yaml_is_an_error() {
        assert_eq!(
            from_yaml("name: X\n", "f.yaml").unwrap_err(),
            "f.yaml: no id"
        );
        assert!(from_yaml("id: [", "g.yaml")
            .unwrap_err()
            .starts_with("g.yaml: "));
    }

    #[test]
    fn the_catalogue_is_sorted_and_counted_and_ids_match_file_names() {
        let tmp = tempfile::tempdir().unwrap();
        let dir = tmp.path().join("share/osint/providers");
        assert!(catalogue(tmp.path())
            .unwrap_err()
            .starts_with("no provider in "));
        fsutil::write(&dir.join("b.yaml"), "id: b\nlive: false\n").unwrap();
        fsutil::write(&dir.join("a.yaml"), "id: a\n").unwrap();
        fsutil::write(&dir.join("README.md"), "not a provider").unwrap();
        let c = catalogue(tmp.path()).unwrap();
        assert_eq!(
            c.iter().map(|p| p.id.as_str()).collect::<Vec<_>>(),
            ["a", "b"]
        );
        assert_eq!(
            counts(&c),
            Counts {
                total: 2,
                live: 1,
                stub: 1
            }
        );
        fsutil::write(&dir.join("c.yaml"), "id: d\n").unwrap();
        assert_eq!(
            catalogue(tmp.path()).unwrap_err(),
            "share/osint/providers/c.yaml: id d is not the file name"
        );
    }

    #[test]
    fn this_repository_has_the_live_providers_share_osint_readme_names() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
        let c = catalogue(&root).unwrap();
        let live: Vec<&str> = c.iter().filter(|p| p.live).map(|p| p.id.as_str()).collect();
        assert_eq!(
            live,
            [
                "ares",
                "ares_business",
                "cuzk",
                "dph",
                "justice_cz",
                "res",
                "rzp",
                "sec_edgar",
                "uk_companies_house"
            ]
        );
        assert!(counts(&c).stub > 400);
    }
}
