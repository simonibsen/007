#!/usr/bin/env bash
# Worker entrypoint (generic, config-driven):
#   1. apply the egress firewall
#   2. build the cached dependency env once (SANDBOX_SETUP), shared across the fleet
#   3. run the agent (the CMD)
#   4. run the gate (SANDBOX_TEST) and write the handoff marker for the supervisor
set -uo pipefail

# Record where the container is in its lifecycle (#32), so `007 status` can tell the
# agent working from the gate running, and a cut-off run still shows the stage it died
# in after the container is gone. Entrypoint-written, unlike the agent's own
# .agent/progress breadcrumbs. "<phase> <epoch>", renamed into place so a reader never
# sees a partial line.
mkdir -p /workspace/.agent
set_phase() {
  printf '%s %s\n' "$1" "$(date +%s)" > /workspace/.agent/phase.tmp \
    && mv -f /workspace/.agent/phase.tmp /workspace/.agent/phase
}
set_phase setup
# Dispatch start, for the +HH:MM offsets `crumb` puts on the agent's breadcrumbs (#30).
date +%s > /workspace/.agent/started

# Pass allowlist as ARGS (sudo strips env). Fail-CLOSED: if the firewall can't be
# applied, refuse to run the agent rather than run it with open egress.
if ! sudo /usr/local/bin/init-firewall.sh \
      "${SANDBOX_DB_HOST:-}" "${SANDBOX_DB_PORT:-}" "${SANDBOX_ALLOW_DOMAINS:-}" "${SANDBOX_PROXY:-}" >&2; then
  echo "FATAL: egress firewall failed to apply — refusing to run (need --cap-add NET_ADMIN,NET_RAW)" >&2
  exit 1
fi

# Build the shared dep env once; flock serializes concurrent first-runs in a fleet.
# Advisor agents (brief/review) are read-only and need no deps — skip the build.
if [ -z "${SANDBOX_ADVISOR:-}" ] && [ -n "${SANDBOX_SETUP:-}" ] && [ ! -e /opt/venv/.ready ]; then
  ( flock 9
    if [ ! -e /opt/venv/.ready ]; then
      echo "007: building dependency env (first run only)…" >&2
      eval "$SANDBOX_SETUP" && touch /opt/venv/.ready
    fi
  ) 9>/opt/venv/.build.lock
fi
[ -x /opt/venv/bin/python ] && export PATH="/opt/venv/bin:${PATH}"
export PYTHONPATH="/workspace/src${PYTHONPATH:+:${PYTHONPATH}}"   # live clone source wins

# Trust the bind-mounted clone regardless of host<->container UID mapping (colima
# presents host files under a UID that need not match the container user; git's
# ownership guard would otherwise refuse every command with "dubious ownership").
git config --global --add safe.directory /workspace

# Give the worker a throwaway git identity so the agent can commit locally.
# M re-signs every commit with the real key, so this identity is never trusted.
git -C /workspace config user.email "agent@007.local"
git -C /workspace config user.name  "007 field agent"

# 3) run the agent, wall-clock bounded (backstop to --max-turns). On overrun the
# agent is killed but its work-in-progress stays in the tree — the auto-commit +
# gate below then salvage it automatically (ship if green, skip if not).
_at="${SANDBOX_AGENT_TIMEOUT:-1200}"
set_phase "${SANDBOX_ADVISOR:-agent}"
_t0=$(date +%s)
if [ "${SANDBOX_AGENT_JSON:-}" = 1 ]; then
  # Headless run with --output-format json (#5): claude prints one JSON object at the
  # end, carrying cost, turns and models for the outcome ledger. Keep it, and print
  # its result text so the log reads as it did with plain -p.
  timeout -k 30 "$_at" "$@" > /workspace/.agent/agent-result.json
  AGENT_RC=$?
  python3 -c 'import json,sys
try: print(json.load(open(sys.argv[1])).get("result") or "")
except Exception: sys.stdout.write(open(sys.argv[1], errors="replace").read())' /workspace/.agent/agent-result.json
else
  timeout -k 30 "$_at" "$@"
  AGENT_RC=$?
fi
AGENT_SECONDS=$(( $(date +%s) - _t0 ))
[ "$AGENT_RC" = 124 ] && echo "007: agent hit the ${_at}s wall-clock cap — salvaging its work-in-progress" >&2

# Advisor mode (brief/review): the agent produced a document, not a diff — no
# questions / commit / gate / handoff. Its output is .agent/<mode>.md for the operator.
if [ -n "${SANDBOX_ADVISOR:-}" ]; then
  set_phase "$SANDBOX_ADVISOR-done"
  echo "007: advisor ($SANDBOX_ADVISOR) done (rc=$AGENT_RC) — see .agent/$SANDBOX_ADVISOR.md" >&2
  exit 0
