#!/usr/bin/env python3
"""Verify one owner-approved private Release; only explicit Windows launch modes stage it."""
from contextlib import contextmanager
from hashlib import sha256
from http.client import HTTPException, HTTPSConnection
import json
import os
from pathlib import Path
import re
import shutil
import stat
import struct
import subprocess
import sys
import unicodedata
import warnings
from tempfile import TemporaryDirectory
from time import monotonic
from typing import NamedTuple
from urllib.parse import urlsplit
import zipfile
import zlib

REPOSITORY = "SMlc666/urgal-private-assets"
TAG = "bundle-01-20261223"
API = "api.github.com"
CDN_HOSTS = {"release-assets.githubusercontent.com", "objects.githubusercontent.com"}
BASE = f"/repos/{REPOSITORY}/releases"
WORKSPACE = "urgal-private-assets-verified-v1"
WORKFLOW_REF = "SMlc666/urgal/.github/workflows/verify-private-asset-release.yml@refs/heads/main"
NATIVE_WORKFLOW_REF = "SMlc666/urgal/.github/workflows/native-runtime-profile.yml@refs/heads/main"
TOKEN_ENV = "URGAL_PRIVATE_ASSETS_TOKEN"
PASSWORD_ENV = "URGAL_PRIVATE_ASSETS_PASSWORD"
MANIFEST_ENV = "URGAL_PRIVATE_ASSETS_MANIFEST_SHA256"
SIGLUS_PREFLIGHT_ENV = "URGAL_PRIVATE_ASSETS_SIGLUS_NORMAL_PREFLIGHT"
SIGLUS_INNER_ENV = "URGAL_PRIVATE_ASSETS_SIGLUS_INNER_RUN"
SIGLUS_PORT_ENV = "URGAL_PRIVATE_ASSETS_SIGLUS_PORT_RUN"
SIGLUS_PAIR_ENV = "URGAL_PRIVATE_ASSETS_SIGLUS_PAIRED_RUN"
NORMAL_DIRECTORY_LIMIT = 8 << 20
NORMAL_ENTRY_LIMIT = 32768
LIMIT_PART = 600 << 20
MAX_PARTS = 16
ZIP_LIMIT = 12 << 30
BLOCK = 1 << 20
META_LIMIT = 1 << 17
MANIFEST_LIMIT = 1 << 14
DIGEST = re.compile(r"[0-9a-f]{64}\Z")
TOKEN = re.compile(r"github_pat_[A-Za-z0-9_]{24,400}\Z")


class BundleSpec(NamedTuple):
    tag: str
    part_prefix: str
    plain_size: int | None
    plain_sha256: str | None


# Fixed private Release identities, never URLs/tags supplied via dispatch.
# Keep the already deployed Siglus bundle contract and default unchanged.
SIGLUS_BUNDLE = BundleSpec(TAG, "bundle-01.7z", None, None)
HY_BUNDLE = BundleSpec("bundle-hy-sr-v1", "bundle-hy.7z", 2_460_626_478,
                      "ce1b10491809e2fcf4a27e8cbaf798e0427d3c8344b6e9caf78ff8eceb496dc6")
ENTIS_BUNDLE = BundleSpec("bundle-entis-yosuga-v1", "bundle-entis.7z", 2_717_528_042,
                         "4b01f2f3ff708bb15218fb755eb5e4076d90ea5a18ef7aa165aae577905a2f59")


class Refused(ValueError):
    """All messages are finite status codes; URLs, filenames and pins stay private."""


def _require(condition, reason):
    if not condition:
        raise Refused(reason)


def _unique(pairs):
    out = {}
    for key, val in pairs:
        _require(key not in out, "DUPLICATE_FIELD")
        out[key] = val
    return out


def _json(raw):
    try:
        return json.loads(raw.decode("utf-8"), object_pairs_hook=_unique)
    except Refused:
        raise
    except (ValueError, RecursionError):
        raise Refused("UNVERIFIED_JSON") from None


def _size(value, limit):
    return type(value) is int and 0 < value <= limit


def _sha(value):
    return type(value) is str and DIGEST.fullmatch(value) is not None


