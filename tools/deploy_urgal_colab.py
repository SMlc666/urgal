#!/usr/bin/env python3
"""Prepare one existing Noble/x86_64 Colab worker. Default: read-only doctor."""
import argparse
import contextlib
import ctypes
import errno
import fcntl
import hashlib
import http.client
import json
import os
from pathlib import Path
import platform
import re
import shutil
import socket
import signal
import stat
import subprocess
import sys
import time
from typing import NamedTuple
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
import zipfile
import zlib

ROOT = Path("/content/urgal-sr-private")
STATE = ".urgal-deploy-v1"
GAME_TOP = "シンフォニック＝レイン"
GAME_ARCHIVE_CAP = 4 * 1024**3
GAME_EXPANDED_CAP = 4 * 1024**3
GAME_ENTRY_CAP = 1024
PIN_FILE_CAP = 4096
GODOT_NAME = "Godot_v4.7-stable_linux.x86_64"
GODOT_ZIP = GODOT_NAME + ".zip"
GODOT_URL = "https://github.com/godotengine/godot-builds/releases/download/4.7-stable/" + GODOT_ZIP
GODOT_ZIP_BYTES = 75_664_355
GODOT_ZIP_SHA = "0b1a6c54c2c619c12e169fe9241edda4b81080b519451cec2984bf0d2c6cb73c"
GODOT_BYTES = 144_186_224
GODOT_SHA = "f85bbc6b15e22416c7d797cd60b63286dd67b9cb13498847056c18520ae55a75"
WINE = "9.0~repack-4build3"
SUPPORT = ("wine", "xdotool", "pulseaudio", "locales", "xvfb", "xauth", "x11-utils")
STEPS = ("arch", "index", "wine32", "support", "locale", "godot-fetch", "godot-unpack",
         "game-fetch", "game-unpack")
CHUNK = 1024 * 1024
FETCH_SLICE = 128 * CHUNK
RESERVE = 512 * CHUNK
TOP_METADATA = {"Autoexec.exe", "DVD.ico", "Disk1.ID", "Setup.spt",
                "admincheck.dll", "install.bmp", "optitle.bmp"}
GAME_FILES = {"EvBG.pak", "EvCG.pak", "EvSE.pak", "SR.exe", "SR.ini",
              "SR.pak", "SROP.mpg", "Script.pak"}


class Blocked(Exception):
    """An operator may need to resolve an unsafe or inconsistent state."""


class Pending(Exception):
    """Verified or safely resumable progress; rerun the same step."""


class Deadline:
    def __init__(self, seconds):
        self.end = time.monotonic() + seconds

    def left(self):
        remaining = self.end - time.monotonic()
        if remaining <= 0:
            raise Pending("time budget exhausted; rerun this step to verify or resume")
        return remaining


def command(args, deadline, *, mutate=False):
    """Do not leak output from endpoint configuration or package credentials."""
    deadline.left()  # Do not start even a short mutation after the budget.
    executable = "/usr/bin/" + args[0]
    env = {"PATH": "/usr/bin:/bin", "HOME": "/root", "LC_ALL": "C",
           "DEBIAN_FRONTEND": "noninteractive"}
    with subprocess.Popen([executable, *args[1:]], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          text=True, cwd="/", start_new_session=True,
                          env=env) as proc:
        try:
            out, _ = proc.communicate(timeout=deadline.left())
        except (subprocess.TimeoutExpired, Pending):
            with contextlib.suppress(ProcessLookupError):
                os.killpg(proc.pid, signal.SIGKILL)
            proc.communicate()
            if mutate:
                raise Blocked("system command timed out; inspect its state before retrying") from None
            raise Pending("read-only command timed out") from None
        if proc.returncode:
            raise Blocked(f"{args[0]} exited {proc.returncode}")
    return out.strip()


def boot_id():
    return Path("/proc/sys/kernel/random/boot_id").read_text().strip()


def trusted_content():
    try:
        info = Path("/content").lstat()
        return (stat.S_ISDIR(info.st_mode) and info.st_uid == 0
                and not (stat.S_IMODE(info.st_mode) & 0o022))
    except OSError:
        return False


