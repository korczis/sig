#!/usr/bin/env bash
set -euo pipefail

# sccache-only global setup for Kali (Rust + C/C++)
# Idempotent, with backups, tests, and ccache cleanup.

ts(){ date -u "+%Y-%m-%dT%H:%M:%SZ"; }
log(){ printf "[%s] [%s] %s\n" "$(ts)" "$1" "$2"; }
info(){ log INFO "$1"; }
warn(){ log WARN "$1" >&2; }
err(){ log ERROR "$1" >&2; }

detect_rc() {
  local base="${SHELL##*/}"
  case "$base" in zsh) echo "$HOME/.zshrc";; bash) echo "$HOME/.bashrc";; *) warn "Unknown shell '$base' → ~/.bashrc"; echo "$HOME/.bashrc";; esac
}

apt_install(){ sudo apt-get update -y && sudo apt-get install -y --no-install-recommends "$@"; }

ensure_toolchains(){
  if ! command -v gcc >/dev/null 2>&1 || ! command -v g++ >/dev/null 2>&1; then
    info "Installing C/C++ toolchain (build-essential)…"
    apt_install build-essential
  else
    info "C/C++ toolchain OK: gcc $(gcc -dumpversion 2>/dev/null || true), g++ $(g++ -dumpversion 2>/dev/null || true)"
  fi
  if ! command -v cargo >/dev/null 2>&1; then
    info "Installing Rust toolchain (rustc cargo)…"
    apt_install rustc cargo
  else
    info "Rust toolchain OK: $(cargo --version)"
  fi
}

ensure_sccache(){
  if command -v sccache >/dev/null 2>&1; then
    info "sccache present: $(sccache --version)"
    return
  fi
  info "Installing sccache (apt → cargo fallback)…"
  if sudo apt-get install -y --no-install-recommends sccache; then
    info "sccache installed via apt."
  else
    info "Installing sccache via cargo…"
    cargo install sccache --locked
    export PATH="$HOME/.cargo/bin:$PATH"
    info "sccache installed to ~/.cargo/bin"
  fi
}

remove_ccache_path(){
  local rc; rc="$(detect_rc)"
  local marker="Added by setup-cache.sh (ccache PATH)"
  if [ -f "$rc" ] && grep -Fq "/usr/lib/ccache" "$rc"; then
    cp -f "$rc" "$rc.bak.$(date +%s)" || true
    sed -i '/\/usr\/lib\/ccache/d;/setup-cache.sh (ccache PATH)/d' "$rc"
    info "Removed ccache PATH line from $rc"
  else
    info "No ccache PATH modifications found in $rc (good)."
  fi
  # Also drop from current session if present
  if printf "%s" "$PATH" | tr ':' '\n' | grep -Fxq "/usr/lib/ccache"; then
    PATH="$(printf "%s" "$PATH" | awk -v RS=: -v ORS=: '$0!="/usr/lib/ccache" {print}' | sed 's/:$//')"
    export PATH
    info "Removed /usr/lib/ccache from current PATH"
  fi
}

