#!/usr/bin/env python3
"""One-time verified private Release seeding; never opens ZIP members."""
from hashlib import sha256
from http.client import HTTPException, HTTPSConnection
import json
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
from tempfile import TemporaryDirectory
from time import sleep
from urllib.parse import quote

sys.path.insert(0, str(Path(__file__).resolve().parent))
import private_release_assets as v
import pack_private_assets as packer
sys.path.pop(0)

WRITE_ENV = "URGAL_PRIVATE_ASSETS_WRITE_TOKEN"
TRANSIT_ID_ENV = "URGAL_PRIVATE_ASSETS_TRANSIT_RELEASE_ID"
TRANSIT_PIN_ENV = "URGAL_PRIVATE_ASSETS_TRANSIT_MANIFEST_SHA256"
TRANSIT_KEY_ENV = "URGAL_PRIVATE_ASSETS_TRANSIT_PASSWORD"
FAMILY_ENV = "URGAL_PRIVATE_ASSETS_SEED_BUNDLE"
SOURCE_ENV = "URGAL_PRIVATE_ASSETS_SEED_SOURCE"
DRIVE_ID_ENV = "URGAL_PRIVATE_ASSETS_DRIVE_FILE_ID"
DRIVE_ID = re.compile(r"[A-Za-z0-9_-]{20,120}\Z")
DRIVE_TIMEOUT = 14 * 60
UPLOAD_BACKOFF = (1, 3, 5)  # Three attempts total, including the first request.
MAX_UPLOAD_RETRY_AFTER = 30
WORKSPACE = "urgal-private-seed-v1"
UPLOADS = "uploads.github.com"


def _bundle(bundle):
    v._require(bundle in (v.HY_BUNDLE, v.ENTIS_BUNDLE), "BUNDLE_UNVERIFIED")
    return bundle


def _tag(bundle, transit):
    return _bundle(bundle).tag + ("-transit" if transit else "")


def _password(value):
    v._require(type(value) is str and 0 < len(value) <= 1024 and "\0" not in value, "PASSWORD_UNAVAILABLE")


def _snapshot(rows):
    return tuple(sorted((name, row["id"], row["size"], row.get("digest")) for name, row in rows.items()))


class _TransientUpload(Exception):
    def __init__(self, category, delay=0):
        self.category, self.delay = category, delay


class Draft(v.Release):
    """The published reader stays draft=False; only this exact known draft is admitted."""
    def __init__(self, token, bundle, release_id, *, transit, connection=HTTPSConnection):
        super().__init__(token, bundle=_bundle(bundle), connection=connection)
        v._require(v._size(release_id, 10**16) and type(transit) is bool, "DRAFT_ID_UNVERIFIED")
        self.release_id, self.transit = release_id, transit
        self.tag = _tag(bundle, transit)
        self.snapshot = None

    def _draft_doc(self):
        self._private_repository()
        doc = self._release_doc(f"{v.BASE}/{self.release_id}")
        v._require(type(doc) is dict and doc.get("id") == self.release_id
                   and doc.get("tag_name") == self.tag and doc.get("draft") is True
                   and doc.get("published_at") is None, "DRAFT_IDENTITY")
        return doc

    def assets(self):
        rows = self._asset_rows(self._draft_doc())
        self.snapshot = _snapshot(rows)
        return rows


