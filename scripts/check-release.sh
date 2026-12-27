#!/bin/bash
# Fails if a release binary contains the DEBUG escape hatch or the fake clock.
# Usage: scripts/check-release.sh path/to/binary
set -euo pipefail
BINARY=$1
[ -f "$BINARY" ] || { echo "No binary at $BINARY"; exit 1; }
NAMES='poorrichard-unlock|EscapeHatch|ScaledTime|FakeTime|DebugControls|DebugOptions|FakeClockReader|FakeWeb|--skip-setup|--installer'
if { strings -a "$BINARY"; nm "$BINARY" 2>/dev/null; } | grep -E "$NAMES" > /dev/null; then
  echo "FAIL: the release binary contains DEBUG code."
  exit 1
fi
if strings -a "$BINARY" | grep '/Users/' > /dev/null; then
  echo "FAIL: the release binary contains a home folder path."
  exit 1
fi
echo "OK: the release binary contains no DEBUG code and no personal paths."
