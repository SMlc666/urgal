"""Exact generated integer profile witnesses for the unchanged legacy VM.

Godot 4.7's signed MIN/-1 division/remainder raises a real hardware fault;
4.8 defines the wrapped result. Do not erase either case, edit the old VM,
or infer parity from a skipped/aborted batch.
"""
from __future__ import annotations

import hashlib
from pathlib import Path
import resource
import signal
import subprocess
import sys

CORPUS_SHA = "936fc3e512f1137e705c9c6c5ba55932908b64c2c8b9521095d1aba455841026"
CASES = 6933
CONTROLS = {
    650: (0x14, 941, "6a6cf23a67458154f027d1bb1059d2c59b13648ac7793a8ef4378aed2d9879ad"),
    1183: (0x15, 943, "1df14447f354a867aea3baf201f1fbb256d761ab352799c8ba0458241b10f8fe"),
}
VERSIONS = {
    "legacy47": "4.7.stable.official.5b4e0cb0f",
    "defined48": "4.8.stable.official.6b1d9928d",
}


def require(value: bool, message: str) -> None:
    if not value:
        raise RuntimeError(message)


def partition(raw: bytes) -> tuple[bytes, dict[int, bytes]]:
    require(hashlib.sha256(raw).hexdigest() == CORPUS_SHA, "unexpected arithmetic corpus identity")
    lines = raw.splitlines(keepends=True)
    require(len(lines) == CASES and all(line.endswith(b"\n") for line in lines),
            "unexpected generated arithmetic cases")
    controls = {}
    unsafe = set()
    for index, line in enumerate(lines):
        fields = line.rstrip(b"\n").split(b"\t")
        require(len(fields) == 11, "malformed arithmetic fixture")
        program = bytes.fromhex(fields[0].decode("ascii"))
        pc = 52 + int(fields[2])
        require(0 <= pc and pc + 2 <= len(program), "bad generated opcode position")
        opcode = int.from_bytes(program[pc:pc+2], "little")
        if fields[3] == b"987,-9223372036854775808,-1" and opcode in (0x14, 0x15):
            unsafe.add(index)
            require(index in CONTROLS, "unexpected arithmetic overflow control")
            expected_opcode, _, digest = CONTROLS[index]
            require(opcode == expected_opcode and hashlib.sha256(line).hexdigest() == digest,
                    "unexpected exact overflow fixture")
            controls[index] = line
    require(unsafe == set(CONTROLS), "missing exact legacy overflow cases")
    return b"".join(line for i, line in enumerate(lines) if i not in unsafe), controls


def crash_witness(result: subprocess.CompletedProcess[bytes], line: int) -> bool:
    # Official 4.7's crash handler reports incoming SIGFPE, then aborts.
    # Require BOTH actual exit and the precise old GDScript source site.
    return (result.returncode == -signal.SIGABRT
            and b"handle_crash: Program crashed with signal 8" in result.stdout
            and f"[0] step (res://engines/kogado_hy/sr01_vm.gd:{line})".encode() in result.stdout
            and b"HY_LEGACY_ARITH_CASES=" not in result.stdout)


def exact_success(result: subprocess.CompletedProcess[bytes], count: int) -> bool:
    summaries = [line for line in result.stdout.splitlines()
                 if line.startswith(b"HY_LEGACY_ARITH_CASES=")]
    return result.returncode == 0 and summaries == [f"HY_LEGACY_ARITH_CASES={count}".encode()]


def invoke(godot: Path, root: Path, corpus: Path, path: Path):
    result = subprocess.run(
        [str(godot), "--headless", "--audio-driver", "Dummy", "--path", str(root),
         "--script", str(root / "native/runtime2/hy/source_oracle/arithmetic.gd"),
         "--", str(corpus)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        timeout=90, check=False,
    )
    path.write_bytes(result.stdout)
    return result


def main():
    require(len(sys.argv) == 6 and sys.argv[1] in VERSIONS,
            "expected profile, pinned binary, source root, exact corpus and work directory")
    profile = sys.argv[1]
    godot, root, corpus, work = (Path(value).resolve(strict=True) for value in sys.argv[2:])
    version = subprocess.check_output([str(godot), "--version"], text=True).strip()
    require(version == VERSIONS[profile], "unqualified Godot arithmetic profile")
    # Never materialize crash core files in runner storage. The exact child
    # exit and its own signal/backtrace stderr remain the evidence.
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    safe, controls = partition(corpus.read_bytes())
    if profile == "legacy47":
        admitted = work / "arithmetic-47-defined.tsv"
        admitted.write_bytes(safe)
        result = invoke(godot, root, admitted, work / "arithmetic-47-defined.log")
        require(exact_success(result, CASES - len(CONTROLS)), "4.7 defined arithmetic mismatch")
        for index, case in controls.items():
            opcode, line, _ = CONTROLS[index]
            isolated = work / f"arithmetic-47-overflow-{opcode:x}.tsv"
            isolated.write_bytes(case)
            result = invoke(godot, root, isolated, work / f"arithmetic-47-overflow-{opcode:x}.log")
            require(crash_witness(result, line), f"4.7 expected exact SIGFPE witness missing: {opcode:x}")
            print(f"HY_ARITH_PROFILE_CRASH=PASS godot=4.7 case={index} opcode=0x{opcode:x} signal=8 exit=SIGABRT", flush=True)
        print("HY_ARITH_PROFILE=PASS godot=4.7 defined=6931 isolated_overflow=2", flush=True)
    else:
        result = invoke(godot, root, corpus, work / "arithmetic-48-all.log")
        require(exact_success(result, CASES), "4.8 full arithmetic mismatch")
        print("HY_ARITH_PROFILE=PASS godot=4.8 defined=6933", flush=True)
        print("HY_LEGACY_ARITH_CASES=6933", flush=True)


if __name__ == "__main__":
    main()
