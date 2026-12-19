"""Offline tests: no APT, Colab, external network, filesystem writes or game assets."""
import contextlib
import errno
import hashlib
import io
import os
from pathlib import Path
import stat
import types
import unittest
import urllib.request
from unittest.mock import Mock, patch
import zipfile

from tools import deploy_urgal_colab as m


class PolicyTests(unittest.TestCase):
    def test_dry_run_and_wrong_boot_never_mutate(self):
        with patch.object(m, "target", return_value=True), patch.object(m, "boot_id", return_value="good"), \
                patch.object(m.os, "geteuid", return_value=0), patch.object(m, "private_dir") as mkdir, \
                patch.object(m, "command") as command, patch.object(m.os, "umask") as umask, \
                contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(m.main([]), 0)
            self.assertEqual(m.main(["--step", "game-unpack"]), 0)
            self.assertEqual(m.main(["--step", "arch", "--apply", "--expect-boot-id", "bad"]), 1)
            mkdir.assert_not_called()
            command.assert_not_called()
            umask.assert_not_called()

    def test_repeated_flags_fail_before_any_read_or_mutation(self):
        for repeated in (
            ["--step", "wine32"], ["--expect-boot-id", "another"],
            ["--apply"], ["--seconds", "9"], ["--local-zip", "/changed.zip"],
        ):
            original = ["--step", "game-fetch", "--apply", "--expect-boot-id", "a",
                        "--seconds", "5", "--local-zip", "/original.zip"]
            with self.subTest(options=repeated), contextlib.redirect_stderr(io.StringIO()), \
                    patch.object(m, "target") as target, patch.object(m, "private_dir") as mkdir:
                with self.assertRaises(SystemExit) as exc:
                    m.main(original + repeated)
                self.assertEqual(exc.exception.code, 2)
                target.assert_not_called()
                mkdir.assert_not_called()

    def test_packages_do_not_inherit_url_apt_config_auth_or_path(self):
        proc = Mock()
        proc.returncode = 0
        proc.communicate.return_value = ("ok", "")
        manager = Mock()
        manager.__enter__ = Mock(return_value=proc)
        manager.__exit__ = Mock(return_value=False)
        injected = {"URGAL_SR_ZIP_URL": "https://example.com/?secret", "APT_CONFIG": "unsafe",
                    "GOOGLE_TOKEN": "secret", "PATH": "/fake", "LD_PRELOAD": "unsafe"}
        with patch.dict(m.os.environ, injected), patch.object(m.subprocess, "Popen", return_value=manager) as run:
            self.assertEqual(m.command(["dpkg", "--audit"], m.Deadline(5)), "ok")
        self.assertEqual(run.call_args.args[0], ["/usr/bin/dpkg", "--audit"])
        self.assertEqual(run.call_args.kwargs["env"],
                         {"PATH": "/usr/bin:/bin", "HOME": "/root", "LC_ALL": "C",
                          "DEBIAN_FRONTEND": "noninteractive"})

    def test_publish_new_fails_closed_on_collision_and_unsupported(self):
        rename = Mock(return_value=-1)
        native = types.SimpleNamespace(renameat2=rename)
        with patch.object(m.ctypes, "CDLL", return_value=native), \
                patch.object(m.os, "replace") as unsafe_replace, patch.object(m.os, "rename") as unsafe_rename:
            for condition, expected in ((errno.EEXIST, "no replacement"), (errno.EOPNOTSUPP, "unavailable")):
                with patch.object(m.ctypes, "get_errno", return_value=condition), self.assertRaisesRegex(m.Blocked, expected):
                    m.publish_new(Path("/private/in"), Path("/private/out"))
                rename.assert_called_with(-100, b"/private/in", -100, b"/private/out", 1)
            unsafe_replace.assert_not_called()
            unsafe_rename.assert_not_called()

    def test_duplicate_origin_is_rejected_before_target(self):
        with contextlib.redirect_stderr(io.StringIO()), patch.object(m, "target") as target:
            with self.assertRaises(SystemExit) as exc:
                m.main(["--step", "game-fetch", "--trusted-origin", "https://origin.example.com",
                        "--trusted-origin", "https://another.example.com"])
            self.assertEqual(exc.exception.code, 2)
            target.assert_not_called()

    def test_unsupported_runtime_read_only(self):
        with patch.object(m, "target", return_value=False), patch.object(m, "boot_id", return_value="good"), \
                patch.object(m, "private_dir") as mkdir, contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(m.main(["--step", "arch"]), 1)
            mkdir.assert_not_called()

    def test_package_resume_installs_missing_only_and_never_reinstalls(self):
        apt = m.Packages(m.Deadline(15))
        work = Path("/fake")
        has_arch, installed, mutations = False, {"xvfb": "preinstalled"}, []
        state = {}
        def fake_call(argv, change=False):
            nonlocal has_arch
            if change:
                mutations.append(tuple(argv))
            if argv[1:] == ["--print-architecture"]:
                return "amd64"
            if argv[1:] == ["--print-foreign-architectures"]:
                return "i386" if has_arch else ""
            if argv[1:] == ["--add-architecture", "i386"]:
                has_arch = True
            if argv[0] == "apt-cache":
                return m.WINE
            if argv[0] == "dpkg-query":
                if argv[-1] in installed:
                    return "installed\t" + installed[argv[-1]]
                raise m.Blocked("dpkg-query exited 1")
            if "install" in argv:
                for part in argv[argv.index("--no-remove")+1:]:
                    p, _, pin = part.partition("=")
                    installed[p] = pin or "noble"
            return ""
        with patch.object(apt, "call", side_effect=fake_call), patch.object(apt, "config", return_value=[]), \
                patch.object(m, "marker", side_effect=state.get), \
                patch.object(m, "check_space"):
            for stage in m.STEPS[:4]:
                result, mark = apt.desired(stage, work, "boot")
                self.assertEqual(result, "DONE")
                state[work / (stage + ".json")] = mark
                self.assertEqual(apt.desired(stage, work, "boot")[0], "SKIP")
            self.assertEqual(len(mutations), 4)
            self.assertNotIn("xvfb", mutations[-1])
            self.assertIn("wine32:i386=" + m.WINE, mutations[-2])
            self.assertIn("wine=" + m.WINE, mutations[-1])
            # Lost/empty completion marker after a fully successful package install is no reason to reinstall.
            state[work / "wine32.json"] = state[work / "support.json"] = None
            self.assertEqual(apt.desired("wine32", work, "boot")[0], "SKIP")
            self.assertEqual(apt.desired("support", work, "boot")[0], "SKIP")
            self.assertEqual(len(mutations), 4)

    def test_dpkg_partial_state_blocks_without_repairing(self):
        apt = m.Packages(m.Deadline(15))
        work = Path("/fake")
        with patch.object(apt, "arch", return_value=True), patch.object(apt, "installed", return_value=None), \
                patch.object(m, "marker", return_value={"boot": "b", "arch": "i386", "distro": "noble"}), \
                patch.object(apt, "call", return_value="partially configured") as command:
            with self.assertRaisesRegex(m.Blocked, "incomplete"):
                apt.desired("wine32", work, "b")
            command.assert_called_once_with(["dpkg", "--audit"])

    def test_locale_is_generated_once(self):
        calls = []
        def fake(argv, _deadline, mutate=False):
            calls.append(tuple(argv))
            if argv[0] == "locale":
                return "C\nja_JP.utf8\n" if len(calls) > 1 else "C\n"
            return ""
        with patch.object(m, "command", side_effect=fake):
            self.assertEqual(m.ready_locale(m.Deadline(5))[0], "DONE")
            self.assertEqual(m.ready_locale(m.Deadline(5))[0], "SKIP")
        self.assertEqual([c[0] for c in calls], ["locale", "localedef", "locale", "locale"])

    def test_active_deployer_returns_pending_without_entering_step(self):
        with patch.object(m, "private_dir", return_value=Path("/private")), patch.object(m, "checked"), \
                patch.object(m, "private_open", return_value=123), patch.object(m.os, "close") as close, \
                patch.object(m.fcntl, "flock", side_effect=BlockingIOError):
            with self.assertRaisesRegex(m.Pending, "owns the lock"):
                with m.locked(Path("/private")):
                    self.fail("lock was not acquired")
            close.assert_called_once_with(123)


