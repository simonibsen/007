#!/usr/bin/env bash
# Exercises M's pr_compose: the PR title, body and draft decision, without gh. #20:
# 007 named itself in every PR and issue with no way to turn it off, which advertises a
# personal tool on a work repo. SANDBOX_ATTRIBUTION=0 removes the name; operator-only
# instructions never go in the body at all.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"

# shellcheck source=/dev/null
. "$REPO_ROOT/M"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() { echo "FAIL - $1"; exit 1; }
ok() { echo "ok - $1"; }
has()    { case "$PR_BODY" in *"$2"*) ;; *) fail "$1: body lacks '$2'";; esac; }
hasnt()  { case "$PR_BODY" in *"$2"*) fail "$1: body has '$2'";; esac; }

# A clone with a reviewer's request-changes and a design call.
c="$WORK/c"; mkdir -p "$c/.agent"
printf 'request-changes' > "$c/.agent/verdict"; printf 'Needs a test.' > "$c/.agent/review.md"
printf -- '- kept the old flag name' > "$c/.agent/decisions.md"
unset SANDBOX_PROVENANCE SANDBOX_ATTRIBUTION
export SANDBOX_VERSION=""   # pin: the checkout's own tag would change the footer

# --- default: attributed --------------------------------------------------------
pr_compose "$c" work/t "fix: thing

Why." "fix: thing" "" ""
[ "$PR_TITLE" = "fix: thing" ] || fail "title: $PR_TITLE"
has "default" "## Independent review (007)"
has "default" "Produced by a [007]"
has "default" "## Design calls"
[ "$PR_DRAFT" = "--draft" ] || fail "request-changes did not draft"
case "$PR_WHY" in *"007 revise t"*) ;; *) fail "operator instruction missing from PR_WHY: $PR_WHY";; esac
hasnt "default" "007 revise"
ok "by default the review heading and footer name 007; 007 revise stays out of the body"

pr_compose "$WORK/none" work/t "" "fix: thing" "" ""
[ "$PR_BODY" = "Automated by a 007 field agent.

---
<sub>Produced by a [007](https://github.com/simonibsen/007) field agent.</sub>" ] || fail "attributed empty-summary body: $PR_BODY"
ok "an empty summary falls back to the attributed line"

SANDBOX_VERSION=v0.4.0
pr_compose "$WORK/none" work/t "fix: thing" "fix: thing" "" ""
has "versioned" "Produced by a [007 v0.4.0](https://github.com/simonibsen/007) field agent."
SANDBOX_VERSION=abc1234
pr_compose "$WORK/none" work/t "fix: thing" "fix: thing" "" ""
has "untagged" "Produced by a [007](https://github.com/simonibsen/007) field agent."
SANDBOX_VERSION=""
ok "the footer carries a release version, and omits a bare SHA"

# --- attribution off -------------------------------------------------------------
SANDBOX_ATTRIBUTION=0
pr_compose "$c" work/t "fix: thing" "fix: thing" "" ""
has "off" "## Independent review
Needs a test."
hasnt "off" "007"
[ "$PR_DRAFT" = "--draft" ] || fail "attribution off changed the draft decision"
ok "with attribution off, nothing in the body names 007"

pr_compose "$WORK/none" work/t "" "fix: thing" "" ""
[ -z "$PR_BODY" ] || fail "attribution off, empty summary: expected empty body, got: $PR_BODY"
[ "$(findings_fallback_body)" != "Reported by a 007 field agent." ] || fail "findings fallback still names 007"
case "$(findings_fallback_body)" in *007*) fail "findings fallback names 007";; esac
ok "with attribution off, empty-summary PRs and findings issues get neutral text"

SANDBOX_PROVENANCE="<sub>by our bot</sub>"
pr_compose "$WORK/none" work/t "fix: thing" "fix: thing" "" ""
has "explicit provenance" "<sub>by our bot</sub>"
unset SANDBOX_PROVENANCE SANDBOX_ATTRIBUTION
SANDBOX_PROVENANCE=""
pr_compose "$WORK/none" work/t "fix: thing" "fix: thing" "" ""
[ "$PR_BODY" = "fix: thing" ] || fail "empty provenance kept a footer: $PR_BODY"
unset SANDBOX_PROVENANCE
ok "an explicitly set SANDBOX_PROVENANCE wins either way"

# --- draft reasons ----------------------------------------------------------------
pr_compose "$WORK/none" work/t "" "" "not-caught" "tests pass anyway"
[ "$PR_TITLE" = "[needs title] work/t" ] || fail "missing-title placeholder: $PR_TITLE"
[ "$PR_DRAFT" = "--draft" ] || fail "missing title did not draft"
case "$PR_WHY" in "needs a Conventional title; revert check not-caught") ;; *) fail "PR_WHY: $PR_WHY";; esac
has "needs-title" "No Conventional title"
has "needs-title" "tests pass anyway"
ok "a missing title and a failed revert check both draft, and both reasons are reported"

pr_compose "$WORK/none" work/t "fix: thing" "fix: thing" "caught" "1 fails"
[ -z "$PR_DRAFT" ] || fail "a clean change drafted"
ok "a clean change opens ready"
