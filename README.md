<p align="center">
  <img src="docs/banner.svg" width="820"
       alt="007 — license to operate. A sandboxed Claude Code agent fleet; run --dangerously-skip-permissions, safely.">
</p>

# 007

Run Claude Code agents **fast, unattended, and in parallel** — safely — by putting
each whole agent inside a firewalled container and letting a trusted host
supervisor do the signing + pushing. The point is **dev speed**; the security is
the cheap enabler that makes "unattended `--dangerously-skip-permissions`" safe.

Generic core + one per-project config (`007.conf`), so the mechanism drops into
any repo. Standalone and MIT-licensed; first proven end-to-end on the gefion
codebase.

**You drive it from a Claude Code session, not the terminal.** The `/007` skill
turns *"fix #212"* into a written brief, a dispatched contained agent, and a shipped
PR via M — you supervise, you don't hand-run the plumbing. The `./007` and `M`
commands throughout this README are the machinery that skill drives.

## Key features

- **Driven from a Claude Code session.** The `/007` skill runs the whole prep →
  brief → dispatch → ship loop from chat — you describe the issue and review the PR;
  the CLI is the substrate it drives.
- **Read-only advisor agents.** `007 brief` has Q draft an execution-ready brief from an
  issue; and by default M runs an independent reviewer over each field agent's diff before
  the PR and folds the verdict in — advisory, not a gate (`SANDBOX_REVIEW=0` hands it back
  to you). Both contained, both produce a document, so you verify before you dispatch and
  again before you ship.
- **Whole agent in a firewalled box.** Each field agent runs
  `--dangerously-skip-permissions` inside its own container — free to edit, run
  tests, and commit, behind **default-deny egress** (only the Anthropic API + your
  dev DB) with no host credentials. Structural containment, not a tool-allowlist.
- **Keys never touch the agent.** The worker can't push, sign, or reach GitHub.
  The host handler **M** — the only key-holder — re-signs each commit with *your*
  key, **authors it as you**, pushes, and opens the PR. You review PRs, not
  permissions.
- **Parallel fleet, fully isolated.** Run many agents at once; each gets its own
  clone, branch (`work/<task>`), container, and **per-worker test DB** — no
  collisions.
- **The agent can talk back — three ways.** Out-of-scope bugs → `findings.jsonl`
  (M files them as issues). A fork it can't resolve → `questions.md` (it **pauses**;
  you `007 answer`, it **resumes** from its work-in-progress). A call it *can* make
  → `decisions.md` (M surfaces it as "Design calls" in the PR for you to confirm).
- **Bounded, never wasteful.** Per-agent turn + wall-clock caps; on overrun the
  agent is stopped and its work-in-progress is **auto-salvaged** (auto-committed +
  gated → shipped if green, skipped if not) — a runaway can't burn tokens or lose
  work.
- **A gate before it ships, and CI closes the loop.** The worker runs your test gate
  (wall-clock bounded); M only ships a green handoff; CI runs the full suite on the PR.
  If that CI comes back red, **`007 pr-watch` re-dispatches the agent to fix it** — the
  failing logs plus its original brief, bounded so it can't thrash — then re-ships and
  merges once green. You stay the final gate.
- **Governance built in.** All **DDL / schema changes need owner approval** — the
  agent is told to *stop and report* rather than invent schema.
- **Drops into any repo.** One per-project file (`007.conf`) + two skills that
  travel with it: `operator` (drive the fleet + write briefs) and `field-protocol`
  (the agent's house rules). Auth via a Claude subscription token or an API key.
  Self-hosted, ~300 lines of auditable bash, MIT.

## The main interface — the `/007` skill

You rarely type the CLI by hand. The **`skills/operator`** skill teaches a host
Claude Code session the whole `prep → brief → dispatch → ship` workflow — how to
turn an issue into a brief a fire-and-forget agent can execute, dispatch the fleet,
and ship each result via M. Activate it once:

```bash
ln -s ~/src/007/skills/operator ~/.claude/skills/007   # then `/007` in any session
```

Then, in any Claude Code session on the repo, run `/007` and say what you want
fixed — the skill writes the brief, dispatches the contained agent, and hands the
result to M for signing + the PR. (The `field-protocol` skill is separate — it's
mounted into the *container* for the agent, not installed on your host.)

The `./007` and `M` commands in the rest of this README are exactly what the skill
drives; reach for them directly when you want manual control.

## The name — 007, M, Q (and how it maps to the design)

The names are a James Bond conceit, and each one is load-bearing — it *is* the role.

- **007** — a "00" agent has a *license to kill*; the field agent has a **license
  to operate** — permission to run `--dangerously-skip-permissions` and act without
  asking. The container is what makes that license safe. The whole tool is named
  for this: an agent you can turn loose, *because* it's boxed.
- **M** — Bond's superior at MI6, who holds the authority and sanctions the
  mission. Here **M is the host handler that holds *your* keys** — the only
  component that can sign, push, open PRs, or file issues. The field agent acts,
  but its work isn't *official* until M signs it. (Called "the supervisor" in the
  sections above.)
