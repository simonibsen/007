---
name: 007
description: Drive the 007 sandboxed-agent fleet. Use when the user wants to run autonomous or parallel Claude Code coding agents on this repo — dispatch a field agent that fixes an issue inside a firewalled container, then ship its work via the host handler M (which signs, authors, pushes, opens the PR, and files any bugs it reported). Covers the prep→brief→dispatch→ship workflow and, crucially, how to write a brief a fire-and-forget agent can execute without design input.
---

# Operating 007

007 runs whole Claude Code agents with `--dangerously-skip-permissions` inside
firewalled containers, one per task; a trusted host handler **M** re-signs their
commits with your key, resets the author to you, pushes, opens PRs, and files any
bugs they report. You review **PRs, not permissions**. (Trust model: the worker
has no key, no remote, and default-deny egress — it *can't* push or exfiltrate.)

Paths below assume the 007 checkout is at `~/src/007` — adjust if yours differs.

## Workflow: prep → brief → dispatch → ship

1. **One-time per machine** — build the image at your host UID (so clone files
   stay owned by you), and seed the dependency venv with open egress (no agent):
   ```bash
   docker build -t 007-worker --build-arg UID=$(id -u) --build-arg GID=$(id -g) ~/src/007/worker/
   # then let the first dispatch build the venv, or pre-seed it (see 007.conf SANDBOX_SETUP)
   ```
2. **Auth** — `export CLAUDE_CODE_OAUTH_TOKEN=…` (subscription; leave
   `ANTHROPIC_API_KEY` unset) *or* `export ANTHROPIC_API_KEY=…` (API credits).
3. **Write a brief** — the highest-leverage step; see below.
4. **Dispatch:**
   ```bash
   ~/src/007/007 <task> "<brief>"              # attached, streams to your terminal
   ~/src/007/007 --detach <task> "<brief>"     # fire-and-forget (build a fleet)
   ```
5. **Ship:** `~/src/007/M --once` (one sweep) or `~/src/007/M` (daemon). It
   re-runs the gate, signs + authors with your key, pushes, opens the PR, and
   files `.agent/findings.jsonl` as issues.

Operate: `007 status` · `007 logs <task>` · `007 stop <task>`.

## Writing a brief the agent can execute (the crucial skill)

A field agent runs **fire-and-forget — it cannot ask you a question mid-run**, so
every unresolved design fork becomes a silent guess. **Settle the design before
you dispatch.** A good brief gives:

- **The goal**, and if you already know it, the **confirmed diagnosis** — don't
  make the agent re-derive what you know.
- **The specific change** (which function, which approach), not just the symptom.
- **The test strategy** — what to write, following the repo's own patterns; if the
  repo requires TDD, say "write the failing test first."
- **Acceptance criteria** and the **files in scope** ("keep it minimal; don't
  touch unrelated files").

The container's `field-protocol` skill already handles the rest — commit, write
`.agent/summary.txt`, don't push (expected), stay in scope, and log out-of-scope
bugs to `.agent/findings.jsonl`. So your brief carries only the task.

**Rule of thumb:** if you couldn't hand the brief to a competent new engineer and
expect the right diff back *without a conversation*, it's underspecified — tighten
it before dispatching.

## Config & gotchas

- One per-project file, `007.conf` (`007 init` scaffolds it): deps build, test
  gate + `SANDBOX_GATE_TIMEOUT`, per-worker DB (`%TASK%`), egress allowlist, sign
  policy, findings cap/label.
- Build the image with your **host UID/GID** or the clone's files mismatch
  ("dubious ownership").
- Each worker is fully isolated (own clone, branch `work/<task>`, container, test
  DB `…_ws_<task>`) — safe to run many in parallel.
- A hung or firewall-blocked gate **fails closed** at the timeout; M skips any
  handoff whose gate isn't green.
- **Scope the gate (`SANDBOX_TEST`) broad enough to cover collateral edits.** A
  correct fix often must also update an *existing* test that encoded the old
  behavior — a single-file gate won't run it, so the handoff goes green without
  verifying the change. Prefer a topic filter (`pytest -k "exchange or
  fundamental"`) over one named file, so the gate covers whatever the agent
  reasonably had to touch.
- **DDL needs explicit owner approval — always.** All schema changes (tables,
  columns, indexes, migrations) require the owner's sign-off BEFORE dispatch.
  Settle and approve the schema DESIGN with the owner first, then put the approved
  shape in the brief — the agent implements it, never designs it. Schema-touching
  PRs are owner-reviewed and never auto-merged. (The field-protocol tells agents to
  stop and report rather than invent DDL; the real gate is you approving up front.)
- **The agent can ask.** If a task hinges on a design fork you couldn't
  pre-decide, the agent **pauses** (`needs_input`) and writes a question instead of
  guessing. Surface it with `007 status` / `007 questions <task>`, and answer +
  resume with `007 answer <task> "…"` (it continues from its work-in-progress).
  It's for *big* forks only — keep briefing well; the ask is a safety valve, not a
  substitute for settling what you can up front.
- **The agent flags its judgment calls.** For forks it *can* decide, it proceeds
  but records the call to `.agent/decisions.md`; M surfaces these as a "Design
  calls" section in the PR for you to confirm at review. So: blocking forks →
  `007 answer`; flag-and-proceed calls → just review them in the PR.
- **Enter the box.** `007 shell <task>` drops you into the worker's environment
  (clone at `/workspace`, venv, dev DB) to debug or run the gate by hand;
  `--locked` reproduces the fail-closed firewall; `--agent` runs Claude
  *interactively* in the box (still ends in gate → handoff → M). For debugging,
  or present-human / exploratory work — not the fire-and-forget default.
- **Progress is visible; salvage is honest.** The agent drops milestone breadcrumbs
  to `.agent/progress` (`diagnosed → implemented → tests-written → ready`); `007
  status` shows the live phase. If the wall-clock cap cuts a run off, it's tagged
  `salvaged` (not `ready`) and M reports the phase it reached on a skip — so a
  finished-but-cut run (→ `007 shell <task>` to re-gate) is distinguishable from one
  that barely started (→ discard). Ship still requires a green gate; the breadcrumb
  only informs.
