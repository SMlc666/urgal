"""Admit cached package bytes only against a freshly authenticated APT plan.

The caller runs signed Ubuntu apt-get update and print-uris in an empty archive
directory first. Never use a plan from the cache or install a cached filename.
"""
import argparse
import hashlib
import os
from pathlib import Path
import re
import secrets
import stat
import sys
from typing import NamedTuple

# One bounded fixture dependency transaction; not a general package manager.
_MAX_PLAN = 1024 * 1024
_MAX_PACKAGES = 512
_MAX_BLOB = 512 * 1024 * 1024
_MAX_TOTAL = 1024 * 1024 * 1024
_BLOCK = 1024 * 1024
_ROW = re.compile(
    r"'(?:https?://|file:/)[^'\s]+' ([A-Za-z0-9][A-Za-z0-9.+_~%:-]{0,220}\.deb)"
    r" ([1-9][0-9]{0,9}) SHA256:([0-9a-f]{64})"
)
_READ = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
_DIR = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW


class Package(NamedTuple):
    name: str
    size: int
    digest: str


def parse_plan(data: bytes) -> tuple[Package, ...]:
    if len(data) > _MAX_PLAN:
        raise ValueError("plan too large")
    rows = []
    names, digests = set(), set()
    total = 0
    for line in data.decode("utf-8", errors="strict").splitlines():
        # APT emits its human-readable dependency summary before the quoted
        # URI records. Nothing else may name an archive or a hash.
        if not line.startswith("'"):
            if re.search(r"\.deb(?:\s|$)|(?:[Ss][Hh][Aa][0-9]+|MD5[Ss]um):|(?:https?|file):/", line):
                raise ValueError("unrecognized plan record")
            continue
        match = _ROW.fullmatch(line)
        if match is None:
            raise ValueError("not an exact SHA256 package record")
        name, raw_size, digest = match.groups()
        size = int(raw_size)
        total += size
        if (name in names or digest in digests or size > _MAX_BLOB
                or total > _MAX_TOTAL or len(rows) >= _MAX_PACKAGES):
            raise ValueError("duplicate or excessive package record")
        rows.append(Package(name, size, digest))
        names.add(name)
        digests.add(digest)
    if not rows:
        raise ValueError("no authenticated package records")
    return tuple(rows)


def _copy_checked(src_dir: int, src_name: str, dst_dir: int,
                  dst_name: str, package: Package) -> bool:
    """Hash exactly the bytes copied; rename into the destination only on success."""
    tmp = ".partial-" + secrets.token_hex(12)
    created = False
    try:
        with os.fdopen(os.open(src_name, _READ, dir_fd=src_dir), "rb") as src:
            info = os.fstat(src.fileno())
            if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or info.st_size != package.size:
                return False
            digest = hashlib.sha256()
            remaining = package.size
            with os.fdopen(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
                                   0o600, dir_fd=dst_dir), "wb") as dst:
                created = True
                while remaining:
                    chunk = src.read(min(remaining, _BLOCK))
                    if not chunk:
                        return False
                    digest.update(chunk)
                    dst.write(chunk)
                    remaining -= len(chunk)
                if src.read(1) or digest.hexdigest() != package.digest:
                    return False
                os.fchmod(dst.fileno(), 0o644)
            os.rename(tmp, dst_name, src_dir_fd=dst_dir, dst_dir_fd=dst_dir)
            created = False
            return True
    except OSError:
        return False
    finally:
        if created:
            os.unlink(tmp, dir_fd=dst_dir)


def transfer(rows: tuple[Package, ...], archives: Path, cache: Path, *, restore: bool) -> tuple[int, int]:
    source, dest = (cache, archives) if restore else (archives, cache)
    count = size = 0
    try:
        src_dir = os.open(source, _DIR)
    except OSError:
        return count, size
    try:
        dst_dir = os.open(dest, _DIR)
        try:
            for package in rows:
                blob = package.digest + ".deb"
                src_name, dst_name = (blob, package.name) if restore else (package.name, blob)
                if _copy_checked(src_dir, src_name, dst_dir, dst_name, package):
                    count += 1
                    size += package.size
        finally:
            os.close(dst_dir)
    finally:
        os.close(src_dir)
    return count, size


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=["restore", "export"])
    parser.add_argument("plan", type=Path)
    parser.add_argument("archives", type=Path)
    parser.add_argument("cache", type=Path)
    args = parser.parse_args()
    try:
        with os.fdopen(os.open(args.plan, _READ), "rb") as source:
            if not stat.S_ISREG(os.fstat(source.fileno()).st_mode):
                raise ValueError("not a regular plan")
            rows = parse_plan(source.read(_MAX_PLAN + 1))
        count, size = transfer(rows, args.archives, args.cache, restore=args.mode == "restore")
    except (OSError, ValueError):
        print("APT package cache unavailable; use signed package acquisition.", file=sys.stderr)
        return 2
    # Missing, stale, malformed, and unverified blobs are ordinary cache misses.
    print(f"APT package cache {args.mode}: verified {count}/{len(rows)} packages ({size} bytes).")
    return 0 if args.mode == "restore" or count == len(rows) else 2


if __name__ == "__main__":
    raise SystemExit(main())
