#!/usr/bin/env bash
# Exercises M's read_verdict directly. #24: M used to regex the reviewer's prose for
# its verdict, and reviewers rendered the same instruction three different ways in
# production — two matched by luck, one didn't, and a request-changes shipped as a
# ready PR. The token file removes the parsing; these cases pin the fail-closed rule.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"

# shellcheck source=/dev/null
. "$REPO_ROOT/M"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() { echo "FAIL - $1"; exit 1; }
ok() { echo "ok - $1"; }

# clone_with <name> [verdict-file-contents] [review.md contents]
clone_with() {
  local c="$WORK/$1"; mkdir -p "$c/.agent"
  [ "${2-__unset__}" != "__unset__" ] && printf '%s' "$2" > "$c/.agent/verdict"
  [ "${3-__unset__}" != "__unset__" ] && printf '%s' "$3" > "$c/.agent/review.md"
  printf '%s' "$c"
}

expect() {   # expect <label> <clone> <wanted>
  local got; got="$(read_verdict "$2")"
  [ "$got" = "$3" ] || fail "$1: expected '$3', got '$got'"
}

# --- valid tokens -------------------------------------------------------------
expect "approve token"         "$(clone_with v1 'approve')"         approve
expect "request-changes token" "$(clone_with v2 'request-changes')" request-changes
expect "block token"           "$(clone_with v3 'block')"           block
ok "each valid token is read verbatim"

# Trailing newline / stray whitespace / case are all normal ways to write a file.
expect "trailing newline" "$(clone_with v4 'approve
')" approve
expect "padded"           "$(clone_with v5 '  approve  ')" approve
expect "uppercase"        "$(clone_with v6 'APPROVE')"     approve
ok "whitespace and case are tolerated"

# --- fail closed --------------------------------------------------------------
# The whole point of #24: anything undetermined must NOT read as approval.
expect "garbage token" "$(clone_with v7 'lgtm!' 'some review prose')" request-changes
expect "empty token"   "$(clone_with v8 '' 'some review prose')"      request-changes
ok "an unrecognized or empty token fails closed to request-changes"

# --- transitional prose fallback ----------------------------------------------
# Clones reviewed before the token file existed have prose only. Both renderings
# that appeared in production must still be honored.
expect "prose, same line"  "$(clone_with p1 __unset__ '# Review

**Verdict:** approve

## Correctness
fine')" approve
expect "prose, next line"  "$(clone_with p2 __unset__ '# Review

## Verdict

request-changes

## Correctness
no')" request-changes
ok "prose fallback honors both renderings seen in production"

# Prose we cannot classify must draft, not ship.
expect "prose, unparseable" "$(clone_with p3 __unset__ 'I think this is probably fine?')" request-changes
ok "unparseable prose fails closed"

# --- no review at all ---------------------------------------------------------
# SANDBOX_REVIEW=0, or a ship before any reviewer ran: there is no verdict to honor,
# and M must not draft on the strength of a review that never happened.
expect "no review" "$(clone_with n1)" ""
ok "absent review yields no verdict (M does not draft)"
