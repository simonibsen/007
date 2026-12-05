# 007 roadmap

The core is built and was validated under colima. A live agent has run end to
end and every mechanism worked. The only thing that stopped that run was the API
account's credit balance ("credit too low"), which is billing state outside 007.

## Validated (2026-08-07)

- The firewall fails closed, and egress is limited to the Anthropic API and the
  configured database.
- The cached dependency virtualenv is built once by the prep step and reused
  across workers.
- The API key is passed in correctly, and `claude` reaches `api.anthropic.com`
  through the locked-down firewall and gets real responses.
- The gate runs, each clone's `handoff.json` is written atomically, and `M`
  re-signs and pushes.
- The live run on gefion
  [#203](https://github.com/simonibsen/gefion/issues/203) confirmed all of the above with a real `claude` agent.
  It stopped only at "Credit balance is too low", which is account billing, not
  the sandbox.

## Three roles (design)

An unattended agent running with `--dangerously-skip-permissions` can't stop to
ask a clarifying question, so every open design question turns into a guess made
without anyone seeing it. The fix is to settle those questions before dispatch
and check the result afterwards.

- **Q: briefer, checks before.** Turns an issue into a plan the agent can carry
  out: the diagnosis, the exact change, the test strategy, acceptance criteria,
  and the files in scope. The design is settled and reviewed here. Q is
  read-only, so this step is safe. Reviewing a plan is much cheaper than
  reviewing a bad diff, because a design decision buried in a diff is the
  hardest thing to review.
- **007: field agent.** Carries out the settled plan with permissions skipped,
  inside the container. It makes no design decisions.
- **M: handler, checks after.** Re-runs the gate, signs, pushes and opens the
  PR, and holds the keys. A cheap optional check: reject a handoff that touches
  files outside the plan's declared scope, as a backstop against a runaway
  agent.

## Skills (shipped with the repo, so every project that adopts 007 gets them)

- **Operator skill (`/007`).** Shipped (`skills/operator`, used on the host;
  enable it with `ln -s ~/src/007/skills/operator ~/.claude/skills/007`). It
  covers the `prep → brief → dispatch → M` workflow, the safety model,
  concurrency rules, and how to write a brief, which is Q's job: settle the
  design before dispatch.
- **Field protocol.** Shipped (`skills/field-protocol`, mounted into
  `~/.claude/skills` in the container, with a pointer in `~/.claude/CLAUDE.md`
  so it is always read). These are the standing rules for the agent: the
  handoff contract; that it can't push and that this is expected; writing
  `.agent/summary.txt`; following the repo's own TDD rules; staying within the
  declared scope; and reporting, not fixing, bugs outside the task in
  `.agent/findings.jsonl`. With these in place, each brief only has to describe
  the task.

## `007 prep`

Build dependencies with open egress (trusted, no agent running) into the cached
virtualenv volume, then run agents with egress locked down, reusing it. The live
run showed why: the firewall correctly blocks PyPI at build time. This separates
the trusted build from the untrusted run, so the agent never needs to reach a
package registry.

## Budget and cost

Enforce limits where the money is spent, and keep accounts where the work is
reviewed.

- **Hard cap, on the key.** A dedicated Anthropic workspace key with a spend
  limit. The platform enforces it, so the agent can't exceed it. This is the
  same reasoning as signing and pushing: the agent lacks the means, rather than
  being asked not to.
- **Per-agent limits, at dispatch.** Shipped: `claude --max-turns`
  (`SANDBOX_MAX_TURNS`, default 80) and a container wall-clock timeout
  (`SANDBOX_AGENT_TIMEOUT`, default 1200s). When either limit is hit, the
  agent's work in progress is committed and gated rather than lost. Prompted by
  gefion [#214](https://github.com/simonibsen/gefion/issues/214), where an agent kept looping for a long time after the task was done.
- **Fleet-wide soft limit and accounting, in M.** M runs after the fact, so it
  measures and enforces policy; it doesn't meter spend as it happens.
  - The handoff carries `cost_usd` and token counts (from
    `claude -p --output-format json`).
  - M appends each finished task to a shared, append-only
    `~/.007/<repo>/ledger.jsonl`. M is the only writer and agents never touch
    it; they only write their own per-clone files, so there is no race on a
    shared file. Append-only means no lost updates and an audit trail for free,
    in the same style as gefion's own ledger.
  - Dispatch reads the ledger's total and refuses to launch when the budget is
    used up.
  - Policy check: hold for review any task that went far over its expected
    cost, even if its gate passed, since that usually means something went
    wrong.
- **In-progress reporting.** The agent's entrypoint copies
  `claude -p --output-format stream-json` into a per-clone
  `.agent/progress.json` (cost so far, turns, a heartbeat). `007 status` or
  `007 budget` combines the in-progress files with the ledger of completed
  tasks, giving a live view of fleet spend against budget while work is
  running. Each clone writes its own file, so again there is no race.

> The shared ledger is advisory. It is fast, easy to inspect, and lets the fleet
> limit itself, but it can't stop the API from charging. The hard stop is the
> spend limit on the key.

## Model and effort: Q chooses, dispatch passes, M records

Both are standard `claude` flags, so they can be per-task fields in the brief:

- **`--model`**: `sonnet`, `opus`, `haiku`, `fable`, `opusplan`, or full IDs
  (`claude-opus-5`, …). Without a pinned model, a Max subscription uses Opus 5
  and nothing routes automatically, so every task runs on the top model unless
  told otherwise. Q's main job here is to choose a cheaper model for mechanical
  work, to save quota and time, and keep Opus for hard reasoning. This applies
  the quality-first routing rule per task.
- **`--effort`**: `low`, `medium`, `high`, `xhigh`, `max`, `ultracode`.
- **M records** `modelUsage` and `total_cost_usd` from the JSON stream alongside
  cost in the ledger. Linking model, cost and outcome makes it possible to tune
  the routing over time.

## Observability and logging

Today the agent runs with plain `-p`, which prints only its final result, so
nothing is visible while it works. Switch to
`-p --output-format stream-json --verbose` and copy the stream to a file:

- A live activity feed in `007 logs <task>` (tool calls, file writes, test
  runs). This needs a small formatter to make the JSON readable: write the raw
  stream to a file and render a readable view from it.
- Clearer lifecycle lines from 007 itself: agent started, agent finished with
  its exit code, gate passed or failed, M skipped, time elapsed.

The `--output-format stream-json` switch is one change that provides live
logging, the in-progress `progress.json`, per-task `total_cost_usd` for the
ledger, and `modelUsage` for recording which model did the work. Logging,
budget, cost and model tracking all come from the same change.

## Policy as data (filed 2026-08-08)

Governance rules such as "all DDL needs owner approval" currently exist only as
prose in the skills and in memory. Only the model reads them, so they can be
skipped. Writing them down more formally doesn't change that; a checker reading
structured rules does. The plan is a per-project rule file with two consumers:

- **`007.policy.yaml`** (per project; `007 init` asks for it), the single source
  of truth:
  ```yaml
  rules:
    - id: ddl-owner-approval
      detect: schema_ddl               # CREATE/ALTER/DROP, migration files
      on_match: needs-owner-approval   # open PR as draft + label; never auto-merge
      message: "All DDL requires explicit owner approval."
  ```
- **Consumer 1, the model:** include the policy in the field-protocol and
  operator skill context. This informs the agent and prevents most violations.
- **Consumer 2, the tooling (M, a hook, or CI):** the same file drives a
  deterministic check. M scans the handoff diff for each rule's `detect`
  pattern and, on a match, opens the PR as a labelled draft that can't be
  merged automatically. This part doesn't depend on the model following
  instructions, so it can't be skipped.

The model for this is gefion's own TDD enforcement, which uses pre-commit and
PreToolUse hooks rather than instructions in CLAUDE.md. The first rule to build
is DDL detection: the firewall already blocks DDL against production, and this
would catch DDL in code reaching a PR. Also add a checklist to `007 init` that
asks what must never be done automatically (DDL, production writes, deletes,
secrets, dependency changes, and so on). This connects to the deferred step of
auto-merging only after owner review.

## Existing hardening work

- **Auth proxy for the API key.** The agent should never hold the raw key. It is
  currently passed into the container environment, so a leak would expose API
  spend. A proxy on the host would add auth to each request, and the container
  would only get a local endpoint, never the secret.

## Extension points

All of these keep the existing guarantees: fail-closed egress, no keys in the
container, and signing on the host.

- The image, setup, gate, egress and command are already set in `007.conf`.
- Additions that don't change the core: service sidecars, extra `docker run`
  arguments (for example a GPU), and pluggable outcome handlers. M is the
  handler that turns a handoff into a git push and PR; others could file a
  report or post to a queue.
