#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
# Run from the checkpoint FS09 directory with the pinned FS08 directory argument.
# The original disposable runner remains unchanged; substitute only the test entrypoint.
sed 's/^python3 test-bridge.py$/python3 test-operations.py/' run-bridge.sh > .run-operations-disposable.sh
trap 'rm -f .run-operations-disposable.sh' EXIT
bash .run-operations-disposable.sh "$@"
