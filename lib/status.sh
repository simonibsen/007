# lib/status.sh — read-only helpers that `007 status` uses to describe a clone.
# Sourced, not executed; kept apart from 007 so tests/ can exercise them directly.

# Where the container is in its lifecycle, from the entrypoint-written .agent/phase
# ("<phase> <epoch>"), as "<phase> (<minutes>m)". Prints nothing when there is no
# phase file. The file outlives the container, so a cut-off run still shows the stage
# it died in. `now` is injectable for tests.
lifecycle_label() {
  local clone="$1" now="${2:-$(date +%s)}" ph t
  [ -f "$clone/.agent/phase" ] || return 0
  read -r ph t < "$clone/.agent/phase" || true   # a last line without a newline still reads
  [ -n "${ph:-}" ] || return 0
  case "$t" in ''|*[!0-9]*) printf '%s' "$ph"; return 0 ;; esac
  printf '%s (%dm)' "$ph" $(( (now - t) / 60 ))
}
