#!/usr/bin/env bash
# Preserve the Siglus CI entry point while sharing exact public source checkout.
set -euo pipefail
exec bash "$(dirname "$0")/checkout_engine_ci_source.sh" siglus