class Publisher(v.Release):
    """Fixed private repository; no caller-supplied upload host, tag or path."""
    def __init__(self, token, bundle, *, connection=HTTPSConnection):
        super().__init__(token, bundle=_bundle(bundle), connection=connection)
        self.created = {}

    def _owned(self, draft):
        v._require(self.created.get(draft.release_id) is draft, "DRAFT_IDENTITY")

    def _api(self, method, target, expected, body=None):
        self._in_budget()
        headers = {"Authorization": "Bearer " + self._token,
                   "X-GitHub-Api-Version": "2022-11-28", "Accept": "application/vnd.github+json",
                   "Accept-Encoding": "identity", "User-Agent": "urgal-private-seed-v1"}
        payload = None if body is None else json.dumps(body).encode("ascii")
        if payload is not None:
            headers["Content-Type"] = "application/json"
        try:
            conn = self._connection(v.API, timeout=30)
            try:
                conn.request(method, target, body=payload, headers=headers)
                with conn.getresponse() as response:
                    v._require(response.status == expected, "DRAFT_API_UNVERIFIED")
                    if expected in (204, 404):
                        return None
                    v._require(response.getheader("Content-Encoding") in (None, "identity")
                               and not response.getheader("Link"), "DRAFT_API_UNVERIFIED")
                    raw = response.read(v.META_LIMIT + 1)
            finally:
                conn.close()
        except (OSError, HTTPException):
            raise v.Refused("DRAFT_API_UNAVAILABLE") from None
        v._require(type(raw) is bytes and 0 < len(raw) <= v.META_LIMIT, "DRAFT_API_UNVERIFIED")
        return v._json(raw)

    def require_unused(self, *, transit):
        self._private_repository()
        tag = _tag(self.bundle, transit)
        releases = self._api("GET", f"{v.BASE}?per_page=100", 200)
        v._require(type(releases) is list and len(releases) <= 100
                   and all(type(row) is dict and type(row.get("tag_name")) is str
                           and row["tag_name"] != tag for row in releases), "DRAFT_ALREADY_PRESENT")
        self._api("GET", f"/repos/{v.REPOSITORY}/git/ref/tags/{tag}", 404)
        return tag

    def create(self, *, transit):
        tag = self.require_unused(transit=transit)
        doc = self._api("POST", v.BASE, 201, {
            "tag_name": tag, "name": "Encrypted transit" if transit else "Encrypted private bundle",
            "body": "Encrypted bundle and manifest", "draft": True, "prerelease": False})
        v._require(type(doc) is dict and v._size(doc.get("id"), 10**16)
                   and doc.get("tag_name") == tag and doc.get("draft") is True
                   and doc.get("published_at") is None and doc.get("assets") == [], "DRAFT_IDENTITY")
        draft = Draft(self._token, self.bundle, doc["id"], transit=transit, connection=self._connection)
        self.created[draft.release_id] = draft
        return draft

    def _upload_once(self, draft, path, row):
        self._private_repository()
        self._in_budget()
        name, size, pin = (row[key] for key in ("name", "size", "sha256"))
        v._require(path.is_file() and not path.is_symlink() and path.stat().st_size == size, "UPLOAD_FILE")
        headers = {"Authorization": "Bearer " + self._token, "User-Agent": "urgal-private-seed-v1",
                   "X-GitHub-Api-Version": "2022-11-28", "Accept": "application/vnd.github+json",
                   "Accept-Encoding": "identity", "Content-Length": str(size),
                   "Content-Type": "application/json" if name == "manifest.json" else "application/octet-stream"}
        digest, sent = sha256(), 0

        class Reader:
            def read(_, n):
                nonlocal sent
                self._in_budget()
                v._require(type(n) is int and n > 0, "UPLOAD_FILE")
                if sent == size:
                    return b""
                data = stream.read(min(n, size - sent))
                v._require(0 < len(data) <= size - sent, "UPLOAD_FILE")
                digest.update(data)
                sent += len(data)
                return data

        try:
            with path.open("rb") as stream:
                conn = self._connection(UPLOADS, timeout=30)
                try:
                    conn.request("POST", f"{v.BASE}/{draft.release_id}/assets?name={quote(name, safe='')}",
                                 body=Reader(), headers=headers)
                    with conn.getresponse() as response:
                        if response.status == 429 or 500 <= response.status <= 599:
                            retry = response.getheader("Retry-After")
                            delay = (int(retry) if type(retry) is str and retry.isascii()
                                     and retry.isdecimal() and len(retry) <= 2 else
                                     MAX_UPLOAD_RETRY_AFTER + 1 if retry is not None else 0)
                            raise _TransientUpload("UPLOAD_HTTP_TRANSIENT", delay)
                        v._require(response.status == 201 and response.getheader("Content-Encoding") in
                                   (None, "identity"), "UPLOAD_UNVERIFIED")
                        raw = response.read(v.META_LIMIT + 1)
                finally:
                    conn.close()
            v._require(sent == size and digest.hexdigest() == pin and len(raw) <= v.META_LIMIT,
                       "UPLOAD_UNVERIFIED")
            doc = v._json(raw)
        except TimeoutError:
            raise _TransientUpload("UPLOAD_TIMEOUT") from None
        except (ConnectionResetError, BrokenPipeError):
            raise _TransientUpload("UPLOAD_RESET") from None
        except (OSError, HTTPException):
            raise _TransientUpload("UPLOAD_TRANSPORT_UNAVAILABLE") from None
        v._require(type(doc) is dict and doc.get("name") == name and doc.get("size") == size
                   and v._size(doc.get("id"), 10**16) and doc.get("state") == "uploaded"
                   and doc.get("digest") in (None, "sha256:" + pin), "UPLOAD_UNVERIFIED")
        return doc

    def _recover_upload(self, draft, target, accepted):
        # Unlike the complete Release verifier, this list may have zero or one
        # asset. Only our exact created draft and already accepted IDs plus this
        # single current target are admitted. Never overwrite or delete here.
        self._owned(draft)
        try:
            doc = draft._draft_doc()
        except v.Refused:
            raise v.Refused("UPLOAD_RECOVERY_UNVERIFIED") from None
        assets = doc.get("assets")
        name = target["name"]
        v._require(type(assets) is list and len(assets) <= len(accepted) + 1, "UPLOAD_CONFLICT")
        rows, ids = {}, set()
        for row in assets:
            v._require(type(row) is dict, "UPLOAD_CONFLICT")
            key, aid = row.get("name"), row.get("id")
            v._require(type(key) is str and (key in accepted or key == name) and key not in rows
                       and v._size(aid, 10**16) and aid not in ids
                       and row.get("url") == f"https://{v.API}{v.BASE}/assets/{aid}", "UPLOAD_CONFLICT")
            rows[key] = row
            ids.add(aid)
        v._require(set(accepted) <= rows.keys(), "UPLOAD_CONFLICT")
        for key, prior in accepted.items():
            observed = rows[key]
            v._require(observed.get("id") == prior["id"] and observed.get("state") == "uploaded"
                       and v._size(observed.get("size"), v.LIMIT_PART) and observed["size"] == prior["size"]
                       and observed.get("digest") == prior["digest"], "UPLOAD_CONFLICT")
        current = rows.get(name)
        if current is None:
            return None
        if current.get("state") == "starter":
            # An incomplete asset might still be changing server-side. Do not
            # delete it or issue a same-name retry; preserve for owner review.
            raise v.Refused("UPLOAD_PARTIAL")
        v._require(current.get("state") == "uploaded" and v._size(current.get("size"), v.LIMIT_PART)
                   and current["size"] == target["size"]
                   and current.get("digest") == "sha256:" + target["sha256"], "UPLOAD_CONFLICT")
        return current

    def _upload(self, draft, path, row, accepted):
        self._owned(draft)
        for attempt, backoff in enumerate(UPLOAD_BACKOFF):
            try:
                return self._upload_once(draft, path, row)
            except _TransientUpload as error:
                # Follow a bounded Retry-After. If it is too long or malformed,
                # stop without launching another request.
                if error.delay > MAX_UPLOAD_RETRY_AFTER:
                    raise v.Refused(error.category) from None
                self._in_budget()
                sleep(max(backoff, error.delay))
                self._in_budget()
                recovered = self._recover_upload(draft, row, accepted)
                if recovered is not None:
                    print("PRIVATE_BUNDLE_UPLOAD_RECOVERY=" + error.category + " action=receipt_recovered", flush=True)
                    return recovered
                if attempt + 1 == len(UPLOAD_BACKOFF):
                    raise v.Refused(error.category) from None
                print("PRIVATE_BUNDLE_UPLOAD_RECOVERY=" + error.category + " action=retry", flush=True)
        raise AssertionError("upload_retry_loop")

    def upload(self, draft, packed, pin):
        self._owned(draft)
        with (packed / "manifest.json").open("rb") as stream:
            raw = stream.read(v.MANIFEST_LIMIT + 1)
        v._require(len(raw) <= v.MANIFEST_LIMIT and sha256(raw).hexdigest() == pin, "MANIFEST_UNVERIFIED")
        encrypted, _ = v._parse_manifest(raw, self.bundle)
        rows = [*encrypted["parts"], {"name": "manifest.json", "size": len(raw), "sha256": pin}]
        v._require({p.name for p in packed.iterdir()} == {row["name"] for row in rows}, "RELEASE_ASSETS")
        accepted = {}
        for row in rows:
            receipt = self._upload(draft, packed / row["name"], row, accepted)
            accepted[row["name"]] = {"id": receipt["id"], "size": row["size"],
                                     "digest": "sha256:" + row["sha256"]}
        remote = draft.assets()
        v._require(set(remote) == {row["name"] for row in rows}
                   and all(remote[row["name"]]["size"] == row["size"]
                           and remote[row["name"]].get("digest") in (None, "sha256:" + row["sha256"])
                           for row in rows), "UPLOAD_UNVERIFIED")
        return draft.snapshot

    def publish(self, draft, verified_snapshot):
        self._owned(draft)
        v._require(not draft.transit, "DRAFT_IDENTITY")
        draft.assets()
        v._require(draft.snapshot == verified_snapshot, "DRAFT_CHANGED")
        self._private_repository()
        doc = self._api("PATCH", f"{v.BASE}/{draft.release_id}", 200, {"draft": False})
        v._require(type(doc) is dict and doc.get("id") == draft.release_id and doc.get("tag_name") == draft.tag
                   and doc.get("draft") is False and doc.get("published_at"), "PUBLISH_UNVERIFIED")
        published = v.Release(self._token, bundle=self.bundle, connection=self._connection).assets()
        v._require(_snapshot(published) == verified_snapshot, "PUBLISH_UNVERIFIED")

    def remove_transit(self, draft, verified_snapshot):
        v._require(draft.transit and draft.bundle == self.bundle, "DRAFT_IDENTITY")
        draft.assets()
        v._require(draft.snapshot == verified_snapshot, "DRAFT_CHANGED")
        self._private_repository()
        self._api("DELETE", f"{v.BASE}/{draft.release_id}", 204)
        self._api("GET", f"{v.BASE}/{draft.release_id}", 404)