def _parse_manifest(raw, bundle=SIGLUS_BUNDLE):
    m = _json(raw)
    _require(type(m) is dict and set(m) == {"schema", "repository", "tag", "ciphertext", "plaintext"}
             and type(m["schema"]) is int and m["schema"] == 1
             and (m["repository"], m["tag"]) == (REPOSITORY, bundle.tag), "MANIFEST_IDENTITY")
    c, p = m["ciphertext"], m["plaintext"]
    _require(type(c) is dict and set(c) == {"size", "sha256", "parts"}
             and type(p) is dict and set(p) == {"name", "size", "sha256"}, "MANIFEST_SHAPE")
    _require(p["name"] == "payload.zip" and _size(p["size"], ZIP_LIMIT) and _sha(p["sha256"])
             and _size(c["size"], MAX_PARTS * LIMIT_PART) and _sha(c["sha256"])
             and type(c["parts"]) is list and 0 < len(c["parts"]) <= MAX_PARTS, "MANIFEST_BOUNDS")
    if bundle.plain_size is not None:
        _require((p["size"], p["sha256"]) == (bundle.plain_size, bundle.plain_sha256),
                 "PLAINTEXT_PIN_UNVERIFIED")
    for i, part in enumerate(c["parts"], 1):
        _require(type(part) is dict and set(part) == {"name", "size", "sha256"}
                 and part["name"] == f"{bundle.part_prefix}.part{i:02d}"
                 and _size(part["size"], LIMIT_PART) and _sha(part["sha256"]), "MANIFEST_PARTS")
    _require(sum(part["size"] for part in c["parts"]) == c["size"], "MANIFEST_SIZE")
    return c, p


def _redirect(location):
    _require(type(location) is str and 0 < len(location) <= 8192
             and all(33 <= ord(c) <= 126 and c != "\\" for c in location), "REDIRECT_UNVERIFIED")
    try:
        url = urlsplit(location)
    except ValueError:
        raise Refused("REDIRECT_UNVERIFIED") from None
    _require(url.scheme == "https" and url.netloc in CDN_HOSTS and not url.fragment
             and url.query and url.path.startswith("/github-production-release-asset"), "REDIRECT_UNVERIFIED")
    return url.netloc, url.path + "?" + url.query


class Release:
    def __init__(self, token, *, connection=HTTPSConnection, bundle=SIGLUS_BUNDLE):
        _require(type(token) is str and TOKEN.fullmatch(token) is not None, "TOKEN_UNAVAILABLE")
        _require(bundle in (SIGLUS_BUNDLE, HY_BUNDLE, ENTIS_BUNDLE), "BUNDLE_UNVERIFIED")
        self.bundle = bundle
        self._token = token
        self._connection = connection
        self.deadline = monotonic() + 32 * 60

    def _in_budget(self):
        _require(monotonic() < self.deadline, "SOURCE_TIMEOUT")

    @contextmanager
    def _get(self, host, target, accept):
        self._in_budget()
        _require(host == API or host in CDN_HOSTS, "REDIRECT_UNVERIFIED")
        headers = {"User-Agent": "urgal-private-release-v1", "Accept": accept, "Accept-Encoding": "identity"}
        if host == API:
            headers["Authorization"] = "Bearer " + self._token
            headers["X-GitHub-Api-Version"] = "2022-11-28"
        try:
            conn = self._connection(host, timeout=30)
            try:
                conn.request("GET", target, headers=headers)
                with conn.getresponse() as response:
                    yield response
            finally:
                conn.close()
        except (OSError, HTTPException):
            raise Refused("SOURCE_UNAVAILABLE") from None

    def _read(self, response, size, write, stage):
        _require(response.status == 200 and response.getheader("Content-Encoding") in (None, "identity"),
                 "SOURCE_UNAVAILABLE")
        declared = response.getheader("Content-Length")
        _require(declared is None or declared == str(size), stage)
        remaining = size
        while remaining:
            self._in_budget()
            length = min(BLOCK, remaining)
            chunk = response.read(length)
            _require(type(chunk) is bytes and 0 < len(chunk) <= length, stage)
            write(chunk)
            remaining -= len(chunk)
        self._in_budget()
        _require(response.read(1) == b"", stage)
        self._in_budget()

    def _private_repository(self):
        with self._get(API, f"/repos/{REPOSITORY}", "application/vnd.github+json") as response:
            _require(response.status == 200 and response.getheader("Content-Encoding") in (None, "identity"),
                     "PRIVATE_REPOSITORY_UNAVAILABLE")
            raw = response.read(META_LIMIT + 1)
        _require(type(raw) is bytes and 0 < len(raw) <= META_LIMIT, "PRIVATE_REPOSITORY_METADATA")
        doc = _json(raw)
        _require(type(doc) is dict and doc.get("full_name") == REPOSITORY
                 and doc.get("private") is True and doc.get("visibility") == "private", "PRIVATE_REPOSITORY_REQUIRED")

    def _release_doc(self, target):
        with self._get(API, target, "application/vnd.github+json") as response:
            _require(response.status == 200 and response.getheader("Content-Encoding") in (None, "identity"),
                     "RELEASE_UNAVAILABLE")
            raw = response.read(META_LIMIT + 1)
        _require(type(raw) is bytes and 0 < len(raw) <= META_LIMIT, "RELEASE_METADATA")
        return _json(raw)

    def _asset_rows(self, doc):
        _require(type(doc) is dict and type(doc.get("assets")) is list
                 and 1 < len(doc["assets"]) <= MAX_PARTS + 1, "RELEASE_IDENTITY")
        rows = {}
        ids = set()
        for row in doc["assets"]:
            _require(type(row) is dict, "RELEASE_METADATA")
            name, aid = row.get("name"), row.get("id")
            _require(type(name) is str and name not in rows and _size(aid, 10**16) and aid not in ids
                     and row.get("state") == "uploaded" and _size(row.get("size"), LIMIT_PART)
                     and row.get("url") == f"https://{API}{BASE}/assets/{aid}", "RELEASE_METADATA")
            rows[name] = row
            ids.add(aid)
        return rows

    def assets(self):
        # Preserve the published reader and existing Siglus behavior.
        if self.bundle != SIGLUS_BUNDLE:
            self._private_repository()
        doc = self._release_doc(f"{BASE}/tags/{self.bundle.tag}")
        _require(type(doc) is dict and doc.get("tag_name") == self.bundle.tag
                 and doc.get("draft") is False, "RELEASE_IDENTITY")
        return self._asset_rows(doc)

    def fetch(self, row, size, pin, write, stage):
        _require(row["size"] == size and row.get("digest") in (None, "sha256:" + pin), stage)
        digest = sha256()

        def consume(chunk):
            digest.update(chunk)
            write(chunk)

        with self._get(API, f'{BASE}/assets/{row["id"]}', "application/octet-stream") as response:
            if response.status == 302:
                deferred = _redirect(response.getheader("Location"))
            else:
                deferred = None
                self._read(response, size, consume, stage)
        if deferred is not None:
            # Deliberately a new fixed-host request. No Authorization/cookies at the CDN.
            with self._get(*deferred, "application/octet-stream") as response:
                self._read(response, size, consume, stage)
        _require(digest.hexdigest() == pin, stage)


