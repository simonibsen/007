#!/usr/bin/env bash
# Exercises M's do_rebase directly (not a copy of its logic) against throwaway git
# repos under mktemp -d. No network, no real GPG key: do_rebase's --exec hard-codes
# `--gpg-sign`, so we point gpg.program at a stub that fakes a successful signature
# (git only checks the program exits 0 and reports SIG_CREATED — it doesn't verify
# the signature at commit time) instead of requiring a real keyring.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"

# Sourcing M (rather than executing it) skips its `main` — see the BASH_SOURCE
# guard at the bottom of M — so we get do_rebase without starting the watch loop.
# shellcheck source=/dev/null
. "$REPO_ROOT/M"

export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com

# Hermetic: ignore the developer's ~/.gitconfig and /etc/gitconfig entirely. Without
# this the test passes in the container (no global config) but fails on a host that
# signs commits — a host setting gpg.format=ssh makes git reach for ssh-keygen and
# ignore the gpg.program stub below, so do_rebase's --gpg-sign fails for want of a
# real user.signingkey. Only the per-repo config set in new_repo() should matter.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

FAKE_GPG="$WORK/fake-gpg"
cat > "$FAKE_GPG" <<'EOF'
#!/usr/bin/env bash
# Stand-in for gpg: drains the payload, emits a syntactically-valid (not
# cryptographically valid) signature, and reports SIG_CREATED on --status-fd so
# git's `--gpg-sign` accepts it without needing a real key.
set -u
statusfd=""
for a in "$@"; do case "$a" in --status-fd=*) statusfd="${a#--status-fd=}";; esac; done
cat >/dev/null
cat <<'SIG'
-----BEGIN PGP SIGNATURE-----

iQEzBAABCAAdFiEEAAAAAAAAAAAAAAAAAAAAAAAAAAAFAmAAAAAACgkQAAAAAAAA
AAAAAA==
=AAAA
-----END PGP SIGNATURE-----
SIG
[ -n "$statusfd" ] && echo "[GNUPG:] SIG_CREATED D 1 8 00 0000000000 0123456789ABCDEF0123456789ABCDEF01234567" >&"$statusfd"
exit 0
EOF
chmod +x "$FAKE_GPG"

fail() { echo "FAIL - $1"; exit 1; }
ok() { echo "ok - $1"; }

new_repo() {
  git init -q "$1"
  git -C "$1" config user.email test@example.com
  git -C "$1" config user.name test
  git -C "$1" config commit.gpgsign false
  # openpgp explicitly: do_rebase forces --gpg-sign, and only the openpgp backend
  # honors gpg.program (the ssh backend would want a real key via gpg.ssh.program).
  git -C "$1" config gpg.format openpgp
  git -C "$1" config gpg.program "$FAKE_GPG"
  git -C "$1" branch -M main
}

commit_file() {   # commit_file <repo> <file> <content> <message>
  printf '%s\n' "$3" > "$1/$2"
  git -C "$1" add "$2"
  git -C "$1" commit -q -m "$4"
}

# --- Case 1: the #18 regression ----------------------------------------------
# main advances via a squash-merge whose content the clone also carries as two
# ordinary ("trailing") commits, plus one real agent commit on top. do_rebase
# with the recorded base must keep the agent's commit; without a base (the old,
# always-whole-branch behavior) the trailing commits' content collides with the
# exec'd amend and the rebase aborts before ever replaying the agent's commit.
case1() {
  local origin="$WORK/c1-origin" clone="$WORK/c1-clone"
  new_repo "$origin"
  commit_file "$origin" base.txt base "A base"

  git clone -q --local "$origin" "$clone"
  new_repo "$clone"   # git clone doesn't copy local config — reapply

  commit_file "$clone" t1.txt trailing1 "trail1"
  commit_file "$clone" t2.txt trailing2 "trail2"
  local base; base="$(git -C "$clone" rev-parse HEAD)"
  commit_file "$clone" feature.txt feature "agent: real change"

  # simulate the squash-merged PR landing on origin/main as ONE new commit under a
  # new SHA, combining both trailing commits' content (as a real squash merge would)
  printf '%s\n' trailing1 > "$origin/t1.txt"
  printf '%s\n' trailing2 > "$origin/t2.txt"
  git -C "$origin" add t1.txt t2.txt
  git -C "$origin" commit -q -m "squash of trail1+trail2"
  git -C "$clone" fetch -q origin

  # old behavior: no base recorded -> do_rebase falls back to whole-branch replay
  local old_wt="$WORK/c1-wt-old"
  cp -r "$clone" "$old_wt"
  new_repo "$old_wt"
  git -C "$old_wt" fetch -q origin
  do_rebase "$old_wt" origin/main "" >/dev/null 2>&1
  if [ -f "$old_wt/feature.txt" ]; then
    fail "case1: expected the whole-branch replay to lose the agent's commit, but feature.txt survived (scenario no longer reproduces the bug)"
  fi

  # fix: base recorded -> do_rebase replays only base..HEAD
  local new_wt="$WORK/c1-wt-new"
  cp -r "$clone" "$new_wt"
  new_repo "$new_wt"
  git -C "$new_wt" fetch -q origin
  do_rebase "$new_wt" origin/main "$base" >/dev/null 2>&1 || fail "case1: do_rebase with a valid base exited non-zero"
  local head main_sha; head="$(git -C "$new_wt" rev-parse HEAD)"; main_sha="$(git -C "$new_wt" rev-parse origin/main)"
  [ "$head" != "$main_sha" ] || fail "case1: branch collapsed to origin/main — agent's commit was dropped"
  [ -f "$new_wt/feature.txt" ] || fail "case1: agent's feature.txt is missing from the replayed tree"
  ok "case1 (#18 regression): --onto base preserves the agent's commit"
}

