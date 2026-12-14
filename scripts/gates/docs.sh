#!/usr/bin/env bash
# The documentation gate (issue I015):
#   scripts/gates/docs.sh [--root DIR] [--self-test]
# Fails when
#   - a `sig` subcommand dispatched in crates/sig-cli/src/main.rs (`Some("<sub>") =>`) is not
#     named as `sig <sub>` in README.md or in the usage text (`sig --help`, the USAGE constant);
#     a subcommand dispatched to a module (`<module>::main(`) brings that module's own
#     subcommands too, each to be named in README.md as `sig <sub> <subsub>`;
#   - a relative link of a tracked Markdown file outside .ai/repo/rules/vendor/ (`[text](target)`
#     or `[ref]: target`, outside code) names a path that does not exist in the repository.
# --self-test plants an undocumented subcommand and a broken link in a temporary copy of the
# tree and must see both refused, after the unchanged copy passed.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
self_test=0
while [ $# -gt 0 ]; do
  case "$1" in
    --root) root="$(cd "$2" && pwd -P)"; shift 2 ;;
    --self-test) self_test=1; shift ;;
    *) echo "usage: scripts/gates/docs.sh [--root DIR] [--self-test]" >&2; exit 2 ;;
  esac
done

# Tracked files when the root is a git work tree's top, else every file under it.
tracked() {
  local top
  top="$(git -C "$root" rev-parse --show-toplevel 2>/dev/null || true)"
  if [ -n "$top" ] && [ "$(cd "$top" && pwd -P)" = "$(cd "$root" && pwd -P)" ]; then
    git -C "$root" ls-files
  else
    (cd "$root" && find . -type d \( -name .git -o -name node_modules -o -name target \) -prune \
      -o -type f -print | sed 's|^\./||' | sort)
  fi
}

if [ "$self_test" = 1 ]; then
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/sig-docs-test.XXXXXX")"
  trap 'rm -rf "$tmp"' EXIT
  failures=0
  copy() {
    rm -rf "$tmp/tree"
    mkdir -p "$tmp/tree"
    tracked | while IFS= read -r f; do
      mkdir -p "$tmp/tree/$(dirname "$f")"
      cp "$root/$f" "$tmp/tree/$f"
    done
  }
  # expect <exit> <text the gate must print> <case>
  expect() {
    local want="$1" says="$2" name="$3" got=0
    bash "$here/docs.sh" --root "$tmp/tree" >"$tmp/out" 2>&1 || got=$?
    if [ "$got" = "$want" ] && grep -qF -- "$says" "$tmp/out"; then
      echo "ok   $name (exit $got)"
    else
      echo "FAIL $name: exit $got, expected $want saying '$says'"
      sed 's/^/     /' "$tmp/out"
      failures=$((failures + 1))
    fi
  }
  copy
  expect 0 "docs: every" "the tree as it is passes"
  copy
  awk '/Some\("setup"\) =>/ {print "        Some(\"planted-command\") => setup(&home),"} {print}' \
    "$root/crates/sig-cli/src/main.rs" > "$tmp/tree/crates/sig-cli/src/main.rs"
  grep -q 'planted-command' "$tmp/tree/crates/sig-cli/src/main.rs" \
    || { echo "FAIL could not plant a subcommand"; exit 1; }
  expect 1 "sig planted-command is dispatched" "an undocumented subcommand is refused"
  copy
  printf '\nSee [the planted page](docs/no-such-page.md).\n' >> "$tmp/tree/README.md"
  expect 1 "README.md:" "a broken relative link is refused"
  copy
  # shellcheck disable=SC2016 # the backticks are Markdown, not a command substitution
  printf '\n```\n[inside a fence](no/such/file.md)\n```\n`[inline](no/such/file.md)`\n' \
    >> "$tmp/tree/README.md"
  expect 0 "docs: every" "a link inside code is not a link"
  if [ "$failures" -gt 0 ]; then
    echo "docs --self-test: $failures case(s) failed" >&2
    exit 1
  fi
  echo "docs --self-test: every case holds"
  exit 0
fi

