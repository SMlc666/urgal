#!/usr/bin/env bash
# Transitional entry point: do not mutate external repositories.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
if (($# != 0)); then
    echo 'External Core synchronization was removed. In the monorepo run: python3 tools/prepare_entis.py' >&2
    exit 2
fi
exec python3 "$root/tools/prepare_entis.py"
