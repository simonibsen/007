#!/usr/bin/env bash
# revert-check.sh <repo> <base> <test-cmd> [test-path-regex] [timeout-s]
#
# Proves the agent's new tests can fail (#31). The gate runs the suite against the
# finished code, where a test that never exercises the change passes exactly like a
# real one. This puts the agent's non-test changes back to the dispatch base, keeps its
# test changes, runs only the changed test files, and requires at least one failure.
# Then it restores the tree.
#
# <test-cmd> is a project command with %FILES% where the test paths go, e.g.
# "pytest -q %FILES%". Prints one line, "<result>\t<detail>", and exits 0. Results:
#   caught            the new tests fail without the change (the check passed)
#   not-caught        they pass without it: they don't exercise the change
#   no-new-tests      source changed but no test file did
#   opted-out         the agent explained in .agent/no-failing-test why none can fail
#   no-source-change  only tests changed; there is nothing to revert
#   not-configured    the project set no <test-cmd>
#   inconclusive      the check couldn't run cleanly (no base, dirty tree, timeout)
# A test that fails for the wrong reason (an import error) still counts as caught, so
# this is a floor, not proof that the test is good.
set -uo pipefail
repo="$1" base="$2" tmpl="$3"
pat="${4:-}"; [ -n "$pat" ] || pat='(^|/)(tests?|__tests__|spec)/|(^|/)test_[^/]*$|_test\.[^/]+$|\.(test|spec)\.[^/]+$'
to="${5:-900}"

out() { printf '%s\t%s\n' "$1" "$(printf '%s' "$2" | tr '\n\t' '  ' | cut -c1-300)"; exit 0; }

[ -n "$tmpl" ] || out not-configured "SANDBOX_REVERT_TEST is not set"
[ -s "$repo/.agent/no-failing-test" ] && out opted-out "$(cat "$repo/.agent/no-failing-test")"
git -C "$repo" rev-parse -q --verify "${base}^{commit}" >/dev/null 2>&1 \
  || out inconclusive "no usable dispatch base"
[ -z "$(git -C "$repo" status --porcelain --untracked-files=no)" ] \
  || out inconclusive "the working tree has uncommitted changes"

changed="$(git -C "$repo" diff --name-only --no-renames "$base" HEAD)"
tests="$(printf '%s\n' "$changed" | grep -E "$pat" || true)"
src="$(printf '%s\n' "$changed" | grep -vE "$pat" | grep -v '^$' || true)"
[ -n "$src" ] || out no-source-change "only test files changed"
[ -n "$tests" ] || out no-new-tests "source changed but no test file did"

# The test paths still present at HEAD, shell-quoted for %FILES%.
files=""
while IFS= read -r f; do
  [ -e "$repo/$f" ] && files="$files $(printf '%q' "$f")"
done <<< "$tests"
[ -n "$files" ] || out no-new-tests "the only test changes were deletions"

restore() { git -C "$repo" checkout -q HEAD -- . 2>/dev/null; }

# Put each source file back as it was at the base; a file the agent added goes away.
while IFS= read -r f; do
  if git -C "$repo" cat-file -e "${base}:${f}" 2>/dev/null; then
    git -C "$repo" checkout -q "$base" -- "$f"
  else
    rm -f "$repo/$f"
  fi
done <<< "$src"

cmd="${tmpl//%FILES%/${files# }}"
log="$repo/.agent/revert-check.log"
if command -v timeout >/dev/null 2>&1; then
  ( cd "$repo" && timeout -k 10 "$to" bash -c "$cmd" ) > "$log" 2>&1; rc=$?
else
  ( cd "$repo" && bash -c "$cmd" ) > "$log" 2>&1; rc=$?
fi

restore
[ -z "$(git -C "$repo" status --porcelain --untracked-files=no)" ] \
  || out inconclusive "the tree could not be restored after the check"

n="$(printf '%s\n' "$tests" | grep -c .)"
case "$rc" in
  0)   out not-caught "$n changed test file(s) pass with the source change reverted: $(printf '%s' "$tests" | tr '\n' ' ')" ;;
  124) out inconclusive "the check timed out after ${to}s" ;;
  *)   out caught "$n changed test file(s) fail with the source change reverted (exit $rc)" ;;
esac
