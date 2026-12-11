//! File helpers with the path in every error, and the repository walk the scanners share.

use std::path::{Path, PathBuf};

pub fn mkdir(dir: &Path) -> Result<(), String> {
    std::fs::create_dir_all(dir).map_err(|e| format!("{}: {e}", dir.display()))
}

pub fn read(file: &Path) -> Result<String, String> {
    std::fs::read_to_string(file).map_err(|e| format!("{}: {e}", file.display()))
}

/// Writes a file, creating its directory.
pub fn write(file: &Path, data: impl AsRef<[u8]>) -> Result<(), String> {
    if let Some(dir) = file.parent() {
        mkdir(dir)?;
    }
    std::fs::write(file, data).map_err(|e| format!("{}: {e}", file.display()))
}

/// Copies a file into `dir` under its own name.
pub fn copy_into(file: &Path, dir: &Path) -> Result<(), String> {
    mkdir(dir)?;
    let name = file
        .file_name()
        .ok_or_else(|| format!("{}: not a file", file.display()))?;
    std::fs::copy(file, dir.join(name)).map_err(|e| format!("{}: {e}", file.display()))?;
    Ok(())
}

/// Copies a directory tree.
pub fn copy_tree(from: &Path, to: &Path) -> Result<(), String> {
    mkdir(to)?;
    let entries = std::fs::read_dir(from).map_err(|e| format!("{}: {e}", from.display()))?;
    for entry in entries {
        let entry = entry.map_err(|e| e.to_string())?;
        let dest = to.join(entry.file_name());
        let kind = entry.file_type().map_err(|e| e.to_string())?;
        if kind.is_dir() {
            copy_tree(&entry.path(), &dest)?;
        } else {
            std::fs::copy(entry.path(), &dest)
                .map_err(|e| format!("{}: {e}", entry.path().display()))?;
        }
    }
    Ok(())
}

/// Every regular file under `dir` whose name satisfies `keep`, sorted; entries whose name
/// starts with a dot are skipped (as Elixir's `Path.wildcard/1` does), symbolic links are
/// not followed. A missing directory has no files.
pub fn files(dir: &Path, keep: &dyn Fn(&str) -> bool) -> Vec<PathBuf> {
    let mut found = vec![];
    walk(dir, keep, true, &mut found);
    found.sort();
    found
}

/// Like [`files`], dot entries included (for the built site, whose `.nojekyll` and rustdoc
/// files are all served).
pub fn all_files(dir: &Path, keep: &dyn Fn(&str) -> bool) -> Vec<PathBuf> {
    let mut found = vec![];
    walk(dir, keep, false, &mut found);
    found.sort();
    found
}

fn walk(dir: &Path, keep: &dyn Fn(&str) -> bool, skip_dot: bool, found: &mut Vec<PathBuf>) {
    let Ok(entries) = std::fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let name = entry.file_name().to_string_lossy().into_owned();
        if skip_dot && name.starts_with('.') {
            continue;
        }
        let Ok(kind) = entry.file_type() else {
            continue;
        };
        if kind.is_dir() {
            walk(&entry.path(), keep, skip_dot, found);
        } else if kind.is_file() && keep(&name) {
            found.push(entry.path());
        }
    }
}

/// `path` relative to `root`, with `/` separators.
pub fn rel(path: &Path, root: &Path) -> String {
    path.strip_prefix(root)
        .unwrap_or(path)
        .components()
        .map(|c| c.as_os_str().to_string_lossy().into_owned())
        .collect::<Vec<_>>()
        .join("/")
}
