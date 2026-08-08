# 007 — Roadmap

Core is built and validated under colima. The live agent has been exercised
end-to-end; every mechanism worked — the only blocker was the API account's
credit balance ("credit too low"), which is billing state outside 007.

## Validated (2026-08-07)

- Firewall fail-closed; egress locked to Anthropic API + the configured DB.
- Cached dependency venv **reused** across workers (built once by the prep step).
- API key injected correctly; `claude` reaches `api.anthropic.com` **through**
  the locked-down firewall and gets real API responses.
- Gate runs; per-clone `handoff.json` written atomically; `M` re-signs + pushes.
- Live `#203`: all of the above confirmed with a real `claude` agent. Stopped
  only at "Credit balance is too low" — account billing, not the sandbox.

## Three roles (design)

Fire-and-forget + `--dangerously-skip-permissions` means the agent **cannot ask
a clarifying question mid-run** — every unresolved fork becomes a silent
autonomous guess. So remove the forks *before* dispatch, and verify *after*.

- **Q — briefer / pre-verify.** Issue → execution-ready plan: diagnosis, the
  exact change, test strategy, acceptance criteria, **files in scope**. Design is
  settled and reviewed here. Read-only, safe. Reviewing a plan ≪ reviewing a bad
  diff (a design decision baked into a diff is the hardest thing to review).
- **007 — field agent.** Executes the settled plan, skip-permissions, contained.
  No design latitude.
- **M — handler / post-verify.** Re-run the gate, sign, push, open the PR. Holds
  the keys. Cheap optional guard: reject a handoff whose touched files fall
  **outside** the plan's declared scope (runaway-agent backstop).

## Skills (ship with the repo → travel to every project that adopts 007)

- **Operator skill (`/007`)** — ✅ **SHIPPED** (`skills/operator`, host-facing;
  `ln -s ~/src/007/skills/operator ~/.claude/skills/007` to activate). The
  `prep → brief → dispatch → M` workflow, the safety model, concurrency rules, and
  *how to write a brief* (the Q discipline: settle the design before you dispatch).