def stage_transit(bundle, source, scratch, password, token, *, connection=HTTPSConnection):
    """Trusted local orchestrator only: pack an exact already-authorized local ZIP first."""
    _bundle(bundle)
    _password(password)
    with TemporaryDirectory(prefix="urgal-transit-", dir=scratch) as temp:
        packed = Path(temp) / "ciphertext"
        count, pin = packer.pack(bundle, source, packed, ask=lambda: password)
        pub = Publisher(token, bundle, connection=connection)
        draft = pub.create(transit=True)
        pub.upload(draft, packed, pin)
        return draft.release_id, pin, count


def _publish_packed(pub, work, packed, pin, count, password):
    final = pub.create(transit=False)
    snapshot = pub.upload(final, packed, pin)
    shutil.rmtree(packed)
    # Re-fetch every encrypted part and verify the exact plaintext before publishing.
    roundtrip = work / "roundtrip"
    v._require(v.prepare(final, pin, password, roundtrip) == count
               and final.snapshot == snapshot, "UPLOAD_UNVERIFIED")
    shutil.rmtree(roundtrip)
    pub.publish(final, snapshot)


_GDOWN_CHILD = """
import os
import resource
import sys

os.umask(0o077)
limit = int(sys.argv[2])
resource.setrlimit(resource.RLIMIT_FSIZE, (limit, limit))

import gdown

result = gdown.download(id=sys.stdin.read(), output=sys.argv[1], quiet=True,
                        use_cookies=False)
sys.exit(0 if result == sys.argv[1] else 2)
"""


