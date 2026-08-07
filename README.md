# 007

Run Claude Code agents **fast, unattended, and in parallel** — safely — by putting
each whole agent inside a firewalled container and letting a trusted host
supervisor do the signing + pushing. The point is **dev speed**; the security is
the cheap enabler that makes "unattended `--dangerously-skip-permissions`" safe.

Generic core + one per-project config (`007.conf`), so the mechanism drops
into any repo. Prototyped here in gefion; extracts cleanly to a standalone
`claude-sandbox` repo.

## Why this shape (vs the alternatives)

The decisive requirement is **run `--dangerously-skip-permissions` safely.** That
demands *structural* containment (the box holds the agent no matter what it does),
not *policy* (a tool-allowlist that fails silently if wrong). So the **whole agent
runs in the container** — unlike Dagger container-use (agent on host + MCP tools),
where skip-permissions leaves native host tools unguarded. See the decision trail
in memory / the `feat/007` history.

## Trust model — capability, not politeness

The worker **cannot** push or sign, because it lacks the capability:
- its clone has **no git remote** → nowhere to push;
- **no SSH signing key, no push credential** → commits land unsigned; the
  supervisor re-signs with your key and pushes;
- **default-deny egress firewall** (fail-closed): only the Anthropic API + the
  configured host DB are reachable — **no GitHub** (public repo → supervisor
  brokers issue context; smallest exfil surface);
- runs **non-root as your UID**; blast radius = a throwaway clone + dev-DB writes.

`worker/settings.json` deny-rules are defense-in-depth only.

## Use it

```bash
export ANTHROPIC_API_KEY=…                         # (or a persisted ~/.claude login)

# one worker, attached
./007 fix-210 "Fix #210: enforce max_positions, TDD"

# a fleet, fire-and-forget
./007 --detach fix-210 "…"
./007 --detach fix-211 "…"

./007 status            # workers + handoff state
./007 logs fix-210
./007 stop fix-210

# the supervisor (host, holds your keys): re-sign + push + open PRs
./M                   # watches; or --once for a single sweep
```

Each worker gets its own clone (`~/.007/<repo>/<task>`), branch
(`work/<task>`), container, and **test DB** (`gefion_ws_<task>` → isolated
`_test` DB) so parallel `pytest` runs don't collide. Deps live in a cached venv
volume (first run builds them; later runs start in seconds).

## The flow

`run-worker` → worker edits + tests in its box, commits **unsigned**, and on a
green gate drops `.agent/handoff.json`. The **supervisor** fetches that branch,
re-runs the gate, `git rebase -f --gpg-sign`s it with **your** key, pushes, and
opens the PR. You review **PRs**, not permissions.

## Reuse in another project

```bash
cd ~/src/otherproject
/path/to/007/007 init      # writes 007.conf
$EDITOR 007.conf                            # runtime, test cmd, services, egress
/path/to/007/007 <task> "<prompt>"
```

`007.conf` is the ONLY project-specific file — image/setup, test command,
optional DB (`%TASK%` → per-worker), egress allowlist, and sign/push policy. The
core stays generic. See `007.conf.example`.

## Validated (colima, 2026-08)

- **firewall** — host dev DB reachable, external egress (example.com) blocked,
  Anthropic API reachable; **fail-closed** if the firewall can't apply.
- **isolation** — N parallel workers, separate clones/branches/commits + test
  DBs, no collision; **push refused** in the worker (no remote).
- **supervisor** — an unsigned worker commit is re-signed with the host key and
  pushed as a **signed** commit.

## Not yet exercised (needs live creds)

- the actual Claude agent running autonomously in the box (needs API auth) —
  the mechanics around it are validated via a stand-in command;
- `gh pr create` against real GitHub (needs a github remote + push creds);
- **hardening TODO:** inject the API key via a host auth-proxy so the agent never
  holds the raw key (today it's in the container env — blast radius = API spend).
