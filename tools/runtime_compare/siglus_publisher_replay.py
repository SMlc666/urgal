#!/usr/bin/env python3
"""Optional renderer-only replay of a separately authenticated publisher ZIP."""

from __future__ import annotations

import argparse
import hashlib
import os
import re
import shutil
import stat
import struct
import subprocess
import sys
import tempfile
import unicodedata
import zipfile
from pathlib import Path

_MAX_ARCHIVE = 32 * 1024**2
_MAX_DIRECTORY = 2 * 1024**2
_MAX_FILES = 2048
_MAX_MEMBER = 64 * 1024**2
_MAX_EXPANDED = 160 * 1024**2
_CHUNK = 64 * 1024
_END = struct.Struct("<4s4H2LH")
_END_SIGNATURE = b"PK\x05\x06"
_NEEDED = {"gameexe.dat", "scene.pck"}
_RESERVED = {
    "CON", "PRN", "AUX", "NUL",
    *(f"COM{i}" for i in range(1, 10)),
    *(f"LPT{i}" for i in range(1, 10)),
}


def _size_and_identity(archive, expected: str) -> int:
    if not re.fullmatch(r"[0-9a-f]{64}", expected):
        raise ValueError("an independently verified, lowercase SHA-256 pin is required")
    info = os.fstat(archive.fileno())
    if not stat.S_ISREG(info.st_mode) or not _END.size <= info.st_size <= _MAX_ARCHIVE:
        raise ValueError("ZIP must be a regular file within the compressed size limit")
    digest = hashlib.sha256()
    remaining = info.st_size
    while remaining:
        chunk = archive.read(min(remaining, _CHUNK))
        if not chunk:
            raise ValueError("ZIP was truncated during verification")
        remaining -= len(chunk)
        digest.update(chunk)
    if archive.read(1) or digest.hexdigest() != expected:
        raise ValueError("publisher ZIP SHA-256 does not match the approved pin")
    return info.st_size


def _bounded_entries(archive, size: int) -> int:
    # Budget the central directory before ZipFile allocates ZipInfo records.
    archive.seek(max(0, size - _END.size - 65535))
    base = archive.tell()
    tail = archive.read(_END.size + 65535)
    end = tail.rfind(_END_SIGNATURE)
    if end < 0 or end + _END.size > len(tail):
        raise ValueError("missing bounded ZIP central directory")
    _, disk, archive_disk, count_disk, count, length, offset, comment = _END.unpack_from(tail, end)
    if (disk or archive_disk or count_disk != count or not 1 <= count <= _MAX_FILES
            or not 0 < length <= _MAX_DIRECTORY or offset + length != base + end
            or end + _END.size + comment != len(tail)):
        raise ValueError("unsupported or unbounded ZIP central directory")
    return count


def _validate_members(infos: list[zipfile.ZipInfo]) -> list[tuple[zipfile.ZipInfo, tuple[str, ...]]]:
    entries: list[tuple[zipfile.ZipInfo, tuple[str, ...]]] = []
    names: dict[tuple[str, ...], tuple[tuple[str, ...], bool]] = {}
    declared: set[tuple[str, ...]] = set()
    expanded = 0
    for info in infos:
        raw_name = info.orig_filename
        is_dir = info.is_dir()
        path = tuple((raw_name[:-1] if is_dir else raw_name).split("/"))
        if (not 1 <= len(path) <= 12
                or len(raw_name.encode("utf-8")) > 512
                or any(p in ("", ".", "..") or p.endswith((".", " "))
                       or any(ord(c) < 32 or ord(c) == 127 or c in '\\<>:"|?*' for c in p)
                       or p.split(".", 1)[0].upper() in _RESERVED for p in path)):
            raise ValueError("unsupported ZIP member name")

        mode = stat.S_IFMT(info.external_attr >> 16) if info.create_system == 3 else 0
        if (mode not in (0, stat.S_IFDIR if is_dir else stat.S_IFREG)
                or info.flag_bits & 1
                or info.compress_type not in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED)):
            raise ValueError("ZIP member is not a supported regular file or directory")
        if not 0 <= info.file_size <= _MAX_MEMBER or (is_dir and info.file_size != 0):
            raise ValueError("ZIP member exceeds the individual size limit")
        expanded += info.file_size
        if (expanded > _MAX_EXPANDED or info.file_size > max(info.compress_size, 1024) * 256):
            raise ValueError("ZIP exceeds the expansion budget")

        key = tuple(unicodedata.normalize("NFC", p).casefold() for p in path)
        if key in declared:
            raise ValueError("duplicate ZIP member")
        declared.add(key)
        for length in range(1, len(path) + 1):
            parent_key = key[:length]
            present = (path[:length], length != len(path) or is_dir)
            first = names.setdefault(parent_key, present)
            if first != present:
                raise ValueError("colliding ZIP file/directory names")
        entries.append((info, path))
    return entries