fi

# If the agent raised a blocking question (a big design fork it couldn't resolve
# from the brief), suspend: record needs_input, skip the commit + gate. The owner
# answers and re-dispatches (007 answer <task>); the agent resumes from its WIP.
if [ -s /workspace/.agent/questions.md ]; then
  _b="$(git -C /workspace rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)"
  python3 - "$_b" "$AGENT_RC" "$(cat /workspace/.agent/questions.md)" \
      > /workspace/.agent/handoff.json.tmp <<'PY'
import json,sys
b,rc,q=sys.argv[1],sys.argv[2],sys.argv[3]
print(json.dumps({"status":"needs_input","branch":b,"agent_exit":int(rc),"questions":q}))
PY
  mv -f /workspace/.agent/handoff.json.tmp /workspace/.agent/handoff.json
  set_phase needs_input
  echo "007: NEEDS INPUT — agent asked a question (branch=$_b). Answer: 007 answer ${_b#work/}" >&2
  exit 0
fi

# Safety net: if the agent changed files but didn't commit, snapshot them so the
# handoff always carries a real commit for M. (The brief asks the agent to commit;
# this backstops a forgotten or failed commit.)
if [ -n "$(git -C /workspace status --porcelain)" ]; then
  git -C /workspace add -A
  # Subject is the summary's lead line only. With no summary, use a subject that is
  # deliberately NOT Conventional, so M can never mistake it for a PR title (#37).
  _msg="$(head -1 /workspace/.agent/summary.txt 2>/dev/null | cut -c1-100)"
  git -C /workspace commit -q -m "${_msg:-WIP: uncommitted 007 field-agent changes (no summary)}" || true
fi

# 3b) template-database prep (#9). Initialising a fresh test database per worker
# (schema, extensions) can dominate the gate. A project can instead build one
# initialised template per schema version and have its test setup create each worker's
# database from it (CREATE DATABASE … TEMPLATE …), which copies in seconds.
# SANDBOX_DB_PREP builds it; SANDBOX_DB_PREP_KEY prints what the template depends on
# (e.g. `cat sql/schema.sql migrations/*.sql`), hashed into SANDBOX_DB_TEMPLATE_KEY.
# The project names its template with that key, so workers on different schemas never
# clobber each other's, and each key is built once for the whole fleet (lock + marker
# on the shared volume). A failed prep is reported and the gate runs anyway: the test
# setup is expected to fall back to a full init when the template is missing.
if [ -n "${SANDBOX_DB_PREP:-}" ]; then
  set_phase db-prep
  SANDBOX_DB_TEMPLATE_KEY="$(cd /workspace && bash -c "${SANDBOX_DB_PREP_KEY:-true}" 2>/dev/null | sha256sum | cut -c1-12)"
  export SANDBOX_DB_TEMPLATE_KEY
  (
    flock -w "${SANDBOX_GATE_LOCK_WAIT:-1800}" 8 || echo "007: no db-prep slot — preparing anyway" >&2
    if [ ! -e "/opt/venv/.db-prep.$SANDBOX_DB_TEMPLATE_KEY" ]; then
      echo "007: preparing the template database (key $SANDBOX_DB_TEMPLATE_KEY)…" >&2
      if (cd /workspace && timeout -k 10 "${SANDBOX_GATE_TIMEOUT:-900}" bash -c "$SANDBOX_DB_PREP"); then
        touch "/opt/venv/.db-prep.$SANDBOX_DB_TEMPLATE_KEY"
      else
        echo "007: template database prep FAILED — the gate runs without it" >&2
      fi
    fi
  ) 8>/opt/venv/.db-prep.lock
fi

# 4) gate + handoff marker (consumed by the host supervisor)
GATE_OK=false; GATE_SECONDS=""
if [ -n "${SANDBOX_TEST:-}" ]; then
  _gt="${SANDBOX_GATE_TIMEOUT:-900}"
  _gw="${SANDBOX_GATE_LOCK_WAIT:-1800}"
  set_phase gate
  _g0=$(date +%s)
  echo "007: running gate (timeout ${_gt}s)…" >&2
  # Fleet-shared gate semaphore. /opt/venv is a volume shared across every worker,
  # so a flock there serializes the heavy test runs: N gates firing at once (each
  # re-inits a DB and loads the whole suite) would starve the host. Same cross-fleet
  # lock the one-time dep build uses above. Best-effort — after _gw seconds without a
  # slot, run anyway rather than deadlock the fleet (SANDBOX_GATE_LOCK_WAIT=0 disables
  # serialization entirely). The gate still fails closed on SANDBOX_GATE_TIMEOUT.
  _rc=0
  (
    flock -w "$_gw" 9 || echo "007: no gate slot within ${_gw}s — running anyway" >&2
    # -k 10: SIGKILL 10s after SIGTERM if the gate ignores the term. 124 = timed out.
    timeout -k 10 "$_gt" bash -c "$SANDBOX_TEST"
  ) 9>/opt/venv/.gate.lock || _rc=$?
  GATE_SECONDS=$(( $(date +%s) - _g0 ))
  if [ "$_rc" = 0 ]; then GATE_OK=true
  elif [ "$_rc" = 124 ]; then echo "007: gate TIMED OUT after ${_gt}s — failing closed" >&2; fi
