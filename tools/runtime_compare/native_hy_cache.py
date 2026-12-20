"""Authenticate the Hy archive reused from an owner-triggered encrypted Actions cache."""
import hashlib
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import tempfile

from stage_hy_original import ZIP_SIZE, ZIP_SHA256

KEY_ENV = "SR_OPENING_EVIDENCE_PASSPHRASE"
LEGACY_KEY = "urgal-opening-original-gpg-mdc-v1-sha256-" + ZIP_SHA256
PORTABLE_KEY = "urgal-native-hy-portable-gpg-mdc-v1-sha256-" + ZIP_SHA256
GPG = Path("C:/Program Files/Git/usr/bin/gpg.exe" if os.name == "nt" else "/usr/bin/gpg")
OVERHEAD = 8 * 1024 * 1024  # Legacy OpenPGP partial framing bound.
CANARY_KEY = "asset-free-test1"  # Public, synthetic plaintext only.
CANARY_DATA = b"PK\x03\x04urgal-native-cache-canary-v1\n"


class CacheRefused(ValueError):
    pass


def _regular(path):
    s = path.lstat()
    return (
        stat.S_ISREG(s.st_mode) and s.st_nlink == 1
        and not (getattr(s, "st_file_attributes", 0) & 0x400)
    )


def _command():
    if not GPG.is_file():
        raise CacheRefused("PROVIDER_UNAVAILABLE")
    return [
        # Git for Windows GPG can misinterpret a drive-letter --homedir.
        # Run in the already-created disposable home and use a relative dot.
        str(GPG), "--no-options", "--no-keyring", "--homedir", ".", "--batch", "--yes",
        "--no-tty", "--pinentry-mode", "loopback", "--no-symkey-cache",
        "--passphrase-fd", "0",
    ]


def _key_bytes(key):
    if not re.fullmatch(r"[A-Za-z0-9_-]{16}", key):
        raise CacheRefused("SECRET_UNAVAILABLE")
    return (key + "\n").encode("ascii")


def _canary_failure(code, status, diagnostic):
    # Fixed labels only; no raw subprocess paths, messages, or data.
    states = {
        "option": (b"invalid option", b"unknown option"),
        "agent": (b"agent",),
        "pinentry": (b"pinentry",),
        "permissions": (b"permission denied", b"access is denied"),
        "open": (b"can't open", b"no such file", b"cannot open"),
        "key": (b"bad session key", b"bad passphrase"),
        "limit": (b"limit", b"larger than"),
    }
    kind = next((k for k, values in states.items() if any(x in diagnostic.lower() for x in values)), "other")
    tags = tuple(
        tag for tag in (
            b"NEED_PASSPHRASE_SYM", b"DECRYPTION_INFO", b"GOODMDC", b"DECRYPTION_OKAY",
            b"DECRYPTION_FAILED", b"NODATA", b"ERROR", b"FAILURE",
        ) if any(line.split()[1:2] == [tag] for line in status)
    )
    info = next((x.removeprefix(b"[GNUPG:] DECRYPTION_INFO ") for x in status
                 if re.fullmatch(rb"\[GNUPG:\] DECRYPTION_INFO [0-9 ]{1,12}", x)), b"unknown")
    error_sites = [line.decode("ascii") for line in status
                   if re.fullmatch(rb"\[GNUPG:\] (ERROR|FAILURE) [a-zA-Z0-9_.-]{1,80} [0-9]{1,12}", line)]
    print(f"HY_CACHE_CANARY_CRYPTO=exit:{code} class:{kind} "
          f"status:{b','.join(tags).decode('ascii')} info:{info.decode('ascii')}")
    for item in error_sites:
        print("HY_CACHE_CANARY_CODE=" + item)
    # In the synthetic canary only, keep the error words and replace
    # quoted arguments with a placeholder. The content/key are generated.
    for line in diagnostic.splitlines():
        if line.startswith(b"gpg: ") and not line.startswith(b"[GNUPG:]"):
            clean = re.sub(rb"""["'`][^"'`]*["'`]""", b"<argument>", line)
            if b"\\" not in clean and b"/" not in clean:
                print("HY_CACHE_CANARY_PROVIDER=" + clean[:200].decode("ascii", "replace"))