def stage_archive(source: Path, destination: Path, digest: str) -> Path:
    """Verify before unpacking; only unpack into a new, caller-owned directory."""
    with source.open("rb") as archive:
        size = _size_and_identity(archive, digest)
        expected_count = _bounded_entries(archive, size)
        with zipfile.ZipFile(archive) as bundle:
            if len(bundle.infolist()) != expected_count:
                raise ValueError("ZIP entry count does not match the central directory")
            entries = _validate_members(bundle.infolist())
            roots: dict[tuple[str, ...], set[str]] = {}
            for member, path in entries:
                if not member.is_dir() and path[-1].casefold() in _NEEDED:
                    roots.setdefault(path[:-1], set()).add(path[-1].casefold())
            matches = [path for path, seen in roots.items() if seen == _NEEDED]
            if len(matches) != 1:
                raise ValueError("ZIP must contain one unambiguous Siglus game root")
            destination.mkdir(mode=0o700)
            try:
                for member, path in entries:
                    target = destination.joinpath(*path)
                    if member.is_dir():
                        target.mkdir(mode=0o700, parents=True, exist_ok=True)
                        continue
                    target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
                    with bundle.open(member) as reader, target.open("xb") as writer:
                        remaining = member.file_size
                        while remaining:
                            chunk = reader.read(min(remaining, _CHUNK))
                            if not chunk:
                                raise ValueError("ZIP member ended before its declared length")
                            writer.write(chunk)
                            remaining -= len(chunk)
                        if reader.read(1):
                            raise ValueError("ZIP member exceeded its declared length")
            except BaseException:
                shutil.rmtree(destination)
                raise
    return destination.joinpath(*matches[0])


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, required=True)
    parser.add_argument("--sha256", required=True)
    parser.add_argument("--godot", type=Path, required=True)
    parser.add_argument("--oracle", type=Path, required=True)
    args = parser.parse_args()
    repo = Path(__file__).resolve().parents[2]
    temporary_parent = Path(tempfile.gettempdir()).resolve()
    if temporary_parent.is_relative_to(repo):
        parser.error("temporary directory must be outside the checkout")
    godot = args.godot.resolve(strict=True)
    oracle = args.oracle.resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="urgal-siglus-publisher-", dir=temporary_parent) as temp:
        private = Path(temp)
        game = stage_archive(args.archive, private / "game", args.sha256)
        reference, candidate = private / "reference", private / "candidate"
        env = os.environ.copy()
        for key, leaf in (("XDG_CACHE_HOME", "cache"), ("XDG_CONFIG_HOME", "config"),
                          ("XDG_DATA_HOME", "data")):
            env[key] = str(private / leaf)
        xvfb = ["xvfb-run", "-a", "-s", "-screen 0 1280x720x24"]
        subprocess.run([str(oracle), "--game-dir", str(game), "--out", str(reference),
                        "--frames", "6", "--dt-ms", "16"],
                       cwd=repo, env=env, check=True, timeout=120)
        subprocess.run([*xvfb, str(godot), "--rendering-driver", "vulkan", "--audio-driver",
                        "Dummy", "--path", str(repo), "--script",
                        "res://tools/runtime_compare/run_godot_siglus_renderer.gd",
                        "--", "--backend", "rd_vulkan", str(reference), str(candidate)],
                       cwd=repo, env=env, check=True, timeout=180)
        subprocess.run([sys.executable, "-B", str(Path(__file__).with_name(
                            "verify_siglus_lockstep_e2e.py")), str(reference), str(candidate)],
                       cwd=repo, env=env, check=True, timeout=60)
    print("SIGLUS_PUBLISHER_REPLAY=PASS SCOPE=RENDERER_ONLY")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, zipfile.BadZipFile, subprocess.SubprocessError) as error:
        print(f"SIGLUS_PUBLISHER_REPLAY=FAILED: {error}", file=sys.stderr)
        sys.exit(1)
