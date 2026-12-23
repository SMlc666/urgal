#!/usr/bin/env python3
"""Verify one owner-approved private Release; never execute or open the inner ZIP's members."""
from contextlib import contextmanager
from hashlib import sha256
from http.client import HTTPException, HTTPSConnection
import json
import os
from pathlib import Path
import re
import shutil
from tempfile import TemporaryDirectory
from time import monotonic
from urllib.parse import urlsplit
import zipfile

REPOSITORY = "SMlc666/urgal-private-assets"
TAG = "bundle-01-20261223"
API = "api.github.com"
CDN_HOSTS = {"release-assets.githubusercontent.com", "objects.githubusercontent.com"}
BASE = f"/repos/{REPOSITORY}/releases"
WORKSPACE = "urgal-private-assets-verified-v1"
WORKFLOW_REF = "SMlc666/urgal/.github/workflows/verify-private-asset-release.yml@refs/heads/main"
TOKEN_ENV = "URGAL_PRIVATE_ASSETS_TOKEN"
PASSWORD_ENV = "URGAL_PRIVATE_ASSETS_PASSWORD"
MANIFEST_ENV = "URGAL_PRIVATE_ASSETS_MANIFEST_SHA256"
LIMIT_PART = 600 << 20
MAX_PARTS = 16
ZIP_LIMIT = 12 << 30
BLOCK = 1 << 20
META_LIMIT = 1 << 17
MANIFEST_LIMIT = 1 << 14
DIGEST = re.compile(r"[0-9a-f]{64}\Z")
TOKEN = re.compile(r"github_pat_[A-Za-z0-9_]{24,400}\Z")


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


def _parse_manifest(raw):
    m = _json(raw)
    _require(type(m) is dict and set(m) == {"schema", "repository", "tag", "ciphertext", "plaintext"}
             and type(m["schema"]) is int and m["schema"] == 1
             and (m["repository"], m["tag"]) == (REPOSITORY, TAG), "MANIFEST_IDENTITY")
    c, p = m["ciphertext"], m["plaintext"]
    _require(type(c) is dict and set(c) == {"size", "sha256", "parts"}
             and type(p) is dict and set(p) == {"name", "size", "sha256"}, "MANIFEST_SHAPE")
    _require(p["name"] == "payload.zip" and _size(p["size"], ZIP_LIMIT) and _sha(p["sha256"])
             and _size(c["size"], MAX_PARTS * LIMIT_PART) and _sha(c["sha256"])
             and type(c["parts"]) is list and 0 < len(c["parts"]) <= MAX_PARTS, "MANIFEST_BOUNDS")
    for i, part in enumerate(c["parts"], 1):
        _require(type(part) is dict and set(part) == {"name", "size", "sha256"}
                 and part["name"] == f"bundle-01.7z.part{i:02d}"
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
    def __init__(self, token, *, connection=HTTPSConnection):
        _require(type(token) is str and TOKEN.fullmatch(token) is not None, "TOKEN_UNAVAILABLE")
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

    def assets(self):
        with self._get(API, f"{BASE}/tags/{TAG}", "application/vnd.github+json") as response:
            _require(response.status == 200 and response.getheader("Content-Encoding") in (None, "identity"),
                     "RELEASE_UNAVAILABLE")
            raw = response.read(META_LIMIT + 1)
        _require(type(raw) is bytes and 0 < len(raw) <= META_LIMIT, "RELEASE_METADATA")
        doc = _json(raw)
        _require(type(doc) is dict and doc.get("tag_name") == TAG and doc.get("draft") is False
                 and type(doc.get("assets")) is list and 1 < len(doc["assets"]) <= MAX_PARTS + 1,
                 "RELEASE_IDENTITY")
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


def _private_file(path):
    return os.fdopen(os.open(path, os.O_RDWR | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600), "w+b")


def _decrypt(ciphertext, pending, plain, password):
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
    except Refused:
        raise
    except Exception:
        # py7zr error text can contain member/provider details; expose no traceback.
        raise Refused("ARCHIVE_UNVERIFIED") from None


def prepare(release, manifest_pin, password, workspace):
    _require(_sha(manifest_pin), "MANIFEST_PIN_UNAVAILABLE")
    _require(type(password) is str and 0 < len(password) <= 1024 and "\0" not in password, "PASSWORD_UNAVAILABLE")
    assets = release.assets()
    manifest = assets.get("manifest.json")
    _require(manifest is not None and _size(manifest["size"], MANIFEST_LIMIT), "MANIFEST_UNAVAILABLE")
    raw = bytearray()
    release.fetch(manifest, manifest["size"], manifest_pin, raw.extend, "MANIFEST_UNVERIFIED")
    encrypted, plain = _parse_manifest(bytes(raw))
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
            _decrypt(sealed, pending, plain, password)
            os.replace(pending, workspace / "payload.zip")  # Same private filesystem.
        return len(parts)
    except BaseException:
        shutil.rmtree(workspace)
        raise


def main():
    started = monotonic()
    token = os.environ.pop(TOKEN_ENV, "")
    password = os.environ.pop(PASSWORD_ENV, "")
    manifest_pin = os.environ.pop(MANIFEST_ENV, "")
    try:
        owner = os.environ.get("GITHUB_REPOSITORY_OWNER")
        _require(os.environ.get("GITHUB_REPOSITORY") == "SMlc666/urgal"
                 and os.environ.get("GITHUB_REF") == "refs/heads/main"
                 and os.environ.get("GITHUB_EVENT_NAME") == "workflow_dispatch"
                 and os.environ.get("GITHUB_WORKFLOW_REF") == WORKFLOW_REF
                 and owner == "SMlc666" and os.environ.get("GITHUB_ACTOR") == owner
                 and os.environ.get("GITHUB_TRIGGERING_ACTOR") == owner, "TRUSTED_MAIN_REQUIRED")
        scratch = Path(os.environ["RUNNER_TEMP"])
        _require(scratch.is_absolute() and scratch.is_dir() and not scratch.is_symlink(), "PRIVATE_WORKSPACE")
        count = prepare(Release(token), manifest_pin, password, scratch / WORKSPACE)
        print(f"PRIVATE_ASSET=VERIFIED parts={count} duration_ms={round((monotonic() - started) * 1000)}")
        return 0
    except Refused as error:
        print("PRIVATE_ASSET=" + str(error))
    except Exception:
        print("PRIVATE_ASSET=UNAVAILABLE")
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