class ArchiveTests(unittest.TestCase):
    pins = m.GamePins(20000, 283, 10000, "a" * 64, "b" * 64)

    def test_game_pins_are_supplied_and_hard_capped(self):
        source = Path("/approved/pins.json")
        values = dict(self.pins._asdict(), schema="urgal-sr-zip-v1")
        def load(data):
            with patch.object(m, "private_open", return_value=123), \
                    patch.object(m.os, "fdopen", return_value=io.BytesIO(data)):
                return m.load_game_pins(source)
        self.assertEqual(load(m.json.dumps(values).encode()), self.pins)
        invalid = (
            dict(values, entries=True),
            dict(values, archive_bytes=m.GAME_ARCHIVE_CAP + 1),
            dict(values, archive_sha256="test"),
            dict(values, approved_url="unexpected"),
        )
        for item in invalid:
            with self.assertRaises(m.Blocked):
                load(m.json.dumps(item).encode())
        with self.assertRaisesRegex(m.Blocked, "exceeds"):
            load(b" " * (m.PIN_FILE_CAP + 1))
        with self.assertRaisesRegex(m.Blocked, "invalid"):
            load(b'{"schema":"urgal-sr-zip-v1","schema":"urgal-sr-zip-v1"}')
        with self.assertRaisesRegex(m.Blocked, "absolute"):
            m.load_game_pins(Path("local.json"))
    def valid_entries(self):
        return [zipfile.ZipInfo(f"{m.GAME_TOP}/SR/{name}") for name in
                ("SR.exe", "SR.pak", "Script.pak", "EvBG.pak", "Voice/srev123.PAK")]

    def test_exact_extract_allowlist_no_installer_metadata(self):
        entries = self.valid_entries()
        entries.append(zipfile.ZipInfo(f"{m.GAME_TOP}/Autoexec.exe"))
        self.assertEqual(len(m.game_plan(entries, self.pins)), 5)
        self.assertNotIn("Autoexec.exe", m.game_plan(entries, self.pins))

    def test_absolute_traversal_external_links_aliases_and_private_data_fail(self):
        base = self.valid_entries()
        prefix = f"{m.GAME_TOP}/SR"
        for name in ("/outside", f"{prefix}/../escape", f"{prefix}/C:/escape", f"{prefix}\\A",
                     f"{prefix}/Save00.sav", f"{prefix}/user/key.json", base[0].filename,
                     base[-1].filename.casefold(), f"{prefix}/Voice/unlisted.bin"):
            with self.subTest(name=name), self.assertRaises(m.Blocked):
                m.game_plan(base + [zipfile.ZipInfo(name)], self.pins)
        link = zipfile.ZipInfo(f"{prefix}/SR.ini")
        link.create_system = 3
        link.external_attr = (stat.S_IFLNK | 0o777) << 16
        with self.assertRaises(m.Blocked):
            m.game_plan(base + [link], self.pins)

    def test_private_game_data_missing_non_destructive(self):
        with self.assertRaisesRegex(m.Blocked, "required"):
            m.game_plan(self.valid_entries()[1:], self.pins)

    def test_game_resume_promotes_once_and_never_rewrites_existing(self):
        entries, written, finalized = self.valid_entries(), set(), False
        pins = self.pins._replace(entries=len(entries))
        root = Path("/private")
        fake = types.SimpleNamespace(infolist=lambda: entries)
        open_zip = lambda *_a, **_k: contextlib.nullcontext((fake, lambda: None))
        def found(path, **_kwargs):
            return object() if path.name == "stub.zip" or (path.name == "SR" and finalized) else None
        def file_list(_root):
            return iter(written)
        order = []
        def extract(_zip, _info, path, _deadline, **kwargs):
            name = "Voice/" + path.name if path.parent.name == "Voice" else path.name
            if len(order) == 2:
                order.append("interruption")
                raise m.Pending("interruption")
            self.assertNotIn(name, written)
            self.assertEqual(kwargs.get("pinned_sha"), pins.executable_sha256 if name == "SR.exe" else None)
            written.add(name)
            order.append(name)
        def promote(a, b):
            nonlocal finalized
            self.assertFalse(finalized)
            self.assertEqual((a.name, b.name), (".SR-urgal-extracting", "SR"))
            self.assertEqual(len(written), len(entries))
            finalized = True
        with patch.object(m, "pinned_zip", side_effect=open_zip), patch.object(m, "checked", side_effect=found), \
                patch.object(m, "private_dir", side_effect=lambda path: path), \
                patch.object(m, "fs_game_files", side_effect=file_list), \
                patch.object(m, "extracted_ok", return_value=True), patch.object(m, "check_space"), \
                patch.object(m, "extract_one", side_effect=extract), patch.object(m, "sync_dir"), \
                patch.object(m.os, "walk", return_value=[]), patch.object(m.os, "chmod"), \
                patch.object(m, "publish_new", side_effect=promote) as rename:
            with self.assertRaises(m.Pending):
                m.unpack_game(root / "stub.zip", root, m.Deadline(5), pins)
            self.assertEqual(written, {"SR.exe", "SR.pak"})
            self.assertEqual(m.unpack_game(root / "stub.zip", root, m.Deadline(5), pins), "DONE")
            self.assertEqual(m.unpack_game(root / "stub.zip", root, m.Deadline(5), pins), "SKIP")
            rename.assert_called_once()
        self.assertEqual(len(order), len(entries) + 1)

    def test_pinned_zip_consumes_verified_fd_and_catches_local_name_swap(self):
        def archive_bytes(payload):
            out = io.BytesIO()
            with zipfile.ZipFile(out, "w") as zip_out:
                zip_out.writestr("Script.pak", payload)
            return out.getvalue()
        original, alternate = archive_bytes(b"good"), archive_bytes(b"evil")
        identity = lambda inode: types.SimpleNamespace(st_mode=stat.S_IFREG | 0o600,
            st_nlink=1, st_dev=6, st_ino=inode, st_size=len(original),
            st_mtime_ns=10, st_ctime_ns=11, st_uid=0)
        original_stat, swapped_stat = identity(27), identity(42)
        held = io.BytesIO(original)
        held.fileno = lambda: 321
        file_path = Path("/private/stable.zip")
        current_name = original_stat
        def pathname(*_a, **_k):
            return current_name
        def unsafe_reopen(*_a, **_k):
            return io.BytesIO(alternate)
        with patch.object(m, "checked", side_effect=pathname), patch.object(m.os, "open", return_value=321) as op, \
                patch.object(m.os, "fdopen", return_value=held), patch.object(m.os, "fstat", return_value=original_stat), \
                patch.object(Path, "open", side_effect=unsafe_reopen) as reopened:
            with m.pinned_zip(file_path, len(original), hashlib.sha256(original).hexdigest(), m.Deadline(5)) as (zip_in, seal):
                current_name = swapped_stat
                self.assertEqual(zip_in.read("Script.pak"), b"good")
                with self.assertRaisesRegex(m.Blocked, "changed"):
                    seal()
            op.assert_called_once()
            flags = op.call_args.args[1]
            self.assertEqual(flags & m.os.O_NOFOLLOW, m.os.O_NOFOLLOW)
            reopened.assert_not_called()

    def test_stream_cap_prevents_writing_excess_bytes(self):
        dst = io.BytesIO()
        with self.assertRaisesRegex(m.Blocked, "exceeded"):
            m.sums(io.BytesIO(b"five!"), m.Deadline(5), dst, cap=4)
        self.assertEqual(dst.getvalue(), b"")

    def test_zip_limits_without_reading_member(self):
        base = self.valid_entries()
        base[0].file_size = self.pins.expanded_bytes + 1
        with self.assertRaisesRegex(m.Blocked, "limits"):
            m.game_plan(base, self.pins)