def _normal_directory(stream):
    # Bound the central directory before ZipFile allocates any member records.
    # Support the ordinary single-volume ZIP64 footer used by large packages.
    size = stream.seek(0, 2)
    _require(22 <= size <= ZIP_LIMIT, "NORMAL_ARCHIVE_UNVERIFIED")
    start = max(0, size - 65557)
    stream.seek(start)
    tail = stream.read(65557)
    at = tail.rfind(b"PK\x05\x06")
    reason = "NORMAL_ARCHIVE_UNVERIFIED"
    _require(0 <= at <= len(tail) - 22, reason)
    _, disk, cd_disk, here, count, length, offset, comment = struct.unpack_from("<4s4H2LH", tail, at)
    end = start + at
    _require(disk == cd_disk == 0 and here == count and at + 22 + comment == len(tail), reason)
    if end >= 20:
        stream.seek(end - 20)
        locator = stream.read(20)
        if locator.startswith(b"PK\x06\x07"):
            _, zip_disk, zip_end, disks = struct.unpack("<4sLQL", locator)
            _require(zip_disk == 0 and disks == 1 and zip_end + 56 == end - 20, reason)
            stream.seek(zip_end)
            sig, record, _, _, a, b, n, total, cd_len, cd_off = struct.unpack("<4sQ2H2L4Q", stream.read(56))
            _require(sig == b"PK\x06\x06" and record == 44 and a == b == 0 and n == total
                     and count in (n, 0xffff) and length in (cd_len, 0xffffffff)
                     and offset in (cd_off, 0xffffffff), reason)
            count, length, offset, end = total, cd_len, cd_off, zip_end
    _require(0 < count <= NORMAL_ENTRY_LIMIT and count * 46 <= length <= NORMAL_DIRECTORY_LIMIT
             and offset + length == end, reason)
    return count, offset


