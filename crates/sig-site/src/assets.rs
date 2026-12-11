//! The site's files that are not pages: the stylesheet compiled by the pinned tailwind CLI
//! with the Flowbite plugin (`assets/css/site.css`, `scripts/tailwind.sh`), Flowbite's own
//! built bundle, the site's scripts (`assets/js/site/`), Swagger UI from `swagger-ui-dist`,
//! `sig_core.wasm` built by `scripts/wasm.sh`, the federation data the wasm demo reads, and
//! the ExDoc output.
//!
//! Every script is served from the site itself: no CDN.

use crate::fsutil;
use serde::Serialize;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::path::Path;
use std::process::Command;

/// Swagger UI, served from the site under `api/swagger-ui/` for the API page
/// (`templates/api.html.jinja`, `assets/js/site/swagger-init.js`): the Phoenix app's `/swagger`
/// page, which loaded it from a CDN, over the static API's `api/openapi.json`, with "Try it
/// out" on its GET operations (every one: a static file answers nothing else).
///
/// port: SigWeb.SwaggerController, SigWeb.SwaggerHTML
const SWAGGER_FILES: [&str; 2] = ["swagger-ui-bundle.js", "swagger-ui.css"];

/// The wasm module the site serves.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Wasm {
    pub bytes: usize,
    pub sha256: String,
}