class Stream(io.BytesIO):
    def __init__(self, body, response_status, headers):
        super().__init__(body)
        self.status = response_status
        self.headers = headers


class FetchTests(unittest.TestCase):
    url = "https://example.com/source"
    dest = Path("/meta/release.zip")

    def setUp(self):
        self.files = {}
        def checked(path, **_):
            return types.SimpleNamespace(st_size=len(self.files[path])) if path in self.files else None
        def verified(path, size, sha, _deadline, **_):
            if path not in self.files:
                return False
            body = self.files[path]
            if len(body) != size or hashlib.sha256(body).hexdigest() != sha:
                raise m.Blocked("hash")
            return True
        @contextlib.contextmanager
        def capture(path, _mode):
            buf = io.BytesIO(self.files.get(path, b""))
            buf.seek(0, io.SEEK_END)
            buf.fileno = lambda: 222
            yield buf
            self.files[path] = buf.getvalue()
        def replace(a, b):
            self.files[b] = self.files.pop(a)
        @contextlib.contextmanager
        def pin(path, size, sha, deadline, **kw):
            if not verified(path, size, sha, deadline, **kw):
                raise m.Blocked("missing")
            yield io.BytesIO(self.files[path]), lambda: None
        for p in (patch.object(m, "checked", side_effect=checked),
                  patch.object(m, "pinned_file", side_effect=pin),
                  patch.object(m, "verified", side_effect=verified),
                  patch.object(m, "private_open", side_effect=lambda p, _: p),
                  patch.object(m.os, "fdopen", side_effect=capture),
                  patch.object(m.os, "fsync"), patch.object(m, "publish_new", side_effect=replace),
                  patch.object(m, "sync_dir"), patch.object(m, "check_space"),
                  patch.object(m, "FETCH_SLICE", 4)):
            p.start()
            self.addCleanup(p.stop)

    def test_resumes_exact_prefix_and_then_skips_without_new_request(self):
        data, ranges = b"abcdef", []
        sha = hashlib.sha256(data).hexdigest()
        def source(req, timeout):
            self.assertGreater(timeout, 0)
            start, end = map(int, req.get_header("Range").split("=")[1].split("-"))
            ranges.append((start, end))
            return Stream(data[start:end+1], 206, {"Content-Range": f"bytes {start}-{end}/{len(data)}"})
        with self.assertRaises(m.Pending):
            m.fetch(self.dest, 6, sha, self.url, m.Deadline(5), source)
        self.assertEqual(self.files[self.dest.with_name("release.zip.part")], b"abcd")
        self.assertEqual(m.fetch(self.dest, 6, sha, self.url, m.Deadline(5), source), "DONE")
        self.assertEqual(m.fetch(self.dest, 6, sha, None, m.Deadline(5), source), "SKIP")
        self.assertEqual(ranges, [(0, 3), (4, 5)])
        self.assertEqual(self.files, {self.dest: data})

    def test_200_or_wrong_range_cannot_append_to_existing_prefix(self):
        partial = self.dest.with_name("release.zip.part")
        self.files[partial] = b"abcd"
        for response in (Stream(b"abcdef", 200, {"Content-Length": "6"}),
                         Stream(b"xx", 206, {"Content-Range": "bytes 3-4/6"})):
            with self.assertRaisesRegex(m.Blocked, "honor"):
                m.fetch(self.dest, 6, "absent", self.url, m.Deadline(5), lambda *_a, **_k: response)
            self.assertEqual(self.files, {partial: b"abcd"})

    def test_final_bad_hash_is_not_promoted_or_reset(self):
        partial = self.dest.with_name("release.zip.part")
        self.files[partial] = b"xx"
        with self.assertRaisesRegex(m.Blocked, "hash"):
            m.fetch(self.dest, 2, hashlib.sha256(b"ok").hexdigest(), self.url, m.Deadline(5))
        self.assertEqual(self.files, {partial: b"xx"})

    def test_private_url_redirect_never_sends_range_to_unapproved_origin(self):
        handle = m.HTTPSRedirect("https://example.com/source")
        req = urllib.request.Request("https://example.com/source", headers={"Range": "bytes=0-3"})
        for url in ("https://elsewhere.com/a", "https://127.0.0.1/internal",
                    "https://[::1]/internal", "https://example.com./a", "https://example.com:444/a",
                    "https://foo.local/a"):
            with self.subTest(url=url), self.assertRaises(m.Blocked):
                handle.redirect_request(req, None, 302, "redirect", {}, url)
        good = handle.redirect_request(req, None, 302, "redirect", {}, "https://example.com:443/other")
        self.assertEqual(good.get_header("Range"), "bytes=0-3")

    def test_only_official_godot_cdn_path_may_cross_origin(self):
        handler = m.HTTPSRedirect(m.GODOT_URL, godot=True)
        req = urllib.request.Request(m.GODOT_URL)
        cdn = "https://release-assets.githubusercontent.com"
        for url in (cdn + "/anything", cdn + "/github-production-release-asset/../anything",
                    cdn + "/github-production-release-asset/%2e%2e/anything",
                    "https://evil.example.com/github-production-release-asset/file"):
            with self.subTest(url=url), self.assertRaises(m.Blocked):
                handler.redirect_request(req, None, 302, "redirect", {}, url)
        good = cdn + "/github-production-release-asset/123/a-b.zip?signed=value"
        self.assertEqual(handler.redirect_request(req, None, 302, "r", {}, good).full_url, good)

    def test_hostname_validation_rejects_numeric_aliases_without_dns(self):
        rejected = [
            "127.0.0.1", "127.1", "2130706433", "017700000001", "0177.0.0.01",
            "0x7f.0.0.0x1", "0X7F.0.0.0X1", "0x7f000001", "0x7f.1", "[::1]",
            "[::ffff:127.0.0.1]", "server", "example.com.", "xn--e1afmkfd.example.com",
            "bücher.example.com", "name.internal", "name.localhost", "name.corp",
            "999.domain.0x1", "example.com:444", "example.com@elsewhere.com"
        ]
        with patch.object(m.socket, "getaddrinfo", side_effect=AssertionError("DNS")) as resolve, \
                patch.object(m.socket, "gethostbyname", side_effect=AssertionError("DNS")) as legacy_resolve:
            for host in rejected:
                with self.subTest(host=host), self.assertRaises(m.Blocked):
                    m.https_origin("https://" + host + "/file")
            for host, expected in [
                ("cdn-2.example.com", "cdn-2.example.com"),
                ("2026.resources.example.com", "2026.resources.example.com"),
                ("EXAMPLE.COM:443", "example.com"),
                ("package.example.net", "package.example.net")]:
                with self.subTest(host=host):
                    self.assertEqual(m.https_origin("https://" + host + "/file"), (expected, 443))
            resolve.assert_not_called()
            legacy_resolve.assert_not_called()

    def test_game_remote_requires_exact_explicit_origin_before_open(self):
        data = b"data"
        sha = hashlib.sha256(data).hexdigest()
        source = Mock(side_effect=lambda req, **_kw: Stream(
            data, 206, {"Content-Range": "bytes 0-3/4"}))
        for denied in (None, "https://unapproved.example.com", "https://example.com/assets",
                       "https://example.com?token=redacted", "https://0x7f.0.0.0x1"):
            with self.subTest(approved_origin=denied), self.assertRaises(m.Blocked):
                m.fetch(self.dest, 4, sha, self.url, m.Deadline(5), source, require_origin=True,
                        approved_origin=denied)
            source.assert_not_called()
        self.assertEqual(self.files, {})
        self.assertEqual(m.fetch(self.dest, 4, sha, self.url, m.Deadline(5), source,
                                 require_origin=True, approved_origin="https://example.com:443"), "DONE")
        source.assert_called_once()

    def test_reject_unsafe_url(self):
        for url in ("file:///path", "https://name:password@example.com/path", "https://example.com/#fragment"):
            with self.subTest(url=url), self.assertRaises(m.Blocked):
                m.safe_https(url)


if __name__ == "__main__":
    unittest.main()
