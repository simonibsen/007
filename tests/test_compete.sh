#!/usr/bin/env bash
# Exercises compete mode's selection rules (#6) without Docker: `007 judge` on fake
# candidate clones, for the paths that never start a judge agent, and the PR section
# M writes for the chosen candidate.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"

export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() { echo "FAIL - $1"; exit 1; }
ok() { echo "ok - $1"; }

repo="$WORK/proj"; git init -q -b main "$repo"; git -C "$repo" commit -q --allow-empty -m "chore: base"
export SANDBOX_HOME="$WORK/home"; H="$SANDBOX_HOME/proj"

# cand <name> <group> [passed: true|false|none]  — none = still running (no handoff)
cand() {
  local c="$H/$1"; mkdir -p "$c/.agent"; printf '%s' "$2" > "$c/.agent/compete"
  [ "${3:-none}" = none ] || printf '{"tests_passed":%s}' "$3" > "$c/.agent/handoff.json"
}
judge() { (cd "$repo" && "$REPO_ROOT/007" judge "$@" 2>&1); }

cand g-c1 g true; cand g-c2 g none
out="$(judge g)"; rc=$?
[ "$rc" = 1 ] || fail "judged with a candidate still running (rc=$rc): $out"
case "$out" in *"still running: g-c2"*) ;; *) fail "running candidate not named: $out";; esac
ok "judging waits until every candidate has handed off"

cand g-c2 g false
out="$(judge g)" || fail "single passing candidate: $out"
[ -s "$H/g-c1/.agent/chosen" ] || fail "the only passing candidate was not chosen"
[ -e "$H/g-c2/.agent/discarded" ] || fail "the failing candidate was not discarded"
ok "with one candidate past its gate, it is chosen without a judge and the rest discarded"

out="$(judge g --pick g-c9)"; rc=$?
[ "$rc" = 1 ] || fail "--pick of a non-candidate was accepted"
judge g --pick g-c2 >/dev/null || fail "--pick of a real candidate failed"
[ -s "$H/g-c2/.agent/chosen" ] && [ -e "$H/g-c1/.agent/discarded" ] && [ ! -e "$H/g-c1/.agent/chosen" ] \
  || fail "--pick did not move the choice"
ok "--pick overrides the choice, and only accepts a real candidate"

cand n-c1 n false; cand n-c2 n false
out="$(judge n)"; rc=$?
[ "$rc" = 1 ] && [ ! -e "$H/n-c1/.agent/chosen" ] && [ ! -e "$H/n-c2/.agent/chosen" ] \
  || fail "chose among candidates that all failed their gate: $out"
ok "when no candidate passed its gate, nothing is chosen"

cand x-c1 other true
out="$(judge x)"; rc=$?
[ "$rc" = 1 ] || fail "a clone from another group was judged: $out"
ok "only clones marked with the group take part"

# shellcheck source=/dev/null
. "$REPO_ROOT/M"
export SANDBOX_VERSION=""
c="$WORK/chosen"; mkdir -p "$c/.agent"
printf 'chosen by the judge from 3 candidates\n' > "$c/.agent/chosen"
printf 'c2 is smaller and its test fails without the fix.' > "$c/.agent/judge.md"
pr_compose "$c" work/g-c2 "fix: thing" "fix: thing" "" ""
case "$PR_BODY" in *"## Chosen from competing candidates
chosen by the judge from 3 candidates

c2 is smaller"*) ;; *) fail "chosen section: $PR_BODY";; esac
ok "the shipped candidate's PR says how it was chosen and why"