def _download_drive(file_id, target, size):
    # Only the ID crosses stdin; never put it in argv, a secret-bearing child
    # environment, or the runner output. Fail closed on an oversized response.
    try:
        subprocess.run([sys.executable, "-I", "-c", _GDOWN_CHILD, str(target), str(size)],
                       input=file_id, text=True, check=True, timeout=DRIVE_TIMEOUT,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                       cwd=target.parent,
                       env={"HOME": str(target.parent), "TMPDIR": str(target.parent),
                            "PATH": os.defpath, "LANG": "C.UTF-8"})
        info = target.lstat()
    except (OSError, subprocess.SubprocessError):
        raise v.Refused("DRIVE_SOURCE_UNAVAILABLE") from None
    v._require(stat.S_ISREG(info.st_mode) and info.st_size == size,
               "PLAINTEXT_PIN_UNVERIFIED")


def seed_drive(bundle, scratch, file_id, final_password, token, *, connection=HTTPSConnection):
    """Download only the explicitly authorized ID, then verify the fixed ZIP identity."""
    _bundle(bundle)
    _password(final_password)
    v._require(type(file_id) is str and DRIVE_ID.fullmatch(file_id) is not None,
               "DRIVE_ID_UNVERIFIED")
    pub = Publisher(token, bundle, connection=connection)
    pub.require_unused(transit=False)  # Before fetching any bytes.
    work = scratch / WORKSPACE
    work.mkdir(mode=0o700)
    try:
        v._require(shutil.disk_usage(work).free >= 2 * bundle.plain_size + (64 << 20),
                   "PRIVATE_WORKSPACE_SPACE")
        source = work / "payload.zip"
        _download_drive(file_id, source, bundle.plain_size)
        packed = work / "ciphertext"
        # pack() independently checks the size, SHA-256 and ZIP identity. No
        # Release is created if the Drive response fails the pinned identity.
        count, pin = packer.pack(bundle, source, packed, ask=lambda: final_password)
        source.unlink()
        _publish_packed(pub, work, packed, pin, count, final_password)
        return count
    finally:
        shutil.rmtree(work)


