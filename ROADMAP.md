# 007 roadmap

What 007 does now, the design it follows, and what is still to build. The README
explains how to use each shipped feature; this file tracks direction.

## Validated (2026-08-07)

The first live run, under colima. Every mechanism worked; the only thing that
stopped it was the API account's credit balance ("credit too low"), which is
billing state outside 007.

- The firewall fails closed, and egress is limited to the Anthropic API and the
  configured database.
- The cached dependency virtualenv is built once by the prep step and reused
  across workers.
- The API key is passed in correctly, and `claude` reaches `api.anthropic.com`
  through the locked-down firewall and gets real responses.
- The gate runs, each clone's `handoff.json` is written atomically, and `M`
  re-signs and pushes.
- The live run on gefion
  [#203](https://github.com/simonibsen/gefion/issues/203) confirmed all of the
  above with a real `claude` agent.

## Three roles (design)

An unattended agent running with `--dangerously-skip-permissions` can't stop to
ask a clarifying question, so every open design question turns into a guess made
without anyone seeing it. The fix is to settle those questions before dispatch
and check the result afterwards.

- **Q: briefer, checks before.** Turns an issue into a plan the agent can carry
  out: the diagnosis, the exact change, the test strategy, acceptance criteria,
  and the files in scope. `007 brief` runs Q as a read-only agent, and the
  operator skill applies the same discipline when it writes a brief itself.
  Reviewing a plan is much cheaper than reviewing a bad diff, because a design
  decision buried in a diff is the hardest thing to review.
- **007: field agent.** Carries out the settled plan with permissions skipped,
  inside the container. It makes no design decisions, and when it can't proceed
  without one it pauses and asks (`questions.md`).
- **M: handler, checks after.** Re-signs, pushes and opens the PR, and holds the
  keys. Before the PR it runs an independent reviewer, checks the change against
  the project's policy, and drafts the PR when anything needs a human.

## Shipped

Each item below is described in the README or in `007.conf.example`.

- **Skills that travel with the repo.** `skills/operator` (`/007`) drives the
  prep, brief, dispatch and ship workflow from a Claude Code session.
  `skills/field-protocol` is mounted into every container as the agent's standing
  rules, so each brief only has to describe the task.
- **Trusted build, untrusted run.** Dependencies are built once with open egress
  into a cached volume; agents then run with egress locked down and never need a
  package registry.
- **Bounded runs.** A turn cap (`SANDBOX_MAX_TURNS`) and a wall-clock cap
  (`SANDBOX_AGENT_TIMEOUT`). On either, the agent's work in progress is committed
  and gated rather than lost. Prompted by gefion
  [#214](https://github.com/simonibsen/gefion/issues/214), where an agent kept
  looping long after the task was done.
- **Checks before a PR.**
  - The test gate.
  - A revert check: the agent's new tests must fail with its change reverted
    (`SANDBOX_REVERT_TEST`).
  - An independent reviewer whose verdict is read as a token and bound to the
    commit it reviewed.
  - A Conventional PR title, or a draft asking for one.
- **Policy as data.** A project's `007.policy.yaml` is read by the agent and
  enforced by M on every change: a match opens the PR as a labelled draft that
  `pr-watch` never merges. M reads the policy from the base branch, and a policy
  it can't apply fails closed.
- **Visibility while it runs.** The entrypoint records its lifecycle phase
  (`007 status` shows "gate (14m)"), and the agent's breadcrumbs carry the time
  since dispatch.
- **Outcome ledger.** M records every finished run in
  `~/.007/<repo>/ledger.jsonl`: outcome, PR, gate, revert check, timings, cost,
  turns and model. `007 ledger` summarises it, per model too.
  `SANDBOX_MODEL` and `SANDBOX_EFFORT` set `--model` and `--effort` per dispatch,
  and dispatch warns when a brief resembles one that hit a cap before.
- **Compete mode.** `007 --n K` runs K agents on one brief; `007 judge` (or the
  operator) picks one for M to ship.
- **Auth proxy (opt-in).** With `SANDBOX_AUTH_PROXY=1` the agent never holds the
  Anthropic credential: a host-side proxy keeps it, the container gets a
  per-dispatch stand-in, and the firewall allows the proxy and no Anthropic host
  directly.
- **CI and the PR loop.** `007 pr-watch` merges PRs that pass CI and
  re-dispatches the agent with the failure logs when CI fails.
- **Fitting other setups.** A containerised database on its own docker network
  (`SANDBOX_DOCKER_NETWORK`), a template test database built once per schema
  (`SANDBOX_DB_PREP`), branding off for work repos (`SANDBOX_ATTRIBUTION=0`), and
  a no-PR mode for repos published under another identity (`SANDBOX_ANONYMOUS`).
- **Versioning.** Tag-only releases from Conventional commits on `main`;
  `007 --version` reads the checkout's tag.

## Next

### Budget

Enforce limits where the money is spent, and keep accounts where the work is
reviewed. The ledger now records each run's cost; nothing acts on it yet.

- **Hard cap, on the key.** A dedicated Anthropic workspace key with a spend
  limit. The platform enforces it, so the agent can't exceed it: the same
  reasoning as signing and pushing, where the agent lacks the means rather than
  being asked not to. This is operator setup, and pairs with the auth proxy so
  the capped key never enters a container.
- **Fleet budget at dispatch.** Dispatch sums the ledger's cost and refuses to
  launch once a configured budget is used up.
- **Hold expensive runs for review.** M drafts any run that cost far more than
  expected, even with a passing gate, since that usually means something went
  wrong.

> The ledger is advisory. It is fast, easy to inspect, and lets the fleet limit
> itself, but it can't stop the API from charging. The hard stop is the spend
> limit on the key.

### Live activity and in-progress cost

Headless agents run with `--output-format json`, which reports cost, turns and
models only when the run ends. Switching to
`--output-format stream-json --verbose`, with the raw stream written to a file
and a small formatter for `007 logs`, would add:

- a live activity feed in `007 logs <task>` (tool calls, file writes, test runs);
- in-progress cost and turns per clone, which `007 status` could combine with the
  ledger into a live view of fleet spend against budget.

### Model routing

Model and effort are set per dispatch by hand, informed by `007 ledger`'s
per-model cost, turns and ship rate. Next: Q proposes them in the brief, choosing
a cheaper model for mechanical work and keeping the top model for hard reasoning,
and the operator skill passes them through.

### Tighter checks in M

- **Scope check.** Reject or draft a handoff that touches files outside the
  brief's declared scope, as a backstop against a runaway agent.
- **Owner-approved auto-merge.** Policy-labelled PRs are never auto-merged. A
  step beyond that: `pr-watch` merges one once the owner has approved it on
  GitHub, instead of leaving the merge to them.

### Auth proxy by default

The proxy has run on colima. The address it listens on differs by docker setup
(loopback on colima and Docker Desktop, the bridge address on native Linux), so
making it the default needs it proven on those, or the address detected.

### Project-side work

- **Template databases** ([#9](https://github.com/simonibsen/007/issues/9)): 007
  builds the template; each project's test setup still has to create its
  databases from it, and check that its extensions survive the copy.
- **Gate speed on a Mac** ([#17](https://github.com/simonibsen/007/issues/17)):
  mostly the VM's CPU and memory, which the README covers; the operator's
  machine, not 007.

## Extension points

All of these keep the existing guarantees: fail-closed egress, no keys in the
container, and signing on the host.

- The image, setup, gate, egress and command are already set in `007.conf`.
- Additions that don't change the core: service sidecars, extra `docker run`
  arguments (for example a GPU), and pluggable outcome handlers. M is the
  handler that turns a handoff into a git push and PR; others could file a
  report or post to a queue.
