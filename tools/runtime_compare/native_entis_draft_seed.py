"""One-time, owner-selected import of exactly two draft release ciphertext parts."""
from contextlib import contextmanager
import hashlib
from http.client import HTTPException, HTTPSConnection
import json
from pathlib import Path
import re
import time
from urllib.parse import urlsplit

from native_hy_cache import CacheRefused, OVERHEAD, decrypt
from stage_entis_original import ZIP_SHA256, ZIP_SIZE

API_HOST = "api.github.com"
API_REPO = "/repos/SMlc666/urgal/releases"
STORAGE_HOSTS = {"release-assets.githubusercontent.com", "objects.githubusercontent.com"}
STORAGE_PATH = re.compile(r"/github-production-release-asset(?:-[a-f0-9]+)?/[0-9]+/[A-Za-z0-9-]+\Z")
PART_NAMES = ("entis-cache-seed.gpg.part-01", "entis-cache-seed.gpg.part-02")
PART_CAP = 2_000_000_000
BLOCK = 1024 * 1024


def _manifest(value):
    if not 0 < len(value) < 1024:
        raise CacheRefused("DRAFT_MANIFEST_UNVERIFIED")
    try:
        data = json.loads(value)
        if type(data) is not dict or set(data) != {"release", "parts"}:
            raise ValueError()
        release, items = data["release"], data["parts"]
        if type(release) is not int or not 0 < release < 10**16 or type(items) is not list or len(items) != 2:
            raise ValueError()
        parts = []
        for item in items:
            if type(item) is not dict or set(item) != {"id", "sha256"}:
                raise ValueError()
            asset_id, sha = item["id"], item["sha256"]
            if (type(asset_id) is not int or not 0 < asset_id < 10**16 or type(sha) is not str
                    or not re.fullmatch(r"[0-9a-f]{64}", sha)):
                raise ValueError()
            parts.append((asset_id, sha))
        if parts[0][0] == parts[1][0]:
            raise ValueError()
    except (TypeError, ValueError):
        raise CacheRefused("DRAFT_MANIFEST_UNVERIFIED") from None
    return release, parts


def _storage_target(value):
    if (type(value) is not str or not 0 < len(value) < 8192 or "\\" in value
            or any(not 33 <= ord(c) <= 126 for c in value)):
        raise CacheRefused("DRAFT_REDIRECT_UNVERIFIED")
    try:
        url = urlsplit(value)
    except ValueError:
        raise CacheRefused("DRAFT_REDIRECT_UNVERIFIED") from None
    if (url.scheme != "https" or url.netloc not in STORAGE_HOSTS or url.fragment
            or not url.query or not STORAGE_PATH.fullmatch(url.path)):
        raise CacheRefused("DRAFT_REDIRECT_UNVERIFIED")
    return url.netloc, url.path + "?" + url.query


@contextmanager
def _request(host, target, *, token=None, accept="application/octet-stream"):
    if host == API_HOST:
        if not token:
            raise CacheRefused("DRAFT_TOKEN_UNAVAILABLE")
    elif host not in STORAGE_HOSTS or token is not None:
        raise CacheRefused("DRAFT_REDIRECT_UNVERIFIED")
    headers = {"Accept": accept, "Accept-Encoding": "identity", "User-Agent": "urgal-native-cache"}
    if token is not None:
        headers.update({"Authorization": "Bearer " + token, "X-GitHub-Api-Version": "2022-11-28"})
    conn = HTTPSConnection(host, timeout=40)
    try:
        # Deliberately no automatic redirect, proxy, cookies, or credential relay.
        conn.request("GET", target, headers=headers)
        with conn.getresponse() as resp:
            yield resp
    except (HTTPException, OSError):
        raise CacheRefused("DRAFT_TRANSPORT_UNVERIFIED") from None
    finally:
        conn.close()