def target():
    values = dict(line.rstrip("\n").split("=", 1) for line in
                  Path("/etc/os-release").read_text().splitlines()
                  if "=" in line and not line.startswith("#"))
    return (values.get("ID", "").strip('"') == "ubuntu"
            and values.get("VERSION_CODENAME", "").strip('"') == "noble"
            and platform.machine() == "x86_64"
            and not Path("/dev/nvidiactl").exists()
            and not any(Path("/dev").glob("accel[0-9]*"))
            and not os.environ.get("COLAB_TPU_ADDR")
            and trusted_content()
            and bool(os.environ.get("COLAB_RELEASE_TAG") or os.environ.get("COLAB_BACKEND_VERSION")))


def checked(path, *, directory=False, private=False, missing=False):
    try:
        info = path.lstat()
    except FileNotFoundError:
        if missing:
            return None
        raise Blocked("expected file or directory missing") from None
    mode_ok = stat.S_ISDIR(info.st_mode) if directory else stat.S_ISREG(info.st_mode)
    if not mode_ok or (not directory and info.st_nlink != 1):
        raise Blocked("unexpected link, file type, or hard-link count")
    if private and (info.st_uid != os.geteuid() or stat.S_IMODE(info.st_mode) & 0o077):
        raise Blocked("state must belong to invoking owner and grant no group/other access")
    return info


def sync_dir(path):
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def private_dir(path):
    path.mkdir(mode=0o700, exist_ok=True)
    checked(path, directory=True, private=True)
    return path


def private_open(path, flags):
    fd = os.open(path, flags | os.O_NOFOLLOW | os.O_NONBLOCK, 0o600)
    info = os.fstat(fd)
    if (not stat.S_ISREG(info.st_mode) or info.st_nlink != 1
            or info.st_uid != os.geteuid() or stat.S_IMODE(info.st_mode) & 0o077):
        os.close(fd)
        raise Blocked("refusing to write an unowned or unsafe state file")
    return fd


class GamePins(NamedTuple):
    archive_bytes: int
    entries: int
    expanded_bytes: int
    archive_sha256: str
    executable_sha256: str


def load_game_pins(path):
    if path is None or not path.is_absolute():
        raise Blocked("game stages need an absolute, owner-only --game-manifest from an authorized release")
    try:
        with os.fdopen(private_open(path, os.O_RDONLY), "rb") as src:
            data = src.read(PIN_FILE_CAP + 1)
    except OSError:
        raise Blocked("cannot read owner-only game manifest") from None
    if len(data) > PIN_FILE_CAP:
        raise Blocked("game manifest exceeds the input size limit")

    def unique_keys(pairs):
        values = {}
        for key, value in pairs:
            if key in values:
                raise ValueError("duplicate metadata key")
            values[key] = value
        return values

    try:
        values = json.loads(data, object_pairs_hook=unique_keys)
    except (ValueError, RecursionError):
        raise Blocked("invalid game manifest JSON") from None
    if (type(values) is not dict or values.keys() != {"schema", *GamePins._fields}
            or values["schema"] != "urgal-sr-zip-v1"):
        raise Blocked("unknown game manifest format")
    for key, cap in (("archive_bytes", GAME_ARCHIVE_CAP), ("expanded_bytes", GAME_EXPANDED_CAP),
                     ("entries", GAME_ENTRY_CAP)):
        if type(values[key]) is not int or not 0 < values[key] <= cap:
            raise Blocked("game manifest size or entry count outside supported limits")
    for key in ("archive_sha256", "executable_sha256"):
        if type(values[key]) is not str or not re.fullmatch(r"[0-9a-f]{64}", values[key]):
            raise Blocked("game manifest requires lowercase SHA-256 of both release and executable")
    return GamePins(**{key: values[key] for key in GamePins._fields})


@contextlib.contextmanager
def locked(root):
    directory = private_dir(root / STATE)
    lock = directory / "lock"
    checked(lock, private=True, missing=True)
    fd = private_open(lock, os.O_CREAT | os.O_RDWR)
    try:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise Pending("another deployment step owns the lock") from None
        yield directory
    finally:
        os.close(fd)


def atomic_text(path, text):
    tmp = path.with_name(path.name + ".pending")
    checked(tmp, private=True, missing=True)
    with os.fdopen(private_open(tmp, os.O_CREAT | os.O_WRONLY | os.O_TRUNC), "w") as out:
        out.write(text)
        out.flush()
        os.fsync(out.fileno())
    os.replace(tmp, path)
    sync_dir(path.parent)


def atomic_json(path, payload):
    atomic_text(path, json.dumps(payload, sort_keys=True) + "\n")


