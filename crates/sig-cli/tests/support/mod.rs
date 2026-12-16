//! Stand-ins for SIG's two external capabilities, for the tests that run the host's own code
//! where the real ones are absent (a hosted CI runner has neither): `majordomus.sh` answers the
//! majordomus subcommands the host calls, and `algoglyph-mcp.sh` is an MCP server over stdio
//! whose topological sort is Kahn's algorithm in awk. Each can be told to misbehave through
//! the environment (`FAKE_MJ_REFUSE`, `FAKE_ALGOGLYPH`), so the host's refusals run too.
//! `tests/e2e.rs` runs the same intents against the real Majordomus and AlgoGlyph.

#![allow(dead_code)]

use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

pub const SHARE: &str = concat!(env!("CARGO_MANIFEST_DIR"), "/../../share");

const MAJORDOMUS: &str = include_str!("majordomus.sh");
const ALGOGLYPH: &str = include_str!("algoglyph-mcp.sh");

/// The installed stand-ins: two executables and the AlgoGlyph install manifest that lists the
/// server with its digest, as `algoglyph.install/v1` does.
pub struct Fakes {
    pub majordomus: PathBuf,
    pub algoglyph: PathBuf,
    pub manifest: PathBuf,
}

/// Write both stand-ins into `dir`, executable, with the manifest beside them.
pub fn install(dir: &Path) -> Fakes {
    std::fs::create_dir_all(dir).unwrap();
    let exe = |name: &str, text: &str| {
        let p = dir.join(name);
        std::fs::write(&p, text).unwrap();
        std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o755)).unwrap();
        p
    };
    let majordomus = exe("majordomus", MAJORDOMUS);
    let algoglyph = exe("algoglyph-mcp", ALGOGLYPH);
    let manifest = dir.join("manifest.json");
    let files = serde_json::json!([{"name": "algoglyph-mcp",
        "sha256": sig_core::sha256_hex(ALGOGLYPH.as_bytes())}]);
    let m = serde_json::json!({"schema": "algoglyph.install/v1", "revision": "fake",
        "files": files});
    std::fs::write(&manifest, m.to_string()).unwrap();
    Fakes {
        majordomus,
        algoglyph,
        manifest,
    }
}

/// A directory holding only a stand-in `asdf` that answers `--version`, for a `PATH`. A
/// toolchain pin depends on `provider:asdf`, which `sig dev verify` probes with
/// `asdf --version`; with the stand-in a pin verifies by its install directory on a machine
/// without asdf (a hosted CI runner) as it does on one with it.
pub fn asdf(dir: &Path) -> PathBuf {
    std::fs::create_dir_all(dir).unwrap();
    let p = dir.join("asdf");
    std::fs::write(&p, "#!/bin/sh\necho 'asdf (stand-in)'\n").unwrap();
    std::fs::set_permissions(&p, std::fs::Permissions::from_mode(0o755)).unwrap();
    dir.to_path_buf()
}

/// `text` with every `from` replaced by `to`; `from` must occur, so a change to the example
/// configuration fails here instead of leaving a real capability in a test's configuration.
fn swap(text: &str, from: &str, to: &str) -> String {
    assert!(
        text.contains(from),
        "the example configuration has no {from:?}"
    );
    text.replace(from, to)
}

/// The example configuration with both capabilities, and the source that asks Majordomus for
/// its version, pointed at the stand-ins.
pub fn config(f: &Fakes) -> String {
    let text = std::fs::read_to_string(Path::new(SHARE).join("config.example.yaml")).unwrap();
    let mj = f.majordomus.display();
    let text = swap(
        &text,
        "    command: majordomus\n",
        &format!("    command: \"{mj}\"\n"),
    );
    let text = swap(
        &text,
        "command: [majordomus, --version]",
        &format!("command: [\"{mj}\", --version]"),
    );
    swap(
        &text,
        "    command: node\n    args: [\"~/.local/share/algoglyph/current/algoglyph-mcp.mjs\"]\n\
         \x20   manifest: \"~/.local/share/algoglyph/current/manifest.json\"\n",
        &format!(
            "    command: \"{}\"\n    manifest: \"{}\"\n",
            f.algoglyph.display(),
            f.manifest.display()
        ),
    )
}
