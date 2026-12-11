//! Embed every provider definition (`share/osint/providers/<id>.yaml`) as one JSON array, in
//! file-name order, so the core (and the wasm32 module) holds the registry without I/O. The
//! prose (`doc`) is for readers of the files and stays out of the module.

use std::path::Path;

fn main() {
    let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../share/osint/providers");
    println!("cargo:rerun-if-changed={}", dir.display());
    let mut files: Vec<_> = std::fs::read_dir(&dir)
        .map(|it| it.flatten().map(|e| e.path()).collect())
        .unwrap_or_default();
    files.retain(|p| p.extension().is_some_and(|x| x == "yaml"));
    files.sort();
    let mut all = Vec::with_capacity(files.len());
    for path in &files {
        println!("cargo:rerun-if-changed={}", path.display());
        let text = std::fs::read_to_string(path).expect("a provider file");
        let mut yaml: serde_yaml::Value =
            serde_yaml::from_str(&text).unwrap_or_else(|e| panic!("{}: {e}", path.display()));
        yaml.apply_merge()
            .unwrap_or_else(|e| panic!("{}: {e}", path.display()));
        let mut value =
            serde_json::to_value(yaml).unwrap_or_else(|e| panic!("{}: {e}", path.display()));
        if let Some(m) = value.as_object_mut() {
            m.remove("doc");
        }
        all.push(value);
    }
    let out = Path::new(&std::env::var("OUT_DIR").unwrap()).join("providers.json");
    std::fs::write(out, serde_json::to_string(&all).unwrap()).unwrap();
}
