#!/usr/bin/env bash
# Exercises worker/revert-check.sh against throwaway repos. #31: a test named for the
# exact regression it guards shipped green while passing with or without the fix. The
# check reverts the agent's source changes, keeps its tests, and requires a failure.
# The "test runner" here is a shell one-liner, so the cases don't depend on a language.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"
RC="$REPO_ROOT/worker/revert-check.sh"

export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() { echo "FAIL - $1"; exit 1; }
ok() { echo "ok - $1"; }

# Each test file is a script that exits 0 to pass. %FILES% runs every one of them.
RUN='for t in %FILES%; do bash "$t" || exit 1; done'

# repo <name>: base has src/feature.sh printing "old"; returns the path. The base SHA
# is in $WORK/<name>.base.
repo() {
  local r="$WORK/$1"; mkdir -p "$r/src" "$r/tests" "$r/.agent"
  git init -q -b main "$r"; printf '.agent/\n' > "$r/.gitignore"
  echo 'echo old' > "$r/src/feature.sh"
  git -C "$r" add -A; git -C "$r" commit -q -m "chore: base"
  git -C "$r" rev-parse HEAD > "$WORK/$1.base"
  printf '%s' "$r"
}
commit() { git -C "$1" add -A; git -C "$1" commit -q -m "$2"; }
result() { "$RC" "$1" "$(cat "$WORK/$2.base")" "${3-$RUN}" | cut -f1; }

# --- a real test: fails without the change ---------------------------------------
r="$(repo real)"
echo 'echo new' > "$r/src/feature.sh"
echo '[ "$(bash src/feature.sh)" = new ]' > "$r/tests/test_feature.sh"
commit "$r" "feat: new"
[ "$(result "$r" real)" = caught ] || fail "a test that exercises the change was not caught"
[ "$(cat "$r/src/feature.sh")" = "echo new" ] || fail "the source change was not restored"
[ -z "$(git -C "$r" status --porcelain --untracked-files=no)" ] || fail "tree left dirty"
ok "a test that exercises the change fails without it, and the tree is restored"

# --- the #31 shape: a test that passes either way --------------------------------
r="$(repo tauto)"
echo 'echo new' > "$r/src/feature.sh"
echo 'true' > "$r/tests/test_feature.sh"
commit "$r" "feat: new"
[ "$(result "$r" tauto)" = not-caught ] || fail "a tautological test was not flagged"
ok "a test that passes without the change is flagged not-caught"

# --- a source file the agent added is removed for the check ----------------------
r="$(repo added)"
echo 'echo hi' > "$r/src/helper.sh"
echo '[ -f src/helper.sh ]' > "$r/tests/test_helper.sh"
commit "$r" "feat: helper"
[ "$(result "$r" added)" = caught ] || fail "an added source file was not removed for the check"
[ -f "$r/src/helper.sh" ] || fail "the added source file was not restored"
ok "a source file the agent added is removed for the check, then restored"

# --- nothing to check, or nothing to check with ----------------------------------
r="$(repo notest)"; echo 'echo new' > "$r/src/feature.sh"; commit "$r" "feat: new"
[ "$(result "$r" notest)" = no-new-tests ] || fail "source change with no test not flagged"
ok "a source change with no test change is flagged no-new-tests"

r="$(repo onlytest)"; echo 'true' > "$r/tests/test_more.sh"; commit "$r" "test: more"
[ "$(result "$r" onlytest)" = no-source-change ] || fail "test-only change not recognised"
ok "a test-only change has nothing to revert"

r="$(repo optout)"; echo 'echo new' > "$r/src/feature.sh"; commit "$r" "refactor: rename"
echo "pure rename; behaviour unchanged" > "$r/.agent/no-failing-test"
line="$("$RC" "$r" "$(cat "$WORK/optout.base")" "$RUN")"
[ "${line%%	*}" = opted-out ] || fail "opt-out not honoured: $line"
case "$line" in *"pure rename"*) ;; *) fail "opt-out reason not carried: $line";; esac
ok "an opt-out is honoured and carries its reason"

r="$(repo unconf)"; echo 'echo new' > "$r/src/feature.sh"; commit "$r" "feat: new"
[ "$(result "$r" unconf "")" = not-configured ] || fail "missing command not reported"
ok "with no test command the check reports not-configured"

r="$(repo dirty)"; echo 'echo new' > "$r/src/feature.sh"
echo '[ "$(bash src/feature.sh)" = new ]' > "$r/tests/test_feature.sh"; commit "$r" "feat: new"
echo 'echo wip' > "$r/src/feature.sh"
[ "$(result "$r" dirty)" = inconclusive ] || fail "a dirty tree was not refused"
[ "$(cat "$r/src/feature.sh")" = "echo wip" ] || fail "uncommitted work was touched"
ok "a dirty tree is refused without touching uncommitted work"

# --- how M acts on the result ------------------------------------------------------
# shellcheck source=/dev/null
. "$REPO_ROOT/M"
for r in not-caught no-new-tests inconclusive; do
  revert_check_drafts "$r" || fail "M does not draft on $r"
  case "$(revert_check_note "$r" "why")" in *draft*why*) ;; *) fail "M's note for $r lacks the draft callout";; esac
done
for r in caught opted-out no-source-change not-configured ""; do
  revert_check_drafts "$r" && fail "M drafts on '$r'"
done
[ -z "$(revert_check_note "" "")$(revert_check_note not-configured "x")" ] \
  || fail "M notes a check the project never turned on"
case "$(revert_check_note opted-out "pure rename")" in *"pure rename"*) ;; *) fail "opt-out reason missing";; esac
ok "M drafts on a failed or inconclusive check, notes an opt-out, and stays quiet when off"
