#!/bin/bash
# Runs all Phase 0 tests that need a person. Results go to prototypes/build/results.
cd "$(dirname "$0")/.." || exit 1
make app >/dev/null 2>&1 || { echo "The build failed. Run: make app"; exit 1; }
scripts/prepare-cert-builds.sh >/dev/null || exit 1
scripts/manual-tests.sh
echo; echo "=== Root tests (about 2 minutes) ==="
echo "They install a test daemon, limit the network, move the clock for 3 seconds, and put the Mac to sleep two times."
echo "The script reverts everything at the end, also after Ctrl-C."
sudo scripts/root-tests.sh "$@"
echo; echo "Done. Results: $PWD/build/results"