def marker(path):
    if checked(path, private=True, missing=True) is None:
        return None
    try:
        return json.loads(path.read_text()) if path.stat().st_size < 16384 else None
    except (UnicodeError, ValueError):
        return None


def log(directory, step, status):
    path = directory / "events.log"
    checked(path, private=True, missing=True)
    with os.fdopen(private_open(path, os.O_CREAT | os.O_WRONLY | os.O_APPEND), "a") as stream:
        stream.write(f"{int(time.time())} {step} {status}\n")


def check_space(path, requested):
    if shutil.disk_usage(path).free < max(0, requested) + RESERVE:
        raise Blocked("insufficient free space; no cleanup or overwrite attempted")


def sums(stream, deadline, dest=None, *, cap=None):
    sha = hashlib.sha256()
    crc = 0
    size = 0
    while True:
        deadline.left()
        data = stream.read(CHUNK)
        if not data:
            break
        size += len(data)
        if cap is not None and size > cap:
            raise Blocked("decoded or input stream exceeded its pinned file length")
        sha.update(data)
        crc = zlib.crc32(data, crc)
        if dest is not None:
            dest.write(data)
    return size, sha.hexdigest(), crc


def signature(info):
    return (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns,
            info.st_ctime_ns, info.st_mode, info.st_uid, info.st_nlink)


@contextlib.contextmanager
def pinned_file(path, size, sha, deadline, *, private=False):
    expected = checked(path, private=private)
    if expected.st_size != size:
        raise Blocked("existing file length does not match pinned artifact; not replaced")
    # Hold the same no-follow regular fd across hashing and archive consumption.
    # Also compare the pathname binding and immutable metadata before publishing.
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
    with os.fdopen(fd, "rb") as stream:
        def seal():
            live = os.fstat(stream.fileno())
            if (not stat.S_ISREG(live.st_mode) or signature(live) != signature(expected)
                    or signature(checked(path, private=private)) != signature(expected)):
                raise Blocked("pinned input changed while being verified or consumed")

        seal()
        if sums(stream, deadline, cap=size)[:2] != (size, sha):
            raise Blocked("existing file hash does not match pinned artifact; not replaced")
        seal()
        stream.seek(0)
        yield stream, seal


def verified(path, size, sha, deadline, *, private=False):
    if checked(path, private=private, missing=True) is None:
        return False
    with pinned_file(path, size, sha, deadline, private=private):
        return True


@contextlib.contextmanager
def pinned_zip(path, size, sha, deadline, *, private=False):
    with pinned_file(path, size, sha, deadline, private=private) as (stream, seal):
        with zipfile.ZipFile(stream) as archive:
            yield archive, seal


def publish_new(source, destination):
    """Linux atomic same-filesystem publication; fail closed if unsupported."""
    libc = ctypes.CDLL(None, use_errno=True)
    renameat2 = getattr(libc, "renameat2", None)
    if renameat2 is None:
        raise Blocked("atomic no-replace publication unavailable")
    renameat2.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
    renameat2.restype = ctypes.c_int
    success = renameat2(-100, os.fsencode(source), -100, os.fsencode(destination), 1)
    if success != 0:
        error = ctypes.get_errno()
        if error in (errno.EEXIST, errno.ENOTEMPTY):
            raise Blocked("another writer owns the destination; no replacement attempted")
        if error in (errno.ENOSYS, errno.EINVAL, errno.EOPNOTSUPP, errno.EXDEV):
            raise Blocked("atomic no-replace publication unavailable on this filesystem")
        raise OSError(error, os.strerror(error))


def https_origin(url):
    try:
        p = urllib.parse.urlsplit(url)
        host, port = p.hostname, p.port
        if (p.scheme != "https" or not host or p.username is not None or p.password is not None
                or p.fragment or port not in (None, 443) or "\\" in url or not p.path.startswith("/")
                or len(url) > 8192 or any(not (32 < ord(c) < 127) for c in url)):
            raise ValueError()
        labels = host.split(".")
        if (len(host) > 253 or len(labels) < 2
                or not re.fullmatch(r"[a-z]{2,63}", labels[-1])
                or any(not re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?", label)
                       or label.startswith("xn--") for label in labels)
                or labels[-1] in {"localhost", "local", "localdomain", "internal", "invalid",
                                  "test", "onion", "example", "lan", "corp", "home"}):
            raise ValueError()
        # Numeric-address conversion only; unlike a resolver this runs no DNS.
        # Keep this check in addition to the strict ASCII public-suffix shape.
        try:
            socket.inet_aton(host)
        except OSError:
            return host, 443
        raise ValueError()
    except (AttributeError, ValueError):
        pass
    raise Blocked("source must be a trusted public HTTPS hostname on port 443, without userinfo or fragment")