def _normal_name(raw, directory):
    path = tuple((raw[:-1] if directory else raw).split("/"))
    _require(1 <= len(path) <= 32 and len(raw.encode("utf-8")) <= 1024
             and all(part not in ("", ".", "..") and not part.endswith((".", " "))
                     and not re.fullmatch(r"CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|COM[1-9¹²³]|LPT[1-9¹²³]",
                                          part.split(".", 1)[0].rstrip(" ").upper())
                     and all(ord(ch) >= 32 and ord(ch) != 127 and ch not in '\\<>:"|?*' for ch in part)
                     for part in path), "NORMAL_ARCHIVE_UNSAFE")
    return path, tuple(unicodedata.normalize("NFC", p).casefold() for p in path)


def _normal_name_extra(extra, raw, name):
    # Some tools prefer a Unicode Path extra-field name over the header name.
    # A path identity must not depend on which spelling a ZIP reader chooses.
    while extra:
        _require(len(extra) >= 4, "NORMAL_ARCHIVE_UNSAFE")
        tag, length = struct.unpack_from("<HH", extra)
        _require(length <= len(extra) - 4, "NORMAL_ARCHIVE_UNSAFE")
        data, extra = extra[4:4 + length], extra[4 + length:]
        if tag == 0x7075:
            _require(length >= 5 and data[0] == 1
                     and int.from_bytes(data[1:5], "little") == zlib.crc32(raw)
                     and data[5:].decode("utf-8") == name, "NORMAL_ARCHIVE_UNSAFE")


def _siglus_normal_candidate(stream, *, stage=None):
    """Existing authenticated ZIP only: return a unique structural pair, not installation proof."""
    try:
        count, central = _normal_directory(stream)
        with warnings.catch_warnings():
            warnings.simplefilter("error", UserWarning)
            bundle = zipfile.ZipFile(stream)
        with bundle:
            infos = sorted(bundle.infolist(), key=lambda row: row.header_offset)
            _require(len(infos) == count and bundle.start_dir == central, "NORMAL_ARCHIVE_UNVERIFIED")
            seen, entries, files = {}, set(), {}
            expanded = local_metadata = 0
            for i, info in enumerate(infos):
                directory = info.is_dir()
                raw = info.orig_filename
                path, key = _normal_name(raw, directory)
                mode = stat.S_IFMT(info.external_attr >> 16) if info.create_system == 3 else 0
                _require(raw == info.filename and key not in entries and mode in (0, stat.S_IFDIR if directory else stat.S_IFREG)
                         and not info.external_attr & 0x400  # Windows reparse point
                         and (not info.external_attr & 0x10 or directory)
                         and info.volume == 0 and not info.flag_bits & 0x41
                         and info.compress_type in (zipfile.ZIP_STORED, zipfile.ZIP_DEFLATED)
                         and (not directory or not info.file_size), "NORMAL_ARCHIVE_UNSAFE")
                entries.add(key)
                for end in range(1, len(path) + 1):
                    prefix = (path[:end], end < len(path) or directory)
                    _require(seen.setdefault(key[:end], prefix) == prefix, "NORMAL_ARCHIVE_UNSAFE")
                expanded += info.file_size
                # Read only each local-header metadata (never open or decompress a
                # member). An authenticated archive can still have conflicting
                # local and central names, duplicate offsets or unsafe metadata.
                next_header = infos[i + 1].header_offset if i + 1 < count else central
                _require(0 <= info.header_offset <= next_header - 30 <= central - 30
                         and 0 <= info.compress_size and 0 <= info.file_size
                         and expanded <= ZIP_LIMIT * 4, "NORMAL_ARCHIVE_UNSAFE")
                stream.seek(info.header_offset)
                sig, _, flags, method, _, _, _, _, _, namesize, extrasize = struct.unpack("<4s5H3L2H", stream.read(30))
                _require(sig == b"PK\x03\x04" and flags == info.flag_bits and method == info.compress_type
                         and 0 < namesize <= 1024 and info.header_offset + 30 + namesize + extrasize
                         + info.compress_size <= next_header, "NORMAL_ARCHIVE_UNSAFE")
                local_metadata += 30 + namesize + extrasize
                _require(local_metadata <= NORMAL_DIRECTORY_LIMIT, "NORMAL_ARCHIVE_UNSAFE")
                local_raw = stream.read(namesize)
                _require(local_raw.decode("utf-8" if flags & 0x800 else "cp437") == raw,
                         "NORMAL_ARCHIVE_UNSAFE")
                _normal_name_extra(stream.read(extrasize), local_raw, raw)
                _normal_name_extra(info.extra, local_raw, raw)
                if not directory and info.file_size:
                    files[key] = path
            pairs = []
            for key, runtime in files.items():
                data = key[:-1]
                if len(data) < 1 or data[-1] != "data" or key[-1] != "siglusengine.exe":
                    continue
                if not all(data + (name,) in files for name in ("scene.pck", "gameexe.dat")):
                    continue
                # Start.exe must be a separate ancestor-rooted entry, not a
                # launcher/runtime guessed from arbitrary matching basenames.
                for length in range(len(data)):
                    entry = data[:length] + ("start.exe",)
                    if entry in files:
                        pairs.append((files[entry], runtime))
                        _require(len(pairs) == 1, "NORMAL_ENTRY_AMBIGUOUS")
            _require(len(pairs) == 1, "NORMAL_ENTRY_MISSING")
            return _stage_direct_inner(bundle, infos, pairs[0], stage) if stage is not None else pairs[0]
    except Refused:
        raise
    except (OSError, ValueError, struct.error, zipfile.BadZipFile, NotImplementedError, OverflowError, Warning):
        raise Refused("NORMAL_ARCHIVE_UNVERIFIED") from None


