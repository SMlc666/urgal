#!/usr/bin/env python3
"""Measure a real Cargo build without retaining or logging its JSON stream."""

import argparse
import json
import os
import subprocess
import time

# Drain unusually large messages without decoding or retaining their payload.
MAX_RECORD = 1024 * 1024
PHASES = {"renderer", "media", "frontier"}


def artifact_counts(stream):
    fresh = rebuilt = ignored = 0
    while line := stream.readline(MAX_RECORD + 1):
        if len(line) > MAX_RECORD:
            while not line.endswith(b"\n") and (
                line := stream.readline(MAX_RECORD + 1)
            ):
                pass
            ignored += 1
            continue
        try:
            message = json.loads(line)
        except (ValueError, RecursionError):
            ignored += 1
            continue
        if not isinstance(message, dict) or message.get("reason") != "compiler-artifact":
            continue
        is_fresh = message.get("fresh")
        if is_fresh is True:
            fresh += 1
        elif is_fresh is False:
            rebuilt += 1
        else:
            ignored += 1
    return fresh, rebuilt, ignored


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("variant", choices=("wgpu-fixtures", "production-lib"))
    parser.add_argument("cargo_args", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    cargo_args = args.cargo_args
    if not cargo_args or cargo_args[0] != "build" or any(
        arg.startswith("--message-format") or arg == "--" for arg in cargo_args
    ):
        parser.error("expected Cargo build arguments without a message format")
    phase = os.environ.get("SIGLUS_GPU_PHASE", "")
    cache = os.environ.get("SIGLUS_GPU_CACHE_HIT", "")
    phase = phase if phase in PHASES else "unknown"
    cache = cache if cache in {"true", "false"} else "unknown"
    started = time.monotonic()
    # Cargo itself still prints normal rendered diagnostics/progress to stderr.
    with subprocess.Popen(
        ["cargo", *cargo_args, "--message-format=json-render-diagnostics"],
        stdout=subprocess.PIPE,
    ) as build:
        fresh, rebuilt, ignored = artifact_counts(build.stdout)
        status = build.wait()
    elapsed_ms = max(0, round((time.monotonic() - started) * 1000))
    status = status if status >= 0 else 128 - status
    print(
        f"CI_CARGO_BUILD phase={phase} variant={args.variant} cache_hit={cache}"
        f" fresh={fresh} rebuilt={rebuilt} ignored={ignored} elapsed_ms={elapsed_ms}"
        f" exit={status}",
        flush=True,
    )
    return status


if __name__ == "__main__":
    raise SystemExit(main())