def safe_https(url):
    https_origin(url)
    return url


def trusted_origin(value):
    if not value or not re.fullmatch(r"https://[A-Za-z0-9.-]+(?::443)?/?", value):
        raise Blocked("game fetch requires a separately approved HTTPS origin, without a path or query")
    return https_origin(value if value.endswith("/") else value + "/")


class HTTPSRedirect(urllib.request.HTTPRedirectHandler):
    max_redirections = 3
    max_repeats = 1

    def __init__(self, initial_url, *, godot=False):
        self.initial_origin = https_origin(initial_url)
        self.godot = godot
        if godot and initial_url != GODOT_URL:
            raise Blocked("official Godot request does not match the pinned asset URL")

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        destination = https_origin(newurl)
        if self.godot:
            path = urllib.parse.urlsplit(newurl).path
            allowed = newurl == GODOT_URL or (
                destination == ("release-assets.githubusercontent.com", 443)
                and re.fullmatch(r"/github-production-release-asset/[A-Za-z0-9_./-]+", path)
                and not any(part in ("", ".", "..") for part in path[1:].split("/")))
        else:
            allowed = destination == self.initial_origin
        if not allowed:
            raise Blocked("redirect left the authorized HTTPS origin")
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def fetch(out, total, sha, url, deadline, open_url=None, *, godot=False,
          require_origin=False, approved_origin=None):
    if verified(out, total, sha, deadline, private=True):
        return "SKIP"
    if not url:
        raise Blocked("no source URL supplied; use the authorized HTTPS source or local ZIP")
    if require_origin and https_origin(url) != trusted_origin(approved_origin):
        raise Blocked("game source does not match the trusted HTTPS origin")
    partial = out.with_name(out.name + ".part")
    info = checked(partial, private=True, missing=True)
    start = info.st_size if info else 0
    if start > total:
        raise Blocked("partial file exceeds pinned size; no truncation attempted")
    if start < total:
        check_space(out.parent, total - start)
        end = min(total, start + FETCH_SLICE) - 1
        req = urllib.request.Request(safe_https(url), headers={
            "Range": f"bytes={start}-{end}", "Accept-Encoding": "identity"})
        open_url = open_url or urllib.request.build_opener(
            urllib.request.ProxyHandler({}), HTTPSRedirect(url, godot=godot)).open
        try:
            with open_url(req, timeout=min(8, deadline.left())) as response:
                encoding = response.headers.get("Content-Encoding", "identity").lower()
                actual = response.headers.get("Content-Range", "")
                if encoding != "identity":
                    raise Blocked("server does not supply the unencoded pinned byte stream")
                if response.status == 206 and actual == f"bytes {start}-{end}/{total}":
                    limit = end + 1
                elif response.status == 200 and start == 0 and int(
                        response.headers.get("Content-Length", "-1")) == total and end + 1 == total:
                    limit = total
                else:
                    raise Blocked("server does not honor the exact byte range; use authorized local ZIP")
                with os.fdopen(private_open(partial, os.O_CREAT | os.O_WRONLY | os.O_APPEND), "ab") as dst:
                    cursor = start
                    while cursor < limit:
                        deadline.left()
                        data = response.read(min(CHUNK, limit - cursor))
                        if not data:
                            raise Pending("source ended early; retained byte prefix; full digest still required")
                        dst.write(data)
                        cursor += len(data)
                    dst.flush()
                    os.fsync(dst.fileno())
        except urllib.error.HTTPError as err:
            raise Blocked(f"source returned HTTP {err.code}; no credentials requested or saved") from None
        except (urllib.error.URLError, TimeoutError, ConnectionError, http.client.IncompleteRead):
            raise Pending("download connection ended or timed out; retained lengths await full SHA-256") from None
        except ValueError:
            raise Blocked("invalid HTTP length; no data promoted") from None
    if checked(partial, private=True).st_size < total:
        raise Pending("download range stored; rerun same step")
    with pinned_file(partial, total, sha, deadline, private=True) as (_, seal):
        seal()
        publish_new(partial, out)
    sync_dir(out.parent)
    return "DONE"


