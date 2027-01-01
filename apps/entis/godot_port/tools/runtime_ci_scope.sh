#!/usr/bin/env bash
set -euo pipefail
# Existing entrypoint remains, but the exact Git comparison and scope policy
# now live beside the Android/Platform selectors in the shared CI authority.
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd -P)"
exec python3 -B "$root/tools/ci_route.py" runtime
