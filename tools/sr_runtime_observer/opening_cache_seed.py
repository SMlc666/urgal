"""Owner-only opening ZIP seed; only authenticated ciphertext is persisted."""
import contextlib
import hashlib
import hmac
from http.client import HTTPException
import io
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
from urllib.parse import urlsplit
from urllib.request import HTTPRedirectHandler, ProxyHandler, Request, build_opener

from hosted_opening import MAX_ZIP, ROOT, env_for, fetch, pins
from opening_evidence import KEY_NAME
from opening_zip_cache import CACHE_NAME, CIPHERTEXT_OVERHEAD, DIGEST, OriginalCache, cache_key, output


BASE = "https://github.com/SMlc666/urgal/releases/download/urgal-opening-cache-seed-20261215/"
URLS = tuple(BASE + f"original-seed.gpg.part-{n:02d}" for n in (1, 2))
STORAGE = frozenset({"release-assets.githubusercontent.com", "objects.githubusercontent.com"})
STORAGE_PATH = re.compile(r"/github-production-release-asset(?:-[a-f0-9]+)?/[0-9]+/[A-Za-z0-9-]+\Z")
PART_CAP = 2 * 1024**3 - 1
COMBINED_CAP = MAX_ZIP + CIPHERTEXT_OVERHEAD
CHUNK = 1024 * 1024
PART_BUDGET = 270


class Rejected(ValueError):
    pass


def storage_url(url):
    parts = urlsplit(url)
    return (parts.scheme == "https" and parts.netloc in STORAGE and not parts.fragment
            and STORAGE_PATH.fullmatch(parts.path) is not None)


class ReleaseRedirect(HTTPRedirectHandler):
    """Permit one hop from a fixed public file to official Release storage."""
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        if code not in (301, 302, 303, 307, 308) or req.full_url not in URLS or not storage_url(newurl):
            raise Rejected("release redirect")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def fetch_part(opener, url, expected, target, total, *, now=time.monotonic):
    if url not in URLS or not DIGEST.fullmatch(expected):
        raise Rejected("part source")
    deadline = now() + PART_BUDGET
    count = 0
    digest = hashlib.sha256()
    req = Request(url, headers={"Accept-Encoding": "identity", "User-Agent": "Urgal-Opening-Cache-Seed/1"})
    with opener.open(req, timeout=25) as response:
        final = response.geturl()
        if (response.getcode() != 200 or (final != url and not storage_url(final))
                or response.headers.get("Content-Encoding", "identity") != "identity"):
            raise Rejected("part response")
        lengths = response.headers.get_all("Content-Length", [])
        declared = None
        if lengths:
            if len(lengths) != 1 or not re.fullmatch(r"[1-9][0-9]{0,9}", lengths[0]):
                raise Rejected("part length")
            declared = int(lengths[0])
            if declared > PART_CAP or total + declared > COMBINED_CAP:
                raise Rejected("part length")
        while True:
            if now() >= deadline:
                raise Rejected("part timeout")
            # Ask for at most one byte beyond the allowed length, without
            # writing that overflow into the held ciphertext file.
            remaining = min(PART_CAP - count, COMBINED_CAP - total - count)
            block = response.read(min(CHUNK, remaining + 1))
            if now() >= deadline:
                raise Rejected("part timeout")
            if not block:
                break
            count += len(block)
            if count > PART_CAP or total + count > COMBINED_CAP or (declared and count > declared):
                raise Rejected("part bounds")
            digest.update(block)
            target.write(block)
    if not count or (declared is not None and count != declared) or digest.hexdigest() != expected:
        raise Rejected("part pin")
    return count


def authenticated(temp, check_dir, digest, key):
    """Existing format + pin check; discard ZIP before a save is eligible."""
    clear = check_dir / "checked.zip"
    with contextlib.redirect_stdout(io.StringIO()):
        ok = OriginalCache(temp, digest, key, "restore", MAX_ZIP).restore(clear)
    if not ok:
        return False
    clear.unlink()
    return True


