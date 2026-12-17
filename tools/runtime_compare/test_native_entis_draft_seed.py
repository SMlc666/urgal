"""Generated Entis cache-transfer guard tests, with no remote API or fixture."""
from contextlib import contextmanager, redirect_stdout
import hashlib
import io
import json
import unittest
from unittest.mock import patch

from native_hy_cache import CacheRefused
import native_entis_draft_seed as seed


class Response(io.BytesIO):
    def __init__(self, status, body=b"", **headers):
        super().__init__(body)
        self.status = status
        self.headers = headers

    def getheader(self, name):
        return self.headers.get(name)


class DraftSeedTests(unittest.TestCase):
    def setUp(self):
        self.pins = ((8, "1" * 64), (9, "2" * 64))

    def test_github_token_is_opaque_and_accepts_stateless_lengths(self):
        for valid in ("ghs_" + "A" * 36, "ghs_123_" + "x" * 510 + ".y-z"):
            self.assertTrue(seed._token_usable(valid))
        for invalid in ("", "with space", "with\r\nnew-header", "含", "x" * 4097, None):
            self.assertFalse(seed._token_usable(invalid))

    def test_accepts_only_two_distinct_owner_pins(self):
        data = {"release": 7, "parts": [
            {"sha256": self.pins[0][1]}, {"sha256": self.pins[1][1]},
        ]}
        self.assertEqual(seed._manifest(json.dumps(data)), (7, [x[1] for x in self.pins]))
        for bad in (
            "{}", json.dumps(dict(data, release=True)), json.dumps(dict(data, release="7")),
            json.dumps(dict(data, parts=data["parts"][:1])), json.dumps(dict(data, parts=[data["parts"][0]] * 2)),
            json.dumps(dict(data, parts=[{"sha256": "/tmp/plain"}, data["parts"][1]])),
        ):
            with self.subTest(bad=bad), self.assertRaisesRegex(CacheRefused, "^DRAFT_MANIFEST_UNVERIFIED$"):
                seed._manifest(bad)

    def test_only_an_exact_draft_has_admitted_part_sizes(self):
        assets = [
            {"id": asset, "name": name, "state": "uploaded", "size": 4, "digest": f"sha256:{sha}",
             "url": f"https://{seed.API_HOST}{seed.API_REPO}/assets/{asset}"}
            for (asset, sha), name in zip(self.pins, seed.PART_NAMES)
        ]
        meta = {"id": 7, "draft": True, "published_at": None, "assets": assets}
        for body, expected in (
            (meta, True), (dict(meta, assets=list(reversed(assets))), True), (dict(meta, draft=False), False), (dict(meta, published_at="timestamp"), False),
            (dict(meta, assets=[assets[0]]), False), (dict(meta, id=37), False),
            (dict(meta, assets=[dict(assets[0], name="wrong"), assets[1]]), False),
            (dict(meta, assets=[dict(assets[0], digest="sha256:" + "0" * 64), assets[1]]), False),
            (dict(meta, assets=[dict(assets[0], size=seed.PART_CAP), assets[1]]), False),
            (dict(meta, assets=[dict(assets[0], digest=None), assets[1]]), False),
            (dict(meta, assets=[dict(assets[0], id=9, url=assets[1]["url"]), assets[1]]), False),
        ):
            @contextmanager
            def request(*args, **kwargs):
                yield Response(200, json.dumps(body).encode())
            with (patch.object(seed, "_request", request), patch.object(seed, "ZIP_SIZE", 7),
                  redirect_stdout(io.StringIO())):
                if expected:
                    self.assertEqual(seed._draft_parts(7, [x[1] for x in self.pins], "fake"), [(a, 4, s) for a,s in self.pins])
                else:
                    with self.assertRaisesRegex(CacheRefused, "^DRAFT_METADATA_UNVERIFIED$"):
                        seed._draft_parts(7, [x[1] for x in self.pins], "fake")

    def test_github_storage_pin_excludes_other_hosts_credentials_and_paths(self):
        host = "release-assets.githubusercontent.com"
        path = "/github-production-release-asset-2e65be/123/abc-456"
        exact = f"https://{host}{path}?secret=stub"
        self.assertEqual(seed._storage_target(exact), (host, path + "?secret=stub"))
        for alt in (
            exact.replace("https:", "http:"), exact.replace(host, host + ".invalid"), exact + "#x",
            exact.replace(host, "a@" + host), exact.replace(host, host + ":443"), exact.replace(path, "/else"),
            exact.split("?")[0], exact.replace("/", "\\"),
        ):
            with self.subTest(alt=alt), self.assertRaisesRegex(CacheRefused, "^DRAFT_REDIRECT_UNVERIFIED$"):
                seed._storage_target(alt)

    def test_token_is_not_forwarded_to_storage_and_bad_part_refuses(self):
        calls = []
        data = b"synthetic"
        sha = hashlib.sha256(data).hexdigest()
        url = "https://release-assets.githubusercontent.com/github-production-release-asset/123/abc?simulated=secret"

        @contextmanager
        def request(host, path, *, token=None):
            calls.append((host, token))
            if host == seed.API_HOST:
                yield Response(302, Location=url)
            else:
                yield Response(200, data)

        with patch.object(seed, "_request", request):
            out = io.BytesIO()
            seed._fetch_part(8, out, len(data), sha, "fake", float("inf"))
            self.assertEqual(out.getvalue(), data)
            self.assertEqual(calls, [(seed.API_HOST, "fake"), ("release-assets.githubusercontent.com", None)])
            for size, digest in ((len(data) - 1, sha), (len(data) + 1, sha), (len(data), "0" * 64)):
                with self.assertRaisesRegex(CacheRefused, "^DRAFT_PART_UNVERIFIED$"):
                    seed._fetch_part(8, io.BytesIO(), size, digest, "fake", float("inf"))