/// The project version ExDoc documents: `version:` of `mix.exs` while the Elixir application
/// exists, else this crate's.
pub fn project_version(root: &Path) -> Result<String, String> {
    let mix = root.join("mix.exs");
    if !mix.exists() {
        return Ok(env!("CARGO_PKG_VERSION").into());
    }
    let text = fsutil::read(&mix)?;
    regex::Regex::new(r#"(?m)^\s*version:\s*"([^"]+)""#)
        .unwrap()
        .captures(&text)
        .map(|c| c[1].to_string())
        .ok_or_else(|| format!("{}: no version", mix.display()))
}

/// Copies the ExDoc output in `source` (written by `mix docs`) to `dest`, and writes the
/// `docs_config.js` every ExDoc page loads (hexdocs serves it; ExDoc does not write it): one
/// version, the project's, at `url`.
pub fn copy_docs(source: &Path, dest: &Path, url: &str, version: &str) -> Result<(), String> {
    if !source.join("index.html").is_file() {
        return Err(format!(
            "no ExDoc output in {}: run `mix docs` first",
            source.display()
        ));
    }
    fsutil::copy_tree(source, dest)?;
    // the key order ExDoc's own docs_config.js has
    let nodes = format!(
        "[{{\"version\":{},\"url\":{}}}]",
        json!(format!("v{version}")),
        json!(url)
    );
    fsutil::write(
        &dest.join("docs_config.js"),
        format!("var versionNodes = {nodes};\n"),
    )
}

/// Compiles `assets/css/site.css` into `<out>/assets/site.css` with the pinned tailwind CLI
/// (`scripts/tailwind.sh` fetches the version `.tailwind-version` names and checks its
/// checksum).
pub fn stylesheet(root: &Path, out: &Path) -> Result<(), String> {
    let css = out.join("assets/site.css");
    fsutil::mkdir(css.parent().unwrap())?;
    run(
        root,
        "scripts/tailwind.sh",
        &[
            "--input=assets/css/site.css".into(),
            format!("--output={}", css.display()),
            "--minify".into(),
        ],
    )
}

/// Copies the scripts: Flowbite's bundle and the site's own to `<out>/assets/`, Swagger UI to
/// `<out>/api/swagger-ui/`. The packages come from `yarn install` in `assets/`.
pub fn scripts(root: &Path, out: &Path) -> Result<(), String> {
    let modules = root.join("assets/node_modules");
    if !modules.join("swagger-ui-dist").is_dir() {
        return Err(format!(
            "{} lacks the site's packages: run `yarn install` in assets/",
            modules.display()
        ));
    }
    fsutil::copy_into(
        &modules.join("flowbite/dist/flowbite.min.js"),
        &out.join("assets"),
    )?;
    let own = fsutil::files(&root.join("assets/js/site"), &|n| {
        n.ends_with(".js") || n.ends_with(".mjs")
    });
    for file in own {
        fsutil::copy_into(&file, &out.join("assets/site"))?;
    }
    for file in SWAGGER_FILES {
        fsutil::copy_into(
            &modules.join("swagger-ui-dist").join(file),
            &out.join("api/swagger-ui"),
        )?;
    }
    Ok(())
}

/// Builds `sig_core.wasm` with `scripts/wasm.sh` (which also proves its C ABI in Node) and
/// copies it to `<out>/wasm/`. Returns its size and SHA-256.
pub fn wasm(root: &Path, out: &Path) -> Result<Wasm, String> {
    run(root, "scripts/wasm.sh", &[])?;
    let module = root.join("dist/sig_core.wasm");
    fsutil::copy_into(&module, &out.join("wasm"))?;
    let bytes = std::fs::read(&module).map_err(|e| format!("{}: {e}", module.display()))?;
    Ok(Wasm {
        bytes: bytes.len(),
        sha256: hex(&Sha256::digest(&bytes)),
    })
}

/// Runs a repository script with `sh`; its output is the error when it fails.
fn run(root: &Path, script: &str, args: &[String]) -> Result<(), String> {
    let out = Command::new("sh")
        .arg(script)
        .args(args)
        .current_dir(root)
        .output()
        .map_err(|e| format!("{script}: {e}"))?;
    if out.status.success() {
        Ok(())
    } else {
        Err(format!(
            "{script} failed:\n{}{}",
            String::from_utf8_lossy(&out.stdout),
            String::from_utf8_lossy(&out.stderr)
        ))
    }
}

/// The detectors and secret-name patterns of `share/dev/federation.yaml`, the data `sig dev`
/// gives the core's `dev.envrc` operation, so the demo classifies a line as `sig dev` does.
pub fn federation(root: &Path) -> Result<Value, String> {
    let file = root.join("share/dev/federation.yaml");
    let data: Value = serde_yaml::from_str(&fsutil::read(&file)?)
        .map_err(|e| format!("{}: {e}", file.display()))?;
    let detectors: Vec<Value> = data["providers"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|p| p.get("id").is_some() && p.get("detect").is_some())
        .map(|p| json!({"provider": p["id"], "pattern": p["detect"], "class": p["class"]}))
        .collect();
    Ok(json!({"secret_vars": data["secret_vars"], "detectors": detectors}))
}

pub fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_missing_exdoc_output_fails_with_the_remedy() {
        let tmp = tempfile::tempdir().unwrap();
        let e =
            copy_docs(&tmp.path().join("nowhere"), &tmp.path().join("x"), "/", "1").unwrap_err();
        assert!(e.contains("run `mix docs` first"), "{e}");
    }

    #[test]
    fn docs_are_copied_with_their_version_config() {
        let tmp = tempfile::tempdir().unwrap();
        let src = tmp.path().join("doc");
        fsutil::write(&src.join("index.html"), "<p>i</p>").unwrap();
        fsutil::write(&src.join("dist/app.js"), "x").unwrap();
        let dest = tmp.path().join("out/docs/api");
        copy_docs(&src, &dest, "/sig/docs/api/", "0.2.2").unwrap();
        assert!(dest.join("dist/app.js").is_file());
        assert_eq!(
            fsutil::read(&dest.join("docs_config.js")).unwrap(),
            "var versionNodes = [{\"version\":\"v0.2.2\",\"url\":\"/sig/docs/api/\"}];\n"
        );
    }

    #[test]
    fn missing_site_packages_fail_with_the_remedy() {
        let tmp = tempfile::tempdir().unwrap();
        let e = scripts(tmp.path(), &tmp.path().join("y")).unwrap_err();
        assert!(e.contains("run `yarn install` in assets/"), "{e}");
    }

    #[test]
    fn a_failing_script_fails_with_its_log() {
        let tmp = tempfile::tempdir().unwrap();
        fsutil::write(
            &tmp.path().join("scripts/wasm.sh"),
            "echo no cargo here; exit 2\n",
        )
        .unwrap();
        let e = wasm(tmp.path(), &tmp.path().join("z")).unwrap_err();
        assert!(
            e.starts_with("scripts/wasm.sh failed:\nno cargo here"),
            "{e}"
        );
        assert!(run(Path::new("/nonexistent-dir"), "x.sh", &[]).is_err());
    }

    #[test]
    fn the_project_version_comes_from_mix_exs_else_this_crate() {
        let tmp = tempfile::tempdir().unwrap();
        assert_eq!(
            project_version(tmp.path()).unwrap(),
            env!("CARGO_PKG_VERSION")
        );
        fsutil::write(
            &tmp.path().join("mix.exs"),
            "  def project do\n    [version: \"9\"]\n",
        )
        .unwrap();
        assert!(project_version(tmp.path())
            .unwrap_err()
            .contains("no version"));
        fsutil::write(
            &tmp.path().join("mix.exs"),
            "[\n      version: \"1.2.3\",\n]\n",
        )
        .unwrap();
        assert_eq!(project_version(tmp.path()).unwrap(), "1.2.3");
    }

    #[test]
    fn federation_keeps_detectors_and_secret_names() {
        let root = Path::new(env!("CARGO_MANIFEST_DIR")).join("../..");
        let f = federation(&root).unwrap();
        let detectors = f["detectors"].as_array().unwrap();
        assert!(detectors.iter().any(|d| d["provider"] == "keychain"));
        assert!(!f["secret_vars"].as_array().unwrap().is_empty());
    }
}