def rewrap(bundle, scratch, transit_id, transit_pin, transit_password, final_password, token,
           *, connection=HTTPSConnection):
    _bundle(bundle)
    _password(transit_password)
    _password(final_password)
    v._require(transit_password != final_password, "TRANSIT_KEY_NOT_INDEPENDENT")
    v._require(v._sha(transit_pin), "MANIFEST_PIN_UNAVAILABLE")
    work = scratch / WORKSPACE
    work.mkdir(mode=0o700)  # Never delete an existing directory.
    try:
        transit = Draft(token, bundle, transit_id, transit=True, connection=connection)
        source = work / "source"
        v.prepare(transit, transit_pin, transit_password, source)
        transit_snapshot = transit.snapshot
        packed = work / "ciphertext"
        count, pin = packer.pack(bundle, source / "payload.zip", packed, ask=lambda: final_password)
        shutil.rmtree(source)
        pub = Publisher(token, bundle, connection=connection)
        _publish_packed(pub, work, packed, pin, count, final_password)
        # Preserve transit on every earlier failure. Failure to remove it now
        # does not make the already-published verified final bundle invalid.
        try:
            pub.remove_transit(transit, transit_snapshot)
            removed = True
        except Exception:
            removed = False
        return count, removed
    finally:
        shutil.rmtree(work)


def main():
    token = os.environ.pop(WRITE_ENV, "")
    final_password = os.environ.pop(v.PASSWORD_ENV, "")
    transit_password = os.environ.pop(TRANSIT_KEY_ENV, "")
    transit_pin = os.environ.pop(TRANSIT_PIN_ENV, "")
    transit_id = os.environ.pop(TRANSIT_ID_ENV, "")
    family = os.environ.pop(FAMILY_ENV, "")
    source = os.environ.pop(SOURCE_ENV, "")
    file_id = os.environ.pop(DRIVE_ID_ENV, "")
    try:
        v._trusted_main(os.environ)
        v._require(os.name == "posix" and os.environ.get("GITHUB_ACTIONS") == "true", "TRUSTED_MAIN_REQUIRED")
        v._require(family in ("hy", "entis"), "BUNDLE_UNVERIFIED")
        v._require(source in ("transit", "gdown"), "SEED_SOURCE_UNVERIFIED")
        bundle = v.HY_BUNDLE if family == "hy" else v.ENTIS_BUNDLE
        scratch = Path(os.environ["RUNNER_TEMP"])
        v._require(scratch.is_absolute() and scratch.is_dir() and not scratch.is_symlink(), "PRIVATE_WORKSPACE")
        if source == "gdown":
            v._require(not (transit_id or transit_pin or transit_password), "SEED_SOURCE_CONFLICT")
            count = seed_drive(bundle, scratch.resolve(strict=True), file_id, final_password, token)
            print(f"PRIVATE_BUNDLE_SEED=PUBLISHED parts={count} source=gdown")
            return 0
        v._require(not file_id, "SEED_SOURCE_CONFLICT")
        v._require(transit_id.isascii() and transit_id.isdecimal()
                   and 0 < len(transit_id) <= 16, "DRAFT_ID_UNVERIFIED")
        count, removed = rewrap(bundle, scratch.resolve(strict=True), int(transit_id),
                                transit_pin, transit_password, final_password, token)
        print(f"PRIVATE_BUNDLE_SEED=PUBLISHED parts={count} transit_cleanup={'removed' if removed else 'retained'}")
        return 0 if removed else 2
    except v.Refused as error:
        print("PRIVATE_BUNDLE_SEED=" + str(error))
    except Exception:
        print("PRIVATE_BUNDLE_SEED=UNAVAILABLE")
    return 2


if __name__ == "__main__":
    sys.exit(main())