- **Q** — the quartermaster who **briefs** Bond and equips him before a mission.
  Here **Q is the briefer role** — turning an issue into an execution-ready brief
  (design settled *before* dispatch) so a fire-and-forget agent can execute
  without asking. Q is a *role*, not yet a separate program — currently played by
  you / the orchestrating session (the `operator` skill **is** the Q discipline).

So the flow is the Bond hierarchy: **Q briefs → 007 executes (contained) → M
authorizes + ships.** The naming isn't decoration — it encodes the separation of
concerns that *is* the trust model: the field agent is deliberately powerless (no
keys), authority is centralized in the host (M), and briefing is a distinct
up-front discipline (Q). *You review the finished mission (the PR); you don't hand
out permissions.*

## Why this shape (vs the alternatives)

The decisive requirement is **run `--dangerously-skip-permissions` safely.** That
demands *structural* containment (the box holds the agent no matter what it does),
not *policy* (a tool-allowlist that fails silently if wrong). So the **whole agent
runs in the container** — unlike Dagger container-use (agent on host + MCP tools),
where skip-permissions leaves native host tools unguarded.

## Trust model — capability, not politeness

The worker **cannot** push or sign, because it lacks the capability:
- its clone has **no git remote** → nowhere to push;
- **no SSH signing key, no push credential** → commits land unsigned; the
  supervisor re-signs with your key and pushes;
- **default-deny egress firewall** (fail-closed): only the Anthropic API + the
  configured host DB are reachable — **no GitHub** (the supervisor brokers PRs and
  issues; smallest exfil surface);
- runs **non-root as your UID**; blast radius = a throwaway clone + dev-DB writes.

`worker/settings.json` deny-rules are defense-in-depth only.

## Quickstart

```bash
# Auth — a Claude subscription token (preferred: no API spend) OR an API key.
export CLAUDE_CODE_OAUTH_TOKEN=…     # from `claude setup-token`; leave ANTHROPIC_API_KEY unset
# export ANTHROPIC_API_KEY=…         # alternative — bills API credits

# Build the image once, at your host UID so clone files stay owned by you.
docker build -t 007-worker --build-arg UID=$(id -u) --build-arg GID=$(id -g) worker/

# Dispatch a field agent on a task (attached: streams to your terminal).
./007 fix-210 "Fix #210: enforce max_positions in the backtest engine. TDD."

# Ship it — M re-checks (smoke + drift), re-signs with your key, opens the PR.
./M --once
```

You review **PRs**, not permissions.

## Ways to use it in a project

**One task, watch it.**
```bash
./007 fix-210 "Fix #210 …"      # attached
./M --once                       # sign + author + push + PR
```

**A fleet, fire-and-forget.** Dispatch many; the supervisor ships each as it goes green:
```bash
./007 --detach fix-210        "Fix #210 …"
./007 --detach add-authz-test "Add tests for the authz middleware …"
./007 --detach refactor-cli   "Split cli.py's fundamentals commands into a submodule …"
./M     # daemon: watches every clone, ships each green handoff
```
Every worker is isolated — own clone, branch `work/<task>`, container, and test DB
(`…_ws_<task>`) — so parallel runs never collide.

**Let the agent file the bugs it trips over.** The bundled `field-protocol` skill
already tells every agent to record out-of-scope findings (rather than fix them)
to `.agent/findings.jsonl`; the contained agent can't reach GitHub, so it writes
the data and **M files the issues** on the repo. No brief boilerplate needed —
though you can nudge it:
```bash
./007 fix-210 "Fix #210. Stay alert for unrelated bugs and log them per your field protocol."
```

**Operate.**
```bash
./007 status          # workers + handoff state (working / READY / pushed)
./007 logs fix-210    # live agent output
./007 stop fix-210    # kill a worker
```

**Let the agent ask when it's genuinely stuck.** For a task that hinges on a
design fork you couldn't pre-decide, the agent **pauses and asks** instead of
guessing — it writes the question and suspends (`needs_input`); you answer and it
**resumes from its work-in-progress**:
```bash
./007 status                     # shows "needs_input" for a paused task
./007 questions fix-210          # read the question
./007 answer fix-210 "Use rank-based selection."   # answer + resume
```
Reserve it for big forks — the brief should still settle everything you can.

**Enter the box.** Debug a task's environment, or drive Claude interactively inside it:
```bash
./007 shell fix-210            # a bash shell in the worker's box (clone · venv · dev DB)
./007 shell fix-210 --locked   # ...with the agent's fail-closed firewall reproduced
./007 shell fix-210 --agent    # interactive Claude in the box (still gated + shipped by M)
```
For debugging a stuck task, running the gate by hand, or present-human / exploratory work.

