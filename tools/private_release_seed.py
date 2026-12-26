#!/usr/bin/env python3
"""One-time private draft transit and verified rewrap; never fetches game data."""
from hashlib import sha256
from http.client import HTTPException, HTTPSConnection
import json
import os
from pathlib import Path
import shutil
import sys
from tempfile import TemporaryDirectory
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


class Draft(v.Release):
    """The published reader stays draft=False; only this exact known draft is admitted."""
    def __init__(self, token, bundle, release_id, *, transit, connection=HTTPSConnection):
        super().__init__(token, bundle=_bundle(bundle), connection=connection)
        v._require(v._size(release_id, 10**16) and type(transit) is bool, "DRAFT_ID_UNVERIFIED")
        self.release_id, self.transit = release_id, transit
        self.tag = _tag(bundle, transit)
        self.snapshot = None

    def assets(self):
        self._private_repository()
        doc = self._release_doc(f"{v.BASE}/{self.release_id}")
        v._require(type(doc) is dict and doc.get("id") == self.release_id
                   and doc.get("tag_name") == self.tag and doc.get("draft") is True
                   and doc.get("published_at") is None, "DRAFT_IDENTITY")
        rows = self._asset_rows(doc)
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

    def create(self, *, transit):
        self._private_repository()
        tag = _tag(self.bundle, transit)
        releases = self._api("GET", f"{v.BASE}?per_page=100", 200)
        v._require(type(releases) is list and len(releases) <= 100
                   and all(type(row) is dict and type(row.get("tag_name")) is str
                           and row["tag_name"] != tag for row in releases), "DRAFT_ALREADY_PRESENT")
        self._api("GET", f"/repos/{v.REPOSITORY}/git/ref/tags/{tag}", 404)
        doc = self._api("POST", v.BASE, 201, {
            "tag_name": tag, "name": "Encrypted transit" if transit else "Encrypted private bundle",
            "body": "Encrypted bundle and manifest", "draft": True, "prerelease": False})
        v._require(type(doc) is dict and v._size(doc.get("id"), 10**16)
                   and doc.get("tag_name") == tag and doc.get("draft") is True
                   and doc.get("published_at") is None and doc.get("assets") == [], "DRAFT_IDENTITY")
        draft = Draft(self._token, self.bundle, doc["id"], transit=transit, connection=self._connection)
        self.created[draft.release_id] = draft
        return draft

    def _upload(self, draft, path, row):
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
                        v._require(response.status == 201 and response.getheader("Content-Encoding") in
                                   (None, "identity"), "UPLOAD_UNVERIFIED")
                        raw = response.read(v.META_LIMIT + 1)
                finally:
                    conn.close()
            v._require(sent == size and digest.hexdigest() == pin and len(raw) <= v.META_LIMIT,
                       "UPLOAD_UNVERIFIED")
            doc = v._json(raw)
        except (OSError, HTTPException):
            raise v.Refused("UPLOAD_UNAVAILABLE") from None
        v._require(type(doc) is dict and doc.get("name") == name and doc.get("size") == size
                   and v._size(doc.get("id"), 10**16) and doc.get("state") == "uploaded"
                   and doc.get("digest") in (None, "sha256:" + pin), "UPLOAD_UNVERIFIED")

    def upload(self, draft, packed, pin):
        self._owned(draft)
        with (packed / "manifest.json").open("rb") as stream:
            raw = stream.read(v.MANIFEST_LIMIT + 1)
        v._require(len(raw) <= v.MANIFEST_LIMIT and sha256(raw).hexdigest() == pin, "MANIFEST_UNVERIFIED")
        encrypted, _ = v._parse_manifest(raw, self.bundle)
        rows = [*encrypted["parts"], {"name": "manifest.json", "size": len(raw), "sha256": pin}]
        v._require({p.name for p in packed.iterdir()} == {row["name"] for row in rows}, "RELEASE_ASSETS")
        for row in rows:
            self._upload(draft, packed / row["name"], row)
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
        final = pub.create(transit=False)
        snapshot = pub.upload(final, packed, pin)
        shutil.rmtree(packed)
        # Re-fetch all uploaded ciphertext and decrypt exactly, before publication.
        roundtrip = work / "roundtrip"
        v._require(v.prepare(final, pin, final_password, roundtrip) == count
                   and final.snapshot == snapshot, "UPLOAD_UNVERIFIED")
        shutil.rmtree(roundtrip)
        pub.publish(final, snapshot)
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
    try:
        v._trusted_main(os.environ)
        v._require(os.name == "posix" and os.environ.get("GITHUB_ACTIONS") == "true", "TRUSTED_MAIN_REQUIRED")
        v._require(family in ("hy", "entis") and transit_id.isascii() and transit_id.isdecimal()
                   and 0 < len(transit_id) <= 16, "DRAFT_ID_UNVERIFIED")
        bundle = v.HY_BUNDLE if family == "hy" else v.ENTIS_BUNDLE
        scratch = Path(os.environ["RUNNER_TEMP"])
        v._require(scratch.is_absolute() and scratch.is_dir() and not scratch.is_symlink(), "PRIVATE_WORKSPACE")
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
