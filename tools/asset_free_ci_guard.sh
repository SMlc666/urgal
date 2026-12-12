#!/usr/bin/env bash
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

# Asset-Free CI Guard: Fails if any copyrighted game binary/archive/asset is tracked in Git.
FORBIDDEN_REGEX='\.(pak|noa|ypf|arc|adp|bmp|eri|mei|mio|csx|sav|exe|dll|ogg|wav|mp3)$'

if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    VIOLATIONS="$(git ls-files | grep -iE "$FORBIDDEN_REGEX" || true)"
    if [ -n "$VIOLATIONS" ]; then
        echo "[FAIL] Forbidden copyrighted game asset(s) detected in Git index:"
        echo "$VIOLATIONS"
        exit 1
    fi
    echo "[PASS] Asset-Free CI Guard: 0 forbidden game assets in Git index ($REPO_ROOT)."
else
    VIOLATIONS="$(find "$REPO_ROOT" -maxdepth 4 -type f | grep -iE "$FORBIDDEN_REGEX" || true)"
    if [ -n "$VIOLATIONS" ]; then
        echo "[FAIL] Forbidden files found:"
        echo "$VIOLATIONS"
        exit 1
    fi
    echo "[PASS] Asset-Free CI Guard: clean ($REPO_ROOT)."
fi
