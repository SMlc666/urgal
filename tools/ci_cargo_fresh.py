#!/usr/bin/env python3
"""Measure a real Cargo build without retaining or logging its JSON stream."""

import argparse
import json
import os
import re
import subprocess
import sys
import threading
import time

# Drain unusually large messages without decoding or retaining their payload.
MAX_RECORD = 1024 * 1024
PHASES = {"renderer", "media", "frontier"}

# Cargo versions before and after the compiler-module move use different log
# targets. A pipe is not a tty, so Cargo's tracing prefix is not colorized.
FINGERPRINT_LOG = "cargo::core::compiler::fingerprint=info,cargo::compiler::fingerprint=info"
FINGERPRINT_TRACE = re.compile(
    rb"^[ \t]*(?:[0-9]+(?:\.[0-9]+)?s[ \t]+)?INFO[ \t]+"
    rb".*?cargo::(?:core::)?compiler::fingerprint(?:::[a-z_]+)*:[ \t]*"
)
ANSI = re.compile(rb"\x1b\[[0-9;]*m")
CARGO_STATUS = re.compile(
    rb"^[ \t]*(?:[Ee]rror(?:\[|:)|[Ww]arning(?:\[|:)|note:|help:|"
    rb"(?:Compiling|Checking|Finished|Running|Building|Waiting|Updating|"
    rb"Downloading|Downloaded|Fresh|Dirty|Blocking|Locking|Adding|Removing)\b)"
)
FINGERPRINT_BUCKETS = (
    "trace", "read_error", "missing", "mtime", "source_content", "dependency",
    "feature", "profile", "environment", "toolchain", "source_path",
    "unknown", "oversize", "stderr_sink_error",
)
DIRTY_REASONS = {
    "missing": (b"MissingFile", b"MissingChecksum", b"FailedToReadMetadata",
                b"UnableToReadFile"),
    "mtime": (b"ChangedFile",),
    "source_content": (b"ChangedChecksum", b"FileSizeChanged"),
    "dependency": (b"StaleDependency", b"StaleDepFingerprint",
                   b"NumberOfDependenciesChanged", b"UnitDependency"),
    "feature": (b"FeaturesChanged", b"DeclaredFeaturesChanged"),
    "profile": (b"ProfileConfigurationChanged", b"CompileKindChanged",
                b"TargetConfigurationChanged", b"ConfigSettingsChanged",
                b"RustflagsChanged"),
    "environment": (b"EnvVarsChanged", b"EnvVarChanged", b"ChangedEnv"),
    "toolchain": (b"RustcChanged",),
    "source_path": (b"PathToSourceChanged", b"DepInfoOutputChanged",
                    b"RerunIfChangedOutput"),
}


def fingerprint_diagnostics(stream, output, counts):
    """Fold opt-in Cargo tracing into fixed buckets; retain ordinary stderr."""
    def forward(data):
        nonlocal output
        if output is not None:
            try:
                output.write(data)
                output.flush()
            except OSError:
                # Still drain the child pipe rather than blocking Cargo.
                output = None
                counts["stderr_sink_error"] += 1

    continuation = False
    while line := stream.readline(MAX_RECORD + 1):
        oversized = len(line) > MAX_RECORD
        trace = FINGERPRINT_TRACE.match(line)
        if trace:
            counts["trace"] += 1
            message = line[trace.end():].lstrip()
            # The comparison error is formatted with Debug and may contain an
            # indented anyhow cause chain. Its text is never useful output.
            continuation = message.startswith(b"err:")
            if continuation:
                counts["read_error"] += 1
            if message.startswith(b"dirty:"):
                reason = message[len(b"dirty:"):].lstrip()
                # Only inspect the enum/nested enum names before the first
                # payload brace. A path or value must never affect a bucket.
                names = reason.split(b"{", 1)[0]
                for bucket, tokens in DIRTY_REASONS.items():
                    if any(token in names for token in tokens):
                        counts[bucket] += 1
                        break
                else:
                    counts["unknown"] += 1
        elif continuation and not CARGO_STATUS.match(ANSI.sub(b"", line)) and (
            not line.strip() or line.startswith((b" ", b"\t", b"Caused by:",
                                                  b"Stack backtrace:"))
        ):
            pass
        else:
            continuation = False
            forward(line)

        if oversized:
            counts["oversize"] += 1
            while not line.endswith(b"\n") and (
                line := stream.readline(MAX_RECORD + 1)
            ):
                if not trace and not continuation:
                    forward(line)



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
    fingerprints = os.environ.get("SIGLUS_CARGO_FINGERPRINT_DIAGNOSTICS") == "true"
    counts = dict.fromkeys(FINGERPRINT_BUCKETS, 0)
    process_options = {}
    if fingerprints:
        # Opt-in only. Normal acceptance keeps Cargo's original stderr pipe.
        process_options["env"] = {**os.environ, "CARGO_LOG": FINGERPRINT_LOG}
        process_options["stderr"] = subprocess.PIPE
    with subprocess.Popen(
        ["cargo", *cargo_args, "--message-format=json-render-diagnostics"],
        stdout=subprocess.PIPE,
        **process_options,
    ) as build:
        if fingerprints:
            drain = threading.Thread(
                target=fingerprint_diagnostics,
                args=(build.stderr, sys.stderr.buffer, counts),
            )
            drain.start()
        fresh, rebuilt, ignored = artifact_counts(build.stdout)
        status = build.wait()
        if fingerprints:
            drain.join()
    if fingerprints:
        buckets = " ".join(f"{name}={counts[name]}" for name in FINGERPRINT_BUCKETS)
        print(f"CI_CARGO_FINGERPRINT phase={phase} variant={args.variant} {buckets}", flush=True)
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