def _stage_direct_inner(bundle, infos, pair, destination):
    # The authenticated, explicitly requested direct-run mode alone stages
    # the original installation subtree. Preserve surrounding dependencies
    # and the exact case-preserved inner path; never repair/replace config.
    base = pair[0][:-1]
    selected = [(info, _normal_name(info.orig_filename, info.is_dir())[0]) for info in infos]
    selected = [(info, path) for info, path in selected if path[:len(base)] == base]
    total = sum(info.file_size for info, _ in selected)
    _require(0 < total <= ZIP_LIMIT * 4 and shutil.disk_usage(destination.parent).free >= total + (64 << 20),
             "NORMAL_STAGE_SPACE")
    destination.mkdir(mode=0o700)
    digest = None
    for info, path in selected:
        target = destination.joinpath(*path)
        _require(target.is_relative_to(destination), "NORMAL_ARCHIVE_UNSAFE")
        if info.is_dir():
            target.mkdir(mode=0o700, parents=True, exist_ok=True)
            continue
        target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        _require(target.parent.resolve(strict=True) == target.parent, "NORMAL_ARCHIVE_UNSAFE")
        current = sha256() if path == pair[1] else None
        remaining = info.file_size
        with bundle.open(info) as reader, _private_file(target) as writer:
            while remaining:
                data = reader.read(min(BLOCK, remaining))
                _require(0 < len(data) <= remaining and writer.write(data) == len(data), "NORMAL_STAGE_UNVERIFIED")
                if current is not None:
                    current.update(data)
                remaining -= len(data)
            _require(reader.read(1) == b"", "NORMAL_STAGE_UNVERIFIED")
        if current is not None:
            digest = current.hexdigest()
    target = destination.joinpath(*pair[1])
    _require(digest is not None and target.is_file() and target.resolve(strict=True) == target,
             "NORMAL_STAGE_UNVERIFIED")
    return target, digest


def _private_file(path):
    # New, exclusive files in a fresh private runner workspace. O_EXCL
    # refuses existing names on Windows; retain NOFOLLOW on POSIX.
    flags = os.O_RDWR | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_BINARY", 0)
    return os.fdopen(os.open(path, flags, 0o600), "w+b")


def _decrypt(ciphertext, pending, plain, password, *, siglus_preflight=False):
    # Imported only after main has removed all private values from the environment.
    from py7zr import SevenZipFile
    from py7zr.exceptions import PasswordRequired
    from py7zr.io import Py7zIO, WriterFactory

    try:
        try:
            with SevenZipFile(ciphertext, "r") as unkeyed:
                unkeyed.list()
        except PasswordRequired:
            pass
        else:
            raise Refused("UNENCRYPTED_HEADER")

        with _private_file(pending) as stream:
            class Writer(Py7zIO):
                def __init__(self):
                    self.written = 0
                    self.digest = sha256()

                def write(self, data):
                    _require(stream.tell() == self.written and self.written + len(data) <= plain["size"],
                             "PLAINTEXT_BOUNDS")
                    n = stream.write(data)
                    _require(n == len(data), "PRIVATE_WORKSPACE")
                    self.written += n
                    self.digest.update(data)
                    return n

                def read(self, size=None):
                    return stream.read(-1 if size is None else size)

                def seek(self, offset, whence=0):
                    return stream.seek(offset, whence)

                def flush(self):
                    stream.flush()

                def size(self):
                    return self.written

            class Factory(WriterFactory):
                def create(self, name):
                    _require(name == plain["name"] and self.product is None, "ARCHIVE_LAYOUT")
                    self.product = Writer()
                    return self.product

            factory = Factory()
            factory.product = None
            with SevenZipFile(ciphertext, "r", password=password, max_extract_size=plain["size"]) as archive:
                listing = archive.list()
                _require(archive.needs_password() and "7zAES" in archive.archiveinfo().method_names
                         and len(listing) == 1, "ARCHIVE_LAYOUT")
                member = listing[0]
                _require(member.filename == plain["name"] and member.is_file and not member.is_symlink
                         and member.uncompressed == plain["size"], "ARCHIVE_LAYOUT")
                archive.extract(targets=[plain["name"]], factory=factory)
            _require(factory.product is not None and factory.product.size() == plain["size"]
                     and factory.product.digest.hexdigest() == plain["sha256"], "PLAINTEXT_UNVERIFIED")
            stream.flush()
            stream.seek(0)
            _require(zipfile.is_zipfile(stream), "PLAINTEXT_NOT_ZIP")
            if siglus_preflight:
                _siglus_normal_candidate(stream)
    except Refused:
        raise
    except Exception:
        # py7zr error text can contain member/provider details; expose no traceback.
        raise Refused("ARCHIVE_UNVERIFIED") from None


