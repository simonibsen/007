#!/usr/bin/env bash
# Exercises lib/version.sh. #21: 007 had no visible version. Releases are tag-only, so
# the version is read from the checkout's tags, and local edits must show as -dirty.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"

# shellcheck source=/dev/null
. "$REPO_ROOT/lib/version.sh"

export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() { echo "FAIL - $1"; exit 1; }
ok() { echo "ok - $1"; }

r="$WORK/r"; git init -q -b main "$r"; echo a > "$r/f"
git -C "$r" add f; git -C "$r" commit -q -m "feat: a"
case "$(sandbox_version "$r")" in [0-9a-f][0-9a-f][0-9a-f][0-9a-f]*) ;; *) fail "untagged: $(sandbox_version "$r")";; esac
ok "before any release it prints the commit"

git -C "$r" tag v0.1.0
[ "$(sandbox_version "$r")" = v0.1.0 ] || fail "tagged: $(sandbox_version "$r")"
ok "at a release tag it prints the tag"

echo b > "$r/f"
[ "$(sandbox_version "$r")" = v0.1.0-dirty ] || fail "dirty: $(sandbox_version "$r")"
ok "local edits show as -dirty"

[ "$(sandbox_version "$WORK/nope")" = unknown ] || fail "outside a checkout: $(sandbox_version "$WORK/nope")"
ok "outside a checkout it prints unknown"
