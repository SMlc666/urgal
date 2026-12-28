#!/usr/bin/env bash
# Keep the established build entry point while sharing the checked core contract.
set -euo pipefail
exec bash "$(dirname "$0")/../build_android_core.sh" siglus