errors=0
fail() { echo "ERROR $*"; errors=$((errors + 1)); }
cd "$root"

# --- every subcommand is documented -------------------------------------------------------------
main=crates/sig-cli/src/main.rs
[ -f "$main" ] || { echo "docs: $main is missing" >&2; exit 2; }
# The usage text: the USAGE constant, from its line to the line that closes the string.
usage="$(awk '/^const USAGE/ {on = 1} on {print} on && /";$/ {exit}' "$main")"
[ -n "$usage" ] || fail "$main: no USAGE constant to read the usage text from"
dispatch() { grep -oE 'Some\("[a-z][a-z0-9-]*"\) => *[a-z_:]*' "$1" || true; }
commands=0
while IFS= read -r line; do
  sub="$(echo "$line" | sed -E 's/Some\("([^"]+)"\).*/\1/')"
  call="$(echo "$line" | sed -E 's/.*=> *//')"
  commands=$((commands + 1))
  grep -qE "sig $sub([^a-z0-9-]|$)" README.md \
    || fail "sig $sub is dispatched in $main and not named in README.md"
  echo "$usage" | grep -qE "sig $sub([^a-z0-9-]|$)" \
    || fail "sig $sub is dispatched in $main and not named in its usage text"
  case "$call" in
    *::main)
      module="${call%%::main}"
      file="crates/sig-cli/src/$module/mod.rs"
      [ -f "$file" ] || file="crates/sig-cli/src/$module.rs"
      [ -f "$file" ] || continue
      while IFS= read -r inner; do
        subsub="$(echo "$inner" | sed -E 's/Some\("([^"]+)"\).*/\1/')"
        commands=$((commands + 1))
        grep -qE "sig $sub $subsub([^a-z0-9-]|$)" README.md \
          || fail "sig $sub $subsub is dispatched in $file and not named in README.md"
      done < <(dispatch "$file")
      ;;
  esac
done < <(dispatch "$main")
[ "$commands" -gt 0 ] || fail "$main dispatches no subcommand that this gate can read"

# --- every relative Markdown link resolves ------------------------------------------------------
links=0
while IFS=$'\t' read -r file line target; do
  links=$((links + 1))
  target="${target#<}"
  target="${target%>}"
  target="${target%%#*}"
  target="${target%%\?*}"
  target="${target//%20/ }"
  [ -n "$target" ] || continue
  case "$target" in
    /*) path=".$target" ;;
    *) path="$(dirname "$file")/$target" ;;
  esac
  if [ ! -e "$path" ]; then
    fail "$file:$line: the link '$target' names nothing ($path)"
    continue
  fi
  dir="$path"
  [ -d "$dir" ] || dir="$(dirname "$path")"
  case "$(cd "$dir" && pwd -P)/" in
    "$(pwd -P)/"*) ;;
    *) fail "$file:$line: the link '$target' leaves the repository" ;;
  esac
done < <(
  tracked | grep -E '\.md$' | grep -v '^\.ai/repo/rules/vendor/' | while IFS= read -r f; do
    awk -v file="$f" '
      /^ *(```|~~~)/ { fence = !fence; next }
      fence { next }
      {
        text = $0
        gsub(/``[^`]*``|`[^`]*`/, "", text)
        if (match(text, /^ *\[[^]]+\]: *[^ ]+/)) {
          def = substr(text, RSTART, RLENGTH)
          sub(/^ *\[[^]]+\]: */, "", def)
          print file "\t" NR "\t" def
          next
        }
        while (match(text, /\]\([^) ]+[) ]/)) {
          target = substr(text, RSTART + 2, RLENGTH - 3)
          print file "\t" NR "\t" target
          text = substr(text, RSTART + RLENGTH)
        }
      }' "$f"
  done | awk -F'\t' '$3 !~ /^[A-Za-z][A-Za-z0-9+.-]*:/ && $3 !~ /^#/'
)

if [ "$errors" -gt 0 ]; then
  echo "docs: $errors error(s) over $commands subcommand(s) and $links relative link(s)"
  exit 1
fi
echo "docs: every one of $commands subcommand(s) is named in README.md," \
  "and $links relative link(s) resolve"