def prepare(release, manifest_pin, password, workspace, *, siglus_preflight=False, siglus_inner=False):
    _require(not (siglus_preflight or siglus_inner) or release.bundle == SIGLUS_BUNDLE,
             "BUNDLE_UNVERIFIED")
    _require(_sha(manifest_pin), "MANIFEST_PIN_UNAVAILABLE")
    _require(type(password) is str and 0 < len(password) <= 1024 and "\0" not in password, "PASSWORD_UNAVAILABLE")
    assets = release.assets()
    manifest = assets.get("manifest.json")
    _require(manifest is not None and _size(manifest["size"], MANIFEST_LIMIT), "MANIFEST_UNAVAILABLE")
    raw = bytearray()
    release.fetch(manifest, manifest["size"], manifest_pin, raw.extend, "MANIFEST_UNVERIFIED")
    encrypted, plain = _parse_manifest(bytes(raw), release.bundle)
    parts = encrypted["parts"]
    _require(set(assets) == {"manifest.json", *(p["name"] for p in parts)}, "RELEASE_ASSETS")
    _require(shutil.disk_usage(workspace.parent).free >= encrypted["size"] + plain["size"] + (8 << 20),
             "PRIVATE_WORKSPACE_SPACE")
    workspace.mkdir(mode=0o700)  # Fail closed if this fixed workspace already exists.
    try:
        with TemporaryDirectory(dir=workspace) as tmp:
            stage = Path(tmp)
            sealed, pending = stage / "ciphertext.7z", stage / "pending.zip"
            digest = sha256()
            with _private_file(sealed) as ciphertext:
                def append(part):
                    try:
                        _require(ciphertext.write(part) == len(part), "PRIVATE_WORKSPACE")
                    except OSError:
                        raise Refused("PRIVATE_WORKSPACE") from None
                    digest.update(part)

                for part in parts:
                    release.fetch(assets[part["name"]], part["size"], part["sha256"], append, "PART_UNVERIFIED")
                _require(ciphertext.tell() == encrypted["size"] and digest.hexdigest() == encrypted["sha256"],
                         "CIPHERTEXT_UNVERIFIED")
            _decrypt(sealed, pending, plain, password, siglus_preflight=siglus_preflight)
            os.replace(pending, workspace / "payload.zip")  # Same private filesystem.
        if siglus_inner:
            payload = workspace / "payload.zip"
            with payload.open("rb") as stream:
                _require(os.fstat(stream.fileno()).st_size == plain["size"]
                         and sha256_file(stream) == plain["sha256"], "PLAINTEXT_UNVERIFIED")
                target, pin = _siglus_normal_candidate(stream, stage=workspace / "install")
            payload.unlink()
            return len(parts), target, pin
        return len(parts)
    except BaseException:
        shutil.rmtree(workspace)
        raise


def sha256_file(stream):
    digest = sha256()
    while chunk := stream.read(BLOCK):
        digest.update(chunk)
    return digest.hexdigest()


def _run_direct(target, pin):
    # -I normally excludes the script directory. Only the checked-in
    # trusted runtime_compare source is admitted, never the game directory.
    source = str(Path(__file__).resolve().parent / "runtime_compare")
    sys.path.insert(0, source)
    try:
        from run_siglus_inner_direct import run_direct
        return run_direct(target, pin)
    finally:
        sys.path.remove(source)


