#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
sed 's/^python3 test-bridge.py$/python3 test-documents.py/' run-bridge.sh > .run-documents-disposable.sh
trap 'rm -f .run-documents-disposable.sh' EXIT
bash .run-documents-disposable.sh "$@"