def archive_member(info):
    name = info.orig_filename
    if (not name or "\\" in name or "\x00" in name or info.filename != name
            or name != unicodedata.normalize("NFC", name)
            or any(ord(c) < 32 for c in name)):
        raise Blocked("ZIP contains an invalid filename")
    parts = name[:-1].split("/") if info.is_dir() else name.split("/")
    mode = stat.S_IFMT(info.external_attr >> 16)
    if (any(p in ("", ".", "..") or ":" in p for p in parts)
            or mode not in (0, stat.S_IFDIR if info.is_dir() else stat.S_IFREG)
            or info.flag_bits & 1 or (info.is_dir() and info.file_size != 0)
            or info.compress_type not in (zipfile.ZIP_DEFLATED, zipfile.ZIP_STORED)):
        raise Blocked("ZIP contains a forbidden path, link, encryption or type")
    return parts


def game_plan(infos, pins):
    planned = {}
    seen = set()
    required = {"SR.exe", "Script.pak", "SR.pak", "EvBG.pak"}
    if len(infos) > pins.entries or sum(i.file_size for i in infos) > pins.expanded_bytes:
        raise Blocked("ZIP exceeds pinned layout limits")
    for info in infos:
        top, *tail = archive_member(info)
        key = info.filename.rstrip("/").casefold()
        if top != GAME_TOP or key in seen:
            raise Blocked("ZIP path is out-of-scope or collides")
        seen.add(key)
        if ((not tail and info.is_dir()) or
                (len(tail) == 1 and tail[0] in TOP_METADATA and not info.is_dir())):
            continue  # Installer metadata is recognized, never extracted.
        if not tail or tail[0] != "SR":
            raise Blocked("ZIP contains an entry outside the game allowlist")
        relative = "/".join(tail[1:])
        folder_ok = (relative in ("", "BGM", "Voice", "Song")
                     or re.fullmatch(r"Song/SR[0-9]{2}", relative))
        known_file = (relative in GAME_FILES or re.fullmatch(
            r"BGM/Track[0-9]{2}\.bgm|Voice/srev[0-9]{3}\.PAK|"
            r"Song/SR[0-9]{2}/[A-Za-z0-9_.-]+\.(?:adp|pak)", relative))
        if info.is_dir() and folder_ok:
            continue
        if info.is_dir() or not known_file:
            raise Blocked("ZIP contains non-whitelisted game data")
        planned[relative] = info
    if not required.issubset(planned):
        raise Blocked("ZIP is missing the required game files")
    return planned



def fs_game_files(root):
    for current, directories, files in os.walk(root, followlinks=False):
        current = Path(current)
        checked(current, directory=True, private=True)
        for directory in directories:
            checked(current / directory, directory=True, private=True)
        for name in files:
            path = current / name
            checked(path, private=True)
            yield path.relative_to(root).as_posix()


def extracted_ok(path, info, deadline, archive, pins):
    result = checked(path, private=True, missing=True)
    if result is None or result.st_size != info.file_size:
        return False
    with path.open("rb") as source:
        size, sha, crc = sums(source, deadline, cap=info.file_size)
    if path.name == "SR.exe" and sha != pins.executable_sha256:
        return False
    if size != info.file_size or crc != info.CRC:
        return False
    # Resume/adopt only the exact member, not another same-length same-CRC file.
    with archive.open(info) as source:
        return sums(source, deadline, cap=info.file_size)[1] == sha


def extract_one(archive, info, path, deadline, *, pinned_sha=None, mode=0o400, seal=None):
    temporary = path.with_name(path.name + ".extract-part")
    checked(temporary, private=True, missing=True)
    # Remove only this script-owned scratch file, never an installed asset.
    if temporary.exists():
        temporary.unlink()
    deadline.left()
    with archive.open(info) as source:
        with os.fdopen(private_open(temporary, os.O_CREAT | os.O_EXCL | os.O_WRONLY), "wb") as dst:
            size, sha, crc = sums(source, deadline, dst, cap=info.file_size)
            if size != info.file_size or crc != info.CRC or (pinned_sha and sha != pinned_sha):
                raise Blocked("decompressed member does not match pinned length or integrity")
            dst.flush()
            os.fchmod(dst.fileno(), mode)
            os.fsync(dst.fileno())
    if seal:
        seal()
    publish_new(temporary, path)
    sync_dir(path.parent)