def _run_port(target, workspace):
    source = Path(__file__).resolve().parent
    scratch = Path(os.environ["RUNNER_TEMP"]).resolve(strict=True)
    godot = scratch / "urgal-siglus-port-build/godot/Godot_v4.7-stable_win64.exe"
    runtime = str(source / "runtime_compare")
    sys.path.insert(0, runtime)
    try:
        from run_siglus_inner_direct import run_port
        return run_port(godot, source.parent, target.parent, workspace / "port-session")
    finally:
        sys.path.remove(runtime)


def _run_pair(target, pin, workspace):
    source = Path(__file__).resolve().parent
    scratch = Path(os.environ['RUNNER_TEMP']).resolve(strict=True)
    godot = scratch / 'urgal-siglus-port-build/godot/Godot_v4.7-stable_win64_console.exe'
    project = source.parent
    try:
        commit, tree = subprocess.check_output(
            ['git', '-C', str(project), 'show', '-s', '--format=%H%n%T', 'HEAD'],
            stderr=subprocess.DEVNULL, timeout=10).decode('ascii').splitlines()
    except (OSError, subprocess.SubprocessError, ValueError):
        raise Refused('SIGLUS_PAIR_IMAGE_UNVERIFIED') from None
    _require(commit == os.environ.get('GITHUB_SHA') and re.fullmatch(r'[0-9a-f]{40}', commit)
             and re.fullmatch(r'[0-9a-f]{40}', tree), 'SIGLUS_PAIR_IMAGE_UNVERIFIED')
    runtime = str(source / 'runtime_compare')
    sys.path.insert(0, runtime)
    try:
        from run_siglus_inner_direct import run_pair
        from run_siglus_paired_owned import pair_observed, valid_pair_result
        receipt = run_pair(target, pin, godot, project, workspace, tree)
        _require(valid_pair_result(receipt), 'SIGLUS_PAIR_WORKER_UNAVAILABLE')
        return receipt, pair_observed(receipt)
    finally:
        sys.path.remove(runtime)


def _trusted_main(env):
    owner = env.get("GITHUB_REPOSITORY_OWNER")
    _require(env.get("GITHUB_REPOSITORY") == "SMlc666/urgal"
             and env.get("GITHUB_REF") == "refs/heads/main"
             and env.get("GITHUB_EVENT_NAME") == "workflow_dispatch"
             and env.get("GITHUB_WORKFLOW_REF") == WORKFLOW_REF
             and owner == "SMlc666" and env.get("GITHUB_ACTOR") == owner
             and env.get("GITHUB_TRIGGERING_ACTOR") == owner, "TRUSTED_MAIN_REQUIRED")


def main():
    started = monotonic()
    token = os.environ.pop(TOKEN_ENV, "")
    password = os.environ.pop(PASSWORD_ENV, "")
    manifest_pin = os.environ.pop(MANIFEST_ENV, "")
    preflight = os.environ.pop(SIGLUS_PREFLIGHT_ENV, "")
    direct = os.environ.pop(SIGLUS_INNER_ENV, "")
    port_mode = os.environ.pop(SIGLUS_PORT_ENV, "")
    pair_mode = os.environ.pop(SIGLUS_PAIR_ENV, "")
    siglus = preflight == "true"
    inner = direct == "true"
    port = port_mode == "true"
    pair = pair_mode == "true"
    launch = inner or port or pair
    label = "SIGLUS_PAIRED=" if pair else "SIGLUS_PORT_NORMAL=" if port else "SIGLUS_INNER_DIRECT="
    try:
        _trusted_main(os.environ)
        _require(preflight in ("", "false", "true"), "NORMAL_PREFLIGHT_MODE")
        _require(all(option in ("", "false", "true") for option in (direct, port_mode, pair_mode))
                 and sum((siglus, inner, port, pair)) <= 1, "NORMAL_INNER_MODE")
        _require(not launch or os.name == "nt", "NORMAL_INNER_REQUIRES_WINDOWS")
        scratch = Path(os.environ["RUNNER_TEMP"])
        _require(scratch.is_absolute() and scratch.is_dir() and not scratch.is_symlink(), "PRIVATE_WORKSPACE")
        workspace = (scratch.resolve(strict=True) if launch else scratch) / WORKSPACE
        if launch:
            prepared = False
            try:
                count, target, pin = prepare(Release(token), manifest_pin, password, workspace, siglus_inner=True)
                prepared = True
                if pair:
                    receipt, observed = _run_pair(target, pin, workspace)
                else:
                    receipt = _run_port(target, workspace) if port else _run_direct(target, pin)
            finally:
                if prepared:
                    try:
                        shutil.rmtree(workspace)
                    except OSError:
                        raise Refused("NORMAL_INNER_CLEANUP_UNVERIFIED") from None
            if pair:
                print(f"{label}{receipt} parts={count} duration_ms={round((monotonic() - started) * 1000)}")
                return 0 if observed else 2
            created = receipt.startswith("process_created ")
            if not created:
                receipt += " frame=not_observed"
            print(f"{label}{receipt} parts={count} duration_ms={round((monotonic() - started) * 1000)} comparison=not_run")
            if port:
                return 0 if (receipt.startswith("process_created identity=verified window=visible ")
                             and " state=running_at_cutoff exit_code=none " in receipt
                             and receipt.endswith(" launch=running")) else 2
            return 0 if created else 2
        count = prepare(Release(token), manifest_pin, password, workspace, siglus_preflight=siglus)
        receipt = ("SIGLUS_NORMAL_PREFLIGHT=ENTRY_METADATA_CANDIDATE startup=not_run comparison=not_run"
                   if siglus else "PRIVATE_ASSET=VERIFIED")
        print(f"{receipt} parts={count} duration_ms={round((monotonic() - started) * 1000)}")
        return 0
    except Refused as error:
        print(label + str(error) + " frame=not_observed comparison=not_run"
              if launch else "SIGLUS_NORMAL_PREFLIGHT=" + str(error) + " startup=not_run comparison=not_run"
              if siglus else "PRIVATE_ASSET=" + str(error))
    except Exception:
        print(label + "UNAVAILABLE frame=not_observed comparison=not_run"
              if launch else "SIGLUS_NORMAL_PREFLIGHT=UNAVAILABLE startup=not_run comparison=not_run"
              if siglus else "PRIVATE_ASSET=UNAVAILABLE")
    return 2


