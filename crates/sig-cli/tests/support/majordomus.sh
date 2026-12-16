#!/bin/sh
# A stand-in for the majordomus CLI in sig-cli's tests (tests/support/mod.rs), for the runs that
# need its answers where the real one is absent (a hosted CI runner). It keeps no state; it
# answers each subcommand the way the host reads it. tests/e2e.rs runs the real one.
#   FAKE_MJ_LOG     a file that gets one line per call, its arguments
#   FAKE_MJ_REFUSE  init, start or finish-<outcome>: that call exits non-zero
if [ -n "${FAKE_MJ_LOG:-}" ]; then
  printf '%s\n' "$*" >> "$FAKE_MJ_LOG"
fi
refuse="${FAKE_MJ_REFUSE:-}"
case "${1:-}" in
  --version)
    echo "majordomus 0.0.0-fake"
    ;;
  init)
    if [ "$refuse" = init ]; then
      echo "init refused" >&2
      exit 1
    fi
    mkdir -p .ai && echo "schema: fake" > .ai/manifest.yaml
    ;;
  start)
    if [ "$refuse" = start ]; then
      echo "error: another task is active"
      exit 1
    fi
    echo "started t-fake-0001"
    ;;
  finish)
    # finish --outcome <outcome> --verify-command <cmd> --note <file>
    if [ "$refuse" = "finish-${3:-}" ]; then
      echo "refused: the ${3:-} outcome"
      exit 3
    fi
    echo "finished"
    ;;
  *)
    echo "majordomus (fake): unknown command ${1:-}" >&2
    exit 2
    ;;
esac
