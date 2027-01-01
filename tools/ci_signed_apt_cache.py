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
# APT print-uris preserves the configured mirrorlist transport URI. It
# is never used by this helper as a source, path, or package identity.
_URI = r"(?:https?://|file:/|mirror\+file:/)[^'\s]+"
_NAME = r"[A-Za-z0-9][A-Za-z0-9.+_~%:-]{0,220}\.deb"
_SIZE = r"[1-9][0-9]{0,9}"
_ROW = re.compile(rf"'{_URI}' ({_NAME}) ({_SIZE}) SHA256:([0-9a-f]{{64}})")
_READ = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
_DIR = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW


class Package(NamedTuple):
    name: str
    size: int
    digest: str


class _PlanRefusal(ValueError):
    """Only fixed diagnostic classifications may be logged."""


def _record_refusal(line: str, number: int, accepted: int) -> _PlanRefusal:
    # Never print the URI, filename, hashes, or any arbitrary record text.
    uri, quote, tail = line[1:].partition("'")
    scheme = next((label for prefix, label in (
        ("mirror+file:/", "mirror+file"), ("file:/", "file"),
        ("https://", "https"), ("http://", "http"),
    ) if uri.startswith(prefix)), "other")
    fields = tail.split()
    prefix = fields[2].partition(":")[0] if len(fields) >= 3 else "missing"
    hash_type = prefix if prefix in {"missing", "SHA256", "SHA512", "SHA1", "MD5Sum", "MD5sum"} else "other"
    if not quote:
        reason = "quote"
    elif not re.fullmatch(_URI, uri):
        reason = "uri"
    elif len(fields) != 3 or tail != " " + " ".join(fields):
        reason = "shape"
    elif not re.fullmatch(_NAME, fields[0]):
        reason = "filename"
    elif not re.fullmatch(_SIZE, fields[1]):
        reason = "size"
    else:
        reason = "sha256"
    return _PlanRefusal(f"reason={reason} line={number} accepted={accepted} scheme={scheme} hash={hash_type}")


def parse_plan(data: bytes) -> tuple[Package, ...]:
    if len(data) > _MAX_PLAN:
        raise _PlanRefusal("reason=plan_budget")
    rows = []
    names, digests = set(), set()
    total = 0
    try:
        lines = data.decode("utf-8", errors="strict").splitlines()
    except UnicodeDecodeError:
        raise _PlanRefusal("reason=plan_encoding") from None
    for number, line in enumerate(lines, 1):
        # APT emits its human-readable dependency summary before the quoted
        # URI records. Nothing else may name an archive or a hash.
        if not line.startswith("'"):
            if re.search(r"\.deb(?:\s|$)|(?:[Ss][Hh][Aa][0-9]+|MD5[Ss]um):|(?:https?|file):/", line):
                raise _PlanRefusal(f"reason=unquoted_record line={number} accepted={len(rows)}")
            continue
        match = _ROW.fullmatch(line)
        if match is None:
            raise _record_refusal(line, number, len(rows))
        name, raw_size, digest = match.groups()
        size = int(raw_size)
        total += size
        if (name in names or digest in digests or size > _MAX_BLOB
                or total > _MAX_TOTAL or len(rows) >= _MAX_PACKAGES):
            raise _PlanRefusal(f"reason=duplicate_or_budget line={number} accepted={len(rows)}")
        rows.append(Package(name, size, digest))
        names.add(name)
        digests.add(digest)
    if not rows:
        raise _PlanRefusal("reason=empty_plan accepted=0")
    return tuple(rows)


def plan_fingerprint(rows: tuple[Package, ...]) -> str:
    """Stable transport key only; every cached byte still needs fresh revalidation."""
    digest = hashlib.sha256()
    for package in sorted(rows):
        digest.update(f"{package.name}\0{package.size}\0{package.digest}\n".encode("ascii"))
    return digest.hexdigest()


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


def transfer(rows: tuple[Package, ...], archives: Path, cache: Path, *,
             restore: bool, report: bool = False) -> tuple[int, int]:
    source, dest = (cache, archives) if restore else (archives, cache)
    count = size = 0
    try:
        src_dir = os.open(source, _DIR)
    except FileNotFoundError:
        if report:
            print("APT package cache input directory absent; treat as a miss.")
        return count, size
    except OSError:
        if report:
            print("APT package cache input directory unavailable; treat as a miss.")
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
    parser.add_argument("mode", choices=["restore", "export", "fingerprint"])
    parser.add_argument("plan", type=Path)
    parser.add_argument("archives", type=Path, nargs="?")
    parser.add_argument("cache", type=Path, nargs="?")
    args = parser.parse_args()
    if args.mode == "fingerprint":
        if args.archives is not None or args.cache is not None:
            parser.error("fingerprint accepts only a fresh plan")
    elif args.archives is None or args.cache is None:
        parser.error("restore/export require archive and cache directories")
    try:
        with os.fdopen(os.open(args.plan, _READ), "rb") as source:
            if not stat.S_ISREG(os.fstat(source.fileno()).st_mode):
                raise _PlanRefusal("reason=plan_not_regular")
            rows = parse_plan(source.read(_MAX_PLAN + 1))
    except _PlanRefusal as refusal:
        print("APT package cache unavailable; use signed package acquisition.", refusal, file=sys.stderr)
        return 2
    except OSError:
        print("APT package cache unavailable; use signed package acquisition. reason=plan_io", file=sys.stderr)
        return 2
    if args.mode == "fingerprint":
        print(plan_fingerprint(rows))
        return 0
    print(f"APT SHA256 package plan qualified: {len(rows)} packages.")
    try:
        count, size = transfer(rows, args.archives, args.cache,
                               restore=args.mode == "restore", report=True)
    except OSError:
        print("APT package cache unavailable; use signed package acquisition. reason=transfer_io", file=sys.stderr)
        return 2
    # Missing, stale, malformed, and unverified blobs are ordinary cache misses.
    print(f"APT package cache {args.mode}: verified {count}/{len(rows)} packages ({size} bytes).")
    return 0 if args.mode == "restore" or count == len(rows) else 2


if __name__ == "__main__":
    raise SystemExit(main())