def unpack_godot(archive_path, output, deadline):
    if verified(output, GODOT_BYTES, GODOT_SHA, deadline, private=True):
        if stat.S_IMODE(output.stat().st_mode) not in (0o500, 0o700):
            raise Blocked("existing Godot executable has unexpected permissions; not modified")
        return "SKIP"
    if checked(archive_path, private=True, missing=True) is None:
        raise Blocked("run godot-fetch first")
    with pinned_zip(archive_path, GODOT_ZIP_BYTES, GODOT_ZIP_SHA, deadline,
                    private=True) as (archive, seal):
        infos = archive.infolist()
        if (len(infos) != 1 or archive_member(infos[0]) != [GODOT_NAME]
                or infos[0].is_dir() or infos[0].file_size != GODOT_BYTES):
            raise Blocked("unexpected official Godot archive layout")
        check_space(output.parent, GODOT_BYTES)
        extract_one(archive, infos[0], output, deadline, pinned_sha=GODOT_SHA, mode=0o500, seal=seal)
    return "DONE"


def unpack_game(archive_path, root, deadline, pins):
    if checked(archive_path, missing=True) is None:
        raise Blocked("run game-fetch first or provide the verified local ZIP")
    with pinned_zip(archive_path, pins.archive_bytes, pins.archive_sha256, deadline) as (archive, seal):
        dest_top = private_dir(private_dir(root / "material") / GAME_TOP)
        final = dest_top / "SR"
        partial = dest_top / ".SR-urgal-extracting"
        if len(archive.infolist()) != pins.entries:
            raise Blocked("ZIP entry count does not match pinned release")
        expected = game_plan(archive.infolist(), pins)
        if checked(final, directory=True, private=True, missing=True) is not None:
            if set(fs_game_files(final)) != expected.keys() or not all(
                    extracted_ok(final / name, info, deadline, archive, pins) for name, info in expected.items()):
                raise Blocked("existing game directory differs from pinned inventory; not modified")
            seal()
            return "SKIP"
        private_dir(partial)
        missing = set(expected.keys())
        for name in fs_game_files(partial):
            if name in expected:
                if not extracted_ok(partial / name, expected[name], deadline, archive, pins):
                    raise Blocked("unexpected completed member in staging directory")
                missing.remove(name)
            elif not name.endswith(".extract-part") or name.removesuffix(".extract-part") not in expected:
                raise Blocked("unexpected file in staging directory")
        check_space(dest_top, sum(expected[name].file_size for name in missing))
        for name, info in expected.items():
            if name not in missing:
                continue
            deadline.left()
            p = partial
            for component in name.split("/")[:-1]:
                p = private_dir(p / component)
            extract_one(archive, info, partial / name, deadline,
                        pinned_sha=pins.executable_sha256 if name == "SR.exe" else None, seal=seal)
        if set(fs_game_files(partial)) != expected.keys():
            raise Blocked("staging directory contains unexpected files")
        for current, directories, _ in os.walk(partial, topdown=False):
            for name in directories:
                os.chmod(Path(current) / name, 0o500, follow_symlinks=False)
        os.chmod(partial, 0o500, follow_symlinks=False)
        seal()
        publish_new(partial, final)
        sync_dir(dest_top)
    return "DONE"


APT_KEYRING = Path("/usr/share/keyrings/ubuntu-archive-keyring.gpg")
APT_ARCHIVE = "https://archive.ubuntu.com/ubuntu/"
APT_SECURITY = "https://security.ubuntu.com/ubuntu/"


def official_apt_options(work):
    checked(APT_KEYRING)
    profile = work / "noble-official.list"
    flags = f"arch=amd64,i386 signed-by={APT_KEYRING}"
    desired = (f"deb [{flags}] {APT_ARCHIVE} noble main universe\n"
               f"deb [{flags}] {APT_ARCHIVE} noble-updates main universe\n"
               f"deb [{flags}] {APT_SECURITY} noble-security main universe\n")
    if checked(profile, private=True, missing=True) is None or profile.read_text() != desired:
        atomic_text(profile, desired)
    return ["-o", f"Dir::Etc::sourcelist={profile}", "-o", "Dir::Etc::sourceparts=-"]


