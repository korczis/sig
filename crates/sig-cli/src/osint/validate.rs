//! `sig osint validate [--strict] [--provider ID]`: every provider file under
//! `share/osint/providers/` against the provider contract ([`sig_osint::validate`]), as
//! `mix osint.validate_providers` checked the Elixir modules.
//!
//! Errors always fail (`outcome: failed`, exit 10): a file that does not read as YAML, and
//! everything [`sig_osint::validate::check`] finds. Warnings fail with `--strict`: a generated
//! stub that differs from its regeneration from the Elixir source (`sig osint generate`
//! rewrites it), judged only while those sources exist. `--provider` limits the report to the
//! provider whose id or file name is ID; a selection that matches nothing is a usage error.
//!
//! port: Mix.Tasks.Osint.ValidateProviders

use super::generate::{self, MARKER};
use serde_json::{json, Value};
use sig_osint::validate::{validate, File};
use std::path::Path;

/// The report over the provider files of `share`, the Elixir sources under `from`.
pub fn report(
    share: &Path,
    from: &Path,
    only: Option<&str>,
    strict: bool,
) -> Result<Value, String> {
    let root = share.parent().ok_or("share has no parent")?;
    let dir = share.join("osint/providers");
    let mut files = vec![];
    let mut unreadable = vec![];
    for path in super::files(&dir)? {
        let stem = path
            .file_stem()
            .unwrap_or_default()
            .to_string_lossy()
            .into_owned();
        let text = std::fs::read_to_string(&path).unwrap_or_default();
        match super::read_yaml(&path) {
            Ok(value) => files.push(File {
                stem,
                value,
                generated: text.starts_with(MARKER),
            }),
            Err(e) => unreadable.push((stem, format!("unreadable: {e}"))),
        }
    }
    let mut r = validate(&files, only);
    let selected = |stem: &str| only.is_none_or(|o| o == stem);
    for (stem, e) in unreadable {
        if selected(&stem) {
            r.providers += 1;
            r.errors.push((stem, e));
        }
    }
    if r.providers == 0 {
        return Err(format!(
            "no provider matches {}",
            only.unwrap_or("share/osint/providers")
        ));
    }
    if from.is_dir() {
        let regenerated = generate::generate(root, from)?;
        for f in files.iter().filter(|f| f.generated && selected(&f.stem)) {
            let current =
                std::fs::read_to_string(dir.join(format!("{}.yaml", f.stem))).unwrap_or_default();
            if regenerated.get(&f.stem) != Some(&current) {
                r.warnings.push((f.stem.clone(), "stale_stub".into()));
            }
        }
    }
    let failed = !r.errors.is_empty() || (strict && !r.warnings.is_empty());
    let line = |(s, p): &(String, String)| json!(format!("{s}: {p}"));
    Ok(json!({
        "outcome": if failed { "failed" } else { "completed" },
        "providers": r.providers,
        "stubs": r.stubs,
        "strict": strict,
        "errors": r.errors.iter().map(line).collect::<Vec<_>>(),
        "warnings": r.warnings.iter().map(line).collect::<Vec<_>>(),
        "summary": format!("{} providers ({} stubs): {} errors, {} warnings",
            r.providers, r.stubs, r.errors.len(), r.warnings.len()),
    }))
}

pub fn main(share: &Path, args: &[String]) -> Result<Value, String> {
    let root = share.parent().ok_or("share has no parent")?;
    let from = super::flag(args, "--from")
        .map(Into::into)
        .unwrap_or_else(|| root.join("lib/sig/osint/providers"));
    let only = super::flag(args, "--provider");
    report(share, &from, only.as_deref(), super::has(args, "--strict"))
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;

    fn a(v: &[&str]) -> Vec<String> {
        v.iter().map(|x| x.to_string()).collect()
    }

    #[test]
    fn the_repositorys_providers_keep_the_contract() {
        let share = PathBuf::from(concat!(env!("CARGO_MANIFEST_DIR"), "/../../share"));
        let out = main(&share, &a(&["validate", "--strict"])).unwrap();
        assert_eq!(out["outcome"], "completed", "{out}");
        assert_eq!(out["errors"], json!([]));
        assert!(out["providers"].as_u64().unwrap() > 400);
        let one = main(&share, &a(&["validate", "--provider", "ares"])).unwrap();
        assert_eq!(
            (one["providers"].clone(), one["stubs"].clone()),
            (json!(1), json!(0))
        );
        assert!(main(&share, &a(&["validate", "--provider", "nope"])).is_err());
    }

    #[test]
    fn reports_errors_and_strict_warnings() {
        let tmp = tempfile::tempdir().unwrap();
        let share = tmp.path().join("share");
        let dir = share.join("osint/providers");
        std::fs::create_dir_all(&dir).unwrap();
        let stub = "id: good\nname: Good\ncountry: CZ\nprimary: false\npriority: 5\n\
                    reliability: 0.5\nfeatures: []\nlive: false\n";
        std::fs::write(dir.join("good.yaml"), format!("{MARKER}\n{stub}")).unwrap();
        std::fs::write(dir.join("bad.yaml"), "id: [unclosed\n").unwrap();
        let out = main(&share, &a(&["validate"])).unwrap();
        assert_eq!(out["outcome"], "failed");
        assert_eq!(out["providers"], 2);
        assert!(out["errors"][0]
            .as_str()
            .unwrap()
            .starts_with("bad: unreadable"));

        std::fs::remove_file(dir.join("bad.yaml")).unwrap();
        assert_eq!(
            main(&share, &a(&["validate"])).unwrap()["outcome"],
            "completed"
        );
        // an Elixir source that regenerates the stub differently makes it stale
        let from = tmp.path().join("lib/sig/osint/providers");
        std::fs::create_dir_all(&from).unwrap();
        std::fs::write(
            from.join("good.ex"),
            format!(
                "{}\ndefmodule Sig.OSINT.Providers.Good do\n  def provider_info do\n    \
                 %{{id: :good, name: \"Good\", country: \"CZ\", primary: false, priority: 6,\n      \
                 reliability: 0.5, features: [], live: false}}\n  end\nend\n",
                generate::ELIXIR_MARKER
            ),
        )
        .unwrap();
        let lenient = main(&share, &a(&["validate"])).unwrap();
        assert_eq!(lenient["outcome"], "completed");
        assert_eq!(lenient["warnings"], json!(["good: stale_stub"]));
        let strict = main(&share, &a(&["validate", "--strict"])).unwrap();
        assert_eq!(strict["outcome"], "failed");
    }
}
