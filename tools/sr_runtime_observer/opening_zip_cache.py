"""Authenticated original ZIP cache for the owner/main GitHub workflow."""
import contextlib
import hashlib
import os
from pathlib import Path
import re
import selectors
import stat
import subprocess
import tempfile
import time

from opening_evidence import KEY_NAME

CACHE_NAME = "opening-original.zip.gpg"
CACHE_KEY_PREFIX = "urgal-opening-original-gpg-mdc-v1-sha256-"
MODE_NAME = "SR_OPENING_ORIGINAL_CACHE_MODE"
GPG = "/usr/bin/gpg"
MAX_STATUS = 65536
GPG_TIMEOUT = 180
# OpenPGP partial-length framing scales with archive length. The pinned
# 2,460,626,478-byte ZIP has ~1.04 MiB overhead on GnuPG 2.4.7; allow at
# most 8 MiB above the existing plaintext cap across supported archives.
CIPHERTEXT_OVERHEAD = 8 * 1024 * 1024
KEY = re.compile(r"[A-Za-z0-9_-]{16}\Z")
DIGEST = re.compile(r"[0-9a-f]{64}\Z")


def cache_key(digest, key):
    return CACHE_KEY_PREFIX + digest if KEY.fullmatch(key) and DIGEST.fullmatch(digest) else None


def output(name, value):
    """Workflow outputs receive only flags or the public pin-derived key."""
    if (name == "key" and re.fullmatch(CACHE_KEY_PREFIX + r"[0-9a-f]{64}", value)
            or name == "cache_sealed" and value == "true"):
        with open(os.environ["GITHUB_OUTPUT"], "a", encoding="ascii") as stream:
            stream.write(f"{name}={value}\n")
        return
    raise ValueError("invalid cache output")


@contextlib.contextmanager
def held_file(path, limit, *, restored=False):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as stream:
        info = os.fstat(stream.fileno())
        if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid()
                or info.st_nlink != 1 or not 0 < info.st_size <= limit
                or (restored and stat.S_IMODE(info.st_mode) & 0o077)):
            raise ValueError("invalid cache input")
        yield stream, info


def matches_pin(stream, expected):
    stream.seek(0)
    if stream.read(4) != b"PK\x03\x04":
        return False
    stream.seek(0)
    result = hashlib.file_digest(stream, "sha256").hexdigest() == expected
    stream.seek(0)
    return result


def _status(proc, timeout):
    """Do not allow a hostile cache blob to yield unlimited GPG status bytes."""
    chunks = bytearray()
    deadline = time.monotonic() + timeout
    with selectors.DefaultSelector() as selector:
        selector.register(proc.stdout, selectors.EVENT_READ)
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0 or not selector.select(remaining):
                raise TimeoutError("cache crypto timeout")
            block = os.read(proc.stdout.fileno(), 4096)
            if not block:
                break
            chunks.extend(block)
            if len(chunks) > MAX_STATUS:
                raise ValueError("cache crypto status size")
    remaining = deadline - time.monotonic()
    if remaining <= 0 or proc.wait(timeout=remaining) != 0:
        raise ValueError("cache crypto failed")
    return bytes(chunks).splitlines()