def decrypt(source, target, key, *, size=ZIP_SIZE, digest=ZIP_SHA256, canary_diagnostic=False):
    pass_input = _key_bytes(key)
    if not source.exists() or not _regular(source) or not size < source.stat().st_size <= size + OVERHEAD:
        raise CacheRefused("CIPHERTEXT_UNVERIFIED")
    if target.exists() or target.is_symlink():
        raise CacheRefused("PATH_UNVERIFIED")
    # GPG may emit bytes before the MDC check. Keep output in a private
    # disposable directory until both authentication and the exact pin pass.
    with tempfile.TemporaryDirectory(prefix="hy-gpg-", dir=target.parent) as tmp:
        home = Path(tmp)
        candidate = home / "content.zip"
        # Python opens the private binary output file; GPG only needs
        # symmetric decryption and does not open a public keyring.
        with candidate.open("xb") as output, (home / "status").open("w+b") as status:
            done = subprocess.run(
                _command() + [
                    "--status-fd", "2", "--max-output", str(size),
                    "--output", "-", "--decrypt", source.absolute().as_posix(),
                ],
                input=pass_input, stdout=output, stderr=status, cwd=home, timeout=240, check=False,
            )
            oversized = os.fstat(status.fileno()).st_size > 65536
            status.seek(0)
            detail = status.read(65536)
            lines = [line for line in detail.splitlines() if line.startswith(b"[GNUPG:] ")]
        required = (b"[GNUPG:] DECRYPTION_INFO 2 9 0", b"[GNUPG:] GOODMDC", b"[GNUPG:] DECRYPTION_OKAY")
        if (done.returncode != 0 or oversized or any(lines.count(witness) != 1 for witness in required)
                or sum(line.startswith(b"[GNUPG:] DECRYPTION_INFO ") for line in lines) != 1):
            if canary_diagnostic:
                _canary_failure(done.returncode, lines, detail)
            raise CacheRefused("DECRYPT_UNVERIFIED")
        if not candidate.exists() or not _regular(candidate) or candidate.stat().st_size != size:
            raise CacheRefused("PIN_UNVERIFIED")
        with candidate.open("rb") as data:
            if data.read(4) != b"PK\x03\x04":
                raise CacheRefused("PIN_UNVERIFIED")
            data.seek(0)
            if hashlib.file_digest(data, "sha256").hexdigest() != digest:
                raise CacheRefused("PIN_UNVERIFIED")
        candidate.rename(target)


def relay(source, target, key):
    # Authenticate the legacy blob before re-saving only ciphertext. Never
    # extract the game or cache the private plaintext on this Linux job.
    before = source.stat()
    with tempfile.TemporaryDirectory(prefix="hy-relay-", dir=os.environ["RUNNER_TEMP"]) as tmp:
        decrypt(source, Path(tmp) / "verify.zip", key)
    # Reading may update atime. Only compare identity and mutation fields.
    after = source.stat()
    fields = ("st_ino", "st_dev", "st_size", "st_mtime_ns", "st_ctime_ns")
    if any(getattr(before, f) != getattr(after, f) for f in fields):
        raise CacheRefused("CIPHERTEXT_UNVERIFIED")
    target.parent.mkdir(exist_ok=True)
    with source.open("rb") as inp, target.open("xb") as out:
        shutil.copyfileobj(inp, out, 1024 * 1024)


