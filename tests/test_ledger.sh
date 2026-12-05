#!/usr/bin/env bash
# Exercises the outcome ledger (#5): M's ledger_append (the only writer) and
# lib/ledger.py (the reader behind `007 ledger` and the dispatch-time warning).
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"

# shellcheck source=/dev/null
. "$REPO_ROOT/M"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() { echo "FAIL - $1"; exit 1; }
ok() { echo "ok - $1"; }

L="$WORK/repo/ledger.jsonl"
c="$WORK/repo/fix-1"; mkdir -p "$c/.agent"
printf 'Fix the cache eviction in loader.py so stale entries expire' > "$c/.agent/brief.md"
printf 'approve' > "$c/.agent/verdict"; printf 'fine' > "$c/.agent/review.md"
hj='{"status":"ready","branch":"work/fix-1","tests_passed":true,"agent_exit":0,"summary":"fix(loader): expire stale cache entries\n\nWhy.","agent_seconds":1260,"gate_seconds":300,"usage":{"total_cost_usd":1.5,"num_turns":30,"models":["claude-sonnet-5-5"]}}'

ledger_append "$c" "$hj" shipped "https://github.com/o/r/pull/9"
row="$(tail -1 "$L")"
[ "$(jq -r .outcome <<<"$row")" = shipped ] || fail "outcome: $row"
[ "$(jq -r .task <<<"$row")" = fix-1 ] || fail "task: $row"
[ "$(jq -r .pr <<<"$row")" = "https://github.com/o/r/pull/9" ] || fail "pr: $row"
[ "$(jq -r .review <<<"$row")" = approve ] || fail "review: $row"
[ "$(jq -r .summary_lead <<<"$row")" = "fix(loader): expire stale cache entries" ] || fail "lead: $row"
[ "$(jq -r 'has("summary")' <<<"$row")" = false ] || fail "full summary should not be stored"
[ "$(jq -r .usage.total_cost_usd <<<"$row")" = 1.5 ] || fail "usage not carried: $row"
case "$(jq -r .brief <<<"$row")" in "Fix the cache eviction"*) ;; *) fail "brief: $row";; esac
ok "ledger_append records the handoff, outcome, PR, verdict, summary lead and brief"

# A second run on a similar brief that was cut off by the wall-clock cap.
c2="$WORK/repo/fix-2"; mkdir -p "$c2/.agent"
printf 'Fix the cache eviction in loader.py so stale entries expire quickly' > "$c2/.agent/brief.md"
ledger_append "$c2" '{"status":"salvaged","branch":"work/fix-2","tests_passed":false,"agent_exit":124,"cut_by":"agent-timeout","agent_seconds":2700}' skipped-gate
echo '{"torn' >> "$L"   # a damaged line must not hide the rest

out="$(python3 "$REPO_ROOT/lib/ledger.py" summary "$L")"
case "$out" in *"runs 2 · shipped 1 · cut off by a cap 1 · total cost \$1.50"*) ;; *) fail "totals: $out";; esac
case "$out" in *"claude-sonnet-5-5: 1 runs, shipped 1, mean cost \$1.50, mean turns 30"*) ;; *) fail "by model: $out";; esac
ok "summary totals runs, ships, cut-offs and cost, per model, past a damaged line"

b="$WORK/brief"
printf 'Fix the cache eviction in loader.py so stale entries expire' > "$b"
sim="$(python3 "$REPO_ROOT/lib/ledger.py" similar "$L" "$b")"
case "$sim" in "fix-2 "*"cut off by agent-timeout after 45m"*) ;; *) fail "similar brief not flagged: '$sim'";; esac
printf 'Add a dark mode toggle to the settings page' > "$b"
[ -z "$(python3 "$REPO_ROOT/lib/ledger.py" similar "$L" "$b")" ] || fail "an unrelated brief was flagged"
ok "a brief like one that was cut off is flagged; an unrelated one is not"

[ "$(python3 "$REPO_ROOT/lib/ledger.py" summary "$WORK/none.jsonl")" = "no runs recorded yet ($WORK/none.jsonl)" ] \
  || fail "missing ledger"
ok "no ledger yet is reported plainly"