class Packages:
    def __init__(self, deadline):
        self.deadline = deadline

    def call(self, args, change=False):
        return command(args, self.deadline, mutate=change)

    def arch(self):
        if self.call(["dpkg", "--print-architecture"]) != "amd64":
            raise Blocked("Ubuntu dpkg architecture is not amd64")
        return "i386" in self.call(["dpkg", "--print-foreign-architectures"]).splitlines()

    def installed(self, package):
        fmt = "-f=" + chr(36) + "{db:Status-Status}\t" + chr(36) + "{Version}"
        try:
            out = self.call(["dpkg-query", "-W", fmt, package])
        except Blocked as error:
            if str(error) != "dpkg-query exited 1":
                raise
            return None
        status, _, version = out.partition("\t")
        return version if status == "installed" and version else None

    def config(self, work):
        return official_apt_options(work)

    def guard(self):
        if self.call(["dpkg", "--audit"]):
            raise Blocked("dpkg has incomplete packages; inspect outside the installer")

    def desired(self, step, work, this_boot):
        if step == "arch":
            if self.arch():
                return "SKIP", {}
            self.guard()
            self.call(["dpkg", "--add-architecture", "i386"], True)
            if not self.arch():
                raise Blocked("i386 registration did not persist")
            return "DONE", {}
        if not self.arch():
            raise Blocked("run arch first")
        index = work / "index.json"
        desired_index = {"boot": this_boot, "arch": "i386", "distro": "noble"}
        if step == "index":
            options = self.config(work)
            apt = ["apt-get", *options, "-o", "DPkg::Lock::Timeout=0", "-o", "Acquire::Retries=0"]
            policy = ["apt-cache", *options, "policy", "wine32:i386"]
            if marker(index) == desired_index and self.call(policy).find(WINE) >= 0:
                return "SKIP", desired_index
            self.guard()
            self.call(apt + ["-o", "APT::Update::Error-Mode=any", "-o", "APT::Get::List-Cleanup=0", "update"], True)
            if self.call(policy).find(WINE) < 0:
                raise Blocked("Noble APT indexes do not expose the pinned Wine32 version")
            return "DONE", desired_index
        packages = ("wine32:i386",) if step == "wine32" else SUPPORT
        found = {p: self.installed(p) for p in packages}
        if found.get("wine32:i386") not in (None, WINE) or found.get("wine") not in (None, WINE):
            raise Blocked("existing Wine version differs from the pin; not upgraded/downgraded")
        missing = [p for p, installed in found.items() if installed is None]
        if not missing:
            return "SKIP", {"packages": found}
        if marker(index) != desired_index:
            raise Blocked("run index for this boot before installing packages")
        if step == "support" and self.installed("wine32:i386") != WINE:
            raise Blocked("run wine32 before support install")
        self.guard()
        check_space(Path("/content"), 768 * CHUNK)
        apt = ["apt-get", *self.config(work), "-o", "DPkg::Lock::Timeout=0", "-o", "Acquire::Retries=0"]
        exact = [f"{p}={WINE}" if p in ("wine32:i386", "wine") else p for p in missing]
        self.call(apt + ["install", "-y", "--no-install-recommends", "--no-remove", *exact], True)
        self.guard()
        confirmed = {p: self.installed(p) for p in packages}
        if not all(confirmed.values()) or any(
                confirmed[p] != WINE for p in packages if p in ("wine", "wine32:i386")):
            raise Blocked("installed package state did not match requested profile")
        return "DONE", {"packages": confirmed}


def ready_locale(deadline):
    def present():
        return any(name.lower().replace("-", "") == "ja_jp.utf8"
                   for name in command(["locale", "-a"], deadline).splitlines())
    if present():
        return "SKIP", {"locale": "ja_JP.utf8"}
    command(["localedef", "-i", "ja_JP", "-f", "UTF-8", "ja_JP.UTF-8"], deadline, mutate=True)
    if not present():
        raise Blocked("localedef did not produce ja_JP.utf8")
    return "DONE", {"locale": "ja_JP.utf8"}


