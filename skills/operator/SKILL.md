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
   re-checks (smoke + drift), signs + authors with your key, pushes, opens the PR
   (titled from the agent's summary, with a small provenance link back to 007), and
   files `.agent/findings.jsonl` as issues. With no Conventional title from the
   agent's summary or commits, the PR opens as a `[needs title]` draft — retitle it.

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

The container's `field-protocol` skill already handles the rest — commit, write a
PR-ready `.agent/summary.txt`, leave `.agent/progress` breadcrumbs, don't push
(expected), stay in scope, and log out-of-scope bugs to `.agent/findings.jsonl`. So
your brief carries only the task.

**Rule of thumb:** if you couldn't hand the brief to a competent new engineer and
expect the right diff back *without a conversation*, it's underspecified — tighten
it before dispatching.

## Q (draft the brief) and independent review

- **`007 brief <task> "<issue/ask>"`** — a read-only agent (Q) investigates the repo and
  writes an *execution-ready* brief to `.agent/brief.md`. Read and tighten it, then
  dispatch with it. Reviewing a plan is far cheaper than reviewing a bad diff.
- **Independent review runs by default.** When `M` ships a green handoff it first runs a
  read-only reviewer over the diff (against the brief) and folds the verdict into the PR as
  an "Independent review" section. It is **advisory, not a gate** — the PR still opens and
  you decide (if the verdict isn't `approve`, M opens it as a **draft** with a prompt to
  `007 revise <task>`; `007 revise` marks it ready again once the review is clean). Set
  **`SANDBOX_REVIEW=0`** to turn it off and review the PR yourself. You can
  also run **`007 review <task>`** by hand for an on-demand or re-review (M reuses an
  existing one). Note: M needs the host auth token in its environment to run the reviewer.
- **`007 revise <task>`** — read the review, and if it's worth acting on, run **one** revise
  pass: the field agent resumes from its committed work, addresses the findings, and
  re-gates (M then re-ships and re-reviews the new diff). You trigger each round — it never
  loops on its own, so a fixer can't just talk the reviewer down.

## After the PR: CI failures and merges

The box gate is an early filter; **the authoritative gate is CI on the PR**. A shipped PR
can still come back red, and the context to fix it — the brief, the agent's own diff —
survives in the clone (`~/.007/<repo>/<task>`). So the fixer is the field agent again:

- **`007 pr-fix <task>`** — the CI analog of `revise`. It reads the PR's failing check(s),
  pulls a tail of the failing run's log, folds that plus the original brief into the prompt,
  and re-dispatches the agent to fix it → re-gate → M re-ships (updating the open PR).
  **Bounded** to `SANDBOX_PR_FIX_MAX` rounds (default 2); past the cap it stops and leaves
  the PR for you, so an agent can't thrash forever chasing a red CI. One pass per call.
- **`007 pr-watch <task>...`** — the auto-loop that answers "who picks it up?". For each PR
  it **merges greens** (handling gefion's strict "up to date" rule by updating BEHIND
  branches after each merge), and on a **CI failure auto-runs `007 pr-fix`** then `M --once`
  to re-ship. Loops until every task is merged, hits the fix cap, or `SANDBOX_PR_WATCH_TIMEOUT`
  (default 2h). Fixes run **serially** (one agent at a time). Run it in the background with
  the host auth token in its environment (it dispatches agents and runs M).
- **You stay the final gate:** PRs are never auto-*approved* — pr-watch merges only what CI
  already passed. Keep the round cap low so a genuine design problem surfaces to you fast.
- **Conflicts are the one thing it won't auto-resolve.** A branch stuck BEHIND on a real
  merge conflict can't be mechanically updated; pr-watch retries until the timeout, then
  reports it unresolved. Re-dispatch that task to rebase against the new `main` (the agent
  resolves the *semantic* conflict). **Avoid it up front:** don't put two issues that touch
  the same file in one wave — sequence them so `main` moves under them one at a time.

## Size the fleet to the host

The heavy moment isn't the agent (Claude coding is light, API-bound) — it's the
**gate**: each worker's test run re-inits a DB and loads the whole suite. Fire many
`--detach` agents at once and their gate-spikes land together and starve the host —
a memory-starved box flakes tests and times agents out.

- **Gauge first:** cores, free RAM, the container-VM allocation, and how many
  `007-` containers are already live (`docker ps`).
- **Size to the gate, not the agent:** on a modest host a DB-backed suite wants only
  ~2–3 concurrent gates. Cap the fleet accordingly and dispatch in waves, not all at
  once.
- **Don't compete with your own fleet:** don't run a manual re-gate (`007 shell …`
  running the suite) alongside a live fleet on a small host.

The **gate semaphore** is the backstop for when you forget: gates serialize across
the fleet via a shared lock (`SANDBOX_GATE_LOCK_WAIT`, default 1800s; `0` allows
parallel gates on a capable host), so an oversubscribed host queues instead of
thrashing.

## Enter the box (debug, or drive interactively)

`007 shell <task>` drops you into the worker's exact environment — the clone at
`/workspace`, the cached venv on `PATH`, the per-worker dev DB reachable — to debug a
stuck task, run the gate by hand, or poke the database. A live agent container is
attached to; otherwise a fresh box runs on the persistent clone.

- `007 shell <task>` — a bash shell (open egress, so you can `pip install` a debug tool).
- `007 shell <task> --locked` — same, but reproducing the agent's fail-closed firewall,
  to see exactly what the agent could and couldn't reach.
- `007 shell <task> --agent` — run Claude *interactively* in the box: a safe REPL for a
  `--dangerously-skip-permissions` agent. On exit it still flows through auto-commit →
  gate → handoff, so M can ship it.

Reach for it on a stuck / `needs_input` / `salvaged` task, or for exploratory,
present-human work — not the fire-and-forget default.

## Publishing under a separate identity

M signs and authors commits from the **repo's own git config**, so a repo
configured with a pseudonymous identity gets correctly-attributed commits with
no extra work. What does *not* follow that config is anything routed through
`gh` — it acts as whatever GitHub account `gh` is authenticated to. So an
opened PR, an edited PR, or a filed finding-issue appears publicly under your
personal account even when every commit says otherwise, and that can't be
fully retracted. The default PR footer also embeds a personal GitHub URL.

If the operator says a repo is pseudonymous, published under a different
identity, or that they don't want their account/name on it, set **one** flag in
that project's `007.conf`:

```
: "${SANDBOX_ANONYMOUS=1}"
```

It implies `SANDBOX_PR=0` (push, don't open/edit PRs), `SANDBOX_FINDINGS=0`
(don't file issues), an empty `SANDBOX_PROVENANCE` (no attribution footer) and
`SANDBOX_ATTRIBUTION=0` (no mention of 007 in PR or issue text) — one switch so
anonymity can't end up half-configured. Any of them set explicitly still wins,
if you want one step back on deliberately.

A repo that is published under the operator's own identity but shouldn't
advertise 007 (a work or client repo) needs only `SANDBOX_ATTRIBUTION=0`: PRs
and issues are still opened, without the footer or 007's name.

The workflow otherwise runs unchanged: sandboxed agent, gate, re-sign, push.
It stops at the signed push, and the operator opens the PR themselves under
the identity that owns the repo.

**Don't infer this from the repo name** — ask if it's unclear, and don't record
which projects are pseudonymous in this file or in the 007 repo, since both are
shareable and that mapping is itself the thing being protected.

## Config & gotchas

- One per-project file, `007.conf` (`007 init` scaffolds it): deps build, test
  gate + `SANDBOX_GATE_TIMEOUT`, worker cap `SANDBOX_AGENT_TIMEOUT`, gate serialization
  `SANDBOX_GATE_LOCK_WAIT`, per-worker DB (`%TASK%`), egress allowlist, sign policy,
  findings cap/label.
- Build the image with your **host UID/GID** or the clone's files mismatch
  ("dubious ownership").
- Each worker is fully isolated (own clone, branch `work/<task>`, container, test
  DB `…_ws_<task>`) — safe to run many in parallel (but mind the gate load above).
- A hung or firewall-blocked gate **fails closed** at the timeout; M skips any
  handoff whose gate isn't green.
- **Scope the gate (`SANDBOX_TEST`) broad enough to cover collateral edits.** A
  correct fix often must also update an *existing* test that encoded the old
  behavior — a single-file gate won't run it, so the handoff goes green without
  verifying the change. Prefer a topic filter (`pytest -k "exchange or
  fundamental"`) over one named file.
- **DDL needs explicit owner approval — always.** All schema changes (tables,
  columns, indexes, migrations) require the owner's sign-off BEFORE dispatch.
  Settle and approve the schema DESIGN with the owner first, then put the approved
  shape in the brief — the agent implements it, never designs it. Schema-touching
  PRs are owner-reviewed and never auto-merged. (The field-protocol tells agents to
  stop and report rather than invent DDL; the real gate is you approving up front.)
  With a `007.policy.yaml` in the repo (`007 init` writes one), M also checks every
  change against it and opens a matching PR as a labelled draft that `pr-watch`
  never merges, whether or not the agent followed the rule.
- **The agent can ask.** If a task hinges on a design fork you couldn't
  pre-decide, the agent **pauses** (`needs_input`) and writes a question instead of
  guessing. Surface it with `007 status` / `007 questions <task>`, and answer +
  resume with `007 answer <task> "…"` (it continues from its work-in-progress).
  It's for *big* forks only — keep briefing well.
- **The agent flags its judgment calls.** For forks it *can* decide, it proceeds
  but records the call to `.agent/decisions.md`; M surfaces these as a "Design
  calls" section in the PR for you to confirm at review.
- **Progress is visible; salvage is honest.** The agent drops milestone breadcrumbs
  to `.agent/progress` (`diagnosed → tests-written → implemented → ready`); `007
  status` shows the live phase. If the wall-clock cap cuts a run off, it's tagged
  `salvaged` (not `ready`) and M reports the phase it reached on a skip — so a
  finished-but-cut run (→ `007 shell <task>` to re-gate) is distinguishable from one
  that barely started (→ discard). Ship still requires a green gate; the breadcrumb
  only informs.
