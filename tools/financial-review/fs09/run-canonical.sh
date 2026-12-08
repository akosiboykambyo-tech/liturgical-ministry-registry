#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
for m in SHA256SUMS BRIDGE-SHA256SUMS OPERATIONS-SHA256SUMS DOCUMENTS-SHA256SUMS; do sha256sum -c "$m"; done
sed 's/^python3 test-bridge.py$/python3 test-canonical.py/' run-bridge.sh > .run-canonical-disposable.sh
trap 'rm -f .run-canonical-disposable.sh' EXIT
bash .run-canonical-disposable.sh "$@"
