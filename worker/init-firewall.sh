#!/usr/bin/env bash
# Default-deny egress firewall for the worker sandbox. Generic + config-driven:
# always allows the Anthropic API + the project's DB host; the project adds any
# extra domains via SANDBOX_ALLOW_DOMAINS. Everything else is dropped.
# Needs NET_ADMIN + NET_RAW; run as root (sudo) at container start.
set -euo pipefail

# api.anthropic.com is required for the agent to work; the rest of anthropic's
# essential endpoints too (nonessential traffic is disabled via env).
# Values come as ARGS (survive `sudo`, which strips env):
#   <db_host> <db_port> <extra_domains> [<proxy_host:port>]
# With a proxy (the host-side auth proxy, #8), the agent's model traffic goes there, so
# no Anthropic host is allowed directly. All of them, not just api.anthropic.com: this
# allowlist is by IP, and the Anthropic hosts can share addresses, so allowing any one
# can open the API too. The stand-in token the agent holds works nowhere but the proxy
# anyway; this keeps the allowlist as narrow as it can be.
DB_HOST="${1:-${SANDBOX_DB_HOST:-}}"
DB_PORT="${2:-${SANDBOX_DB_PORT:-5432}}"
EXTRA="${3:-${SANDBOX_ALLOW_DOMAINS:-}}"
PROXY="${4:-}"
if [ -n "$PROXY" ]; then ALLOW="${EXTRA}"
else ALLOW="api.anthropic.com statsig.anthropic.com console.anthropic.com ${EXTRA}"; fi

iptables -F 2>/dev/null || true
ipset destroy allowed 2>/dev/null || true
ipset create allowed hash:ip

for d in $ALLOW; do
  for ip in $(dig +short "$d" A 2>/dev/null | grep -E '^[0-9.]+$'); do
    ipset add allowed "$ip" 2>/dev/null || true
  done
done

iptables -P OUTPUT DROP
iptables -A OUTPUT -o lo -j ACCEPT
iptables -A OUTPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -A OUTPUT -p udp --dport 53 -j ACCEPT
iptables -A OUTPUT -p tcp --dport 53 -j ACCEPT
if [ -n "$DB_HOST" ]; then
  DBIP="$(getent hosts "$DB_HOST" | awk '{print $1}' | head -1 || true)"
  [ -n "$DBIP" ] && iptables -A OUTPUT -p tcp -d "$DBIP" --dport "$DB_PORT" -j ACCEPT
fi
if [ -n "$PROXY" ]; then
  PIP="$(getent hosts "${PROXY%:*}" | awk '{print $1}' | head -1 || true)"
  [ -n "$PIP" ] || { echo "firewall: cannot resolve auth proxy host ${PROXY%:*}" >&2; exit 1; }
  iptables -A OUTPUT -p tcp -d "$PIP" --dport "${PROXY##*:}" -j ACCEPT
fi
iptables -A OUTPUT -m set --match-set allowed dst -j ACCEPT

echo "firewall: egress -> {${ALLOW}} + ${DB_HOST:-<no-db>}:${DB_PORT}${PROXY:+ + auth proxy $PROXY}"
