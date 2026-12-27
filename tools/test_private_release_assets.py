"""Asset-free tests: stock 7z AES roundtrip and simulated private GitHub transport."""
from contextlib import redirect_stdout
import hashlib
import io
import json
import os
from pathlib import Path
import stat
import struct
import subprocess
import zlib
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
import zipfile

import py7zr

import private_release_assets as v
import pack_private_assets as packer
import private_release_seed as seed

FIXTURE_TOKEN = "github_pat_" + "FAKEUNITTEST" * 3
FIXTURE_PASSWORD = "owned-unit-test-value"
CDN = "release-assets.githubusercontent.com"


def _pin(raw):
    return hashlib.sha256(raw).hexdigest()


def _fixture(*, header=True, extra=False, is_zip=True, inner=None, bundle=v.SIGLUS_BUNDLE):
    zip_out = io.BytesIO()
    with zipfile.ZipFile(zip_out, "w") as z:
        z.writestr("generated-fixture.txt", b"Publicly redistributable test data written by this unit test.")
    plain = (zip_out.getvalue() if inner is None else inner) if is_zip else b"not a zip"
    cipher_out = io.BytesIO()
    with py7zr.SevenZipFile(cipher_out, "w", password=FIXTURE_PASSWORD, header_encryption=header) as sealed:
        sealed.writestr(plain, "payload.zip")
        if extra:
            sealed.writestr(b"another generated file", "extra.txt")
    cipher = cipher_out.getvalue()
    width = (len(cipher) + 2) // 3
    chunks = {f"{bundle.part_prefix}.part{i // width + 1:02d}": cipher[i:i + width] for i in range(0, len(cipher), width)}
    doc = {"schema": 1, "repository": v.REPOSITORY, "tag": bundle.tag,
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
    def __init__(self, doc, chunks, workspace, *, corrupt=None, redirect_host=CDN, manifest=None,
                 bundle=v.SIGLUS_BUNDLE):
        self.workspace = workspace
        self.bundle = bundle
        self.calls = []
        self.redirect_host = redirect_host
        self.corrupt = corrupt or {}
        self.manifest = json.dumps(doc).encode("ascii") if manifest is None else manifest
        self.items = {"manifest.json": self.manifest, **chunks}
        self.ids = {str(i): name for i, name in enumerate(self.items, 1)}
        self.repo_meta = json.dumps({"full_name": v.REPOSITORY, "private": True, "visibility": "private"}).encode("ascii")
        self.release_meta = json.dumps({
            "tag_name": bundle.tag, "draft": False,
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
                if host == v.API and path == f"/repos/{v.REPOSITORY}" and owner.bundle != v.SIGLUS_BUNDLE:
                    return Reply(200, owner.repo_meta)
                if host == v.API and path == f"{v.BASE}/tags/{owner.bundle.tag}":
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
        return v.prepare(v.Release(FIXTURE_TOKEN, connection=self.connect, bundle=self.bundle),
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
        if os.name != "nt":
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

class NativeProfileReleaseTests(unittest.TestCase):
    def test_known_immutable_source_pins_match_existing_stagers(self):
        # Parse source constants only: no game data or runtime member access.
        import ast
        for bundle, name in ((v.HY_BUNDLE, "stage_hy_original.py"),
                             (v.ENTIS_BUNDLE, "stage_entis_original.py")):
            source = Path(__file__).parent / "runtime_compare" / name
            pins = {stmt.targets[0].id: ast.literal_eval(stmt.value)
                    for stmt in ast.parse(source.read_text()).body
                    if isinstance(stmt, ast.Assign) and len(stmt.targets) == 1
                    and isinstance(stmt.targets[0], ast.Name)
                    and stmt.targets[0].id in ("ZIP_SIZE", "ZIP_SHA256")}
            self.assertEqual((bundle.plain_size, bundle.plain_sha256),
                             (pins["ZIP_SIZE"], pins["ZIP_SHA256"]))
            with self.assertRaises(AttributeError):
                bundle.tag = "foreign"
        self.assertNotEqual(v.HY_BUNDLE.tag, v.ENTIS_BUNDLE.tag)
        self.assertNotEqual(v.HY_BUNDLE.part_prefix, v.ENTIS_BUNDLE.part_prefix)

    @staticmethod
    def env(root, pin, *, hy=True):
        return {v.TOKEN_ENV: FIXTURE_TOKEN, v.PASSWORD_ENV: FIXTURE_PASSWORD,
                v.MANIFEST_ENV: pin, "RUNNER_TEMP": str(root),
                "GITHUB_ACTIONS": "true", "GITHUB_REPOSITORY": "SMlc666/urgal",
                "GITHUB_REF": "refs/heads/main", "GITHUB_EVENT_NAME": "workflow_dispatch",
                "GITHUB_WORKFLOW_REF": v.NATIVE_WORKFLOW_REF, "GITHUB_REPOSITORY_OWNER": "SMlc666",
                "GITHUB_ACTOR": "SMlc666", "GITHUB_TRIGGERING_ACTOR": "SMlc666",
                "GAME_PROFILE": "hy-sr-paired-natural" if hy else "entis-yosuga-first-dialogue",
                "HY_RHYTHM_SOURCE": "private-release" if hy else "third",
                "ENTIS_CONFIG_SOURCE": "drive" if hy else "private-release"}

    def test_generated_hy_entis_stage_use_same_transport_and_never_print_secrets(self):
        for name in ("HY_BUNDLE", "ENTIS_BUNDLE"):
            with self.subTest(name=name), TemporaryDirectory() as root:
                original = getattr(v, name)
                plain, chunks, manifest = _fixture(bundle=original)
                bundle = original._replace(plain_size=len(plain), plain_sha256=_pin(plain))
                workspace = Path(root) / v.WORKSPACE
                provider = Provider(manifest, chunks, workspace, bundle=bundle)
                env = self.env(root, _pin(provider.manifest), hy=name == "HY_BUNDLE")
                with patch.object(v, name, bundle):
                    real = v.Release(FIXTURE_TOKEN, connection=provider.connect, bundle=bundle)
                    with patch.dict(os.environ, env, clear=True), patch.object(v, "Release", return_value=real) as create, redirect_stdout(io.StringIO()) as log:
                        self.assertEqual(v.native_profile_main(platform="nt"), 0)
                        create.assert_called_once_with(FIXTURE_TOKEN, bundle=bundle)
                        self.assertFalse({v.TOKEN_ENV, v.PASSWORD_ENV, v.MANIFEST_ENV} & set(os.environ))
                self.assertEqual((workspace / "payload.zip").read_bytes(), plain)
                self.assertEqual([p.name for p in workspace.iterdir()], ["payload.zip"])
                self.assertIn(f"{v.BASE}/tags/{bundle.tag}", [call[2] for call in provider.calls])
                self.assertRegex(log.getvalue(), r"^PRIVATE_PROFILE_ASSET=VERIFIED parts=3 duration_ms=[0-9]+\n$")
                for secret in (FIXTURE_TOKEN, FIXTURE_PASSWORD, _pin(provider.manifest), bundle.tag, _pin(plain)):
                    self.assertNotIn(secret, log.getvalue())

    def test_private_identity_and_plaintext_pin_fail_before_part_download(self):
        from copy import deepcopy
        original = v.HY_BUNDLE
        plain, chunks, manifest = _fixture(bundle=original)
        bundle = original._replace(plain_size=len(plain), plain_sha256=_pin(plain))
        for mutate, reason in (
                (lambda d: d.update(tag=v.ENTIS_BUNDLE.tag), "MANIFEST_IDENTITY"),
                (lambda d: d.update(repository="someone/fork"), "MANIFEST_IDENTITY"),
                (lambda d: d["plaintext"].update(size=len(plain)+1), "PLAINTEXT_PIN_UNVERIFIED"),
                (lambda d: d["plaintext"].update(sha256="0"*64), "PLAINTEXT_PIN_UNVERIFIED"),
                (lambda d: d["ciphertext"]["parts"][0].update(name="bundle-01.7z.part01"), "MANIFEST_PARTS")):
            with TemporaryDirectory() as root, patch.object(v, "HY_BUNDLE", bundle):
                doc = deepcopy(manifest)
                mutate(doc)
                workspace = Path(root) / v.WORKSPACE
                provider = Provider(doc, chunks, workspace, bundle=bundle)
                with self.assertRaisesRegex(v.Refused, "^" + reason + "$"):
                    provider.prepare()
                self.assertEqual(len(provider.calls), 3)
                self.assertFalse(workspace.exists())
        with TemporaryDirectory() as root, patch.object(v, "HY_BUNDLE", bundle):
            workspace = Path(root) / v.WORKSPACE
            provider = Provider(manifest, chunks, workspace, bundle=bundle)
            with self.assertRaisesRegex(v.Refused, "^BUNDLE_UNVERIFIED$"):
                v.prepare(v.Release(FIXTURE_TOKEN, bundle=bundle, connection=provider.connect),
                          _pin(provider.manifest), FIXTURE_PASSWORD, workspace, siglus_inner=True)
            self.assertEqual(provider.calls, [])
            # A wrong Release tag is rejected before manifest or parts.
            doc = json.loads(provider.release_meta)
            doc["tag_name"] = v.ENTIS_BUNDLE.tag
            provider.release_meta = json.dumps(doc).encode()
            with self.assertRaisesRegex(v.Refused, "^RELEASE_IDENTITY$"):
                provider.prepare()
            self.assertEqual(len(provider.calls), 2)
            self.assertFalse(workspace.exists())

    def test_private_repo_must_still_be_private_before_any_release_request(self):
        original = v.HY_BUNDLE
        plain, chunks, manifest = _fixture(bundle=original)
        bundle = original._replace(plain_size=len(plain), plain_sha256=_pin(plain))
        for metadata in ({"full_name": v.REPOSITORY, "private": False, "visibility": "public"},
                         {"full_name": v.REPOSITORY, "private": True, "visibility": "internal"},
                         {"full_name": "someone/fork", "private": True, "visibility": "private"}):
            with TemporaryDirectory() as root, patch.object(v, "HY_BUNDLE", bundle):
                workspace = Path(root) / v.WORKSPACE
                provider = Provider(manifest, chunks, workspace, bundle=bundle)
                provider.repo_meta = json.dumps(metadata).encode("ascii")
                with self.assertRaisesRegex(v.Refused, "^PRIVATE_REPOSITORY_REQUIRED$"):
                    provider.prepare()
                self.assertEqual([call[2] for call in provider.calls], [f"/repos/{v.REPOSITORY}"])
                self.assertFalse(workspace.exists())

    def test_private_profile_scope_refuses_other_refs_owners_profiles_sources(self):
        env = self.env("/unused", "a"*64)
        for field, value in (("GITHUB_ACTOR", "other"), ("GITHUB_TRIGGERING_ACTOR", "other"),
                             ("GITHUB_REPOSITORY_OWNER", "other"), ("GITHUB_REF", "refs/heads/branch"),
                             ("GITHUB_WORKFLOW_REF", v.WORKFLOW_REF), ("GITHUB_REPOSITORY", "fork/urgal"),
                             ("GITHUB_EVENT_NAME", "pull_request"), ("GITHUB_ACTIONS", "false"),
                             ("GAME_PROFILE", "hy-sr-port-authored-smoke"), ("HY_RHYTHM_SOURCE", "cache"),
                             ("ENTIS_CONFIG_SOURCE", "private-release")):
            with self.subTest(field=field), patch.dict(os.environ, {**env, field: value}, clear=True):
                with patch.object(v, "Release") as constructor, redirect_stdout(io.StringIO()) as log:
                    self.assertEqual(v.native_profile_main(platform="nt"), 2)
                constructor.assert_not_called()
                self.assertFalse({v.TOKEN_ENV, v.PASSWORD_ENV, v.MANIFEST_ENV} & set(os.environ))
        with patch.dict(os.environ, env, clear=True), patch.object(v, "Release") as constructor, redirect_stdout(io.StringIO()):
            self.assertEqual(v.native_profile_main(platform="posix"), 2)
            constructor.assert_not_called()

    def test_private_control_catalog_reuses_exact_hy_bundle_only(self):
        env = self.env("/unused", "a" * 64)
        env["GAME_PROFILE"] = "hy-sr-title-explore"
        self.assertIs(v._native_profile_bundle(env, "nt"), v.HY_BUNDLE)
        for field, value in (("GAME_PROFILE", "hy-sr-title-census"),
                             ("GAME_PROFILE", "hy-sr-port-authored-smoke"),
                             ("HY_RHYTHM_SOURCE", "cache"),
                             ("ENTIS_CONFIG_SOURCE", "private-release"),
                             ("GITHUB_REF", "refs/heads/other")):
            with self.subTest(field=field, value=value), self.assertRaises(v.Refused):
                v._native_profile_bundle({**env, field: value}, "nt")

    def test_entis_original_led_reuses_only_exact_private_entis_bundle(self):
        env = self.env("/unused", "a" * 64, hy=False)
        env["GAME_PROFILE"] = "entis-yosuga-original-led"
        self.assertIs(v._native_profile_bundle(env, "nt"), v.ENTIS_BUNDLE)
        for field, value in (("HY_RHYTHM_SOURCE", "private-release"),
                             ("HY_RHYTHM_SOURCE", "cache"),
                             ("ENTIS_CONFIG_SOURCE", "drive"),
                             ("ENTIS_CONFIG_SOURCE", "cache"),
                             ("GITHUB_REF", "refs/heads/other"),
                             ("GITHUB_ACTOR", "other"),
                             ("GITHUB_TRIGGERING_ACTOR", "other"),
                             ("GITHUB_EVENT_NAME", "pull_request")):
            with self.subTest(field=field, value=value), self.assertRaises(v.Refused):
                v._native_profile_bundle({**env, field: value}, "nt")

    def test_original_led_workflow_installs_pinned_provider_before_direct_zip_route(self):
        workflow = (Path(__file__).resolve().parents[1] / ".github/workflows/native-runtime-profile.yml").read_text()
        branch = workflow.split("            if ($entisOriginalLed) {", 1)[1].split(
            "            if ($entisPortContinuous) {", 1)[0]
        pin = "-r tools/runtime_compare/native/windows_inline_requirements.txt"
        route = '--route original_led --windows-codec "$codec"'
        provider = workflow.split("          function Install-NativeInlineProvider {", 1)[1].split(
            "          $run = Join-Path", 1)[0]
        self.assertIn("--require-hashes", provider)
        self.assertIn(pin, provider)
        self.assertEqual(workflow.count(pin), 1)
        self.assertLess(branch.index("Install-NativeInlineProvider"), branch.index(route))
        self.assertIn('compare_entis_owned.py "$zip" "$godot" "$run"', branch)
        self.assertIn("URGAL_NATIVE_PRIVATE_BUNDLE_VERIFIED = 'entis'", branch)
        self.assertIn("exit $LASTEXITCODE", branch)
        self.assertNotIn("curl.exe", branch)
        self.assertIn("(inputs.profile != 'entis-yosuga-original-led' || (inputs.entis_config_source == 'private-release' && inputs.hy_rhythm_source == 'third'))", workflow)

    def test_private_profile_missing_manifest_and_part_failure_never_publish_zip(self):
        original = v.HY_BUNDLE
        plain, chunks, manifest = _fixture(bundle=original)
        bundle = original._replace(plain_size=len(plain), plain_sha256=_pin(plain))
        for missing in (True, False):
            with TemporaryDirectory() as root, patch.object(v, "HY_BUNDLE", bundle):
                workspace = Path(root) / v.WORKSPACE
                provider = Provider(manifest, chunks, workspace, bundle=bundle,
                                    corrupt={list(chunks)[1]: None})
                env = self.env(root, "" if missing else _pin(provider.manifest))
                real = v.Release(FIXTURE_TOKEN, bundle=bundle, connection=provider.connect)
                with patch.dict(os.environ, env, clear=True), patch.object(v, "Release", return_value=real), redirect_stdout(io.StringIO()) as log:
                    self.assertEqual(v.native_profile_main(platform="nt"), 2)
                self.assertFalse(workspace.exists())
                self.assertIn("MANIFEST_PIN_UNAVAILABLE" if missing else "SOURCE_UNAVAILABLE", log.getvalue())
                if missing:
                    self.assertEqual(provider.calls, [])


# Public generated metadata only; the dummy EXE and data contents are never
# parsed or executed, nor opened through the ZIP member interface.
_NORMAL = ("fixture/Start.exe", "fixture/nested/data/SiglusEngine.exe",
           "fixture/nested/data/Scene.pck", "fixture/nested/data/Gameexe.dat")


def _normal_zip(names=_NORMAL, *, zip64=False):
    out = io.BytesIO()
    # A reduced writer limit creates a genuine ZIP64 footer and local headers
    # without allocating a multi-gigabyte test file.
    with patch.object(zipfile, "ZIP64_LIMIT", 64 if zip64 else zipfile.ZIP64_LIMIT):
        with zipfile.ZipFile(out, "w", compression=zipfile.ZIP_STORED) as z:
            for name in names:
                z.writestr(name, b"generated metadata-only member")
    return out.getvalue()


class SiglusNormalPreflightTests(unittest.TestCase):
    def setUp(self):
        self.temp = TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.workspace = Path(self.temp.name) / v.WORKSPACE

    def inspect(self, plain):
        # A future accidental use of ZipFile.open/read/extract is a red test.
        with patch.object(zipfile.ZipFile, "open", side_effect=AssertionError("member opened")):
            return v._siglus_normal_candidate(io.BytesIO(plain))

    def test_exact_nested_normal_entry_and_inner_runtime_standard_and_zip64(self):
        for use_zip64 in (False, True):
            with self.subTest(zip64=use_zip64):
                self.assertEqual(self.inspect(_normal_zip(zip64=use_zip64)),
                                 (("fixture", "Start.exe"),
                                  ("fixture", "nested", "data", "SiglusEngine.exe")))
        self.assertEqual(self.inspect(_normal_zip(("fixture/START.EXE",
                         "fixture/nested/DATA/SIGLUSENGINE.EXE",
                         "fixture/nested/DATA/SCENE.PCK", "fixture/nested/DATA/GAMEEXE.DAT",
                         "unrelated/Start.exe"))),
                         (("fixture", "START.EXE"), ("fixture", "nested", "DATA", "SIGLUSENGINE.EXE")))

    def test_missing_or_wrong_inner_runtime_does_not_qualify_outer_launcher(self):
        controls = (
            _NORMAL[1:],  # no ordinary Start entry
            (_NORMAL[0], "fixture/SiglusEngine.exe", *_NORMAL[2:]),  # outer only
            (_NORMAL[0], _NORMAL[1], _NORMAL[2]),  # no Gameexe.dat
            ("other/Start.exe", *_NORMAL[1:]),  # no common installed ancestor
            ("fixture/nested/data/Start.exe", *_NORMAL[1:]),  # no distinct outer root
            (_NORMAL[0], "fixture/nested/assets/SiglusEngine.exe",
             "fixture/nested/assets/Scene.pck", "fixture/nested/assets/Gameexe.dat"),
        )
        for names in controls:
            with self.subTest(names=names), self.assertRaisesRegex(v.Refused, "^NORMAL_ENTRY_MISSING$"):
                self.inspect(_normal_zip(names))

    def test_multiple_complete_roots_or_multiple_plausible_start_ancestors_refuse(self):
        for names in (_NORMAL + ("fixture/nested/Start.exe",),
                      _NORMAL + tuple(n.replace("fixture/", "second/", 1) for n in _NORMAL)):
            with self.subTest(names=names), self.assertRaisesRegex(v.Refused, "^NORMAL_ENTRY_AMBIGUOUS$"):
                self.inspect(_normal_zip(names))

    def test_unsafe_names_and_metadata_refuse_without_member_access(self):
        symlink = zipfile.ZipInfo("fixture/alias")
        symlink.create_system = 3
        symlink.external_attr = (stat.S_IFLNK | 0o600) << 16
        reparse = zipfile.ZipInfo("fixture/reparse")
        reparse.create_system = 0
        reparse.external_attr = 0x400
        for extra in (
            "../escape", "/root", "fixture/C:/file", "fixture/.. /file",
            "fixture/LPT1.txt", "fixture/COM¹",
            "fixture/start.EXE", "FIXTURE/other.txt", "fixture/Start.exe/chained",
            symlink, reparse,
        ):
            with self.subTest(extra=extra), self.assertRaisesRegex(v.Refused, "^NORMAL_ARCHIVE_UNSAFE$"):
                self.inspect(_normal_zip((*_NORMAL, extra)))

        # ZipInfo normalizes Windows separators when writing, so write the
        # safe spelling first, then corrupt both generated header names.
        safe = b"fixture/evil"
        unsafe = b"fixture\\evil"
        plain = _normal_zip((*_NORMAL, safe.decode("ascii")))
        self.assertEqual(plain.count(safe), 2)  # local and central headers
        self.assertEqual(self.inspect(plain)[0], ("fixture", "Start.exe"))
        plain = plain.replace(safe, unsafe)
        self.assertEqual(plain.count(unsafe), 2)
        self.assertNotIn(safe, plain)
        for separator in ("/", "\\"):
            with self.subTest(separator=separator), patch.object(zipfile.os, "sep", separator):
                with zipfile.ZipFile(io.BytesIO(plain)) as bundle:
                    self.assertEqual(bundle.infolist()[-1].orig_filename.encode("ascii"), unsafe)
                with self.assertRaisesRegex(v.Refused, "^NORMAL_ARCHIVE_UNSAFE$"):
                    self.inspect(plain)

    def test_central_unicode_alias_does_not_invent_normal_entry(self):
        member = zipfile.ZipInfo(_NORMAL[0])
        alt = b"fixture/other.exe"
        extra = struct.pack("<BL", 1, zlib.crc32(_NORMAL[0].encode("ascii"))) + alt
        member.extra = struct.pack("<HH", 0x7075, len(extra)) + extra
        plain = _normal_zip((member, *_NORMAL[1:]))
        with zipfile.ZipFile(io.BytesIO(plain)) as bundle:
            self.assertEqual(bundle.infolist()[0].filename, alt.decode())
        with self.assertRaisesRegex(v.Refused, "^NORMAL_ARCHIVE_UNSAFE$"):
            self.inspect(plain)

    def test_local_unicode_alias_refuses_even_if_central_spelling_is_exact(self):
        member = zipfile.ZipInfo(_NORMAL[0])
        name = _NORMAL[0].encode()
        extra = struct.pack("<BL", 1, zlib.crc32(name)) + name
        member.extra = struct.pack("<HH", 0x7075, len(extra)) + extra
        plain = bytearray(_normal_zip((member, *_NORMAL[1:])))
        # Normal redundant Unicode extra accepted; altered local alternate
        # spelling is refused even though the central table remains identical.
        self.assertEqual(self.inspect(bytes(plain))[0], ("fixture", "Start.exe"))
        at = 30 + len(name) + 4 + 5
        plain[at:at + len(name)] = b"fixture/other.exe"
        with zipfile.ZipFile(io.BytesIO(plain)) as bundle:
            self.assertEqual(bundle.infolist()[0].filename, _NORMAL[0])
        with self.assertRaisesRegex(v.Refused, "^NORMAL_ARCHIVE_UNSAFE$"):
            self.inspect(bytes(plain))

    def test_local_header_mismatch_footer_identity_and_bounded_directory(self):
        plain = _normal_zip()
        with zipfile.ZipFile(io.BytesIO(plain)) as z:
            off = z.infolist()[0].header_offset
        damaged = bytearray(plain)
        damaged[off + 30] = ord("x")  # local name differs from the authenticated central name
        with self.assertRaisesRegex(v.Refused, "^NORMAL_ARCHIVE_UNSAFE$"):
            self.inspect(bytes(damaged))
        damaged = bytearray(plain)
        damaged[-12:-10] = (99).to_bytes(2, "little")  # EOCD entries total
        with self.assertRaisesRegex(v.Refused, "^NORMAL_ARCHIVE_UNVERIFIED$"):
            self.inspect(bytes(damaged))
        with patch.object(v, "NORMAL_DIRECTORY_LIMIT", 12), self.assertRaisesRegex(
                v.Refused, "^NORMAL_ARCHIVE_UNVERIFIED$"):
            self.inspect(plain)

    def _run(self, plain, *, option="true", actor="SMlc666"):
        _, chunks, doc = _fixture(inner=plain)
        provider = Provider(doc, chunks, self.workspace)
        digest = _pin(provider.manifest)
        env = {v.TOKEN_ENV: FIXTURE_TOKEN, v.PASSWORD_ENV: FIXTURE_PASSWORD, v.MANIFEST_ENV: digest,
               v.SIGLUS_PREFLIGHT_ENV: option, "GITHUB_REPOSITORY": "SMlc666/urgal",
               "GITHUB_REF": "refs/heads/main", "GITHUB_EVENT_NAME": "workflow_dispatch",
               "GITHUB_WORKFLOW_REF": v.WORKFLOW_REF, "GITHUB_REPOSITORY_OWNER": "SMlc666",
               "GITHUB_ACTOR": actor, "GITHUB_TRIGGERING_ACTOR": actor, "RUNNER_TEMP": self.temp.name}
        client = v.Release(FIXTURE_TOKEN, connection=provider.connect)
        with patch.dict(os.environ, env, clear=True), patch.object(v, "Release", return_value=client):
            with patch.object(zipfile.ZipFile, "open", side_effect=AssertionError("member opened")):
                with redirect_stdout(io.StringIO()) as out:
                    code = v.main()
            self.assertFalse({v.SIGLUS_PREFLIGHT_ENV, v.TOKEN_ENV, v.PASSWORD_ENV, v.MANIFEST_ENV}
                             & set(os.environ))
        return code, out.getvalue(), provider.calls

    def test_direct_inner_stages_only_verified_original_installation_subtree(self):
        names = ("fixture/Start.exe", "fixture/StartData/GameData/data/SiglusEngine.exe",
                 "fixture/StartData/GameData/data/Gameexe.dat", "fixture/StartData/GameData/data/Scene.pck",
                 "fixture/StartData/GameData/dependency.dll", "unrelated/other.txt")
        plain = _normal_zip(names, zip64=True)
        _, chunks, doc = _fixture(inner=plain)
        workspace = self.workspace.resolve()
        provider = Provider(doc, chunks, workspace)
        count, target, pin = v.prepare(v.Release(FIXTURE_TOKEN, connection=provider.connect),
                                      _pin(provider.manifest), FIXTURE_PASSWORD, workspace, siglus_inner=True)
        self.assertEqual(count, 3)
        self.assertEqual(target, workspace.joinpath("install", *names[1].split("/")))
        for name in names[:-1]:
            self.assertEqual(workspace.joinpath("install", *name.split("/")).read_bytes(),
                             b"generated metadata-only member")
        self.assertFalse((workspace / "install/unrelated").exists())
        self.assertFalse((workspace / "payload.zip").exists())
        self.assertEqual(pin, _pin(target.read_bytes()))

    def test_direct_inner_unsafe_archive_refuses_before_any_member_open(self):
        plain = _normal_zip((*_NORMAL, "../escape"))
        _, chunks, doc = _fixture(inner=plain)
        provider = Provider(doc, chunks, self.workspace)
        with patch.object(zipfile.ZipFile, "open", side_effect=AssertionError("unsafe member opened")):
            with self.assertRaisesRegex(v.Refused, "^NORMAL_ARCHIVE_UNSAFE$"):
                v.prepare(v.Release(FIXTURE_TOKEN, connection=provider.connect),
                          _pin(provider.manifest), FIXTURE_PASSWORD, self.workspace, siglus_inner=True)
        self.assertFalse(self.workspace.exists())

    def test_direct_mode_requires_owner_and_exclusive_option_before_transport(self):
        env = {v.TOKEN_ENV: FIXTURE_TOKEN, v.PASSWORD_ENV: FIXTURE_PASSWORD, v.MANIFEST_ENV: "f" * 64,
               v.SIGLUS_INNER_ENV: "true", v.SIGLUS_PREFLIGHT_ENV: "true",
               "GITHUB_REPOSITORY": "SMlc666/urgal", "GITHUB_REF": "refs/heads/main",
               "GITHUB_EVENT_NAME": "workflow_dispatch", "GITHUB_WORKFLOW_REF": v.WORKFLOW_REF,
               "GITHUB_REPOSITORY_OWNER": "SMlc666", "GITHUB_ACTOR": "SMlc666",
               "GITHUB_TRIGGERING_ACTOR": "SMlc666", "RUNNER_TEMP": self.temp.name}
        for changed, reason in (({}, "NORMAL_INNER_MODE"),
                                ({"GITHUB_ACTOR": "foreign"}, "TRUSTED_MAIN_REQUIRED")):
            with patch.dict(os.environ, {**env, **changed}, clear=True), patch.object(v, "Release") as provider, redirect_stdout(io.StringIO()) as log:
                self.assertEqual(v.main(), 2)
                self.assertEqual(log.getvalue(), f"SIGLUS_INNER_DIRECT={reason} frame=not_observed comparison=not_run\n")
                provider.assert_not_called()
        self.assertFalse(self.workspace.exists())

    def test_port_mode_exclusive_and_owner_bound(self):
        env = {v.TOKEN_ENV: FIXTURE_TOKEN, v.PASSWORD_ENV: FIXTURE_PASSWORD, v.MANIFEST_ENV: "f" * 64,
               v.SIGLUS_PORT_ENV: "true",
               "GITHUB_REPOSITORY": "SMlc666/urgal", "GITHUB_REF": "refs/heads/main",
               "GITHUB_EVENT_NAME": "workflow_dispatch", "GITHUB_WORKFLOW_REF": v.WORKFLOW_REF,
               "GITHUB_REPOSITORY_OWNER": "SMlc666", "GITHUB_ACTOR": "SMlc666",
               "GITHUB_TRIGGERING_ACTOR": "SMlc666", "RUNNER_TEMP": self.temp.name}
        for changes, reason in (
            ({v.SIGLUS_INNER_ENV: "true"}, "NORMAL_INNER_MODE"),
            ({v.SIGLUS_PREFLIGHT_ENV: "true"}, "NORMAL_INNER_MODE"),
            ({"GITHUB_ACTOR": "foreign"}, "TRUSTED_MAIN_REQUIRED"),
        ):
            with patch.dict(os.environ, {**env, **changes}, clear=True), patch.object(v, "Release") as provider, redirect_stdout(io.StringIO()) as log:
                self.assertEqual(v.main(), 2)
                self.assertEqual(log.getvalue(), f"SIGLUS_PORT_NORMAL={reason} frame=not_observed comparison=not_run\n")
                provider.assert_not_called()
                self.assertNotIn(v.SIGLUS_PORT_ENV, os.environ)
        self.assertFalse(self.workspace.exists())

    def test_pair_mode_exclusive_owner_bound_and_not_implicitly_selected(self):
        env = {v.TOKEN_ENV: FIXTURE_TOKEN, v.PASSWORD_ENV: FIXTURE_PASSWORD, v.MANIFEST_ENV: "f" * 64,
               v.SIGLUS_PAIR_ENV: "true", "GITHUB_REPOSITORY": "SMlc666/urgal", "GITHUB_REF": "refs/heads/main",
               "GITHUB_EVENT_NAME": "workflow_dispatch", "GITHUB_WORKFLOW_REF": v.WORKFLOW_REF,
               "GITHUB_REPOSITORY_OWNER": "SMlc666", "GITHUB_ACTOR": "SMlc666",
               "GITHUB_TRIGGERING_ACTOR": "SMlc666", "RUNNER_TEMP": self.temp.name}
        for changes, reason in (({v.SIGLUS_INNER_ENV: "true"}, "NORMAL_INNER_MODE"),
                                ({v.SIGLUS_PORT_ENV: "true"}, "NORMAL_INNER_MODE"),
                                ({v.SIGLUS_PREFLIGHT_ENV: "true"}, "NORMAL_INNER_MODE"),
                                ({"GITHUB_ACTOR": "foreign"}, "TRUSTED_MAIN_REQUIRED")):
            with patch.dict(os.environ, {**env, **changes}, clear=True), patch.object(v, "Release") as provider, redirect_stdout(io.StringIO()) as log:
                self.assertEqual(v.main(), 2)
                self.assertEqual(log.getvalue(), f"SIGLUS_PAIRED={reason} frame=not_observed comparison=not_run\n")
                provider.assert_not_called()
                self.assertNotIn(v.SIGLUS_PAIR_ENV, os.environ)
        self.assertFalse(self.workspace.exists())

    @unittest.skipUnless(os.name == "nt", "Windows-only ordinary paired selection")
    def test_pair_mode_one_authenticated_baseline_then_cleanup(self):
        _, chunks, doc = _fixture(inner=_normal_zip())
        provider = Provider(doc, chunks, self.workspace)
        env = {v.TOKEN_ENV: FIXTURE_TOKEN, v.PASSWORD_ENV: FIXTURE_PASSWORD,
               v.MANIFEST_ENV: _pin(provider.manifest), v.SIGLUS_PAIR_ENV: "true",
               "GITHUB_REPOSITORY": "SMlc666/urgal", "GITHUB_REF": "refs/heads/main",
               "GITHUB_EVENT_NAME": "workflow_dispatch", "GITHUB_WORKFLOW_REF": v.WORKFLOW_REF,
               "GITHUB_REPOSITORY_OWNER": "SMlc666", "GITHUB_ACTOR": "SMlc666",
               "GITHUB_TRIGGERING_ACTOR": "SMlc666", "RUNNER_TEMP": self.temp.name}
        client = v.Release(FIXTURE_TOKEN, connection=provider.connect)
        receipt = ('semantic=not_run left=hard_decide right=hard_decide edges=1 closed=1 '
                   'matched=1 differing=0 frontier=0 first=action_catalog_incomplete native_report=not_observed original_phase=not_started port_phase=not_started both_owned_live=1 visual=not_run audio=not_run')
        def run(target, pin, workspace):
            self.assertEqual(workspace, self.workspace.resolve())
            self.assertTrue(target.is_file())
            self.assertEqual(pin, _pin(target.read_bytes()))
            self.assertFalse((workspace / "payload.zip").exists())
            self.assertFalse({v.TOKEN_ENV, v.PASSWORD_ENV, v.MANIFEST_ENV} & set(os.environ))
            return receipt, True
        with patch.dict(os.environ, env, clear=True), patch.object(v, "Release", return_value=client), patch.object(v, "_run_pair", side_effect=run) as pair, patch.object(v, "_run_port") as port, patch.object(v, "_run_direct") as direct, redirect_stdout(io.StringIO()) as log:
            self.assertEqual(v.main(), 0)
            pair.assert_called_once()
            port.assert_not_called()
            direct.assert_not_called()
        self.assertFalse(self.workspace.exists())
        self.assertIn("SIGLUS_PAIRED=" + receipt, log.getvalue())
        self.assertNotIn(FIXTURE_PASSWORD, log.getvalue())

    @unittest.skipUnless(os.name == "nt", "Windows-only normal port selection")
    def test_port_mode_uses_verified_data_once_and_removes_private_files(self):
        _, chunks, doc = _fixture(inner=_normal_zip())
        provider = Provider(doc, chunks, self.workspace)
        env = {v.TOKEN_ENV: FIXTURE_TOKEN, v.PASSWORD_ENV: FIXTURE_PASSWORD,
               v.MANIFEST_ENV: _pin(provider.manifest), v.SIGLUS_PORT_ENV: "true",
               "GITHUB_REPOSITORY": "SMlc666/urgal", "GITHUB_REF": "refs/heads/main",
               "GITHUB_EVENT_NAME": "workflow_dispatch", "GITHUB_WORKFLOW_REF": v.WORKFLOW_REF,
               "GITHUB_REPOSITORY_OWNER": "SMlc666", "GITHUB_ACTOR": "SMlc666",
               "GITHUB_TRIGGERING_ACTOR": "SMlc666", "RUNNER_TEMP": self.temp.name}
        client = v.Release(FIXTURE_TOKEN, connection=provider.connect)
        def run(target, workspace):
            self.assertEqual(workspace, self.workspace.resolve())
            self.assertEqual(target, workspace.joinpath("install", *_NORMAL[1].split("/")))
            self.assertTrue(target.is_file())
            self.assertFalse((workspace / "payload.zip").exists())
            self.assertFalse({v.TOKEN_ENV, v.PASSWORD_ENV, v.MANIFEST_ENV} & set(os.environ))
            return "process_created identity=verified window=visible state=running_at_cutoff exit_code=none dialog_reason=not_observed frame=not_observed launch=configuration_required"
        with patch.dict(os.environ, env, clear=True), patch.object(v, "Release", return_value=client), patch.object(v, "_run_port", side_effect=run) as port, patch.object(v, "_run_direct") as direct, redirect_stdout(io.StringIO()) as log:
            self.assertEqual(v.main(), 2)
            port.assert_called_once()
            direct.assert_not_called()
        self.assertFalse(self.workspace.exists())
        self.assertIn("launch=configuration_required", log.getvalue())
        self.assertNotIn(FIXTURE_PASSWORD, log.getvalue())

    def test_opt_in_reuses_real_encrypted_fixture_transport_only(self):
        plain = _normal_zip()
        code, output, calls = self._run(plain)
        self.assertEqual(code, 0)
        self.assertRegex(output, r"^SIGLUS_NORMAL_PREFLIGHT=ENTRY_METADATA_CANDIDATE startup=not_run comparison=not_run parts=3 duration_ms=[0-9]+\n$")
        self.assertEqual([host for host, _, _, _ in calls], [v.API, v.API, *[v.API, CDN] * 3])
        self.assertEqual((self.workspace / "payload.zip").read_bytes(), plain)
        self.assertEqual([p.name for p in self.workspace.iterdir()], ["payload.zip"])
        for private in ("fixture", "Start.exe", "SiglusEngine.exe", FIXTURE_TOKEN, FIXTURE_PASSWORD,
                        _pin(plain), v.TAG):
            self.assertNotIn(private, output)

    def test_opt_in_refusal_cleans_plaintext_and_never_retries(self):
        code, output, calls = self._run(_normal_zip(_NORMAL[1:]))
        self.assertEqual((code, output), (2, "SIGLUS_NORMAL_PREFLIGHT=NORMAL_ENTRY_MISSING startup=not_run comparison=not_run\n"))
        self.assertEqual(len(calls), 8)
        self.assertFalse(self.workspace.exists())

    def test_default_transport_unchanged_and_flags_fail_closed(self):
        # Existing verification-only route never parses the path metadata.
        with patch.object(v, "_siglus_normal_candidate", side_effect=AssertionError("must not inspect")):
            code, output, calls = self._run(_normal_zip(_NORMAL[1:]), option="false")
        self.assertEqual(code, 0)
        self.assertRegex(output, r"^PRIVATE_ASSET=VERIFIED parts=3 duration_ms=[0-9]+\n$")
        self.assertEqual(len(calls), 8)
        self.assertTrue(self.workspace.exists())
        for option, actor in (("true", "other"), ("forged", "SMlc666")):
            code, output, calls = self._run(_normal_zip(), option=option, actor=actor)
            self.assertEqual(code, 2)
            self.assertIn("TRUSTED_MAIN_REQUIRED" if actor == "other" else "NORMAL_PREFLIGHT_MODE", output)
            self.assertEqual(calls, [])


class OfflinePackerTests(unittest.TestCase):
    def setUp(self):
        self.temp = TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.plain, _, _ = _fixture()
        self.source = self.root / "generated-local.zip"
        self.source.write_bytes(self.plain)
        self.output = self.root / "sealed"
        self.bundle = v.HY_BUNDLE._replace(plain_size=len(self.plain), plain_sha256=_pin(self.plain))

    def _pack(self, *, ask=lambda: FIXTURE_PASSWORD):
        with patch.object(v, "HY_BUNDLE", self.bundle), patch.object(packer, "PART_BYTES", 128):
            return packer.pack(self.bundle, self.source, self.output, ask=ask)

    def test_real_split_aes_roundtrip_uses_existing_verifier_for_both_namespaces(self):
        # Tiny different volume widths deliberately bisect encrypted headers,
        # ciphertext blocks and 7z reads. The verifier concatenates the bytes.
        for attr in ("HY_BUNDLE", "ENTIS_BUNDLE"):
            for width in (33, 53, 64, 127, 128, 129):
                with self.subTest(family=attr, width=width):
                    bundle = getattr(v, attr)._replace(plain_size=len(self.plain), plain_sha256=_pin(self.plain))
                    output = self.root / f"{attr}-{width}"
                    workspace = self.root / f"{attr}-{width}-verified"
                    verify = packer._verify_roundtrip

                    def only_ciphertext(base, plain, password):
                        paths = set(base.parent.iterdir())
                        self.assertTrue(all(p.name.startswith(base.name + ".") for p in paths))
                        verify(base, plain, password)
                        self.assertEqual(paths, set(base.parent.iterdir()))

                    with (patch.object(v, attr, bundle),
                          patch.object(packer, "PART_BYTES", width),
                          patch.object(packer, "_verify_roundtrip", side_effect=only_ciphertext)):
                        count, pin = packer.pack(bundle, self.source, output, ask=lambda: FIXTURE_PASSWORD)
                        manifest = (output / "manifest.json").read_bytes()
                        self.assertEqual(_pin(manifest), pin)
                        encrypted, plain = v._parse_manifest(manifest, bundle)
                        chunks = {p["name"]: (output / p["name"]).read_bytes() for p in encrypted["parts"]}
                        self.assertEqual(set(p.name for p in output.iterdir()), {"manifest.json", *chunks})
                        self.assertEqual(len(chunks), count)
                        self.assertGreater(count, 1)
                        self.assertTrue(all(len(data) <= width for data in chunks.values()))
                        self.assertEqual(plain["sha256"], _pin(self.plain))
                        provider = Provider(json.loads(manifest), chunks, workspace, manifest=manifest, bundle=bundle)
                        self.assertEqual(provider.prepare(pin=pin), count)
                        self.assertEqual((workspace / "payload.zip").read_bytes(), self.plain)
        self.assertEqual(self.source.read_bytes(), self.plain)
        self.assertFalse(list(self.root.glob(".urgal-pack-*")))

    def test_wrong_source_disk_and_existing_output_refused_before_password(self):
        def unexpected():
            raise AssertionError("password requested before admission")
        self.source.write_bytes(self.plain + b"x")
        with self.assertRaisesRegex(v.Refused, "^PLAINTEXT_PIN_UNVERIFIED$"):
            self._pack(ask=unexpected)
        changed = bytearray(self.plain)
        changed[40] ^= 1
        self.source.write_bytes(changed)
        self.assertTrue(zipfile.is_zipfile(self.source))
        with self.assertRaisesRegex(v.Refused, "^PLAINTEXT_PIN_UNVERIFIED$"):
            self._pack(ask=unexpected)
        self.source.write_bytes(self.plain)
        with patch.object(packer.shutil, "disk_usage", return_value=type("Disk", (), {"free": 1})()):
            with self.assertRaisesRegex(v.Refused, "^PRIVATE_WORKSPACE_SPACE$"):
                self._pack(ask=unexpected)
        self.output.mkdir()
        marker = self.output / "existing.txt"
        marker.write_text("fixture")
        with self.assertRaisesRegex(v.Refused, "^OUTPUT_UNAVAILABLE$"):
            self._pack(ask=unexpected)
        self.assertEqual(marker.read_text(), "fixture")
        self.assertFalse(list(self.root.glob(".urgal-pack-*")))

    def test_actual_wrong_password_and_failed_publish_leave_no_output(self):
        verify = packer._verify_roundtrip
        with patch.object(packer, "_verify_roundtrip",
                          side_effect=lambda base, plain, password: verify(base, plain, "wrong-generated-password")):
            with self.assertRaisesRegex(v.Refused, "^ARCHIVE_UNVERIFIED$"):
                self._pack()
        self.assertFalse(self.output.exists())
        self.assertFalse(list(self.root.glob(".urgal-pack-*")))
        with patch.object(v, "_private_file", side_effect=OSError("fixture publish failure")):
            with self.assertRaises(OSError):
                self._pack()
        self.assertFalse(self.output.exists())
        self.assertFalse(list(self.root.glob(".urgal-pack-*")))

    def test_password_terminal_refusal_and_mismatch(self):
        def would_echo(*_):
            packer.warnings.warn("generated echo fallback", packer.getpass.GetPassWarning)
            raise AssertionError("echo fallback must be refused before input")
        with patch.object(packer.getpass, "getpass", side_effect=would_echo) as prompt:
            with self.assertRaisesRegex(v.Refused, "^PASSWORD_TERMINAL_REQUIRED$"):
                packer._password()
            prompt.assert_called_once()
        for values in ((FIXTURE_PASSWORD, "different-generated-password"), ("", ""), ("x\0y", "x\0y")):
            with patch.object(packer.getpass, "getpass", side_effect=values):
                with self.assertRaisesRegex(v.Refused, "^PASSWORD_UNAVAILABLE$"):
                    packer._password()
        with patch.object(packer.getpass, "getpass", side_effect=[FIXTURE_PASSWORD] * 2):
            self.assertEqual(packer._password(), FIXTURE_PASSWORD)

    @unittest.skipUnless(os.name == "posix", "POSIX generated terminal control")
    def test_actual_terminal_does_not_echo_generated_password(self):
        import pty
        import select
        import subprocess
        import sys
        from time import monotonic
        master, slave = pty.openpty()
        code = ("import os,sys;sys.path.insert(0,os.getcwd());"
                "import pack_private_assets as p;p._password();print('TERMINAL_VERIFIED')")
        child = subprocess.Popen([sys.executable, "-I", "-c", code],
                                 cwd=Path(__file__).parent, stdin=slave, stdout=slave, stderr=slave,
                                 start_new_session=True)
        os.close(slave)
        received = bytearray()

        def wait_for(marker):
            until = monotonic() + 5
            while marker not in received:
                ready, _, _ = select.select([master], [], [], max(0, until - monotonic()))
                self.assertTrue(ready and monotonic() < until, "generated terminal prompt missing")
                received.extend(os.read(master, 1024))

        try:
            wait_for(b"Existing private asset password:")
            os.write(master, FIXTURE_PASSWORD.encode() + bytes([10]))
            wait_for(b"Repeat existing password:")
            os.write(master, FIXTURE_PASSWORD.encode() + bytes([10]))
            wait_for(b"TERMINAL_VERIFIED")
            self.assertEqual(child.wait(timeout=5), 0)
            self.assertNotIn(FIXTURE_PASSWORD.encode(), received)
        finally:
            if child.poll() is None:
                child.kill()
                child.wait()
            os.close(master)

    def test_cli_prints_only_manifest_identity_and_not_password_or_paths(self):
        with patch.object(v, "HY_BUNDLE", self.bundle), patch.object(packer, "PART_BYTES", 128), \
                patch.object(packer.getpass, "getpass", side_effect=[FIXTURE_PASSWORD] * 2) as prompt, \
                redirect_stdout(io.StringIO()) as log:
            self.assertEqual(packer.main(["hy", str(self.source), str(self.output)]), 0)
        self.assertEqual(prompt.call_count, 2)
        manifest = (self.output / "manifest.json").read_bytes()
        self.assertRegex(log.getvalue(), r"^PRIVATE_BUNDLE=VERIFIED tag=bundle-hy-sr-v1 parts=\d+ manifest_sha256=" +
                         _pin(manifest) + "\n$")
        self.assertNotIn(FIXTURE_PASSWORD, log.getvalue())
        self.assertNotIn(str(self.source), log.getvalue())


class SeedProvider:
    """Generated private-only Release API, including upload stream and draft lifecycle."""
    def __init__(self):
        self.releases, self.data, self.events = {}, {}, []
        self.next_id = 100
        self.private = True
        self.bad_repo = False
        self.corrupt = set()
        self.corrupt_final = False
        self.fail_publish = False
        self.fail_delete = False
        self.upload_faults = []

    def _id(self):
        self.next_id += 1
        return self.next_id

    def connect(self, host, timeout):
        p = self

        class Connection:
            def request(self, method, target, headers, body=None):
                assert host in (v.API, seed.UPLOADS)
                assert headers["Authorization"] == "Bearer " + FIXTURE_TOKEN
                assert headers.get("Accept-Encoding") == "identity"
                self.args = method, target, headers, body

            def getresponse(self):
                method, target, headers, body = self.args
                def reply(doc, status=200):
                    return Reply(status, json.dumps(doc).encode("ascii"))
                p.events.append((method, target))
                if host == seed.UPLOADS:
                    assert method == "POST" and target.startswith(v.BASE + "/")
                    release_id = int(target.split("/")[-2])
                    doc = p.releases[release_id]
                    assert doc["draft"] and p.private
                    name = target.split("?name=")[1]
                    assert name == "manifest.json" or name.startswith(("bundle-hy.7z.part", "bundle-entis.7z.part"))
                    fault = p.upload_faults.pop(0) if p.upload_faults else None
                    if fault in ("timeout", "reset", "transport", "http503", "http429", "http429_long",
                                 "http403", "draft_changed"):
                        # Consume an actual prefix of the stream before simulating
                        # the failed request; the next attempt must reopen at 0.
                        assert body.read(17)
                        if fault == "timeout":
                            raise TimeoutError("private transport detail")
                        if fault == "reset":
                            raise ConnectionResetError("private transport detail")
                        if fault == "transport":
                            raise seed.HTTPException("private transport detail")
                        if fault == "draft_changed":
                            doc["tag_name"] = "generated-unexpected-tag"
                            raise ConnectionResetError("private transport detail")
                        if fault.startswith("http429"):
                            return Reply(429, **{"Retry-After": "60" if fault.endswith("_long") else "2"})
                        return Reply(503 if fault == "http503" else 403)
                    blocks = []
                    while chunk := body.read(17):
                        blocks.append(chunk)
                    raw = b"".join(blocks)
                    assert len(raw) == int(headers["Content-Length"])
                    aid = p._id()
                    row = {"name": name, "id": aid, "size": len(raw), "state": "uploaded",
                           "digest": "sha256:" + _pin(raw), "url": f"https://{v.API}{v.BASE}/assets/{aid}"}
                    if fault == "starter":
                        row.update(size=0, state="starter", digest=None)
                    elif fault == "wrong_digest":
                        row["digest"] = "sha256:" + "0" * 64
                    elif fault == "missing_digest":
                        row["digest"] = None
                    elif fault == "wrong_size":
                        row["size"] += 1
                    elif fault == "wrong_url":
                        row["url"] = "https://example.invalid/unrelated"
                    elif fault == "foreign_asset":
                        row["name"] = "generated-unexpected.bin"
                    elif fault == "prior_changed":
                        assert doc["assets"]
                        doc["assets"][0]["digest"] = "sha256:" + "0" * 64
                    elif fault == "prior_missing":
                        assert doc["assets"]
                        doc["assets"].pop(0)
                    doc["assets"].append(row)
                    p.data[aid] = raw
                    if fault == "starter":
                        return Reply(503)
                    if fault in ("reset_after_commit", "wrong_digest", "missing_digest", "wrong_size",
                                 "wrong_url", "foreign_asset", "prior_changed", "prior_missing"):
                        raise ConnectionResetError("private transport detail")
                    return reply(row, 201)
                if target == f"/repos/{v.REPOSITORY}":
                    return reply({"full_name": "not/your-repo" if p.bad_repo else v.REPOSITORY,
                                  "private": p.private, "visibility": "private" if p.private else "public"})
                if target == f"{v.BASE}?per_page=100":
                    return reply(list(p.releases.values()))
                if "/git/ref/tags/" in target:
                    tag = target.rsplit("/", 1)[1]
                    return Reply(200 if any(r["tag_name"] == tag and not r["draft"] for r in p.releases.values()) else 404)
                if target == v.BASE and method == "POST":
                    assert p.private
                    value = json.loads(body)
                    assert value["draft"] is True and value["tag_name"].startswith(("bundle-hy-", "bundle-entis-"))
                    rid = p._id()
                    doc = {"id": rid, "tag_name": value["tag_name"], "draft": True,
                           "published_at": None, "assets": []}
                    p.releases[rid] = doc
                    return reply(doc, 201)
                if target.startswith(v.BASE + "/assets/"):
                    aid = int(target.rsplit("/", 1)[1])
                    doc = next(r for r in p.releases.values() if any(a["id"] == aid for a in r["assets"]))
                    asset = next(a for a in doc["assets"] if a["id"] == aid)
                    raw = p.data[aid]
                    if aid in p.corrupt or (p.corrupt_final and not doc["tag_name"].endswith("-transit")
                                             and asset["name"] != "manifest.json"):
                        raw = bytes([raw[0] ^ 1]) + raw[1:]
                    return Reply(200, raw, **{"Content-Length": str(len(raw))})
                if target.startswith(v.BASE + "/tags/"):
                    tag = target.rsplit("/", 1)[1]
                    doc = next((r for r in p.releases.values() if r["tag_name"] == tag and not r["draft"]), None)
                    return reply(doc) if doc is not None else Reply(404)
                if target.startswith(v.BASE + "/"):
                    rid = int(target.rsplit("/", 1)[1])
                    doc = p.releases.get(rid)
                    if doc is None:
                        return Reply(404)
                    if method == "PATCH":
                        assert json.loads(body) == {"draft": False} and doc["draft"]
                        assert not doc["tag_name"].endswith("-transit")
                        # Publication must follow actual remote download of every asset.
                        assert all(("GET", f"{v.BASE}/assets/{a['id']}") in p.events for a in doc["assets"])
                        if p.fail_publish:
                            return Reply(500)
                        doc["draft"], doc["published_at"] = False, "generated-time"
                    if method == "DELETE":
                        assert doc["draft"] and doc["tag_name"].endswith("-transit")
                        assert any(not r["draft"] for r in p.releases.values())
                        if p.fail_delete:
                            return Reply(500)
                        del p.releases[rid]
                        for asset in doc["assets"]:
                            del p.data[asset["id"]]
                        return Reply(204)
                    return reply(doc)
                raise AssertionError("unexpected destination")

            def close(self):
                pass

        return Connection()


class PrivateTransitTests(unittest.TestCase):
    def setUp(self):
        self.tmp = TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.plain, _, _ = _fixture()
        self.source = self.root / "generated.zip"
        self.source.write_bytes(self.plain)
        self.key = "generated-transit-key"
        self.bundle = v.HY_BUNDLE._replace(plain_size=len(self.plain), plain_sha256=_pin(self.plain))
        self.policy = patch.object(v, "HY_BUNDLE", self.bundle)
        self.policy.start()
        self.addCleanup(self.policy.stop)
        self.parts = patch.object(packer, "PART_BYTES", 128)
        self.parts.start()
        self.addCleanup(self.parts.stop)
        self.provider = SeedProvider()

    def stage(self):
        rid, pin, count = seed.stage_transit(self.bundle, self.source, self.root, self.key,
                                             FIXTURE_TOKEN, connection=self.provider.connect)
        self.assertGreater(count, 1)
        return rid, pin

    def rewrap(self, rid, pin, *, key=None):
        return seed.rewrap(self.bundle, self.root, rid, pin, key or self.key, FIXTURE_PASSWORD,
                           FIXTURE_TOKEN, connection=self.provider.connect)

    def assert_clean_local(self):
        self.assertEqual({p.name for p in self.root.iterdir()}, {"generated.zip"})
        self.assertEqual(self.source.read_bytes(), self.plain)

    def drive_environment(self, file_id):
        return {"GITHUB_ACTIONS": "true", "GITHUB_REPOSITORY": "SMlc666/urgal",
                "GITHUB_REF": "refs/heads/main", "GITHUB_EVENT_NAME": "workflow_dispatch",
                "GITHUB_WORKFLOW_REF": v.WORKFLOW_REF, "GITHUB_REPOSITORY_OWNER": "SMlc666",
                "GITHUB_ACTOR": "SMlc666", "GITHUB_TRIGGERING_ACTOR": "SMlc666",
                "RUNNER_TEMP": str(self.root), seed.FAMILY_ENV: "hy", seed.SOURCE_ENV: "gdown",
                seed.DRIVE_ID_ENV: file_id, seed.WRITE_ENV: FIXTURE_TOKEN,
                v.PASSWORD_ENV: FIXTURE_PASSWORD}

    @unittest.skipUnless(os.name == "posix", "gdown seed entry point is Ubuntu-only")
    def test_owner_main_gdown_uses_no_transit_and_verifies_encrypted_release(self):
        synthetic_id = "generated_drive_ID_for_unit_test"
        env = self.drive_environment(synthetic_id)
        publish = seed.seed_drive

        def fake_gdown(argv, **options):
            self.assertIn(("GET", f"/repos/{v.REPOSITORY}"), self.provider.events)
            self.assertFalse(self.provider.releases)
            self.assertEqual(argv[1:4], ["-I", "-c", seed._GDOWN_CHILD])
            self.assertEqual(argv[-1], str(len(self.plain)))
            self.assertEqual(options["input"], synthetic_id)
            self.assertEqual(set(options["env"]), {"HOME", "TMPDIR", "PATH", "LANG"})
            self.assertFalse({seed.WRITE_ENV, seed.DRIVE_ID_ENV, v.PASSWORD_ENV} & os.environ.keys())
            self.assertNotIn(synthetic_id, " ".join(argv))
            self.assertEqual(options["stdout"], subprocess.DEVNULL)
            self.assertEqual(options["stderr"], subprocess.DEVNULL)
            self.assertLess(options["timeout"], 15 * 60)
            Path(argv[-2]).write_bytes(self.plain)

        with patch.dict(os.environ, env, clear=True), patch.object(seed, "seed_drive",
                side_effect=lambda *args: publish(*args, connection=self.provider.connect)), \
                patch.object(seed.subprocess, "run", side_effect=fake_gdown) as download, \
                redirect_stdout(io.StringIO()) as log:
            self.assertEqual(seed.main(), 0)
        download.assert_called_once()
        self.assertRegex(log.getvalue(), r"^PRIVATE_BUNDLE_SEED=PUBLISHED parts=\d+ source=gdown\n$")
        final, = self.provider.releases.values()
        self.assertFalse(final["draft"])
        self.assertEqual(final["tag_name"], self.bundle.tag)
        self.assertFalse(any(method == "DELETE" for method, _ in self.provider.events))
        manifest = next(a for a in final["assets"] if a["name"] == "manifest.json")
        dest = self.root / "published-check"
        self.assert_clean_local()
        v.prepare(v.Release(FIXTURE_TOKEN, bundle=self.bundle, connection=self.provider.connect),
                  _pin(self.provider.data[manifest["id"]]), FIXTURE_PASSWORD, dest)
        self.assertEqual((dest / "payload.zip").read_bytes(), self.plain)

    def test_drive_refuses_bad_id_partial_source_same_size_wrong_pin_or_failed_download(self):
        synthetic_id = "generated_drive_ID_for_unit_test"
        different_zip = bytearray(self.plain)
        different_zip[35] ^= 1
        for file_id, body, reason in (
                ("https://example.org/file", self.plain, "DRIVE_ID_UNVERIFIED"),
                (synthetic_id, self.plain[:-1], "PLAINTEXT_PIN_UNVERIFIED"),
                (synthetic_id, different_zip, "PLAINTEXT_PIN_UNVERIFIED"),
                (synthetic_id, None, "DRIVE_SOURCE_UNAVAILABLE")):
            with self.subTest(reason=reason):
                self.provider = SeedProvider()

                def fake_gdown(argv, **options):
                    if body is None:
                        raise subprocess.TimeoutExpired(argv + [synthetic_id], options["timeout"])
                    Path(argv[-2]).write_bytes(body)

                with patch.object(seed.subprocess, "run", side_effect=fake_gdown), \
                        self.assertRaisesRegex(v.Refused, "^" + reason + "$") as refused:
                    seed.seed_drive(self.bundle, self.root, file_id, FIXTURE_PASSWORD,
                                    FIXTURE_TOKEN, connection=self.provider.connect)
                self.assertNotIn(synthetic_id, str(refused.exception))
                self.assertFalse(self.provider.releases)
                self.assertFalse(any(method == "POST" for method, _ in self.provider.events))
                self.assert_clean_local()

    def test_drive_does_not_fetch_if_destination_is_public_or_already_present(self):
        for already in (False, True):
            with self.subTest(already=already):
                self.provider = SeedProvider()
                if already:
                    seed.Publisher(FIXTURE_TOKEN, self.bundle,
                                   connection=self.provider.connect).create(transit=False)
                else:
                    self.provider.private = False
                with patch.object(seed, "_download_drive") as download, self.assertRaisesRegex(
                        v.Refused, "^" + ("DRAFT_ALREADY_PRESENT" if already
                                         else "PRIVATE_REPOSITORY_REQUIRED") + "$"):
                    seed.seed_drive(self.bundle, self.root, "generated_drive_ID_for_unit_test",
                                    FIXTURE_PASSWORD, FIXTURE_TOKEN, connection=self.provider.connect)
                download.assert_not_called()
                self.assert_clean_local()

    @unittest.skipUnless(os.name == "posix", "gdown seed entry point is Ubuntu-only")
    def test_drive_main_refuses_mixed_sources_and_untrusted_actor(self):
        env = self.drive_environment("generated_drive_ID_for_unit_test")
        for overrides, reason in (
                ({"GITHUB_TRIGGERING_ACTOR": "other"}, "TRUSTED_MAIN_REQUIRED"),
                ({seed.TRANSIT_KEY_ENV: "generated-unused"}, "SEED_SOURCE_CONFLICT"),
                ({seed.SOURCE_ENV: "transit"}, "SEED_SOURCE_CONFLICT"),
                ({seed.SOURCE_ENV: ""}, "SEED_SOURCE_UNVERIFIED")):
            with self.subTest(reason=reason), patch.dict(os.environ, env | overrides, clear=True), \
                    patch.object(seed, "seed_drive") as gdown, patch.object(seed, "rewrap") as transit, \
                    redirect_stdout(io.StringIO()) as log:
                self.assertEqual(seed.main(), 2)
                gdown.assert_not_called()
                transit.assert_not_called()
                self.assertEqual(log.getvalue(), "PRIVATE_BUNDLE_SEED=" + reason + "\n")

    @unittest.skipUnless(os.name == "posix", "gdown child uses a POSIX file-size limit")
    def test_real_drive_child_isolates_generated_provider_and_caps_file(self):
        generated_provider = """
from pathlib import Path
import sys, types
gdown_stub = types.ModuleType("gdown")
def generate(*, id, output, quiet, use_cookies):
    assert id == "generated_drive_ID_for_unit_test"
    assert quiet is True and use_cookies is False
    print("generated private output", file=sys.stderr)
    Path(output).write_bytes(b"t" * 64)
    return output
gdown_stub.download = generate
sys.modules["gdown"] = gdown_stub
"""
        good = self.root / "good.zip"
        bad = self.root / "oversize.zip"
        with patch.object(seed, "_GDOWN_CHILD", generated_provider + seed._GDOWN_CHILD):
            seed._download_drive("generated_drive_ID_for_unit_test", good, 64)
            self.assertEqual(good.read_bytes(), b"t" * 64)
            self.assertEqual(stat.S_IMODE(good.stat().st_mode), 0o600)
            with self.assertRaisesRegex(v.Refused, "^DRIVE_SOURCE_UNAVAILABLE$"):
                seed._download_drive("generated_drive_ID_for_unit_test", bad, 32)
        self.assertLessEqual(bad.stat().st_size, 32)

    def test_drive_corrupt_remote_retains_only_unpublished_draft(self):
        self.provider.corrupt_final = True
        with patch.object(seed, "_download_drive",
                          side_effect=lambda _id, target, _size: target.write_bytes(self.plain)), \
                self.assertRaises(v.Refused):
            seed.seed_drive(self.bundle, self.root, "generated_drive_ID_for_unit_test",
                            FIXTURE_PASSWORD, FIXTURE_TOKEN, connection=self.provider.connect)
        final, = self.provider.releases.values()
        self.assertTrue(final["draft"])
        self.assertEqual(final["tag_name"], self.bundle.tag)
        self.assertFalse(any(method in ("PATCH", "DELETE") for method, _ in self.provider.events))
        self.assert_clean_local()

    def _seed_with_upload_faults(self, faults):
        self.provider.upload_faults = list(faults)
        log = io.StringIO()
        try:
            with patch.object(seed, "_download_drive",
                              side_effect=lambda _id, target, _size: target.write_bytes(self.plain)), \
                    patch.object(seed, "sleep"), redirect_stdout(log):
                return seed.seed_drive(self.bundle, self.root, "generated_drive_ID_for_unit_test",
                                       FIXTURE_PASSWORD, FIXTURE_TOKEN, connection=self.provider.connect)
        finally:
            for line in log.getvalue().splitlines():
                self.assertRegex(line, r"^PRIVATE_BUNDLE_UPLOAD_RECOVERY=UPLOAD_"
                                 r"(TIMEOUT|RESET|TRANSPORT_UNAVAILABLE|HTTP_TRANSIENT) action=(retry|receipt_recovered)$")

    def _upload_attempts(self):
        return sum(1 for method, target in self.provider.events
                   if method == "POST" and "/assets?name=" in target)

    def test_transient_uploads_reopen_stream_and_publish_only_verified_bytes(self):
        # Initial target has 0 preceding assets; next has exactly 1. Both are
        # legitimate incomplete draft lists, not complete Release admissions.
        for faults in (["timeout", "http503"], [None, "reset", "http429"], ["transport", "reset"]):
            with self.subTest(faults=faults):
                self.provider = SeedProvider()
                count = self._seed_with_upload_faults(faults)
                final, = self.provider.releases.values()
                self.assertFalse(final["draft"])
                self.assertEqual(self._upload_attempts(), count + 1 + 2)
                self.assertFalse(any(method == "DELETE" for method, _ in self.provider.events))
                self.assert_clean_local()

    def test_lost_upload_response_recovers_exact_digest_without_second_post(self):
        count = self._seed_with_upload_faults([None, "reset_after_commit"])
        final, = self.provider.releases.values()
        self.assertFalse(final["draft"])
        self.assertEqual(self._upload_attempts(), count + 1)
        self.assertEqual(len(final["assets"]), count + 1)
        self.assert_clean_local()

    def test_transient_upload_conflicts_retain_draft_without_retry_or_delete(self):
        for faults, reason, attempts in (
                (["starter"], "UPLOAD_PARTIAL", 1),
                (["wrong_digest"], "UPLOAD_CONFLICT", 1),
                (["missing_digest"], "UPLOAD_CONFLICT", 1),
                (["wrong_size"], "UPLOAD_CONFLICT", 1),
                (["wrong_url"], "UPLOAD_CONFLICT", 1),
                (["foreign_asset"], "UPLOAD_CONFLICT", 1),
                (["draft_changed"], "UPLOAD_RECOVERY_UNVERIFIED", 1),
                ([None, "prior_changed"], "UPLOAD_CONFLICT", 2),
                ([None, "prior_missing"], "UPLOAD_CONFLICT", 2)):
            with self.subTest(reason=reason):
                self.provider = SeedProvider()
                with self.assertRaisesRegex(v.Refused, "^" + reason + "$") as refused:
                    self._seed_with_upload_faults(faults)
                self.assertNotIn("private transport detail", str(refused.exception))
                final, = self.provider.releases.values()
                self.assertTrue(final["draft"])
                self.assertEqual(self._upload_attempts(), attempts)
                self.assertFalse(any(method in ("DELETE", "PATCH") for method, _ in self.provider.events))
                self.assert_clean_local()

    def test_upload_retry_limit_and_nontransient_refusal_are_finite(self):
        for faults, reason, attempts in (
                (["timeout"] * 3, "UPLOAD_TIMEOUT", 3),
                (["reset"] * 3, "UPLOAD_RESET", 3),
                (["transport"] * 3, "UPLOAD_TRANSPORT_UNAVAILABLE", 3),
                (["http503"] * 3, "UPLOAD_HTTP_TRANSIENT", 3),
                (["http429_long"], "UPLOAD_HTTP_TRANSIENT", 1),
                (["http403"], "UPLOAD_UNVERIFIED", 1)):
            with self.subTest(reason=reason):
                self.provider = SeedProvider()
                with self.assertRaisesRegex(v.Refused, "^" + reason + "$"):
                    self._seed_with_upload_faults(faults)
                final, = self.provider.releases.values()
                self.assertTrue(final["draft"])
                self.assertEqual(final["assets"], [])
                self.assertEqual(self._upload_attempts(), attempts)
                self.assertFalse(any(method in ("DELETE", "PATCH") for method, _ in self.provider.events))
                self.assert_clean_local()

    def test_real_private_transit_rewrap_remote_roundtrip_and_cleanup(self):
        rid, pin = self.stage()
        self.assertTrue(self.provider.releases[rid]["draft"])
        # Published normal reader still cannot read a draft.
        with self.assertRaises(v.Refused):
            v.Release(FIXTURE_TOKEN, bundle=self.bundle, connection=self.provider.connect).assets()
        count, removed = self.rewrap(rid, pin)
        self.assertTrue(removed)
        self.assertNotIn(rid, self.provider.releases)
        final, = self.provider.releases.values()
        self.assertFalse(final["draft"])
        self.assertEqual(final["tag_name"], self.bundle.tag)
        self.assertEqual(len(final["assets"]), count + 1)
        self.assertTrue(all(self.provider.data[a["id"]] != self.plain for a in final["assets"]))
        self.assert_clean_local()
        manifest = next(a for a in final["assets"] if a["name"] == "manifest.json")
        final_pin = _pin(self.provider.data[manifest["id"]])
        dest = self.root / "published-check"
        self.assertEqual(v.prepare(v.Release(FIXTURE_TOKEN, bundle=self.bundle, connection=self.provider.connect),
                                   final_pin, FIXTURE_PASSWORD, dest), count)
        self.assertEqual((dest / "payload.zip").read_bytes(), self.plain)

    def test_entis_uses_separate_fixed_tag_and_parts(self):
        entis = v.ENTIS_BUNDLE._replace(plain_size=len(self.plain), plain_sha256=_pin(self.plain))
        with patch.object(v, "ENTIS_BUNDLE", entis):
            rid, pin, _ = seed.stage_transit(entis, self.source, self.root, self.key, FIXTURE_TOKEN,
                                             connection=self.provider.connect)
            self.assertEqual(self.provider.releases[rid]["tag_name"], entis.tag + "-transit")
            count, removed = seed.rewrap(entis, self.root, rid, pin, self.key, FIXTURE_PASSWORD,
                                         FIXTURE_TOKEN, connection=self.provider.connect)
            self.assertTrue(removed)
            final, = self.provider.releases.values()
            self.assertEqual(final["tag_name"], entis.tag)
            self.assertEqual(len(final["assets"]), count + 1)
            self.assertTrue(all(a["name"] == "manifest.json" or a["name"].startswith(entis.part_prefix + ".part")
                                for a in final["assets"]))
            self.assert_clean_local()

    def test_nonprivate_wrong_repo_rejected_before_remote_write(self):
        for attr in ("private", "bad_repo"):
            with self.subTest(attr=attr):
                self.provider = SeedProvider()
                setattr(self.provider, attr, attr == "bad_repo")
                with self.assertRaisesRegex(v.Refused, "^PRIVATE_REPOSITORY_REQUIRED$"):
                    self.stage()
                self.assertFalse(self.provider.releases)
                self.assertFalse(any(method == "POST" for method, _ in self.provider.events))
                self.assert_clean_local()

    def test_wrong_draft_id_tag_pin_or_corrupt_transit_never_publishes(self):
        for fault in ("id", "tag", "published", "pin", "missing_pin", "part", "same_key"):
            with self.subTest(fault=fault):
                self.provider = SeedProvider()
                rid, pin = self.stage()
                doc = self.provider.releases[rid]
                if fault == "tag":
                    doc["tag_name"] = self.bundle.tag
                elif fault == "published":
                    doc["draft"] = False
                    doc["published_at"] = "generated"
                elif fault == "part":
                    self.provider.corrupt.add(doc["assets"][0]["id"])
                with self.assertRaises(v.Refused):
                    self.rewrap(rid + 1 if fault == "id" else rid,
                                "" if fault == "missing_pin" else "0"*64 if fault == "pin" else pin,
                                key=FIXTURE_PASSWORD if fault == "same_key" else None)
                self.assertEqual(set(self.provider.releases), {rid})
                self.assertFalse(any(method in ("PATCH", "DELETE") for method, _ in self.provider.events))
                self.assert_clean_local()

    def test_failed_repack_remote_corruption_or_publish_preserves_transit(self):
        for fault in ("repack", "remote", "publish"):
            with self.subTest(fault=fault):
                self.provider = SeedProvider()
                rid, pin = self.stage()
                self.provider.corrupt_final = fault == "remote"
                self.provider.fail_publish = fault == "publish"
                if fault == "repack":
                    with patch.object(packer, "pack", side_effect=v.Refused("GENERATED_REPACK_FAIL")):
                        with self.assertRaisesRegex(v.Refused, "GENERATED_REPACK_FAIL"):
                            self.rewrap(rid, pin)
                else:
                    with self.assertRaises(v.Refused):
                        self.rewrap(rid, pin)
                self.assertIn(rid, self.provider.releases)
                self.assertTrue(all(doc["draft"] for doc in self.provider.releases.values()))
                self.assertFalse(any(method == "DELETE" for method, _ in self.provider.events))
                self.assert_clean_local()

    def test_no_overwrite_and_cleanup_failure_keeps_verified_final(self):
        rid, pin = self.stage()
        with self.assertRaisesRegex(v.Refused, "^DRAFT_ALREADY_PRESENT$"):
            self.stage()
        self.provider.fail_delete = True
        count, removed = self.rewrap(rid, pin)
        self.assertFalse(removed)
        self.assertIn(rid, self.provider.releases)
        final = next(doc for doc in self.provider.releases.values() if not doc["draft"])
        self.assertEqual(len(final["assets"]), count + 1)
        self.assert_clean_local()

    def test_seed_dispatch_is_explicit_and_keeps_secrets_in_one_step(self):
        workflow = (Path(__file__).resolve().parents[1] / ".github/workflows/verify-private-asset-release.yml").read_text(encoding="utf-8")
        self.assertIn("default: none\n", workflow)
        self.assertIn("github.actor == github.repository_owner", workflow)
        self.assertIn("github.triggering_actor == github.repository_owner", workflow)
        self.assertIn("inputs.confirm && !inputs.siglus_inner_run && !inputs.siglus_port_run", workflow)
        self.assertIn("!inputs.siglus_normal_preflight", workflow)
        self.assertIn("inputs.confirm && inputs.seed_bundle == 'none'", workflow)
        self.assertIn("default: transit\n", workflow)
        self.assertIn("((inputs.seed_bundle == 'none' && inputs.seed_source == 'transit')", workflow)
        self.assertIn("inputs.seed_bundle == 'none' && inputs.seed_source == 'transit' &&", workflow)
        self.assertIn("(inputs.seed_source == 'transit' || inputs.seed_source == 'gdown') && !inputs.siglus_normal_preflight", workflow)
        install = workflow.split("- name: Install pinned gdown wheels without credentials", 1)[1].split(
            "- name: Seed and verify one encrypted private Release", 1)[0]
        self.assertIn("if: inputs.seed_source == 'gdown'", install)
        self.assertIn("--require-hashes -r tools/private_release_gdown_requirements.txt", install)
        self.assertNotIn("secrets.", install)
        step = workflow.split("- name: Seed and verify one encrypted private Release", 1)[1].split(
            "- name: Remove the job", 1)[0]
        self.assertIn("if: inputs.seed_bundle == 'hy' || inputs.seed_bundle == 'entis'", step)
        self.assertNotIn("secrets.PRIVATE_ASSETS_TOKEN", step)
        self.assertIn("secrets.PRIVATE_ASSETS_WRITE_TOKEN", step)
        self.assertEqual(workflow.count("secrets.PRIVATE_ASSETS_WRITE_TOKEN"), 1)
        self.assertEqual(workflow.count("secrets.URGAL_PRIVATE_ASSETS_DRIVE_FILE_ID"), 1)
        self.assertIn("inputs.seed_source == 'gdown' && secrets.URGAL_PRIVATE_ASSETS_DRIVE_FILE_ID || ''", step)
        self.assertIn("inputs.seed_source == 'transit' && secrets.URGAL_PRIVATE_ASSETS_TRANSIT_PASSWORD || ''", step)
        self.assertNotIn("upload-artifact@", workflow)
        self.assertIn('"${RUNNER_TEMP:?}/urgal-private-seed-v1"', workflow)

    def test_seed_main_wrong_owner_refuses_before_data_and_pops_secrets(self):
        env = {"GITHUB_ACTIONS": "true", "GITHUB_REPOSITORY": "SMlc666/urgal",
               "GITHUB_REF": "refs/heads/main", "GITHUB_EVENT_NAME": "workflow_dispatch",
               "GITHUB_WORKFLOW_REF": v.WORKFLOW_REF, "GITHUB_REPOSITORY_OWNER": "SMlc666",
               "GITHUB_ACTOR": "other", "GITHUB_TRIGGERING_ACTOR": "SMlc666", "RUNNER_TEMP": str(self.root),
               seed.FAMILY_ENV: "hy", seed.WRITE_ENV: FIXTURE_TOKEN, v.PASSWORD_ENV: FIXTURE_PASSWORD,
               seed.TRANSIT_ID_ENV: "123", seed.TRANSIT_PIN_ENV: "a"*64, seed.TRANSIT_KEY_ENV: self.key}
        with patch.dict(os.environ, env, clear=True), patch.object(seed, "rewrap") as action, \
                redirect_stdout(io.StringIO()) as log:
            self.assertEqual(seed.main(), 2)
            action.assert_not_called()
            self.assertNotIn(seed.WRITE_ENV, os.environ)
            self.assertNotIn(v.PASSWORD_ENV, os.environ)
            self.assertNotIn(seed.TRANSIT_KEY_ENV, os.environ)
        self.assertEqual(log.getvalue(), "PRIVATE_BUNDLE_SEED=TRUSTED_MAIN_REQUIRED\n")
