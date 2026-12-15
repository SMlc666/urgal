"""Consume only an authenticated owner/main ciphertext cache before a native run."""
import hashlib
import os
from pathlib import Path, PureWindowsPath
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import threading

from hosted_opening import MAX_ZIP, ORIGINAL_PE, ORIGINAL_WINDOW_INI, SourceFailure, pins, unpack_stream
from opening_evidence import KEY_NAME
from opening_zip_cache import CACHE_NAME, CIPHERTEXT_OVERHEAD, GPG_TIMEOUT, KEY, MAX_STATUS, matches_pin


class CacheRejected(ValueError):
    pass


def windows_parts(parts):
    # Prevent NTFS device aliases, ADS, path normalization and invalid names.
    return all(part and not part.endswith((" ", ".")) and
               not re.search(r'[<>:"/\\|?*\x00-\x1f]', part) and
               not PureWindowsPath(part).is_reserved()
               for part in parts)


def regular_input(path, limit):
    before = path.lstat()
    if (not stat.S_ISREG(before.st_mode) or before.st_nlink != 1
            or getattr(before, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT
            or not 0 < before.st_size <= limit):
        raise CacheRejected("input")
    stream = path.open("rb")
    try:
        current = os.fstat(stream.fileno())
        if not os.path.samestat(before, current) or current.st_size != before.st_size:
            raise CacheRejected("input")
        return stream
    except BaseException:
        stream.close()
        raise


def read_crypto_status(proc, timeout=GPG_TIMEOUT, *, fixture_diagnostics=None):
    expired = threading.Event()

    def stop():
        expired.set()
        if proc.poll() is None:
            try:
                proc.kill()
            except OSError:
                pass

    watchdog = threading.Timer(timeout, stop)
    watchdog.daemon = True
    watchdog.start()
    try:
        log = proc.stderr.read(MAX_STATUS + 1)
        if len(log) > MAX_STATUS:
            raise CacheRejected("status limit")
        rc = proc.wait(timeout=timeout)
        if rc and fixture_diagnostics is not None:
            fixture_diagnostics(log[:2048])
        if expired.is_set():
            raise CacheRejected("gpg_timeout")
        if rc:
            marker = {b"BAD_PASSPHRASE": "gpg_bad_passphrase", b"BADMDC": "gpg_bad_mdc",
                      b"NODATA": "gpg_bad_frame", b"DECRYPTION_FAILED": "gpg_decryption_failed"}
            for line in log.splitlines():
                if line.startswith(b"[GNUPG:] "):
                    m = line[9:].split(b" ", 1)[0]
                    if m in marker:
                        raise CacheRejected(marker[m])
            raise CacheRejected("gpg_failed")
    finally:
        watchdog.cancel()
        if proc.poll() is None:
            proc.kill()
            proc.wait()
    lines = log.splitlines()
    required = {b"[GNUPG:] DECRYPTION_INFO 2 9 0", b"[GNUPG:] GOODMDC",
                b"[GNUPG:] DECRYPTION_OKAY"}
    if (any(lines.count(line) != 1 for line in required) or
            sum(line.startswith(b"[GNUPG:] DECRYPTION_INFO") for line in lines) != 1):
        raise CacheRejected("authenticated AES256 required")


def gpg_path(path, *, msys):
    if not msys:
        return str(path)
    # Git for Windows ships the MSYS GPG. It prepended its cwd to our
    # drive-letter home despite successfully authenticating the message.
    p = PureWindowsPath(path)
    if not re.fullmatch(r"[A-Za-z]:", p.drive) or not p.is_absolute():
        raise CacheRejected("gpg_home_path")
    return "/" + p.drive[0].lower() + "/" + "/".join(p.parts[1:])


def authenticate_and_unpack(ciphertext, workspace, key, digest, gpg, *, limit=MAX_ZIP, fixture_diagnostics=None):
    if not KEY.fullmatch(key):
        raise CacheRejected("key")
    keyfile = workspace / "passphrase"
    home = workspace / "gpg"
    home.mkdir(mode=0o700)
    game = workspace / "game"
    plaintext = workspace / "verified.zip"
    binary = getattr(os, "O_BINARY", 0)
    msys = sys.platform == "win32" and (Path(gpg).parent / "msys-2.0.dll").is_file()
    try:
        with os.fdopen(os.open(keyfile, os.O_WRONLY | os.O_CREAT | os.O_EXCL | binary, 0o600), "wb") as f:
            f.write(key.encode("ascii") + b"\n")
        with regular_input(ciphertext, limit + CIPHERTEXT_OVERHEAD) as source:
            with os.fdopen(os.open(plaintext, os.O_RDWR | os.O_CREAT | os.O_EXCL | binary, 0o600), "w+b") as target:
                with subprocess.Popen(
                    [gpg, "--no-options", "--homedir", gpg_path(home, msys=msys), "--batch", "--yes", "--no-tty",
                     "--pinentry-mode", "loopback", "--no-symkey-cache",
                     "--passphrase-file", gpg_path(keyfile, msys=msys), "--status-fd", "2", "--max-output",
                     str(limit), "--output", "-", "--decrypt"],
                    stdin=source, stdout=target, stderr=subprocess.PIPE,
                ) as proc:
                    read_crypto_status(proc, fixture_diagnostics=fixture_diagnostics)
                keyfile.unlink()
                if not 0 < os.fstat(target.fileno()).st_size <= limit or not matches_pin(target, digest):
                    raise CacheRejected("pin")
                unpack_stream(target, game, digest, validate_parts=windows_parts)
    finally:
        keyfile.unlink(missing_ok=True)
        plaintext.unlink(missing_ok=True)
    return game


def find_gpg():
    found = shutil.which("gpg")
    if found:
        return found
    if sys.platform == "win32":
        bundled = Path(os.environ.get("ProgramFiles", r"C:\Program Files")) / "Git/usr/bin/gpg.exe"
        if bundled.is_file():
            return str(bundled)
    return None


def configure_profile(game, profile, *, expected=ORIGINAL_WINDOW_INI):
    if profile == "pristine":
        return
    if profile != "authored-windowed":
        raise CacheRejected("unverified_profile")
    # The game root is an authenticated, fresh, private extraction. Do not
    # alter any user install or run OS-wide display configuration.
    path = game / "SR.ini"
    with regular_input(path, 4096) as source:
        raw = source.read(4097)
    old, new = b"\r\nWindowMode=OFF\r\n", b"\r\nWindowMode=ON\r\n"
    if (len(raw) > 4096 or hashlib.sha256(raw).hexdigest() != expected
            or raw.count(old) != 1 or new in raw):
        raise CacheRejected("unverified_profile")
    with tempfile.NamedTemporaryFile(dir=game, prefix=".native-profile-", delete=False) as tmp:
        pending = Path(tmp.name)
        try:
            tmp.write(raw.replace(old, new, 1))
            tmp.close()
            os.replace(pending, path)
        finally:
            pending.unlink(missing_ok=True)


def main():
    key = os.environ.pop(KEY_NAME, "")
    if sys.platform != "win32" or len(sys.argv) != 1:
        return 2
    try:
        temp = Path(os.environ["RUNNER_TEMP"]).resolve(strict=True)
        gpg = find_gpg()
        if not gpg:
            raise CacheRejected("gpg missing")
        cipher = Path(".urgal-opening-cross-os") / CACHE_NAME
        with tempfile.TemporaryDirectory(prefix="sr-native-cache-", dir=temp) as path:
            game = authenticate_and_unpack(cipher, Path(path), key, pins()["original_zip_sha256"], gpg)
            with regular_input(game / "SR.exe", MAX_ZIP) as exe:
                if hashlib.file_digest(exe, "sha256").hexdigest() != ORIGINAL_PE:
                    raise CacheRejected("exe pin")
            print("WINDOWS_ORIGINAL_CACHE=HIT", flush=True)
            del key
            profile = os.environ.get("WINDOWS_OPENING_PROFILE", "pristine")
            try:
                configure_profile(game, profile)
            except (OSError, CacheRejected):
                print("WINDOWS_ORIGINAL_PROFILE=REJECTED ORIGINAL_PAIR=NOT_RUN", flush=True)
                return 2
            print(f"WINDOWS_ORIGINAL_PROFILE={profile}", flush=True)
            from windows_opening_diagnostic import main as observe
            return observe([str(game)])
    except CacheRejected as exc:
        # Only our own fixed labels, never GPG output or runner paths.
        reason = str(exc).replace(" ", "_")
        print(f"WINDOWS_ORIGINAL_CACHE=REJECTED reason={reason} ORIGINAL_PAIR=NOT_RUN", flush=True)
        return 2
    except (OSError, SourceFailure, KeyError, subprocess.SubprocessError):
        print("WINDOWS_ORIGINAL_CACHE=REJECTED reason=local_prepare ORIGINAL_PAIR=NOT_RUN", flush=True)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
