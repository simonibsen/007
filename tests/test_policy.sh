#!/usr/bin/env bash
# Exercises lib/policy.py and M's reading of its output (#7). The rules in
# 007.policy.yaml are enforced on the diff, not left to the agent: a match, or a
# policy that can't be applied, drafts and labels the PR.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"
PC="$REPO_ROOT/lib/policy.py"

# shellcheck source=/dev/null
. "$REPO_ROOT/M"

export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

fail() { echo "FAIL - $1"; exit 1; }
ok() { echo "ok - $1"; }

# repo <name> [policy-file]: a repo whose base commit carries the policy (if given).
repo() {
  local r="$WORK/$1"; mkdir -p "$r/src"; git init -q -b main "$r"
  echo 'x = 1' > "$r/src/app.py"
  [ -n "${2:-}" ] && cp "$2" "$r/007.policy.yaml"
  git -C "$r" add -A; git -C "$r" commit -q -m "chore: base"
  printf '%s' "$r"
}
change() { local r="$1" f="$2"; mkdir -p "$(dirname "$r/$f")"; printf '%s\n' "$3" >> "$r/$f"; git -C "$r" add -A; git -C "$r" commit -q -m "feat: change"; }
ids() { "$PC" check "$1" HEAD~1 HEAD | jq -r '[.matches[]?.id] | join(",")'; }

EX="$REPO_ROOT/007.policy.yaml.example"

# --- the example policy, read by the stdlib parser -----------------------------
r="$(repo ddl "$EX")"; change "$r" src/app.py 'cur.execute("ALTER TABLE trades ADD COLUMN fee numeric")'
[ "$(ids "$r")" = ddl-owner-approval ] || fail "DDL in code not caught: $(ids "$r")"
r="$(repo mig "$EX")"; change "$r" migrations/0042_add_fee.sql '-- empty'
[ "$(ids "$r")" = ddl-owner-approval ] || fail "migration file not caught: $(ids "$r")"
r="$(repo dep "$EX")"; change "$r" requirements.txt 'requests==2.0'
[ "$(ids "$r")" = dependency-changes ] || fail "dependency change not caught: $(ids "$r")"
r="$(repo clean "$EX")"; change "$r" src/app.py 'y = 2  # CREATE a variable, not a table'
[ "$(ids "$r")" = "" ] || fail "a clean change matched: $(ids "$r")"
ok "the example policy catches DDL in code, migrations and dependency changes, and passes a clean change"

# --- the policy is read from the base, and editing it is itself a match ----------
r="$(repo self "$EX")"
printf 'rules:\n  - id: nothing\n    paths: [\x27^never$\x27]\n' > "$r/007.policy.yaml"
echo 'cur.execute("DROP TABLE trades")' >> "$r/src/app.py"
git -C "$r" add -A; git -C "$r" commit -q -m "feat: sneaky"
[ "$(ids "$r")" = "policy-file-changed,ddl-owner-approval" ] || fail "self-edit: $(ids "$r")"
ok "a change can't rewrite its own policy: the base's rules apply, and the edit is flagged"

r="$(repo none)"; change "$r" src/app.py 'cur.execute("DROP TABLE trades")'
[ "$(ids "$r")" = "" ] || fail "no policy should mean no matches: $(ids "$r")"
r="$(repo adds)"; cp "$EX" "$r/007.policy.yaml"; git -C "$r" add -A; git -C "$r" commit -q -m "chore: policy"
[ "$(ids "$r")" = policy-file-changed ] || fail "adding a policy: $(ids "$r")"
ok "with no policy nothing is enforced, and a change that adds one is flagged"

# --- a policy that can't be applied fails closed ---------------------------------
bad="$WORK/bad.yaml"; printf 'rules:\n  - id: r\n    detect: telepathy\n' > "$bad"
r="$(repo bad "$bad")"; change "$r" src/app.py 'z = 3'
out="$("$PC" check "$r" HEAD~1 HEAD)"; rc=$?
[ "$rc" = 3 ] || fail "bad policy exit: $rc"
case "$(jq -r .error <<<"$out")" in *telepathy*) ;; *) fail "bad policy error: $out";; esac
ok "an unknown detector is an error, not an empty rule set"

for j in "$out" "not json at all" '{"error":"the policy checker produced no output"}'; do
  [ -n "$(policy_note "$j")" ] || fail "no draft note for: $j"
  pr_compose "$WORK" work/t "fix: x" "fix: x" "" "" "$j"
  [ "$PR_DRAFT" = "--draft" ] || fail "did not draft for: $j"
  [ "$PR_LABELS" = needs-owner-approval ] || fail "labels for '$j': $PR_LABELS"
done
ok "M drafts and labels when the policy errors or its checker output is unreadable"

# --- M's handling of matches ------------------------------------------------------
r="$(repo m "$EX")"; change "$r" src/app.py 'cur.execute("CREATE INDEX i ON t(x)")'
j="$("$PC" check "$r" HEAD~1 HEAD)"
pr_compose "$WORK" work/t "fix: x" "fix: x" "" "" "$j"
[ "$PR_DRAFT" = "--draft" ] || fail "a match did not draft"
[ "$PR_WHY" = "policy: ddl-owner-approval" ] || fail "PR_WHY: $PR_WHY"
case "$PR_BODY" in *"**ddl-owner-approval**: All DDL requires explicit owner approval."*"CREATE INDEX"*) ;; *) fail "body: $PR_BODY";; esac
pr_compose "$WORK" work/t "fix: x" "fix: x" "" "" '{"matches":[]}'
[ -z "$PR_DRAFT$PR_LABELS" ] || fail "no matches still drafted or labelled"
ok "a match drafts, labels and explains itself; no match changes nothing"
