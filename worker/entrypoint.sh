#!/usr/bin/env bash
# Worker entrypoint (generic, config-driven):
#   1. apply the egress firewall
#   2. build the cached dependency env once (SANDBOX_SETUP), shared across the fleet
#   3. run the agent (the CMD)
#   4. run the gate (SANDBOX_TEST) and write the handoff marker for the supervisor
set -uo pipefail

# Pass allowlist as ARGS (sudo strips env). Fail-CLOSED: if the firewall can't be
# applied, refuse to run the agent rather than run it with open egress.
if ! sudo /usr/local/bin/init-firewall.sh \
      "${SANDBOX_DB_HOST:-}" "${SANDBOX_DB_PORT:-}" "${SANDBOX_ALLOW_DOMAINS:-}" >&2; then
  echo "FATAL: egress firewall failed to apply — refusing to run (need --cap-add NET_ADMIN,NET_RAW)" >&2
  exit 1
fi

# Build the shared dep env once; flock serializes concurrent first-runs in a fleet.
if [ -n "${SANDBOX_SETUP:-}" ] && [ ! -e /opt/venv/.ready ]; then
  ( flock 9
    if [ ! -e /opt/venv/.ready ]; then
      echo "007: building dependency env (first run only)…" >&2
      eval "$SANDBOX_SETUP" && touch /opt/venv/.ready
    fi
  ) 9>/opt/venv/.build.lock
fi
[ -x /opt/venv/bin/python ] && export PATH="/opt/venv/bin:${PATH}"
export PYTHONPATH="/workspace/src${PYTHONPATH:+:${PYTHONPATH}}"   # live clone source wins
mkdir -p /workspace/.agent

# 3) run the agent
"$@"
AGENT_RC=$?

# 4) gate + handoff marker (consumed by the host supervisor)
GATE_OK=false
if [ -n "${SANDBOX_TEST:-}" ]; then
  echo "007: running gate…" >&2
  if eval "$SANDBOX_TEST"; then GATE_OK=true; fi
else
  GATE_OK=true
fi
BRANCH="$(git -C /workspace rev-parse --abbrev-ref HEAD 2>/dev/null || echo unknown)"
SUMMARY="$(cat /workspace/.agent/summary.txt 2>/dev/null || true)"
# Write to a temp file then atomically rename, so M never reads a partial marker.
python3 - "$BRANCH" "$GATE_OK" "$AGENT_RC" "$SUMMARY" > /workspace/.agent/handoff.json.tmp <<'PY'
import json,sys
b,ok,rc,summ=sys.argv[1],sys.argv[2],sys.argv[3],sys.argv[4]
print(json.dumps({"branch":b,"tests_passed":ok=="true","agent_exit":int(rc),"summary":summ}))
PY
mv -f /workspace/.agent/handoff.json.tmp /workspace/.agent/handoff.json
echo "007: handoff written (branch=$BRANCH tests_passed=$GATE_OK)" >&2
