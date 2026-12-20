"""Private bounded Hy pair evidence; publish only authenticated ciphertext."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import stat
import subprocess
import tempfile
from threading import Event, Lock
from time import monotonic_ns
import zipfile

from compare_hy_first_l_frames import TraceError, _obj, validate

TRACE_PREFIX = b"HY_COMPOSITE_TRACE="
SIDES = ("original", "godot")
KINDS = ("stdout", "stderr")
PREPARATION = ("port_overlay_stage", "port_editor_import")
MAX_STREAM = 128 * 1024
MAX_PHASES = 1024
MAX_MEMBER = 256 * 1024
CATEGORIES = {
    "logs": frozenset({"manifest.json", "outcome.json", "phases.json"}
                      | {f"{side}.{kind}" for side in SIDES + PREPARATION for kind in KINDS}),
    "traces": frozenset(f"{side}.json" for side in SIDES),
}


def _record_json(path, value):
    with path.open("x", encoding="utf-8", newline="\n") as out:
        json.dump(value, out, separators=(",", ":"))
        out.write("\n")


def _ordinary(path, *, directory=False):
    info = path.lstat()
    return (not (getattr(info, "st_file_attributes", 0) & 0x400)
            and (stat.S_ISDIR(info.st_mode) if directory else
                 stat.S_ISREG(info.st_mode) and info.st_nlink == 1))


class BoundedStream:
    def __init__(self, limit=MAX_STREAM):
        self.limit = limit
        self.done = Event()
        self._lock = Lock()
        self._head, self._tail = bytearray(), bytearray()
        self._observed = self._routed = self._omitted = 0
        self._trace_line = self._eof = False

    def feed(self, line):
        with self._lock:
            self._observed += len(line)
            if not self._trace_line and line.startswith(TRACE_PREFIX):
                self._routed += 1
                self._trace_line = True
            if self._trace_line:
                self._trace_line = not line.endswith(b"\n")
                self._omitted += len(line)
                return
            cut = min(len(line), self.limit // 2 - len(self._head))
            self._head.extend(line[:cut])
            if cut < len(line):
                tail_limit = self.limit - self.limit // 2
                self._tail.extend(line[cut:][-tail_limit:])
                del self._tail[:max(0, len(self._tail) - tail_limit)]

    def finish(self, eof):
        with self._lock:
            self._eof = eof
            self.done.set()

    def drain(self, pipe):
        eof = False
        try:
            with pipe:
                while line := pipe.readline(MAX_STREAM + 1):
                    self.feed(line)
                eof = True
        except OSError:
            pass
        finally:
            self.finish(eof)

    def snapshot(self):
        self.done.wait(timeout=.2)
        with self._lock:
            data = bytes(self._head + self._tail)
            status = {"observed_bytes": self._observed, "retained_bytes": len(data),
                      "trace_lines_routed": self._routed, "trace_bytes_routed": self._omitted,
                      "middle_bytes_omitted": self._observed - self._omitted - len(data),
                      "head_bytes": len(self._head),
                      "truncated": len(data) != self._observed - self._omitted,
                      "eof": self._eof}
            return data, status


class PairEvidence:
    def __init__(self, root):
        if not root.is_absolute() or root.parent.resolve(strict=True) != root.parent:
            raise ValueError("unverified_evidence_path")
        root.mkdir(mode=0o700)
        self.root = root
        self.streams, self.traces, self.exits, self._phases = {}, {}, {}, []
        self._start = monotonic_ns()
        self._lock = Lock()
        self._lost_phases = 0

    def stream(self, side, kind):
        name = f"{side}.{kind}"
        if side not in SIDES + PREPARATION or kind not in KINDS or name in self.streams:
            raise ValueError("unverified_evidence_stream")
        self.streams[name] = BoundedStream()
        return self.streams[name]

    def phase(self, scope, phase):
        with self._lock:
            if len(self._phases) < MAX_PHASES:
                self._phases.append({"scope": scope, "phase": phase,
                                     "elapsed_us": (monotonic_ns() - self._start) // 1000})
            else:
                self._lost_phases += 1

    def trace(self, side, packet):
        if side not in SIDES:
            raise ValueError("unverified_evidence_side")
        _validated_trace(packet, side)
        self.traces[side] = packet

    def finish(self, result, code):
        logs = self.root / "logs"
        logs.mkdir(mode=0o700)
        status = {}
        for name, stream in self.streams.items():
            data, info = stream.snapshot()
            (logs / name).write_bytes(data)
            status[name] = info
        _record_json(logs / "outcome.json", {"exit_code": code, "result": result, "process_exits": self.exits})
        with self._lock:
            _record_json(logs / "phases.json", {"milestones": self._phases, "omitted": self._lost_phases})
        _record_json(logs / "manifest.json", {"schema": 1, "category": "logs", "streams": status})
        if self.traces:
            traces = self.root / "traces"
            traces.mkdir(mode=0o700)
            for side, packet in self.traces.items():
                _record_json(traces / (side + ".json"), packet)

    def announce(self):
        if output := os.environ.get("GITHUB_OUTPUT"):
            with Path(output).open("a", encoding="utf-8", newline="\n") as stream:
                stream.write("paired_evidence_ready=true\n")


def _validated_trace(packet, side):
    if type(packet) is not dict or "records" not in packet:
        raise TraceError("unverified_evidence_trace")
    header = {k: v for k, v in packet.items() if k != "records"}
    if validate(header, packet["records"])[0] != side:
        raise TraceError("unverified_evidence_source")


def _archive(source, category, plain, key_bytes):
    if not _ordinary(source, directory=True):
        raise ValueError("unverified_evidence_dir")
    # Never enumerate recursively. The only allowed sources are the exact
    # staged evidence filenames in this category, not the game or worktree.
    members = sorted(source.iterdir())
    allowed = CATEGORIES[category]
    names = {p.name for p in members}
    if (not names or not names <= allowed
            or category == "logs" and not {"manifest.json", "outcome.json", "phases.json"} <= names):
        raise ValueError("unverified_evidence_members")
    with zipfile.ZipFile(plain, "x", compression=zipfile.ZIP_DEFLATED) as archive:
        for path in members:
            if not _ordinary(path):
                raise ValueError("unverified_evidence_member")
            expected = path.lstat()
            with path.open("rb") as stream:
                current = os.fstat(stream.fileno())
                if (not stat.S_ISREG(current.st_mode) or current.st_nlink != 1
                        or not os.path.samestat(expected, current)
                        or getattr(current, "st_file_attributes", 0) & 0x400):
                    raise ValueError("unverified_evidence_member")
                data = stream.read(MAX_MEMBER + 1)
            if len(data) > MAX_MEMBER:
                raise ValueError("evidence_member_limit")
            if key_bytes in data:
                raise ValueError("evidence_secret_present")
            if category == "traces":
                _validated_trace(json.loads(data, object_pairs_hook=_obj), path.stem)
            archive.writestr(path.name, data)


def package(source, destination, key):
    from native_hy_cache import _key_bytes, seal

    states = {category: "absent" for category in (*CATEGORIES, "screenshots")}
    if not source.exists() and not source.is_symlink():
        return states
    if (not _ordinary(source, directory=True) or source.resolve(strict=True) != source
            or destination.parent.resolve(strict=True) != destination.parent
            or destination == source or destination.is_relative_to(source)):
        raise ValueError("unverified_evidence_paths")
    destination.mkdir(mode=0o700)
    for category in CATEGORIES:
        folder = source / category
        if not folder.exists() and not folder.is_symlink():
            continue
        try:
            with tempfile.TemporaryDirectory(prefix="seal-", dir=source) as tmp:
                root = Path(tmp)
                plain = root / "category.zip"
                sealed = root / "category.zip.gpg"
                _archive(folder, category, plain, _key_bytes(key).rstrip(b"\n"))
                with plain.open("rb") as archive:
                    digest = hashlib.file_digest(archive, "sha256").hexdigest()
                # Use the existing GPG/AES256+MDC and verified roundtrip path.
                seal(plain, sealed, key, size=plain.stat().st_size, digest=digest, scratch_dir=root)
                sealed.replace(destination / (category + ".zip.gpg"))
            states[category] = "ready"
        except (OSError, ValueError, RuntimeError, subprocess.SubprocessError, zipfile.BadZipFile):
            states[category] = "failed"
    return states


def main():
    from native_hy_cache import KEY_ENV

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    key = os.environ.pop(KEY_ENV, "")
    try:
        states = package(args.source, args.destination, key)
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
        states = {**dict.fromkeys(CATEGORIES, "failed"), "screenshots": "absent"}
    print("HY_PAIRED_EVIDENCE=" + json.dumps(states, separators=(",", ":")), flush=True)
    if output := os.environ.get("GITHUB_OUTPUT"):
        try:
            with Path(output).open("a", encoding="utf-8", newline="\n") as f:
                for category, status in states.items():
                    f.write(f"{category}={status}\n")
        except OSError:
            return 2
    return 2 if "failed" in states.values() else 0


if __name__ == "__main__":
    raise SystemExit(main())
