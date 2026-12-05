<p align="center">
  <img src="docs/banner.svg" width="820"
       alt="007 — license to operate. A sandboxed Claude Code agent fleet; run --dangerously-skip-permissions, safely.">
</p>

[![CI](https://github.com/simonibsen/007/actions/workflows/ci.yml/badge.svg)](https://github.com/simonibsen/007/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/simonibsen/007)](https://github.com/simonibsen/007/releases)

# 007

007 runs Claude Code agents unattended and in parallel. Each agent runs inside its
own firewalled container, and a trusted process on the host does the signing and
pushing. The goal is development speed. The containment is what makes it
reasonable to run `--dangerously-skip-permissions` with nobody watching.

The core is generic. Each project adds one config file (`007.conf`), so it works
in any repo. It is standalone and MIT-licensed, and was first run end to end on
the gefion codebase.

You normally drive it from a Claude Code session rather than the terminal. The
`/007` skill takes a request like "fix #212", writes a brief, dispatches a
contained agent, and hands the result to M, which opens the PR. The `./007` and
`M` commands in this README are what the skill runs underneath.

## Features

- **Driven from a Claude Code session.** The `/007` skill runs the prep, brief,
  dispatch and ship steps from chat. You describe the issue and review the PR.
- **Read-only advisor agents.** `007 brief` has Q draft a brief from an issue. By
  default, M also runs an independent reviewer over each agent's diff before
  opening the PR and includes its verdict. The review is advisory and does not
  block the ship (`SANDBOX_REVIEW=0` turns it off). Both advisors run contained
  and produce a document, so you can check the plan before dispatch and the
  result before merge.
- **The whole agent runs in the container.** Each field agent runs with
  `--dangerously-skip-permissions` in its own container. It can edit, run tests
  and commit, but egress is denied by default except to the Anthropic API and
  your development database, and it holds no host credentials. The container
  does the containing, not a tool allowlist.
- **The agent never holds your keys.** It cannot push, sign, or reach GitHub.
  M, the host-side handler, is the only component with keys. It re-signs each
  commit with your key, sets you as the author, pushes, and opens the PR.
- **Parallel and isolated.** Many agents can run at once. Each gets its own
  clone, branch (`work/<task>`), container and test database, so they don't
  collide.
- **Three ways for the agent to report back.** Bugs outside the task go to
  `findings.jsonl`, and M files them as issues. A design question it can't settle
  goes to `questions.md`: the agent pauses, you run `007 answer`, and it resumes
  from where it stopped. A judgement call it can make goes to `decisions.md`, and
  M lists it in the PR under "Design calls" for you to confirm.
- **Bounded runs.** Each agent has a turn cap and a wall-clock cap. If it hits
  either, it is stopped and its work in progress is committed and gated. It ships
  if the gate passes and is skipped if not. A runaway agent can't keep spending
  tokens, and its work isn't lost.
- **A test gate before shipping, then CI.** The agent's container runs your test
  gate with a time limit, and M ships only a passing handoff. CI then runs the
  full suite on the PR. If CI fails, `007 pr-watch` re-dispatches the agent with
  the failing logs and its original brief, a bounded number of times, then
  re-ships and merges once CI passes. You still review before it lands.
- **Schema changes need owner approval.** Agents are told to stop and report
  rather than write Data Definition Language (DDL) or invent schema.
- **Works in any repo.** One per-project file (`007.conf`) plus two skills that
  come with it: `operator`, for driving the fleet and writing briefs, and
  `field-protocol`, the agent's house rules. Authentication is a Claude
  subscription token or an API key. It is self-hosted, MIT-licensed, and a few
  short bash scripts you can read end to end.

## Main interface: the `/007` skill

You rarely need to type the commands yourself. The `skills/operator` skill
teaches a Claude Code session the prep, brief, dispatch and ship workflow: how to
turn an issue into a brief an unattended agent can carry out, how to dispatch it,
and how to ship the result through M. Enable it once:

```bash
ln -s ~/src/007/skills/operator ~/.claude/skills/007   # then `/007` in any session
```

Then run `/007` in a Claude Code session on the repo and say what you want fixed.
The skill writes the brief, dispatches the agent, and hands the result to M to
sign and open the PR. The `field-protocol` skill is separate: it is mounted into
the agent's container, not installed on your host.

The `./007` and `M` commands below are what the skill runs. Use them directly
when you want manual control.

## The names: 007, M and Q

The names come from the James Bond stories, and each one describes the role.

- **007.** A "00" agent has a licence to kill. The field agent has a licence to
  operate: it runs with `--dangerously-skip-permissions` and acts without asking.
  The container is what makes that safe, which is why the tool is named after it.
- **M.** Bond's superior, who authorises the mission. Here M is the host-side
  handler that holds your keys, and the only component that can sign, push, open
  PRs or file issues. The agent's work isn't official until M signs it.
- **Q.** The quartermaster who briefs Bond before a mission. Here Q turns an
  issue into a brief with the design already decided, so an unattended agent can
  carry it out without asking. `007 brief` runs Q as a read-only agent; the
  `operator` skill follows the same approach when it writes a brief itself.

The flow follows the same order: Q briefs, 007 carries out the work in the
container, and M signs and ships. That split is the trust model. The field agent
has no keys, authority sits with M on the host, and the design is settled in the
brief before anything runs. You review the result as a PR instead of approving
permissions one at a time.

## Why the whole agent is in the container

The main requirement is running `--dangerously-skip-permissions` safely. That
needs containment that holds whatever the agent does, rather than a tool
allowlist that fails silently when it is wrong. So the whole agent runs inside
the container. Dagger's container-use takes the other approach, with the agent on
the host and its tools exposed over the Model Context Protocol (MCP); with
permissions skipped, the agent's native host tools are left unguarded.

## Trust model

The agent can't push or sign because it doesn't have the means to:

- its clone has no git remote, so there is nowhere to push;
- it has no SSH signing key or push credential, so its commits are unsigned until
  M re-signs them with your key;
- an egress firewall denies everything by default and fails closed. Only the
  Anthropic API and the configured development database are reachable. GitHub is
  not; M handles PRs and issues, which keeps the routes for leaking data to a
  minimum;
- it runs as your UID, not root. The most it can damage is a throwaway clone and
  the development database.

By default the agent does hold one secret: the Anthropic credential it needs to call
the model. Set `SANDBOX_AUTH_PROXY=1` and it doesn't. A proxy on the host keeps the real
API key or OAuth token, the container gets a random stand-in that only that proxy
accepts, and the firewall allows the proxy and no Anthropic host directly. The proxy
exits when the container does, so a leaked stand-in stops working with it.

The deny rules in `worker/settings.json` are a second layer only.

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

## Ways to use it

**One task, watched.**
```bash
./007 fix-210 "Fix #210 …"      # attached
./M --once                       # sign + author + push + PR
```

**Several tasks, unattended.** Dispatch as many as you like; M ships each one as
its gate passes:
```bash
./007 --detach fix-210        "Fix #210 …"
./007 --detach add-authz-test "Add tests for the authz middleware …"
./007 --detach refactor-cli   "Split cli.py's fundamentals commands into a submodule …"
./M     # daemon: watches every clone, ships each green handoff
```
Each agent has its own clone, branch `work/<task>`, container and test database
(`…_ws_<task>`), so parallel runs don't collide.

**Have the agent file the bugs it finds.** The `field-protocol` skill already
tells every agent to record bugs outside its task in `.agent/findings.jsonl`
instead of fixing them. The agent can't reach GitHub, so it writes the data and M
files the issues. You don't need to say this in the brief, though you can:
```bash
./007 fix-210 "Fix #210. Stay alert for unrelated bugs and log them per your field protocol."
```

**Check on running agents.**
```bash
./007 status          # workers + handoff state (working / READY / pushed)
./007 logs fix-210    # live agent output
./007 stop fix-210    # kill a worker
./007 ledger          # every finished run: outcome, gate, timings, cost, model
```
M records each handoff it finishes with in an append-only ledger
(`~/.007/<repo>/ledger.jsonl`). `007 ledger --merged` also asks GitHub which shipped
PRs merged. Use it to choose a model per task: `SANDBOX_MODEL=sonnet ./007 …` routes a
mechanical task to a cheaper model. Dispatch warns when a brief closely resembles one
that was cut off by a cap before.

**Have several agents compete on one brief.** For a task with a wide design space,
where one agent's first guess is likely to be wrong, dispatch several candidates and
ship the best:
```bash
./007 --n 3 fix-210 "Fix #210 …"   # three detached candidates: fix-210-c1 … -c3
./007 judge fix-210                # once all have handed off: a read-only judge picks one
./007 judge fix-210 --pick fix-210-c2   # or choose yourself
./M --once                         # ships the chosen candidate, discards the rest
```
M holds every candidate until one is chosen. Only candidates whose gate passed are
eligible, and the judge's reasoning goes into the PR. It costs about as much as that
many separate runs.

**Let the agent ask when it is stuck.** When a task depends on a design choice
you couldn't make in advance, the agent stops and asks instead of guessing. It
writes the question and pauses (`needs_input`). When you answer, it resumes from
its work in progress:
```bash
./007 status                     # shows "needs_input" for a paused task
./007 questions fix-210          # read the question
./007 answer fix-210 "Use rank-based selection."   # answer + resume
```
Keep this for real design choices. The brief should still settle everything it
can.

**Open a shell in the container.** To debug a task's environment, or to run
Claude interactively inside it:
```bash
./007 shell fix-210            # a bash shell in the worker's box (clone · venv · dev DB)
./007 shell fix-210 --locked   # ...with the agent's fail-closed firewall reproduced
./007 shell fix-210 --agent    # interactive Claude in the box (still gated + shipped by M)
```
This is useful for a stuck task, running the gate by hand, or exploratory work
with a person at the keyboard.

**Take shipped PRs through to merge.** CI on the PR is the final automated check.
`pr-watch` merges PRs that pass, including updating branches that have fallen
behind when the repo requires them to be up to date. When CI fails, it
re-dispatches the agent to fix it, using the same brief-plus-feedback loop as
`revise`, and stops after a set number of attempts:
```bash
./007 pr-fix   fix-210                  # re-dispatch to fix its PR's failing CI (one pass)
./007 pr-watch fix-210 add-authz-test   # merge greens; auto-pr-fix reds; until merged/capped/timeout
```
Run `pr-watch` in the background with your host auth token exported, since it
dispatches agents and runs M. It only merges what CI has passed.

## Using it in another project

```bash
cd ~/src/otherproject
/path/to/007/007 init          # scaffolds 007.conf
$EDITOR 007.conf               # deps build, test gate, DB, egress, timeouts, findings
/path/to/007/007 <task> "<prompt>"
```

`007.conf` is the only project-specific file. It sets how to build dependencies,
the test gate and its timeout (`SANDBOX_GATE_TIMEOUT`), an optional per-agent
database (`%TASK%`), the egress allowlist, signing and push policy, and the
findings cap and label. Everything else stays generic; see `007.conf.example`.
The first run builds a cached dependency virtualenv, so later runs start
quickly. A gate that hangs or is blocked by the firewall fails closed when it
times out.

### Gate speed on a Mac

On macOS, Docker runs inside a Linux VM (colima, Docker Desktop and similar), and
everything shares that VM's CPU and memory: every worker, its test run, and a
project database if that is a container too. A VM sized for light use makes a
heavy gate many times slower than the same tests run locally, and can push it
past `SANDBOX_GATE_TIMEOUT`. Before raising the timeout, check the VM:

- **Give it more CPUs and memory.** With colima, set `cpu` and `memory` in
  `~/.colima/default/colima.yaml` and restart it (`colima stop && colima start`).
  `memory` is a ceiling the VM grows into under load, not memory it holds idle.
- **Prefer the native VM type.** colima's `vz` backend is lighter than `qemu` and
  is the only one that supports `virtiofs`, its fastest file sharing. Switching
  means recreating the VM (`colima delete`, then
  `colima start --vm-type vz --mount-type virtiofs`), rebuilding the `007-worker`
  image, and letting the dependency cache rebuild.
- **Keep database traffic inside the VM.** If the project database is a container,
  set `SANDBOX_DOCKER_NETWORK` and `SANDBOX_DB_HOST` in `007.conf` so workers
  reach it directly on its Docker network instead of through the host gateway.
  `SANDBOX_DB_URL` then uses that host name and the container's own port.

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

*Solid lines are the automatic path to a PR. Dashed lines are the steps you
drive: running Q, answering questions, and revising. After the PR, CI decides:
`007 pr-watch` merges what passes and sends failures back to the agent through
`007 pr-fix`, a bounded number of times. Everything inside the container runs
without keys and behind the fail-closed firewall.*

The agent edits and tests inside its container and commits under a throwaway,
unsigned identity. If the gate passes within its timeout, the container writes
`.agent/handoff.json`. If the agent didn't commit its changes, the container
commits them so nothing is left behind.

Each agent is capped by turns and by time (`SANDBOX_MAX_TURNS` and
`SANDBOX_AGENT_TIMEOUT`). An agent that hits a cap is stopped, and its work in
progress is committed and gated. As it works, the agent records milestones in
`.agent/progress`. If it is cut off, the handoff includes the last phase it
reached and is marked `salvaged` rather than `ready`, so you can tell a run that
nearly finished from one that barely started.

When a handoff has a passing gate, M fetches the branch, re-signs it with your
key using `rebase -f --gpg-sign`, and resets the author to you. It then pushes,
opens the PR with any design calls from `.agent/decisions.md`, and files
`.agent/findings.jsonl` as issues.

## Status

**First end-to-end run (2026-08):** an agent in the container, authenticated
with a Claude subscription, fixed a real gefion issue
([simonibsen/gefion#215](https://github.com/simonibsen/gefion/pull/215)). Its work was
committed, gated, then signed and authored on the host and opened as a PR. That
run also confirmed the following:

- the firewall fails closed (the database is reachable, external traffic is
  blocked);
- several agents run in parallel without interfering;
- a push from inside the container is refused;
- unsigned agent commits come out as a signed PR with you as author;
- a hung gate fails closed at its timeout.

Filing agent findings as issues is implemented and unit-tested but hadn't yet
been exercised by a live agent at that point.

**Hardening still to do:** the host-side auth proxy (`SANDBOX_AUTH_PROXY=1`) is
opt-in. It has run on colima on a Mac; making it the default needs it proven on
other docker setups, where the address it listens on differs. Further work
(streaming logs, budget limits) is in `ROADMAP.md`.
