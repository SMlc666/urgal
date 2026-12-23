"""Asset-free tests: stock 7z AES roundtrip and simulated private GitHub transport."""
from contextlib import redirect_stdout
import hashlib
import io
import json
import os
from pathlib import Path
import stat
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
import zipfile

import py7zr

import private_release_assets as v

FIXTURE_TOKEN = "github_pat_" + "FAKEUNITTEST" * 3
FIXTURE_PASSWORD = "owned-unit-test-value"
CDN = "release-assets.githubusercontent.com"


def _pin(raw):
    return hashlib.sha256(raw).hexdigest()


def _fixture(*, header=True, extra=False, is_zip=True):
    zip_out = io.BytesIO()
    with zipfile.ZipFile(zip_out, "w") as z:
        z.writestr("generated-fixture.txt", b"Publicly redistributable test data written by this unit test.")
    plain = zip_out.getvalue() if is_zip else b"not a zip"
    cipher_out = io.BytesIO()
    with py7zr.SevenZipFile(cipher_out, "w", password=FIXTURE_PASSWORD, header_encryption=header) as sealed:
        sealed.writestr(plain, "payload.zip")
        if extra:
            sealed.writestr(b"another generated file", "extra.txt")
    cipher = cipher_out.getvalue()
    width = (len(cipher) + 2) // 3
    chunks = {f"bundle-01.7z.part{i // width + 1:02d}": cipher[i:i + width] for i in range(0, len(cipher), width)}
    doc = {"schema": 1, "repository": v.REPOSITORY, "tag": v.TAG,
           "ciphertext": {"size": len(cipher), "sha256": _pin(cipher),
                          "parts": [{"name": name, "size": len(data), "sha256": _pin(data)}
                                    for name, data in chunks.items()]},
           "plaintext": {"name": "payload.zip", "size": len(plain), "sha256": _pin(plain)}}
    return plain, chunks, doc


class Reply(io.BytesIO):
    def __init__(self, status, body=b"", **headers):
        super().__init__(body)
        self.status = status
        self.headers = headers

    def getheader(self, key):
        return self.headers.get(key)


class Provider:
    def __init__(self, doc, chunks, workspace, *, corrupt=None, redirect_host=CDN, manifest=None):
        self.workspace = workspace
        self.calls = []
        self.redirect_host = redirect_host
        self.corrupt = corrupt or {}
        self.manifest = json.dumps(doc).encode("ascii") if manifest is None else manifest
        self.items = {"manifest.json": self.manifest, **chunks}
        self.ids = {str(i): name for i, name in enumerate(self.items, 1)}
        self.release_meta = json.dumps({
            "tag_name": v.TAG, "draft": False,
            "assets": [{"name": name, "id": int(key), "state": "uploaded", "size": len(self.items[name]),
                        "digest": "sha256:" + _pin(self.items[name]),
                        "url": f"https://{v.API}{v.BASE}/assets/{key}"} for key, name in self.ids.items()],
        }).encode("ascii")

    def connect(self, host, timeout):
        owner = self

        class Connection:
            def request(self, method, path, headers):
                if (owner.workspace / "payload.zip").exists():
                    raise AssertionError("plaintext became visible before verification")
                owner.calls.append((host, method, path, headers.copy()))
                self.path = path

            def getresponse(self):
                path = self.path
                if host == v.API and path == f"{v.BASE}/tags/{v.TAG}":
                    return Reply(200, owner.release_meta)
                if host == v.API and path.startswith(f"{v.BASE}/assets/"):
                    key = path.rsplit("/", 1)[-1]
                    name = owner.ids[key]
                    if name == "manifest.json":
                        return Reply(200, owner.manifest)
                    return Reply(302, Location=f"https://{owner.redirect_host}/github-production-release-asset/{key}?signed=sample")
                if host == CDN:
                    key = path.split("?", 1)[0].rsplit("/", 1)[-1]
                    name = owner.ids[key]
                    body = owner.corrupt.get(name, owner.items[name])
                    return Reply(404) if body is None else Reply(200, body, **{"Content-Length": str(len(body))})
                raise AssertionError("unexpected network destination")

            def close(self):
                pass

        return Connection()

    def prepare(self, *, pin=None, password=FIXTURE_PASSWORD):
        return v.prepare(v.Release(FIXTURE_TOKEN, connection=self.connect),
                         _pin(self.manifest) if pin is None else pin, password, self.workspace)