# --- Case 2: the ordinary case ------------------------------------------------
# Clone exactly at main, one agent commit — the path that already works today.
# --onto with a valid base must not regress it.
case2() {
  local origin="$WORK/c2-origin" clone="$WORK/c2-clone"
  new_repo "$origin"
  commit_file "$origin" base.txt base "A base"

  git clone -q --local "$origin" "$clone"
  new_repo "$clone"
  local base; base="$(git -C "$clone" rev-parse HEAD)"
  commit_file "$clone" feature.txt feature "agent: real change"
  git -C "$clone" fetch -q origin

  do_rebase "$clone" origin/main "$base" >/dev/null 2>&1 || fail "case2: do_rebase exited non-zero"
  local head main_sha; head="$(git -C "$clone" rev-parse HEAD)"; main_sha="$(git -C "$clone" rev-parse origin/main)"
  [ "$head" != "$main_sha" ] || fail "case2: agent's commit was dropped"
  [ -f "$clone/feature.txt" ] || fail "case2: agent's feature.txt is missing"
  git -C "$clone" log -1 --format=%s | grep -q "agent: real change" || fail "case2: commit message was not preserved"
  ok "case2 (ordinary case): commit replays intact"
}

# --- Case 3: missing .agent/base ---------------------------------------------
# No base recorded (a clone predating this feature) -> do_rebase must fall back
# to a whole-branch rebase and still produce a pushable branch, not abort.
case3() {
  local origin="$WORK/c3-origin" clone="$WORK/c3-clone"
  new_repo "$origin"
  commit_file "$origin" base.txt base "A base"

  git clone -q --local "$origin" "$clone"
  new_repo "$clone"
  commit_file "$clone" feature.txt feature "agent: real change"
  git -C "$clone" fetch -q origin

  do_rebase "$clone" origin/main "" >/dev/null 2>&1 || fail "case3: fallback rebase exited non-zero"
  [ -f "$clone/feature.txt" ] || fail "case3: agent's feature.txt is missing after the fallback rebase"
  ok "case3 (missing .agent/base): fallback still produces a pushable branch"
}

# --- Case 4: a base that is NOT an ancestor of the base branch ----------------
# The #26 regression. Clones created before base-recording existed get .agent/base
# written at their first RE-dispatch, when HEAD is already the agent's commit. Using
# that as the replay base drops the commit the later work builds on. do_rebase must
# reject such a base (it isn't an ancestor of $baseref) and fall back to a whole-
# branch replay that keeps every agent commit.
case4() {
  local origin="$WORK/c4-origin" clone="$WORK/c4-clone"
  new_repo "$origin"
  commit_file "$origin" base.txt base "A base"

  git clone -q --local "$origin" "$clone"
  new_repo "$clone"

  # two dependent agent commits: the second edits the file the first created
  commit_file "$clone" feature.txt v1 "agent: feature"
  local first; first="$(git -C "$clone" rev-parse HEAD)"
  commit_file "$clone" feature.txt v2 "agent: revise the feature"
  git -C "$clone" fetch -q origin

  # bad base: the agent's OWN first commit, not a dispatch base
  do_rebase "$clone" origin/main "$first" >/dev/null 2>&1 \
    || fail "case4: do_rebase exited non-zero (should have fallen back, not failed)"
  [ "$(git -C "$clone" rev-parse HEAD)" != "$(git -C "$clone" rev-parse origin/main)" ] \
    || fail "case4: branch collapsed to origin/main — the bad base was trusted"
  [ "$(git -C "$clone" rev-list --count origin/main..HEAD)" = 2 ] \
    || fail "case4: expected BOTH agent commits replayed, got $(git -C "$clone" rev-list --count origin/main..HEAD)"
  grep -q v2 "$clone/feature.txt" || fail "case4: the revise commit's content is missing"
  ok "case4 (#26): a non-ancestor base is rejected, falling back to a full replay"
}

# --- Case 5: head_is_base, the push backstop ----------------------------------
# #25: after a failed rebase the worktree sits at the base with nothing applied.
# Pushing that wipes the branch, so it must be detected regardless of the cause.
case5() {
  local origin="$WORK/c5-origin" clone="$WORK/c5-clone"
  new_repo "$origin"
  commit_file "$origin" base.txt base "A base"
  git clone -q --local "$clone-tmp" 2>/dev/null || git clone -q --local "$origin" "$clone"
  new_repo "$clone"
  git -C "$clone" fetch -q origin

  git -C "$clone" checkout -q --detach origin/main
  head_is_base "$clone" origin/main \
    || fail "case5: a worktree sitting exactly at the base was not detected"

  commit_file "$clone" feature.txt feature "agent: real change"
  ! head_is_base "$clone" origin/main \
    || fail "case5: a worktree with an agent commit was wrongly reported as base-only"
  ok "case5 (#25): head_is_base detects the unshippable base-only state"
}

case1
case2
case3
case4
case5