def seal(source, target, key, *, size, digest, scratch_dir=None):
    """Move only authenticated ciphertext into the portable cache path."""
    pass_input = _key_bytes(key)
    if not _regular(source) or source.stat().st_size != size:
        raise CacheRefused("PIN_UNVERIFIED")
    with source.open("rb") as raw:
        if raw.read(4) != b"PK\x03\x04":
            raise CacheRefused("PIN_UNVERIFIED")
        raw.seek(0)
        if hashlib.file_digest(raw, "sha256").hexdigest() != digest:
            raise CacheRefused("PIN_UNVERIFIED")

    target.parent.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="native-seal-", dir=scratch_dir or os.environ["RUNNER_TEMP"]) as tmp:
        home = Path(tmp)
        cipher = home / "sealed.gpg"
        with cipher.open("xb") as output, (home / "encrypt-status").open("w+b") as status:
            done = subprocess.run(
                _command() + [
                    "--rfc4880", "--force-mdc", "--cipher-algo", "AES256", "--compress-algo", "none",
                    "--s2k-mode", "3", "--s2k-digest-algo", "SHA512", "--s2k-count", "65011712",
                    "--status-fd", "2", "--output", "-", "--symmetric", source.absolute().as_posix(),
                ],
                input=pass_input, stdout=output, stderr=status, cwd=home, timeout=240, check=False,
            )
            oversized = os.fstat(status.fileno()).st_size > 65536
            status.seek(0)
            lines = status.read(65536).splitlines()
        if (done.returncode != 0 or oversized
                or lines.count(b"[GNUPG:] BEGIN_ENCRYPTION 2 9") != 1
                or lines.count(b"[GNUPG:] END_ENCRYPTION") != 1):
            raise CacheRefused("ENCRYPT_UNVERIFIED")
        # Check the actual bytes we will publish, not merely the command options.
        check = home / "round-trip.zip"
        decrypt(cipher, check, key, size=size, digest=digest)
        check.unlink()
        with cipher.open("rb") as inp, target.open("xb") as out:
            shutil.copyfileobj(inp, out, 1024 * 1024)


def seed_canary(target):
    with tempfile.TemporaryDirectory(prefix="hy-canary-", dir=os.environ["RUNNER_TEMP"]) as tmp:
        src = Path(tmp) / "synthetic.zip"
        src.write_bytes(CANARY_DATA)
        seal(src, target, CANARY_KEY, size=len(CANARY_DATA), digest=hashlib.sha256(CANARY_DATA).hexdigest())


def verify_canary(source):
    with tempfile.TemporaryDirectory(prefix="hy-canary-", dir=os.environ["RUNNER_TEMP"]) as tmp:
        root = Path(tmp)
        actual = root / "verified.zip"
        size = len(CANARY_DATA)
        pin = hashlib.sha256(CANARY_DATA).hexdigest()
        decrypt(source, actual, CANARY_KEY, size=size, digest=pin, canary_diagnostic=True)
        if actual.read_bytes() != CANARY_DATA:
            raise CacheRefused("PIN_UNVERIFIED")
        truncated = root / "truncated.gpg"
        truncated.write_bytes(source.read_bytes()[:-9])
        invalid = root / "invalid.zip"
        for bad_source, bad_key, bad_pin in (
            (source, "wrong-test-value", pin),
            (source, CANARY_KEY, "0" * 64),
            (truncated, CANARY_KEY, pin),
            (root / "missing.gpg", CANARY_KEY, pin),
        ):
            try:
                decrypt(bad_source, invalid, bad_key, size=size, digest=bad_pin)
            except CacheRefused:
                if invalid.exists():
                    raise CacheRefused("CANARY_REJECTION_UNVERIFIED") from None
            else:
                raise CacheRefused("CANARY_REJECTION_UNVERIFIED")


def main():
    args = sys.argv[1:]
    key = os.environ.pop(KEY_ENV, "")
    try:
        if args == ["keys"]:
            _key_bytes(key)
            with open(os.environ["GITHUB_OUTPUT"], "a", encoding="ascii") as out:
                out.write(f"legacy={LEGACY_KEY}\nportable={PORTABLE_KEY}\n")
        elif len(args) == 3 and args[0] == "relay":
            relay(Path(args[1]), Path(args[2]), key)
            print("HY_CACHE_RELAY=AUTHENTICATED")
        elif len(args) == 3 and args[0] == "restore":
            decrypt(Path(args[1]), Path(args[2]), key)
            print("HY_CACHE=AUTHENTICATED")
        elif len(args) == 2 and args[0] == "canary-seed":
            seed_canary(Path(args[1]))
        elif len(args) == 2 and args[0] == "canary-verify":
            verify_canary(Path(args[1]))
            print("HY_CACHE_CANARY=PASS")
        else:
            return 2
    except CacheRefused as error:
        print("HY_CACHE=" + str(error))
        return 2
    except subprocess.TimeoutExpired:
        print("HY_CACHE=PROVIDER_TIMEOUT")
        return 2
    except (OSError, KeyError):
        print("HY_CACHE=UNAVAILABLE")
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
