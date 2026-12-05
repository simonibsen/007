#!/usr/bin/env bash
# Exercises M's drop_stale_review directly. #34: a plain re-dispatch left the previous
# round's review in place and M reused it, so the PR was marked on a verdict that never
# saw the new diff. A stale approve fails open. A review is reusable only when the head
# it recorded is the branch's current head.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"

# shellcheck source=/dev/null
. "$REPO_ROOT/M"

export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() { echo "FAIL - $1"; exit 1; }
ok() { echo "ok - $1"; }

BR=work/t
# clone_with <name> — a clone on $BR with one commit, reviewed (approve) at that head.
clone_with() {
  local c="$WORK/$1"
  git init -q -b "$BR" "$c"
  git -C "$c" commit -q --allow-empty -m "fix: first round"
  mkdir -p "$c/.agent"
  printf 'approve' > "$c/.agent/verdict"
  printf '# Review\nlooks fine' > "$c/.agent/review.md"
  git -C "$c" rev-parse HEAD > "$c/.agent/review.head"
  printf '%s' "$c"
}
kept()    { [ -s "$1/.agent/review.md" ] && [ -s "$1/.agent/verdict" ]; }
dropped() { [ ! -e "$1/.agent/review.md" ] && [ ! -e "$1/.agent/verdict" ] && [ ! -e "$1/.agent/review.head" ]; }

c="$(clone_with same)"
out="$(drop_stale_review "$c" "$BR")"
kept "$c" || fail "a review of the current head was dropped"
case "$out" in *reusing*) ;; *) fail "reuse was not logged: $out";; esac
ok "a review of the current head is kept, and its reuse is logged"

c="$(clone_with moved)"
git -C "$c" commit -q --allow-empty -m "fix: second round"
out="$(drop_stale_review "$c" "$BR")"
dropped "$c" || fail "a review of an older head was kept"
[ "$(read_verdict "$c")" = "" ] || fail "a stale approve still reads as a verdict"
want="[review] $BR — discarding a stale review (reviewed $(git -C "$c" rev-parse --short=9 HEAD~1), head is $(git -C "$c" rev-parse --short=9 HEAD))"
[ "$out" = "$want" ] || fail "discard log: expected '$want', got '$out'"
ok "a review of an older head is dropped, so a stale approve can't mark the PR ready"

c="$(clone_with nohead)"
rm -f "$c/.agent/review.head"
out="$(drop_stale_review "$c" "$BR")"
dropped "$c" || fail "a review with no recorded head was kept"
case "$out" in *"(no recorded head, head is "*) ;; *) fail "no-head discard log: $out";; esac
ok "a review with no recorded head is dropped (can't be shown to match)"

c="$WORK/none"; mkdir -p "$c/.agent"
out="$(drop_stale_review "$c" "$BR")"
[ -z "$out" ] || fail "no review should be a silent no-op, got: $out"
ok "no review is a silent no-op"
