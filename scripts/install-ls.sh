#!/usr/bin/env bash
set -euo pipefail

# ─────────────────────────────────────────────────────────────
# Zed Language Servers — Kali Linux Installer
# - Installs prereqs (apt)
# - Installs language servers (mix, npm, pipx, cargo, go)
# - Adds PATH exports to ~/.zshrc and ~/.bashrc
# - Safe to re-run (idempotent-ish)
# Usage:
#   ./install-ls.sh --all
#   ./install-ls.sh --elixir --python --ts --rust --go --infra --extra
# ─────────────────────────────────────────────────────────────

# ---------- config ----------
APT_PKGS=(git curl wget unzip build-essential pkg-config ca-certificates)
APT_PKGS_LANG=(elixir erlang-dev erlang-tools nodejs npm python3 python3-pip python3-venv golang lua-language-server)
# Note: We'll install Rust via rustup (preferred) rather than apt.

NPM_PKGS_GLOBAL=(
  # JS/TS
  typescript typescript-language-server prettier
  # Linting/infra
  vscode-langservers-extracted        # html/css/json language servers
  yaml-language-server
  bash-language-server
  dockerfile-language-server-nodejs
  vscode-eslint-language-server
)

PIPX_PKGS=(ruff-lsp)

CARGO_PKGS=( )
GO_TOOLS=( "golang.org/x/tools/gopls@latest" "github.com/hashicorp/terraform-ls@latest" )

# marksman (Markdown LSP) prebuilt binary URL (x64)
MARKSMAN_URL="https://github.com/artempyanykh/marksman/releases/latest/download/marksman-linux-x64"
MARKSMAN_BIN="/usr/local/bin/marksman"

# typst-lsp (optional, via cargo git)
TYPST_LSP_GIT="https://github.com/nvarner/typst-lsp"
TYPST_LSP_BIN="$HOME/.cargo/bin/typst-lsp"

# ---------- flags ----------
DO_ELIXIR=false
DO_PYTHON=false
DO_TS=false
DO_RUST=false
DO_GO=false
DO_INFRA=false
DO_EXTRA=false
DO_ALL=false

for arg in "$@"; do
  case "$arg" in
    --all) DO_ALL=true ;;
    --elixir) DO_ELIXIR=true ;;
    --python) DO_PYTHON=true ;;
    --ts|--javascript) DO_TS=true ;;
    --rust) DO_RUST=true ;;
    --go) DO_GO=true ;;
    --infra) DO_INFRA=true ;;
    --extra) DO_EXTRA=true ;;
    -h|--help)
      cat <<'USAGE'
Zed LSP installer for Kali Linux

Flags:
  --all        Install everything
  --elixir     Elixir (next_ls)
  --python     Python (pyright, ruff-lsp)
  --ts         TypeScript/JavaScript (tsserver, prettier, eslint)
  --rust       Rust (rust-analyzer)
  --go         Go (gopls)
  --infra      Infra (bash-ls, yaml-ls, json/html/css LS, dockerfile LS, terraform-ls)
  --extra      Extras (marksman, typst-lsp, lua-language-server already via apt)
USAGE
      exit 0
      ;;
  esac
done

if ! $DO_ELIXIR && ! $DO_PYTHON && ! $DO_TS && ! $DO_RUST && ! $DO_GO && ! $DO_INFRA && ! $DO_EXTRA && ! $DO_ALL; then
  echo "No flags specified. Use --all or see --help."
  exit 1
fi

if $DO_ALL; then
  DO_ELIXIR=true
  DO_PYTHON=true
  DO_TS=true
  DO_RUST=true
  DO_GO=true
  DO_INFRA=true
  DO_EXTRA=true
fi

# ---------- helpers ----------
have() { command -v "$1" >/dev/null 2>&1; }
append_once() {
  local line="$1" file="$2"
  grep -qxF "$line" "$file" 2>/dev/null || echo "$line" >>"$file"
}

ensure_paths() {
  local rc
  for rc in "$HOME/.zshrc" "$HOME/.bashrc"; do
    [ -f "$rc" ] || touch "$rc"
    append_once 'export PATH="$HOME/.mix/escripts:$PATH"' "$rc"
    append_once 'export PATH="$HOME/.local/bin:$PATH"' "$rc"
    append_once 'export PATH="$HOME/.cargo/bin:$PATH"' "$rc"
    append_once 'export GOPATH="${GOPATH:-$HOME/go}"' "$rc"
    append_once 'export PATH="$GOPATH/bin:$PATH"' "$rc"
  done
}