- **Field protocol** — ✅ **SHIPPED** (`skills/field-protocol`, mounted to
  `~/.claude/skills` + an always-read `~/.claude/CLAUDE.md` pointer). Standing
  house rules for the contained agent: the handoff contract, "you can't push and
  that's expected," write `.agent/summary.txt`, honor the repo's own TDD, **stay
  in declared scope**, and **report (don't fix) out-of-scope bugs** to
  `.agent/findings.jsonl`. Keeps each brief carrying only the task.

## `007 prep`

Build dependencies with **open egress** (trusted, no agent) into the cached venv
volume, then agents run **locked-down** reusing it. Surfaced by the live run: the
firewall (correctly) blocks pypi at build time. Separates *trusted build* from
*untrusted run* — the untrusted agent never needs registry egress.

## Budget / cost — layered: enforce where you spend, account where you review

- **Hard cap → the key.** A dedicated Anthropic **workspace key with a spend
  limit**. Platform-enforced; the agent physically can't exceed it. Capability,
  not policy — the same reason the agent can't push or sign.
- **Per-agent bound → dispatch.** ✅ **SHIPPED** — `claude --max-turns`
  (`SANDBOX_MAX_TURNS`, default 80) + a container wall-clock timeout
  (`SANDBOX_AGENT_TIMEOUT`, default 1200s). On either cap the agent's
  work-in-progress is auto-committed + gated (salvaged), not lost. Surfaced live
  by #214 (an agent looped ~27 min past a solved task).
- **Soft fleet ceiling + accounting → M.** M runs post-hoc, so it *measures and
  governs*; it is not the meter.
  - Handoff carries `cost_usd` + token counts (from `claude -p --output-format json`).
  - M appends each finished task to a **shared, append-only**
    `~/.007/<repo>/ledger.jsonl`. M is the single trusted writer; **agents never
    touch it** (they only ever write their own per-clone files) → no shared-write
    race. Append-only → no lost updates + a free audit trail (matches gefion's
    own ledger style).
  - Dispatch reads the ledger's sum and refuses to launch when depleted.
  - Policy gate: hold-for-review any task that blew its budget (green but 10×
    expected cost = something's off).
- **In-progress reporting.** The running agent's entrypoint tees
  `claude -p --output-format stream-json` into a **per-clone** `.agent/progress.json`
  (cost-so-far, turns, heartbeat). `007 status` / `007 budget` folds *in-progress*
  (each clone's progress file) + *completed* (the ledger) into one live view of
  fleet spend vs budget **while work is running**. Per-clone again → no race.

> The shared ledger is **advisory** (fast, inspectable, self-governance); it
> can't stop the API from charging. The **hard** stop lives on the capped key.

## Model & effort routing — Q selects, dispatch passes, M records

Both are first-class `claude` flags, so wire them as per-task fields in the brief:

- **`--model`** — `sonnet` · `opus` · `haiku` · `fable` · `opusplan` · full IDs
  (`claude-opus-5`, …). **Default is unpinned → Opus 5 on Max** (no auto-routing),
  so *every* task runs top-tier unless told otherwise. Q's job is mainly to dial
  **down** for mechanical work (quota + latency) and keep Opus for hard reasoning
  — the quality-first routing rule, made per-task.
- **`--effort`** — `low` · `medium` · `high` · `xhigh` · `max` · `ultracode`.
- **M records** `modelUsage` + `total_cost_usd` (from the JSON stream) next to
  cost in the ledger → *model → cost → outcome*, to tune routing over time.

## Observability / logging

Today the agent runs plain `-p`, which emits **only its final result** → silent
mid-run. Switch to `-p --output-format stream-json --verbose` and **tee** it:

- **Live activity feed** in `007 logs <task>` (tool calls, file writes, test runs)
  — needs a small formatter to render the dense JSON readably (raw tee to file +
  pretty view).
- Richer 007 lifecycle lines: agent started / finished rc=N / gate N passed /
  M skipped / elapsed — the skeleton narrates itself.

**One lever, four wins.** That single `--output-format stream-json` switch feeds:
live logging · in-progress `progress.json` · per-task `total_cost_usd` for the
ledger · `modelUsage` provenance. Logging, budget, cost, and model are the *same*
change — not four.

## Policy as data — declare once, enforce everywhere (filed 2026-08-08)

Governance rules (e.g. "all DDL needs owner approval") currently live only as
PROSE in the skills + memory — informative but **skippable**, since nothing but
the LLM reads them. Format alone doesn't enforce; **structured data + a checker
does.** Make rules a per-project declaration with **two consumers**:

- **`007.policy.yaml`** (per project; `007 init` prompts for it) — the single
  source of truth:
  ```yaml
  rules:
    - id: ddl-owner-approval
      detect: schema_ddl               # CREATE/ALTER/DROP, migration files
      on_match: needs-owner-approval   # open PR as draft + label; never auto-merge
      message: "All DDL requires explicit owner approval."
  ```
- **Consumer 1 — the LLM:** render the policy into the field-protocol + operator
  skill context (informs; prevents most violations).
- **Consumer 2 — the machinery (M / hook / CI):** the *same* policy drives a
  deterministic check — M scans the handoff diff for a rule's `detect` pattern
  and, on match, opens the PR as **draft + labeled**, never auto-mergeable. This
  layer does **not** depend on the LLM complying — the unskippable part.

Model: gefion's own TDD enforcement (pre-commit + PreToolUse hooks), not CLAUDE.md
prose. First concrete rule: **DDL detection** — the capability firewall already
blocks *prod* DDL; this covers *code-level* DDL slipping into a PR. Also add an
`007 init` elicitation checklist ("what must never be auto-done? DDL / prod writes
/ deletes / secrets / dep changes …"). Ties to the deferred **owner-review-gated
auto-merge** rung.

## Pre-existing hardening

- **API-key auth-proxy** — the agent never holds the raw key (today it sits in
  the container env; blast radius = API spend). A host-side proxy injects auth
  per request; the container gets a loopback endpoint, never the secret.

## Extensible seams (all preserve fail-closed / no-keys / host-signs)

- image / setup / gate / egress / command are already config-driven (`007.conf`).
- Additive, no substrate change: `+service sidecars`, `+run-args` (e.g. GPU),
  `+pluggable outcome-handlers` (M is the git→PR one; others could file a report,
  post to a queue, etc.).
