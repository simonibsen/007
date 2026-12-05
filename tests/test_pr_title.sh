#!/usr/bin/env bash
# Exercises M's pr_title directly. #37: with no .agent/summary.txt, M titled the PR
# with the container's safety-net commit subject ("automated change by 007 field
# agent") or the bare branch name, and it merged that way — a downstream repo that
# releases from Conventional subjects cut no release. pr_title must return a
# Conventional subject or nothing; nothing makes M draft the PR for a human to retitle.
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

# repo_with <name> [agent commit subject...] — a repo whose `base` branch is the
# pre-dispatch base, with one commit per subject on top (oldest first).
repo_with() {
  local r="$WORK/$1"; shift
  git init -q -b main "$r"
  git -C "$r" commit -q --allow-empty -m "chore: base"
  git -C "$r" branch base
  local s; for s in "$@"; do git -C "$r" commit -q --allow-empty -m "$s"; done
  printf '%s' "$r"
}

expect() {   # expect <label> <summary> <repo> <wanted>
  local got; got="$(pr_title "$2" "$3" base)"
  [ "$got" = "$4" ] || fail "$1: expected '$4', got '$got'"
}

# --- summary lead wins --------------------------------------------------------
r="$(repo_with s1 'fix(cli): from the commit')"
expect "summary lead" 'feat(api): from the summary

A high-level paragraph.' "$r" 'feat(api): from the summary'
ok "a Conventional summary lead is the title"

# --- fall back to the agent's own commits -------------------------------------
r="$(repo_with c1 'fix(cli): older commit' 'refactor: newer commit')"
expect "empty summary, commits" '' "$r" 'refactor: newer commit'
ok "with no summary, the newest Conventional agent commit is the title"

r="$(repo_with c2 'fix(cli): real work' 'WIP: uncommitted 007 field-agent changes (no summary)')"
expect "skips safety-net commit" '' "$r" 'fix(cli): real work'
ok "the safety-net WIP commit is skipped for an earlier Conventional one"

r="$(repo_with c3 'fix!: breaking')"
expect "breaking marker" '' "$r" 'fix!: breaking'
ok "a breaking-change marker is accepted"

# --- never a placeholder -------------------------------------------------------
r="$(repo_with p1 'automated change by 007 field agent')"
expect "legacy placeholder" '' "$r" ''
r="$(repo_with p2 'WIP: uncommitted 007 field-agent changes (no summary)')"
expect "WIP subject" '' "$r" ''
r="$(repo_with p3)"
expect "no agent commits" '' "$r" ''
ok "placeholder, WIP, or no commits with no summary yields no title"

r="$(repo_with p4 'fix(cli): real work')"
expect "non-Conventional summary" 'Fixed the thing' "$r" 'fix(cli): real work'
r="$(repo_with p5 'also not conventional')"
expect "non-Conventional everywhere" 'Fixed the thing' "$r" ''
ok "a non-Conventional summary lead is rejected, not used"

r="$(repo_with p6)"
expect "unknown type" 'wip: halfway' "$r" ''
expect "missing space" 'fix:no space' "$r" ''
ok "unknown types and malformed subjects are rejected"

# --- truncation keeps the old 72-char cap -------------------------------------
long="feat: $(printf 'x%.0s' $(seq 1 100))"
got="$(pr_title "$long" "$r" base)"
[ "${#got}" = 72 ] || fail "truncation: expected 72 chars, got ${#got}"
ok "titles are capped at 72 characters"