def _crypt(home, source, target, key, limit, *, encrypt=False):
    secret_read, secret_write = os.pipe()
    try:
        try:
            os.write(secret_write, (key + "\n").encode("ascii"))
        finally:
            os.close(secret_write)
        command = [
            GPG, "--no-options", "--homedir", str(home), "--batch", "--yes", "--no-tty",
            "--pinentry-mode", "loopback", "--no-symkey-cache",
            "--passphrase-fd", str(secret_read), "--status-fd", "1",
            "--output", f"/proc/self/fd/{target.fileno()}",
        ]
        if encrypt:
            command.extend(("--rfc4880", "--force-mdc", "--symmetric", "--cipher-algo", "AES256",
                            "--s2k-mode", "3", "--s2k-digest-algo", "SHA512",
                            "--s2k-count", "65011712", "--compress-algo", "none"))
        else:
            command.extend(("--max-output", str(limit), "--decrypt"))
        with subprocess.Popen(command, stdin=source, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                              env={"PATH": "/usr/bin:/bin", "HOME": str(home), "LC_ALL": "C"},
                              pass_fds=(secret_read, target.fileno())) as proc:
            try:
                status = _status(proc, GPG_TIMEOUT)
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait()
        if encrypt:
            expected = {b"[GNUPG:] BEGIN_ENCRYPTION 2 9", b"[GNUPG:] END_ENCRYPTION"}
            count_tag = b"[GNUPG:] BEGIN_ENCRYPTION"
        else:
            expected = {b"[GNUPG:] DECRYPTION_INFO 2 9 0", b"[GNUPG:] GOODMDC",
                        b"[GNUPG:] DECRYPTION_OKAY"}
            count_tag = b"[GNUPG:] DECRYPTION_INFO"
        if (not expected.issubset(status) or sum(line.startswith(count_tag) for line in status) != 1
                or any(sum(line == tag for line in status) != 1 for tag in expected)):
            raise ValueError("unauthenticated cache crypto")
    finally:
        os.close(secret_read)


class OriginalCache:
    def __init__(self, temp, digest, key, mode, limit):
        self.path = temp / CACHE_NAME
        self.digest, self.key, self.limit = digest, key, limit
        self.mode = mode if cache_key(digest, key) and mode in {"restore", "populate"} else "disabled"

    def restore(self, destination):
        if self.mode != "restore":
            return False
        try:
            with held_file(self.path, self.limit + CIPHERTEXT_OVERHEAD, restored=True) as (source, info):
                with tempfile.TemporaryDirectory(prefix="zip-restore-", dir=destination.parent) as folder:
                    root = Path(folder)
                    candidate = root / "input.zip"
                    with open(candidate, "x+b", opener=_private_opener) as target:
                        _crypt(root, source, target, self.key, self.limit)
                        size = os.fstat(target.fileno()).st_size
                        if not 0 < size <= self.limit or not matches_pin(target, self.digest):
                            raise ValueError("invalid cached ZIP")
                    # The private plaintext never reaches the cache path. Link
                    # within this owned runner temp only after auth + exact pin.
                    os.link(candidate, destination, follow_symlinks=False)
        except (OSError, ValueError, subprocess.SubprocessError):
            print("OPENING_ORIGINAL_CACHE=REJECTED", flush=True)
            return False
        print("OPENING_ORIGINAL_CACHE=HIT", flush=True)
        return True

    def seal(self, archive):
        if self.mode != "populate":
            return False
        try:
            with held_file(archive, self.limit) as (source, before):
                if not matches_pin(source, self.digest):
                    return False
                with tempfile.TemporaryDirectory(prefix="zip-seal-", dir=archive.parent) as folder:
                    root = Path(folder)
                    ciphertext = root / "sealed.gpg"
                    with open(ciphertext, "x+b", opener=_private_opener) as target:
                        _crypt(root, source, target, self.key, self.limit, encrypt=True)
                        size = os.fstat(target.fileno()).st_size
                        after = os.fstat(source.fileno())
                        if ((after.st_size, after.st_ctime_ns, after.st_mtime_ns) !=
                                (before.st_size, before.st_ctime_ns, before.st_mtime_ns)
                                or not before.st_size < size <= before.st_size + CIPHERTEXT_OVERHEAD):
                            raise ValueError("invalid ciphertext")
                    # Never overwrite a restored hit or a suspicious node.
                    os.link(ciphertext, self.path, follow_symlinks=False)
        except (OSError, ValueError, subprocess.SubprocessError):
            print("OPENING_ORIGINAL_CACHE=SEAL_FAILED", flush=True)
            return False
        print("OPENING_ORIGINAL_CACHE=SEALED", flush=True)
        return True


def _private_opener(path, flags):
    return os.open(path, flags | os.O_NOFOLLOW, mode=0o600)


def main():
    from hosted_opening import pins

    passphrase = os.environ.pop(KEY_NAME, "")
    key = cache_key(pins()["original_zip_sha256"], passphrase)
    if key:
        output("key", key)


if __name__ == "__main__":
    main()