def _mode_and_sizes(release_id, parts, token):
    with _request(API_HOST, f"{API_REPO}/{release_id}", token=token, accept="application/vnd.github+json") as response:
        print(f"ENTIS_DRAFT_METADATA=http:{response.status}", flush=True)
        if response.status != 200:
            raise CacheRefused("DRAFT_METADATA_UNAVAILABLE")
        raw = response.read(262145)
    try:
        data = json.loads(raw)
        if (len(raw) > 262144 or type(data) is not dict or data.get("id") != release_id
                or data.get("draft") is not True or data.get("published_at") is not None
                or type(data.get("assets")) is not list or len(data["assets"]) != 2):
            raise ValueError()
        by_id = {item["id"]: item for item in data["assets"]}
        sizes = []
        for (asset_id, sha), name in zip(parts, PART_NAMES):
            item = by_id[asset_id]
            size = item["size"]
            if (item["name"] != name or item["state"] != "uploaded" or type(size) is not int
                    or not 0 < size < PART_CAP or item.get("digest") not in (None, "sha256:" + sha)
                    or item.get("url") != f"https://{API_HOST}{API_REPO}/assets/{asset_id}"):
                raise ValueError()
            sizes.append(size)
        if not ZIP_SIZE < sum(sizes) <= ZIP_SIZE + OVERHEAD:
            raise ValueError()
    except (KeyError, TypeError, ValueError):
        raise CacheRefused("DRAFT_METADATA_UNVERIFIED") from None
    return sizes


def _read_part(resp, target, size, sha, deadline):
    if resp.status != 200 or resp.getheader("Content-Encoding") not in (None, "identity"):
        raise CacheRefused("DRAFT_PART_UNAVAILABLE")
    length = resp.getheader("Content-Length")
    if length is not None and length != str(size):
        raise CacheRefused("DRAFT_PART_UNVERIFIED")
    remaining, hasher = size, hashlib.sha256()
    while remaining:
        if time.monotonic() >= deadline:
            raise CacheRefused("DRAFT_PART_TIMEOUT")
        block = resp.read(min(remaining, BLOCK))
        if not block:
            raise CacheRefused("DRAFT_PART_UNVERIFIED")
        remaining -= len(block)
        target.write(block)
        hasher.update(block)
    if resp.read(1) or hasher.hexdigest() != sha:
        raise CacheRefused("DRAFT_PART_UNVERIFIED")


def _fetch_part(asset, target, size, sha, token, deadline):
    with _request(API_HOST, f"{API_REPO}/assets/{asset}", token=token) as response:
        if response.status == 200:
            _read_part(response, target, size, sha, deadline)
            return
        if response.status != 302:
            print(f"ENTIS_DRAFT_ASSET=http:{response.status}", flush=True)
            raise CacheRefused("DRAFT_PART_UNAVAILABLE")
        host, location = _storage_target(response.getheader("Location"))
    # A new fetch, on a fixed provider storage host, with no authorization header.
    with _request(host, location) as response:
        _read_part(response, target, size, sha, deadline)


def import_zip(root, archive, value, token, seed_key):
    if not re.fullmatch(r"[A-Za-z0-9_.-]{20,200}", token):
        raise CacheRefused("DRAFT_TOKEN_UNAVAILABLE")
    release, parts = _manifest(value)
    sizes = _mode_and_sizes(release, parts, token)
    deadline = time.monotonic() + 750
    combined = root / "entis-draft-source.gpg"
    with combined.open("xb") as out:
        for index, ((asset, sha), size) in enumerate(zip(parts, sizes), 1):
            _fetch_part(asset, out, size, sha, token, deadline)
            print(f"ENTIS_DRAFT_PART={index}:VERIFIED", flush=True)
    decrypt(combined, archive, seed_key, size=ZIP_SIZE, digest=ZIP_SHA256)
    combined.unlink()
    print("ENTIS_DRAFT_ARCHIVE=AUTHENTICATED", flush=True)