**Drive the shipped PRs to merged.** CI on the PR is the real gate. `pr-watch` merges what
passes (handling the strict "up to date" rule), and on a red **re-dispatches the agent to
fix it** — the same brief-in-context loop as `revise`, bounded so it can't thrash:
```bash
./007 pr-fix   fix-210                  # re-dispatch to fix its PR's failing CI (one pass)
./007 pr-watch fix-210 add-authz-test   # merge greens; auto-pr-fix reds; until merged/capped/timeout
```
Run `pr-watch` in the background with your host auth token exported (it dispatches agents
and runs M). You stay the final gate — it merges only what CI already passed.

## Adopt it in another project

```bash
cd ~/src/otherproject
/path/to/007/007 init          # scaffolds 007.conf
$EDITOR 007.conf               # deps build, test gate, DB, egress, timeouts, findings
/path/to/007/007 <task> "<prompt>"
```

`007.conf` is the ONLY project-specific file — how to build deps, the test gate
(+ `SANDBOX_GATE_TIMEOUT`), an optional per-worker DB (`%TASK%`), the egress
allowlist, sign/push policy, and findings cap/label. The core stays generic; see
`007.conf.example`. The first run builds a cached dependency venv (later runs start
in seconds); a hung or firewall-blocked gate fails closed at the timeout.

## The flow

```mermaid
flowchart TD
    YOU["You — the invoker (and reviewer)<br/>drive it from the /007 skill: pick the issue,<br/>approve the brief, dispatch, then review the PR"]
    Q["Q — 007 brief (read-only)<br/>drafts an execution-ready brief"]

    subgraph box["firewalled container — no keys, fail-closed egress"]
      direction TB
      FA["007 field agent<br/>skip-permissions: edit, commit, .agent/progress"]
      GATE["gate — run the test suite<br/>serialized by the semaphore, salvage on timeout"]
      REV["independent reviewer, read-only<br/>writes .agent/review.md"]
    end

    subgraph host["host — M holds your keys"]
      M["M — re-sign as owner, push,<br/>open PR with review + design calls + findings"]
    end

    YOU -.->|"007 brief (optional)"| Q
    Q -.->|brief| YOU
    YOU -->|"dispatch (007 task)"| FA
    FA -.->|"needs_input / decisions"| YOU
    FA --> GATE
    GATE -->|"green handoff"| M
    M -->|"run reviewer (default)"| REV
    REV -->|review.md| M
    M -->|PR| YOU
    M --> CI["CI on the PR<br/>the authoritative gate"]
    YOU -.->|"007 revise (if the review asks)"| FA
    CI -.->|"red → 007 pr-fix (re-dispatch to fix)"| FA
    CI -->|"green → 007 pr-watch merges"| MERGED["merged"]
    YOU -->|approve| MERGED
```

*Solid = the automatic ship path; dashed = the human-in-the-loop steps you drive (invoke
Q, answer escalations, revise). After the PR, **CI is the real gate**: `007 pr-watch` merges
what passes and, on a red, re-dispatches the agent via `007 pr-fix` (bounded) to fix it —
the same brief-in-context loop as `revise`. Everything in the box is contained — no keys,
fail-closed egress.*

Worker edits + tests in its box → commits (unsigned, throwaway identity) → on a
gate that passes within its timeout, drops `.agent/handoff.json`. If the agent
couldn't commit, the worker **auto-commits** so nothing is stranded. An agent is
also **turn- and time-capped** (`SANDBOX_MAX_TURNS` / `SANDBOX_AGENT_TIMEOUT`), so a
runaway is stopped and *salvaged* (its work-in-progress auto-committed + gated),
never left to burn tokens. Throughout, the agent drops milestone breadcrumbs to
`.agent/progress`; if it's cut off, the salvage folds the last **phase** into the
handoff (and tags it `salvaged`, not `ready`), so a finished-but-cut run is
distinguishable from one that barely started. On a **green-gated** handoff the
supervisor fetches that branch, `rebase -f --gpg-sign`s it with **your**
key **and resets the author to you**, pushes, opens the PR (surfacing the agent's flagged **design calls** from
`.agent/decisions.md`), and files any `.agent/findings.jsonl` as issues. You
review PRs, not permissions.

## Status

**Loop closed end-to-end (2026-08):** a contained agent on a Claude subscription
fixed a real issue → auto-commit → gate → **host-signed, host-authored PR** (#215
on gefion). Verified along the way: firewall fail-closed (DB reachable, external
egress blocked); N isolated parallel workers; in-worker push refused; unsigned
worker commit → signed + author-reset PR; a hung gate fails closed at its timeout.
Newer bits — agent-reported findings → filed issues — are implemented and
unit-checked but not yet exercised by a live agent.

**Hardening TODO:** inject auth via a host proxy so the agent never holds the raw
token (today it's in the container env). The rest — skills, budget/ledger +
in-progress reporting, stream-json logging, per-task model/effort — is in
`ROADMAP.md`.
