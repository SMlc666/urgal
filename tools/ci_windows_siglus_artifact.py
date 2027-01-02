"""Seal/verify public generated Windows test inputs from this exact Actions run."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys

RECEIPT = "receipt.json"
PHASE_FILES = {
    "fixture": {"Gameexe.dat": 1024**2, "Scene.pck": 1024**2},
    "normal": {"urgal_siglus_core.dll": 64 * 1024**2},
    "configured": {"urgal_siglus_core.dll": 64 * 1024**2},
}


def source_receipt(phase):
    def git_rev(ref):
        return subprocess.check_output(
            ["git", "rev-parse", "--verify", ref], text=True
        ).strip()

    run = os.environ.get("GITHUB_RUN_ID", "")
    attempt = os.environ.get("GITHUB_RUN_ATTEMPT", "")
    sha = os.environ.get("GITHUB_SHA", "")
    if not all(re.fullmatch(r"[1-9][0-9]{0,19}", value) for value in (run, attempt)):
        raise ValueError("missing or invalid Actions run identity")
    if not re.fullmatch(r"[0-9a-f]{40}", sha) or git_rev("HEAD") != sha:
        raise ValueError("checkout does not match this Actions source")
    pin = git_rev("HEAD:third_party/siglus_rs")
    if not re.fullmatch(r"[0-9a-f]{40}", pin):
        raise ValueError("missing reviewed Siglus source pin")
    return dict(schema=1, run=run, attempt=attempt, sha=sha, siglus_pin=pin, phase=phase)


def physical_stat(path, expected_kind):
    info = path.lstat()
    if not expected_kind(info.st_mode) or (
        getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT
    ):
        raise ValueError("artifact input is not a physical file or directory")
    return info


def artifact_receipt(stage, phase, action, identity):
    physical_stat(stage, stat.S_ISDIR)
    expected = set(PHASE_FILES[phase])
    if action == "verify":
        expected.add(RECEIPT)
    if {path.name for path in stage.iterdir()} != expected:
        raise ValueError("unexpected generated artifact files")
    files = {}
    for name, limit in PHASE_FILES[phase].items():
        member = stage / name
        size = physical_stat(member, stat.S_ISREG).st_size
        if not 0 < size <= limit:
            raise ValueError("unexpected generated artifact size")
        with member.open("rb") as source:
            files[name] = dict(bytes=size, sha256=hashlib.file_digest(source, "sha256").hexdigest())
    receipt = (json.dumps({**identity, "files": files}, sort_keys=True) + "\n").encode("ascii")
    path = stage / RECEIPT
    if action == "seal":
        with path.open("xb") as out:
            out.write(receipt)
    elif physical_stat(path, stat.S_ISREG).st_size != len(receipt) or path.read_bytes() != receipt:
        raise ValueError("artifact receipt does not match exact source, phase or bytes")
    return sum(file["bytes"] for file in files.values())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("seal", "verify"))
    parser.add_argument("phase", choices=tuple(PHASE_FILES))
    parser.add_argument("stage", type=Path)
    args = parser.parse_args()
    try:
        size = artifact_receipt(
            args.stage, args.phase, args.action, source_receipt(args.phase)
        )
    except (OSError, ValueError, subprocess.CalledProcessError):
        print(f"WINDOWS_SIGLUS_ARTIFACT=FAIL {args.phase}", file=sys.stderr)
        return 1
    result = "SEALED" if args.action == "seal" else "PASS"
    print(f"WINDOWS_SIGLUS_ARTIFACT={result} {args.phase} BYTES={size}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