else
  GATE_OK=true
fi
# Revert check (#31): on a green gate, prove the agent's new tests can fail without its
# change. A test that passes either way is green in the gate too. Reported on the
# handoff; M drafts the PR when it fails. Off unless the project sets SANDBOX_REVERT_TEST.
REVERT_RESULT=""; REVERT_DETAIL=""
if [ "$GATE_OK" = true ]; then
  set_phase revert-check
  _rcl="$(/usr/local/bin/revert-check.sh /workspace "$(cat /workspace/.agent/base 2>/dev/null)" \
           "${SANDBOX_REVERT_TEST:-}" "${SANDBOX_TEST_PATTERN:-}" "${SANDBOX_GATE_TIMEOUT:-900}")"
  REVERT_RESULT="$(printf '%s' "$_rcl" | cut -f1)"; REVERT_DETAIL="$(printf '%s' "$_rcl" | cut -f2-)"
  echo "007: revert check: ${REVERT_RESULT:-error}${REVERT_DETAIL:+ — $REVERT_DETAIL}" >&2
fi
BRANCH="$(git -C /workspace rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)"
SUMMARY="$(cat /workspace/.agent/summary.txt 2>/dev/null || true)"
# The agent leaves a breadcrumb trail in .agent/progress (one "phase: note" line
# per milestone, optionally prefixed "+HH:MM " by `crumb`). Read the LAST phase so a
# cut-off agent's state reaches M and the operator, instead of just a bare
# tests_passed + an empty summary. Same parse as last_crumb in lib/status.sh.
PHASE="$(awk 'NF{l=$0; sub(/^[ \t]*\+[0-9]+:[0-9]+[ \t]+/,"",l); split(l,a,":"); p=a[1]} END{gsub(/^[ \t]+|[ \t]+$/,"",p); print p}' /workspace/.agent/progress 2>/dev/null)"
# Honest status: a run cut off by the wall-clock cap is "salvaged", not "ready";
# record what cut it. (M still ships only on a green gate — this is for reporting.)
CUT_BY=""; [ "$AGENT_RC" = 124 ] && CUT_BY="agent-timeout"
STATUS="ready"; [ -n "$CUT_BY" ] && STATUS="salvaged"
# Write to a temp file then atomically rename, so M never reads a partial marker.
python3 - "$BRANCH" "$GATE_OK" "$AGENT_RC" "$SUMMARY" "$PHASE" "$CUT_BY" "$STATUS" \
    "$REVERT_RESULT" "$REVERT_DETAIL" "$AGENT_SECONDS" "$GATE_SECONDS" "${SANDBOX_EFFORT:-}" \
    > /workspace/.agent/handoff.json.tmp <<'PY'
import json,sys
b,ok,rc,summ,phase,cut,status,rvr,rvd,asec,gsec,effort=sys.argv[1:13]
d={"status":status,"branch":b,"tests_passed":ok=="true","agent_exit":int(rc),"summary":summ}
if phase: d["phase"]=phase
if cut:   d["cut_by"]=cut
if rvr:   d["revert_check"]={"result":rvr,"detail":rvd}
# Timings and usage for M's outcome ledger (#5). Usage comes from claude's JSON result
# when the run was headless; every field is optional, since its shape varies by version.
d["agent_seconds"]=int(asec)
if gsec: d["gate_seconds"]=int(gsec)
if effort: d["effort"]=effort
try:
    r=json.load(open("/workspace/.agent/agent-result.json"))
    u={k:r[k] for k in ("total_cost_usd","num_turns","duration_ms","is_error") if k in r}
    if isinstance(r.get("modelUsage"),dict): u["models"]=sorted(r["modelUsage"])
    if u: d["usage"]=u
except Exception:
    pass
print(json.dumps(d))
PY
mv -f /workspace/.agent/handoff.json.tmp /workspace/.agent/handoff.json
set_phase handoff
echo "007: handoff written (branch=$BRANCH status=$STATUS tests_passed=$GATE_OK${PHASE:+ phase=$PHASE})" >&2
