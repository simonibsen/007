#!/usr/bin/env bash
# tests/run.sh — the SANDBOX_TEST gate for this repo. Plain bash, no dependencies
# beyond git. Runs every tests/test_*.sh, one process each; each test script prints
# one line per case and exits non-zero on its first failure. Stops at the first
# failing script so a red gate points straight at the broken case.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

for t in "$HERE"/test_*.sh; do
  [ -e "$t" ] || continue
  if ! bash "$t"; then
    echo "FAIL $(basename "$t")"
    exit 1
  fi
done
exit 0
