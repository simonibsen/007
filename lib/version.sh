# lib/version.sh — 007's version, read from its own checkout (#21). 007 is pure bash run
# from a git checkout, and releases are tag-only (nothing commits a version file back to
# main), so the tag is the only place a version exists. --dirty marks local edits: this
# code re-signs commits as you, so a modified copy should say so.

# Prints e.g. "v0.4.0", "v0.4.0-3-gabc1234", "v0.4.0-dirty", a bare SHA before the
# first release, or "unknown" outside a checkout.
sandbox_version() {
  git -C "$1" describe --tags --dirty --always 2>/dev/null || echo unknown
}