apt_install() {
  sudo apt-get update -y
  sudo apt-get install -y "${APT_PKGS[@]}" "${APT_PKGS_LANG[@]}"
}

ensure_rustup() {
  if ! have rustup; then
    echo "Installing rustup…"
    curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
    # shellcheck disable=SC1090
    source "$HOME/.cargo/env"
  fi
}

ensure_pipx() {
  if ! have pipx; then
    python3 -m pip install --user pipx
    python3 -m pipx ensurepath
    # Re-source shells won't happen here; we rely on PATH exports added below.
  fi
}

npm_install_global() {
  if have npm; then
    sudo npm -g install "${NPM_PKGS_GLOBAL[@]}"
  else
    echo "npm not found; skipping npm global installs."
  fi
}

go_install_tool() {
  local spec="$1"
  if have go; then
    GOPATH="${GOPATH:-$HOME/go}"
    GOBIN="$GOPATH/bin"
    GO111MODULE=on go install "$spec"
  else
    echo "go not found; skipping $spec"
  fi
}

install_marksman() {
  if [ ! -x "$MARKSMAN_BIN" ]; then
    echo "Installing marksman…"
    sudo curl -fsSL "$MARKSMAN_URL" -o "$MARKSMAN_BIN"
    sudo chmod +x "$MARKSMAN_BIN"
  else
    echo "marksman already present."
  fi
}

install_typst_lsp() {
  if [ ! -x "$TYPST_LSP_BIN" ]; then
    echo "Installing typst-lsp (via cargo git)…"
    cargo install --git "$TYPST_LSP_GIT" typst-lsp
  else
    echo "typst-lsp already present."
  fi
}

# ---------- run ----------
echo "▶ Installing prerequisites via apt…"
apt_install

echo "▶ Ensuring PATH exports…"
ensure_paths

# Re-source current shell PATH (best effort)
# shellcheck disable=SC1090
[ -f "$HOME/.cargo/env" ] && source "$HOME/.cargo/env" || true
export PATH="$HOME/.mix/escripts:$HOME/.local/bin:$HOME/.cargo/bin:${GOPATH:-$HOME/go}/bin:$PATH"

# ---------- language groups ----------
if $DO_ELIXIR; then
  echo "▶ Elixir: installing next_ls…"
  if ! have mix; then
    echo "ERROR: mix not found. Ensure Elixir installed: sudo apt-get install elixir"
    exit 1
  fi
  if ! have next_ls; then
    MIX_ENV=prod mix escript.install hex next_ls --force
  else
    echo "next_ls already present."
  fi
fi

if $DO_PYTHON; then
  echo "▶ Python: installing pyright and ruff-lsp…"
  if have npm && ! have pyright; then
    sudo npm -g install pyright
  else
    echo "pyright already present or npm missing."
  fi
  ensure_pipx
  if ! have ruff-lsp; then
    pipx install ruff-lsp || python3 -m pip install --user ruff-lsp
  else
    echo "ruff-lsp already present."
  fi
fi

if $DO_TS; then
  echo "▶ JS/TS: installing TS server + prettier + eslint LS…"
  npm_install_global
fi

if $DO_RUST; then
  echo "▶ Rust: installing rust-analyzer…"
  ensure_rustup
  if rustup component list | grep -q 'rust-analyzer.*(installed)'; then
    echo "rust-analyzer component already installed."
  else
    if rustup component add rust-analyzer; then
      echo "rust-analyzer installed via rustup component."
    else
      echo "Falling back to cargo install rust-analyzer (may build from source)…"
      cargo install rust-analyzer || true
    fi
  fi
fi

if $DO_GO; then
  echo "▶ Go: installing gopls…"
  go_install_tool "${GO_TOOLS[0]}"
fi

if $DO_INFRA; then
  echo "▶ Infra: installing bash/yaml/json/html/css/dockerfile LS + terraform-ls…"
  npm_install_global
  echo "▶ Terraform LS…"
  go_install_tool "${GO_TOOLS[1]}"
fi

if $DO_EXTRA; then
  echo "▶ Extras: marksman (Markdown) + typst-lsp + lua-language-server(already via apt)"
  install_marksman
  ensure_rustup
  install_typst_lsp
  echo "Lua language server installed via apt (lua-language-server)."
fi

echo "✅ Done."
echo
echo "Next steps:"
echo "  • Restart your shell (or source ~/.zshrc) so PATH updates apply."
echo "  • In Zed, open a project file (e.g., mix.exs) and check Command Palette → “zed: open log” for LSP startup."
