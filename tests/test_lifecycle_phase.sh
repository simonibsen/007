#!/usr/bin/env bash
# Exercises lib/status.sh's lifecycle_label, which `007 status` prints beside each
# container. #32: an agent working, the gate running, and a stuck run all looked the
# same by uptime. The entrypoint now records its phase in .agent/phase.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"

# shellcheck source=/dev/null
. "$REPO_ROOT/lib/status.sh"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() { echo "FAIL - $1"; exit 1; }
ok() { echo "ok - $1"; }

clone_with() {   # clone_with <name> [phase-file contents]
  local c="$WORK/$1"; mkdir -p "$c/.agent"
  [ "${2-__unset__}" != "__unset__" ] && printf '%s' "$2" > "$c/.agent/phase"
  printf '%s' "$c"
}
expect() {   # expect <label> <clone> <now> <wanted>
  local got; got="$(lifecycle_label "$2" "$3")"
  [ "$got" = "$4" ] || fail "$1: expected '$4', got '$got'"
}

expect "gate 14m"   "$(clone_with g 'gate 1000
')" $((1000 + 14*60 + 30)) 'gate (14m)'
expect "agent just" "$(clone_with a 'agent 1000')" 1010 'agent (0m)'
ok "phase and minutes in it are shown"

expect "no file"    "$(clone_with n)" 1000 ''
expect "empty file" "$(clone_with e '')" 1000 ''
ok "no phase file shows nothing"

expect "no epoch"   "$(clone_with x 'handoff')" 1000 'handoff'
expect "bad epoch"  "$(clone_with y 'gate soon')" 1000 'gate'
ok "a phase without a usable time still shows the phase"

# The entrypoint must record every stage `007 status` is meant to distinguish.
for p in setup '"${SANDBOX_ADVISOR:-agent}"' gate handoff needs_input; do
  grep -q "set_phase $p" "$REPO_ROOT/worker/entrypoint.sh" || fail "entrypoint never sets phase $p"
done
ok "the entrypoint records setup, agent, gate, handoff and needs_input"