def _native_profile_bundle(env, platform):
    owner = env.get("GITHUB_REPOSITORY_OWNER")
    _require(platform == "nt" and env.get("GITHUB_ACTIONS") == "true"
             and env.get("GITHUB_REPOSITORY") == "SMlc666/urgal"
             and env.get("GITHUB_REF") == "refs/heads/main"
             and env.get("GITHUB_EVENT_NAME") == "workflow_dispatch"
             and env.get("GITHUB_WORKFLOW_REF") == NATIVE_WORKFLOW_REF
             and owner == "SMlc666" and env.get("GITHUB_ACTOR") == owner
             and env.get("GITHUB_TRIGGERING_ACTOR") == owner, "TRUSTED_NATIVE_MAIN_REQUIRED")
    profile, hy, entis = (env.get(k) for k in ("GAME_PROFILE", "HY_RHYTHM_SOURCE", "ENTIS_CONFIG_SOURCE"))
    if profile in ("hy-sr-rhythm-natural", "hy-sr-paired-natural", "hy-sr-title-explore") and (hy, entis) == ("private-release", "drive"):
        return HY_BUNDLE
    if profile in ("entis-yosuga-config", "entis-yosuga-first-dialogue", "entis-yosuga-original-led") and (hy, entis) == ("third", "private-release"):
        return ENTIS_BUNDLE
    raise Refused("NATIVE_PROFILE_BUNDLE_UNVERIFIED")


def native_profile_main(*, platform=None):
    """Stage only the exact verified ZIP for the existing owned native workflow."""
    started = monotonic()
    token = os.environ.pop(TOKEN_ENV, "")
    password = os.environ.pop(PASSWORD_ENV, "")
    manifest_pin = os.environ.pop(MANIFEST_ENV, "")
    try:
        bundle = _native_profile_bundle(os.environ, os.name if platform is None else platform)
        scratch = Path(os.environ["RUNNER_TEMP"])
        _require(scratch.is_absolute() and scratch.is_dir() and not scratch.is_symlink(), "PRIVATE_WORKSPACE")
        workspace = scratch.resolve(strict=True) / WORKSPACE
        count = prepare(Release(token, bundle=bundle), manifest_pin, password, workspace)
        print(f"PRIVATE_PROFILE_ASSET=VERIFIED parts={count} duration_ms={round((monotonic() - started) * 1000)}")
        return 0
    except Refused as error:
        print("PRIVATE_PROFILE_ASSET=" + str(error))
    except Exception:
        print("PRIVATE_PROFILE_ASSET=UNAVAILABLE")
    return 2


if __name__ == "__main__":
    if sys.argv[1:] == ["native-profile"]:
        raise SystemExit(native_profile_main())
    raise SystemExit(main())
