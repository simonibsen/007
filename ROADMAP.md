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

- **Operator skill (`/007`)** — the `prep → brief → dispatch → M` workflow, the
  safety model, concurrency rules, and *how to write a brief* (this **is** the Q
  discipline: settle the design before you dispatch).
- **Field protocol** — standing house rules for the contained agent, baked into
  each clone as `CLAUDE.md` (or a container skill): the handoff contract,
  "you can't push and that's expected," write `.agent/summary.txt`, honor the
  repo's own TDD, **stay in declared scope**. Keeps each brief carrying only the
  task, not repeated boilerplate.

## `007 prep`

Build dependencies with **open egress** (trusted, no agent) into the cached venv
volume, then agents run **locked-down** reusing it. Surfaced by the live run: the
firewall (correctly) blocks pypi at build time. Separates *trusted build* from
*untrusted run* — the untrusted agent never needs registry egress.

## Budget / cost — layered: enforce where you spend, account where you review

- **Hard cap → the key.** A dedicated Anthropic **workspace key with a spend
  limit**. Platform-enforced; the agent physically can't exceed it. Capability,
  not policy — the same reason the agent can't push or sign.
- **Per-agent bound → dispatch.** `claude --max-turns N` + a container wall-clock
  timeout, so a single agent can't loop away the whole budget in one run.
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

## Pre-existing hardening

- **API-key auth-proxy** — the agent never holds the raw key (today it sits in
  the container env; blast radius = API spend). A host-side proxy injects auth
  per request; the container gets a loopback endpoint, never the secret.

## Extensible seams (all preserve fail-closed / no-keys / host-signs)

- image / setup / gate / egress / command are already config-driven (`007.conf`).
- Additive, no substrate change: `+service sidecars`, `+run-args` (e.g. GPU),
  `+pluggable outcome-handlers` (M is the git→PR one; others could file a report,
  post to a queue, etc.).