class PrivateReleaseTests(unittest.TestCase):
    def setUp(self):
        self.temp = TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.workspace = Path(self.temp.name) / v.WORKSPACE

    def test_real_aes_header_and_expected_inner_zip_are_atomically_published(self):
        plain, chunks, doc = _fixture()
        provider = Provider(doc, chunks, self.workspace)
        self.assertEqual(provider.prepare(), 3)
        output = self.workspace / "payload.zip"
        self.assertEqual(output.read_bytes(), plain)
        self.assertEqual(stat.S_IMODE(self.workspace.stat().st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(output.stat().st_mode), 0o600)
        self.assertEqual([p.name for p in self.workspace.iterdir()], ["payload.zip"])
        self.assertEqual([host for host, _, _, _ in provider.calls], [v.API, v.API, *[v.API, CDN] * 3])
        for host, method, _, headers in provider.calls:
            self.assertEqual(method, "GET")
            if host == v.API:
                self.assertEqual(headers["Authorization"], "Bearer " + FIXTURE_TOKEN)
            else:
                self.assertNotIn("Authorization", headers)
                self.assertNotIn("Cookie", headers)
                self.assertNotIn("X-GitHub-Api-Version", headers)

    def test_input_pin_layout_and_space_refusal_without_part_requests(self):
        _, chunks, doc = _fixture()
        provider = Provider(doc, chunks, self.workspace)
        with self.assertRaisesRegex(v.Refused, "^MANIFEST_UNVERIFIED$"):
            provider.prepare(pin="0" * 64)
        self.assertEqual(len(provider.calls), 1)  # API digest rejected before downloading the JSON.
        self.assertFalse(self.workspace.exists())
        provider.calls.clear()
        with patch.object(v.shutil, "disk_usage", return_value=type("Disk", (), {"free": 1024})()):
            with self.assertRaisesRegex(v.Refused, "^PRIVATE_WORKSPACE_SPACE$"):
                provider.prepare()
        self.assertEqual(len(provider.calls), 2)
        self.assertFalse(self.workspace.exists())
        doc["ciphertext"]["parts"].reverse()
        provider = Provider(doc, chunks, self.workspace)
        with self.assertRaisesRegex(v.Refused, "^MANIFEST_PARTS$"):
            provider.prepare()
        self.assertEqual(len(provider.calls), 2)

    def test_missing_short_or_corrupt_part_has_no_partial_output_or_third_request(self):
        _, chunks, doc = _fixture()
        second = list(chunks)[1]
        valid = chunks[second]
        for data, reason in ((None, "SOURCE_UNAVAILABLE"), (valid[:-1], "PART_UNVERIFIED"),
                             (bytes([valid[0] ^ 1]) + valid[1:], "PART_UNVERIFIED")):
            with self.subTest(reason=reason):
                provider = Provider(doc, chunks, self.workspace, corrupt={second: data})
                with self.assertRaisesRegex(v.Refused, "^" + reason + "$"):
                    provider.prepare()
                self.assertEqual(len(provider.calls), 2 + 2 * 2)
                self.assertFalse(self.workspace.exists())

    def test_unknown_cdn_and_credential_relay_refused(self):
        _, chunks, doc = _fixture()
        for host in ("example.invalid", f"{CDN}@example.invalid", f"{CDN}:444"):
            with self.subTest(host=host):
                provider = Provider(doc, chunks, self.workspace, redirect_host=host)
                with self.assertRaisesRegex(v.Refused, "^REDIRECT_UNVERIFIED$"):
                    provider.prepare()
                self.assertEqual([item[0] for item in provider.calls], [v.API, v.API, v.API])
                self.assertFalse(self.workspace.exists())

    def test_combined_ciphertext_and_verified_plaintext_are_distinct(self):
        for kind, field, reason in (("ciphertext", "sha256", "CIPHERTEXT_UNVERIFIED"),
                                    ("plaintext", "sha256", "PLAINTEXT_UNVERIFIED"),
                                    ("plaintext", "name", "MANIFEST_BOUNDS")):
            with self.subTest(kind=kind, field=field):
                _, chunks, doc = _fixture()
                doc[kind][field] = "0" * 64
                provider = Provider(doc, chunks, self.workspace)
                with self.assertRaisesRegex(v.Refused, "^" + reason + "$"):
                    provider.prepare()
                self.assertFalse(self.workspace.exists())

    def test_bad_password_unencrypted_header_extra_member_and_wrong_container_fail(self):
        for scenario, options, pw, reason in (
                ("wrong_password", {}, "another-generated-fixture-password", "ARCHIVE_UNVERIFIED"),
                ("plain_header", {"header": False}, FIXTURE_PASSWORD, "UNENCRYPTED_HEADER"),
                ("extra_member", {"extra": True}, FIXTURE_PASSWORD, "ARCHIVE_LAYOUT"),
                ("wrong_container", {"is_zip": False}, FIXTURE_PASSWORD, "PLAINTEXT_NOT_ZIP")):
            with self.subTest(scenario=scenario):
                _, chunks, doc = _fixture(**options)
                provider = Provider(doc, chunks, self.workspace)
                with self.assertRaisesRegex(v.Refused, "^" + reason + "$"):
                    provider.prepare(password=pw)
                self.assertFalse(self.workspace.exists())

    def test_manifest_body_is_pinned_even_without_api_digest(self):
        _, chunks, doc = _fixture()
        provider = Provider(doc, chunks, self.workspace)
        meta = json.loads(provider.release_meta)
        meta["assets"][0].pop("digest")
        provider.release_meta = json.dumps(meta).encode()
        with self.assertRaisesRegex(v.Refused, "^MANIFEST_UNVERIFIED$"):
            provider.prepare(pin="1" * 64)
        self.assertEqual(len(provider.calls), 2)  # Actual byte check, no ciphertext request.
        self.assertFalse(self.workspace.exists())

    def test_main_happy_path_receipt_omits_all_private_metadata(self):
        _, chunks, doc = _fixture()
        provider = Provider(doc, chunks, self.workspace)
        digest = _pin(provider.manifest)
        env = {v.TOKEN_ENV: FIXTURE_TOKEN, v.PASSWORD_ENV: FIXTURE_PASSWORD, v.MANIFEST_ENV: digest,
               "GITHUB_REPOSITORY": "SMlc666/urgal", "GITHUB_REF": "refs/heads/main",
               "GITHUB_EVENT_NAME": "workflow_dispatch", "GITHUB_WORKFLOW_REF": v.WORKFLOW_REF,
               "GITHUB_REPOSITORY_OWNER": "SMlc666", "GITHUB_ACTOR": "SMlc666",
               "GITHUB_TRIGGERING_ACTOR": "SMlc666", "RUNNER_TEMP": self.temp.name}
        client = v.Release(FIXTURE_TOKEN, connection=provider.connect)
        with patch.dict(os.environ, env, clear=True), patch.object(v, "Release", return_value=client) as make:
            with redirect_stdout(io.StringIO()) as log:
                self.assertEqual(v.main(), 0)
            make.assert_called_once_with(FIXTURE_TOKEN)
            self.assertFalse({v.TOKEN_ENV, v.PASSWORD_ENV, v.MANIFEST_ENV} & set(os.environ))
        self.assertRegex(log.getvalue(), r"^PRIVATE_ASSET=VERIFIED parts=3 duration_ms=[0-9]+\n$")
        for secret in (FIXTURE_TOKEN, FIXTURE_PASSWORD, digest, v.TAG, _pin(chunks[next(iter(chunks))])):
            self.assertNotIn(secret, log.getvalue())

    def test_main_removes_credentials_and_refuses_fork_without_a_provider(self):
        with patch.dict(os.environ, {v.TOKEN_ENV: FIXTURE_TOKEN, v.PASSWORD_ENV: FIXTURE_PASSWORD,
                                    v.MANIFEST_ENV: "f" * 64, "GITHUB_REPOSITORY": "someone/fork"}, clear=True):
            with patch.object(v, "Release") as constructor, redirect_stdout(io.StringIO()) as log:
                self.assertEqual(v.main(), 2)
            constructor.assert_not_called()
            self.assertEqual(log.getvalue(), "PRIVATE_ASSET=TRUSTED_MAIN_REQUIRED\n")
            self.assertFalse({v.TOKEN_ENV, v.PASSWORD_ENV, v.MANIFEST_ENV} & set(os.environ))