def seed(temp, digest, key, part_digests, state, *, opener=None):
    if not cache_key(digest, key) or len(part_digests) != len(URLS) or not all(
            DIGEST.fullmatch(p) for p in part_digests) or len(set(part_digests)) != len(URLS):
        return "INPUT_REJECTED"
    if state not in ("hit", "miss"):
        return "CACHE_BLOCKED"
    destination = temp / CACHE_NAME
    if state == "miss" and os.path.lexists(destination):
        return "CACHE_BLOCKED"
    try:
        with tempfile.TemporaryDirectory(prefix="urgal-cache-seed-", dir=temp) as folder:
            private = Path(folder)
            if state == "hit":
                return "EXACT_HIT" if authenticated(temp, private, digest, key) else "EXACT_HIT_REJECTED"
            ciphertext = private / CACHE_NAME
            try:
                source = opener if opener is not None else build_opener(ProxyHandler({}), ReleaseRedirect())
                with os.fdopen(os.open(ciphertext, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as out:
                    length = 0
                    for url, pin in zip(URLS, part_digests):
                        length += fetch_part(source, url, pin, out, length)
            except (OSError, ValueError, HTTPException):
                return "PARTS_REJECTED"
            if not authenticated(private, private, digest, key):
                return "CIPHERTEXT_REJECTED"
            os.link(ciphertext, destination, follow_symlinks=False)
    except (OSError, ValueError, subprocess.SubprocessError):
        return "SEED_IO_REJECTED"
    return "SEED_VERIFIED"


def check_third(key, locator, locator_pin):
    if (not cache_key(pins()["original_zip_sha256"], key)
            or not re.fullmatch(r"[A-Za-z0-9_-]{20,100}", locator)
            or not DIGEST.fullmatch(locator_pin)
            or not hmac.compare_digest(hashlib.sha256(locator.encode("ascii")).hexdigest(), locator_pin)):
        raise Rejected("third seed pin")


def native_cache_library():
    sys.path.insert(0, str(ROOT / "tools" / "runtime_compare"))
    try:
        import native_hy_cache
        return native_hy_cache
    finally:
        sys.path.pop(0)


def recover_third(temp, key, locator, locator_pin, native, target, *, fetcher=fetch):
    """Fetch the configured source to private scratch; only seal the pinned ZIP."""
    check_third(key, locator, locator_pin)
    if (pins()["original_zip_sha256"] != native.ZIP_SHA256
            or target.parent.is_symlink() or target.exists() or target.is_symlink()):
        raise Rejected("third seed pin")
    with tempfile.TemporaryDirectory(prefix="urgal-third-source-", dir=temp) as private:
        directory = Path(private)
        archive = directory / "source.zip"
        # Keep the venv entry path so its pinned gdown is available to fetch.
        fetcher(locator, archive, env_for(directory), str(temp / "gdown" / "bin" / "python"))
        native.seal(archive, target, key, size=native.ZIP_SIZE, digest=native.ZIP_SHA256)


def recover_request(key, part_digests, *, check_only):
    if any(part_digests) or os.environ.get("SR_SEED_CACHE_STATE") != "miss":
        raise Rejected("mixed or non-missing seed")
    locator = os.environ.pop("SR_OPENING_THIRD_DRIVE_FILE_ID", "")
    locator_pin = os.environ.pop("SR_OPENING_THIRD_DRIVE_ID_SHA256", "")
    check_third(key, locator, locator_pin)
    if check_only:
        return 0
    os.umask(0o077)
    temp = Path(os.environ["RUNNER_TEMP"]).resolve(strict=True)
    if not temp.is_dir() or temp.is_relative_to(ROOT):
        raise Rejected("seed temp")
    recover_third(temp, key, locator, locator_pin, native_cache_library(),
                  ROOT / ".urgal-native-hy-cache" / "opening-original.zip.gpg")
    output("cache_sealed", "true")
    print("OPENING_CACHE_SEED=THIRD_VERIFIED_PORTABLE", flush=True)
    return 0


def main():
    try:
        key = os.environ.pop(KEY_NAME, "")
        digest = pins()["original_zip_sha256"]
        part_digests = tuple(os.environ.get(f"SR_SEED_PART_{n}_SHA256", "") for n in (1, 2))
        if sys.argv[1:] in (["check-third"], ["recover-third"]):
            return recover_request(key, part_digests, check_only=sys.argv[1] == "check-third")
        tag = cache_key(digest, key)
        if (not tag or not all(DIGEST.fullmatch(p) for p in part_digests)
                or len(set(part_digests)) != len(URLS)):
            raise Rejected("seed input")
        if sys.argv[1:] == ["select"]:
            output("key", tag)
            return 0
        if sys.argv[1:] != ["import"]:
            raise Rejected("seed mode")
        os.umask(0o077)
        temp = Path(os.environ["RUNNER_TEMP"]).resolve(strict=True)
        if not temp.is_dir() or temp.is_relative_to(ROOT):
            raise Rejected("seed temp")
        decision = seed(temp, digest, key, part_digests, os.environ.get("SR_SEED_CACHE_STATE", ""))
        if decision == "SEED_VERIFIED":
            output("cache_sealed", "true")
        print("OPENING_CACHE_SEED=" + decision, flush=True)
        return 0 if decision in {"EXACT_HIT", "SEED_VERIFIED"} else 2
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError):
        print("OPENING_CACHE_SEED=INPUT_OR_IO_REJECTED", flush=True)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
