#!/usr/bin/env bash
# Exercises worker/crumb and the two readers of .agent/progress. #30: breadcrumbs had
# no time on them, so a stuck agent and a slow one were indistinguishable after a cap.
# `crumb` prefixes "+HH:MM" since dispatch; every reader must accept lines with and
# without that prefix, since an agent may still append plain lines itself.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"

# shellcheck source=/dev/null
. "$REPO_ROOT/lib/status.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() { echo "FAIL - $1"; exit 1; }
ok() { echo "ok - $1"; }

# --- crumb writes the offset since dispatch -----------------------------------
d="$WORK/a"; mkdir -p "$d"
echo $(( $(date +%s) - (2*3600 + 31*60 + 20) )) > "$d/started"
CRUMB_DIR="$d" "$REPO_ROOT/worker/crumb" implemented "added the cache: keyed by version"
got="$(cat "$d/progress")"
[ "$got" = "+02:31 implemented: added the cache: keyed by version" ] || fail "crumb wrote '$got'"
ok "crumb prefixes +HH:MM since dispatch and keeps the note verbatim"

d="$WORK/b"; mkdir -p "$d"
CRUMB_DIR="$d" "$REPO_ROOT/worker/crumb" diagnosed "no start recorded"
[ "$(cat "$d/progress")" = "diagnosed: no start recorded" ] || fail "crumb without start: $(cat "$d/progress")"
ok "with no dispatch time, crumb writes a plain line"

# --- readers accept both forms -------------------------------------------------
# The entrypoint's own parse (the PHASE= line), run against a fixture, so it can't
# drift from last_crumb unnoticed.
entry_phase() {
  local line; line="$(grep -E '^PHASE=' "$REPO_ROOT/worker/entrypoint.sh")"
  [ -n "$line" ] || fail "no PHASE= line in entrypoint.sh"
  line="${line//\/workspace\/.agent\/progress/$1}"
  eval "$line"; printf '%s' "$PHASE"
}

check() {   # check <label> <progress contents> <last_crumb wanted> <phase wanted>
  local f="$WORK/p.$RANDOM"; printf '%s' "$2" > "$f"
  local lc; lc="$(last_crumb "$f")"
  [ "$lc" = "$3" ] || fail "$1: last_crumb expected '$3', got '$lc'"
  local ep; ep="$(entry_phase "$f")"
  [ "$ep" = "$4" ] || fail "$1: entrypoint phase expected '$4', got '$ep'"
}

check "timed"  '+00:04 diagnosed: x
+00:31 implemented: y: z
' 'implemented +00:31' implemented
check "plain"  'diagnosed: x
tests-written: y
' 'tests-written' tests-written
check "mixed"  '+00:04 diagnosed: x
ready: done

' 'ready' ready
check "empty"  '' '' ''
ok "last_crumb and the entrypoint read timed, plain and mixed trails alike"

[ -z "$(last_crumb "$WORK/missing")" ] || fail "missing file should read as nothing"
ok "a missing progress file reads as nothing"