configure_cargo(){
  mkdir -p "$HOME/.cargo"
  local cfg="$HOME/.cargo/config.toml"
  [ -f "$cfg" ] && cp -f "$cfg" "$cfg.bak.$(date +%s)" || true
  touch "$cfg"
  # Remove any prior rustc-wrapper lines, ensure [build] exists, set to sccache
  sed -i '/^[[:space:]]*rustc-wrapper[[:space:]]*=.*/d' "$cfg"
  if ! grep -Eq '^[[:space:]]*\[build\][[:space:]]*$' "$cfg"; then
    printf "[build]\n" >> "$cfg"
  fi
  # Insert (or replace) rustc-wrapper inside [build]
  awk '
    BEGIN{inbuild=0; wrote=0}
    /^\s*\[build\]\s*$/{ print; inbuild=1; next }
    /^\s*\[/{ if(inbuild && !wrote){ print "rustc-wrapper = \"sccache\""; wrote=1 } inbuild=0; print; next }
    { print }
    END{ if(inbuild && !wrote){ print "rustc-wrapper = \"sccache\""; wrote=1 }
         if(!wrote && !inbuild){ print "[build]"; print "rustc-wrapper = \"sccache\"" } }
  ' "$cfg" > "$cfg.tmp.$$" && mv "$cfg.tmp.$$" "$cfg"
  info "Configured Cargo to use sccache:"
  sed -n '1,120p' "$cfg"
}

configure_sccache_config(){
  local dir="$HOME/.config/sccache"
  local file="$dir/config"
  mkdir -p "$dir"
  [ -f "$file" ] && cp -f "$file" "$file.bak.$(date +%s)" || true
  cat > "$file" <<'EOF'
# ~/.config/sccache/config
# Local disk cache; tune size as needed.
[cache.disk]
dir = "~/.cache/sccache"
size = 21474836480

# Examples for remote cache (disabled by default):
# [cache.redis]
# url = "redis://127.0.0.1:6379"
# [cache.s3]
# endpoint = "https://s3.amazonaws.com"
# bucket = "my-sccache-bucket"
# use_ssl = true
EOF
  info "Wrote sccache config at $file"
}

configure_global_env(){
  local rc; rc="$(detect_rc)"
  local marker="Added by setup-sccache-only.sh (global sccache for C/C++)"
  local block='
# Use sccache for C/C++
export CC="sccache gcc"
export CXX="sccache g++"

# Optional: limit / tune sccache
export SCCACHE_CACHE_SIZE="21474836480"
export SCCACHE_DIR="$HOME/.cache/sccache"
'
  # Add once
  if ! grep -Fq "$marker" "$rc" 2>/dev/null; then
    cp -f "$rc" "$rc.bak.$(date +%s)" 2>/dev/null || true
    printf "\n# %s\n%s" "$marker" "$block" >> "$rc"
    info "Appended global sccache env to $rc"
  else
    info "Global sccache env already present in $rc"
  fi
  # Apply to current shell too
  export CC="sccache gcc"
  export CXX="sccache g++"
  export SCCACHE_CACHE_SIZE="21474836480"
  export SCCACHE_DIR="$HOME/.cache/sccache"
}

test_c_via_sccache(){
  info "Testing sccache with C…"
  local td; td="$(mktemp -d)"; pushd "$td" >/dev/null
  printf '#include <stdio.h>\nint main(){puts("C OK");}\n' > t.c
  sccache --stop-server >/dev/null 2>&1 || true
  sccache --start-server >/dev/null 2>&1 || true
  sccache -z || true
  ${CC:-"sccache gcc"} -O2 t.c -o t1
  ${CC:-"sccache gcc"} -O2 t.c -o t1
  info "sccache stats (C):"; sccache -s || true
  ./t1 || true
  popd >/dev/null; rm -rf "$td"
}

test_rust_via_sccache(){
  if ! command -v cargo >/dev/null 2>&1; then
    warn "Skipping Rust test (cargo missing)."; return
  fi
  info "Testing sccache with Rust…"
  local td; td="$(mktemp -d)"; pushd "$td" >/dev/null
  mkdir -p hello/src
  cat > hello/Cargo.toml <<'EOF'
[package]                      # minimal Rust test proj
name = "hello"
version = "0.1.0"
edition = "2021"
EOF
  printf 'fn main(){println!("Rust OK");}\n' > hello/src/main.rs
  pushd hello >/dev/null
  sccache --start-server >/dev/null 2>&1 || true
  cargo clean || true
  cargo build -q
  cargo build -q
  info "sccache stats (Rust):"; sccache -s || true
  ./target/debug/hello || true
  popd >/dev/null; popd >/dev/null; rm -rf "$td"
}

summary(){
  echo
  echo "────────────────────────────────────────────"
  echo "✅ sccache-only Setup Summary"
  echo "• sccache: $(command -v sccache >/dev/null 2>&1 && sccache --version || echo MISSING)"
  echo "• CC / CXX: ${CC:-unset} / ${CXX:-unset}"
  echo "• Cargo wrapper: $(grep -Eq '^\s*\[build\]\s*$' "$HOME/.cargo/config.toml" && grep -Eq '^\s*rustc-wrapper\s*=\s*\"sccache\"' "$HOME/.cargo/config.toml" && echo YES || echo NO)"
  echo "• sccache config: $HOME/.config/sccache/config"
  echo "• cache dir: ${SCCACHE_DIR:-$HOME/.cache/sccache}, size: ${SCCACHE_CACHE_SIZE:-default}"
  echo "────────────────────────────────────────────"
}

main(){
  info "Starting sccache-only setup…"
  ensure_toolchains
  ensure_sccache
  remove_ccache_path
  configure_cargo
  configure_sccache_config
  configure_global_env
  test_c_via_sccache
  test_rust_via_sccache
  summary
  info "Done."
}
main "$@"
