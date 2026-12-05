# agent-sandbox worker — generic base for running Claude Code with
# --dangerously-skip-permissions inside a firewalled container.
#
# The container is the blast-radius boundary: the agent can edit / commit /
# test, but has NO push or signing credentials and a default-deny egress
# allowlist. Per-project dependencies are installed into a cached venv VOLUME on
# first run (see entrypoint.sh), so this image stays project-agnostic and worker
# startup stays fast after the first build.
FROM python:3.11-bookworm

RUN apt-get update && apt-get install -y --no-install-recommends \
      git curl jq iptables ipset dnsutils ca-certificates sudo \
      postgresql-client build-essential \
 && curl -fsSL https://deb.nodesource.com/setup_20.x | bash - \
 && apt-get install -y --no-install-recommends nodejs \
 && npm install -g @anthropic-ai/claude-code \
 && rm -rf /var/lib/apt/lists/*

# Non-root user matching the host UID/GID. Two reasons:
#  - Claude Code refuses --dangerously-skip-permissions as root.
#  - UID match keeps bind-mounted clone writes owned by you on the host.
ARG UID=1000
ARG GID=1000
RUN (groupadd -g "${GID}" dev 2>/dev/null || true) \
 && useradd -m -u "${UID}" -g "${GID}" -s /bin/bash dev \
 && install -d -o dev -g "${GID}" /opt/venv /home/dev/.claude \
 && echo 'dev ALL=(root) NOPASSWD: /usr/local/bin/init-firewall.sh' > /etc/sudoers.d/fw

COPY init-firewall.sh entrypoint.sh crumb revert-check.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/init-firewall.sh /usr/local/bin/entrypoint.sh

USER dev
WORKDIR /workspace
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["claude", "--dangerously-skip-permissions"]