def step(args, work, deadline):
    current = args.step
    if current == "locale":
        return ready_locale(deadline)
    if current in STEPS[:4]:
        return Packages(deadline).desired(current, work, args.expect_boot_id)
    if current.startswith("godot-"):
        artifact = work / GODOT_ZIP
        tools_dir = ROOT / "tools"
        output = tools_dir / GODOT_NAME
        if checked(tools_dir, directory=True, private=True, missing=True) is not None \
                and verified(output, GODOT_BYTES, GODOT_SHA, deadline, private=True):
            if stat.S_IMODE(output.stat().st_mode) not in (0o500, 0o700):
                raise Blocked("existing Godot executable has unexpected permissions; not modified")
            return "SKIP", {}
        if current == "godot-fetch":
            return fetch(artifact, GODOT_ZIP_BYTES, GODOT_ZIP_SHA, GODOT_URL, deadline, godot=True), {}
        return unpack_godot(artifact, private_dir(tools_dir) / GODOT_NAME, deadline), {}
    pins = args.game_pins
    artifact = args.local_zip or (work / "release.zip")
    if args.local_zip is not None and not args.local_zip.is_absolute():
        raise Blocked("local ZIP requires an absolute path inside the existing runtime")
    if current == "game-fetch":
        if args.local_zip is not None:
            if not verified(artifact, pins.archive_bytes, pins.archive_sha256, deadline):
                raise Blocked("local ZIP not found; no copy attempted")
            return "SKIP", {}
        return fetch(artifact, pins.archive_bytes, pins.archive_sha256, os.environ.get("URGAL_SR_ZIP_URL"), deadline,
                     require_origin=True, approved_origin=args.trusted_origin), {}
    return unpack_game(artifact, ROOT, deadline, pins), {}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--step", choices=STEPS, action="append")
    parser.add_argument("--apply", action="count", help="explicitly execute one step")
    parser.add_argument("--expect-boot-id", action="append",
                        help="copy from doctor on the already selected runtime")
    parser.add_argument("--seconds", type=int, choices=range(5, 71), action="append",
                        metavar="5..70", help="per-process budget; downloads cap each pass at 128 MiB")
    parser.add_argument("--game-manifest", type=Path, action="append",
                        help="owner-only authorized archive identity; required for both game stages")
    parser.add_argument("--local-zip", type=Path, action="append",
                        help="authorized local original package; never copied")
    parser.add_argument("--trusted-origin", action="append",
                        help="separately approved origin (no path) for game-fetch HTTPS")
    args = parser.parse_args(argv)
    if (args.apply or 0) > 1:
        parser.error("duplicate --apply")
    for key in ("step", "expect_boot_id", "seconds", "local_zip", "trusted_origin", "game_manifest"):
        values = getattr(args, key)
        if values is not None and len(values) != 1:
            parser.error("duplicate --" + key.replace("_", "-"))
        setattr(args, key, values[0] if values else (55 if key == "seconds" else None))
    if args.apply and not args.step:
        parser.error("--apply requires exactly one --step")
    game_step = args.step in ("game-fetch", "game-unpack")
    if args.game_manifest is not None and not game_step:
        parser.error("--game-manifest applies only to game steps")
    if args.apply and game_step and args.game_manifest is None:
        parser.error("--game-manifest is required to apply a game step")
    if args.local_zip is not None and args.step not in ("game-fetch", "game-unpack"):
        parser.error("--local-zip applies only to game steps")
    if args.trusted_origin is not None and (args.step != "game-fetch" or args.local_zip is not None):
        parser.error("--trusted-origin applies only to remote game-fetch")
    try:
        supported, boot = target(), boot_id()
        if not args.apply:
            print(f"doctor: noble-colab-x86_64={'yes' if supported else 'no'} boot_id={boot}")
            if args.step:
                print(f"dry-run: would perform only {args.step} with explicit apply and matching boot ID")
            return 0 if supported else 1
        if (not supported or os.geteuid() != 0
                or not args.expect_boot_id or args.expect_boot_id != boot):
            raise Blocked("unsupported runtime or boot ID mismatch; run doctor on the intended session")
        args.game_pins = load_game_pins(args.game_manifest) if game_step else None
        deadline = Deadline(args.seconds)
        os.umask(0o077)
        with locked(private_dir(ROOT)) as work:
            log(work, args.step, "START")
            try:
                result, values = step(args, work, deadline)
                path = work / (args.step + ".json")
                if marker(path) != values:
                    atomic_json(path, values)
                log(work, args.step, result)
            except Blocked:
                log(work, args.step, "BLOCKED")
                raise
            except Pending:
                log(work, args.step, "PENDING")
                raise
        print(f"{args.step}: {result}")
        return 0
    except Pending as error:
        print(f"PENDING: {error}", file=sys.stderr)
        return 75
    except Blocked as error:
        print(f"BLOCKED: {error}", file=sys.stderr)
        return 1
    except (OSError, zipfile.BadZipFile, RuntimeError) as error:
        print(f"BLOCKED: {type(error).__name__}; inspect step before retry", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
