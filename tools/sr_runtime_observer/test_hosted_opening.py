import contextlib
import hashlib
import io
import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tempfile
import types
import unittest
import zipfile
from unittest.mock import Mock, patch

import hosted_opening as h


REAL_FETCH = h.fetch
REAL_UNPACK = h.unpack


class DownloadTypeTest(unittest.TestCase):
    def test_child_maps_only_explicit_exception_types(self):
        class RequestException(IOError):
            def __init__(self, response=None):
                super().__init__("never forward private diagnostic")
                self.response = response

        class Timeout(RequestException):
            pass

        class ConnectionError(RequestException):
            pass

        class SSLError(ConnectionError):
            pass

        class ProxyError(ConnectionError):
            pass

        class ChunkedEncodingError(RequestException):
            pass

        class FileURLRetrievalError(Exception):
            pass

        net = types.SimpleNamespace(**{cls.__name__: cls for cls in (
            RequestException, Timeout, ConnectionError, SSLError, ProxyError, ChunkedEncodingError)})
        cases = (
            (Timeout(), b"", h.FetchExit.TIMEOUT),
            (Timeout(response=object()), b"", 1),
            (ConnectionError(), b"", h.FetchExit.CONNECTION),
            (ConnectionError(response=object()), b"", 1),
            (ChunkedEncodingError(), b"bytes", h.FetchExit.INTERRUPTED_BODY),
            (ChunkedEncodingError(), b"", 1),
            (SSLError(), b"", h.FetchExit.TLS_OR_PROXY),
            (ProxyError(), b"", h.FetchExit.TLS_OR_PROXY),
            (FileURLRetrievalError("private URL"), b"", h.FetchExit.DIRECT_DENIED),
            (RequestException(response=object()), b"", 1),
            (OSError("private path"), b"", h.FetchExit.LOCAL_IO),
            (RuntimeError("unknown"), b"", None),
            (None, b"complete bytes", 0),
        )
        blocked = h.FetchExit.RETRIEVAL_UNCONFIRMED
        unresolved = FileURLRetrievalError("private URL")
        cases += (
            (unresolved, b"bytes already written", blocked),
            (unresolved, b"", h.FetchExit.DIRECT_REDIRECT, 302, "", ()),
            (unresolved, b"", h.FetchExit.DIRECT_DENIED, 403, "", ()),
            (unresolved, b"", h.FetchExit.DIRECT_MISSING, 404, "", ()),
            (unresolved, b"", h.FetchExit.DIRECT_THROTTLED, 429, "", ()),
            (unresolved, b"", h.FetchExit.DIRECT_HTTP_STATUS, 201, "", ()),
            (unresolved, b"", h.FetchExit.DIRECT_RANGE_INVALID, 206, "", (b"PK\x03\x04",)),
            (unresolved, b"", h.FetchExit.DIRECT_RANGE_INVALID, 206, "", (b"PK\x03\x04",), "bytes 0-3/10"),
            (unresolved, b"", h.FetchExit.DIRECT_RANGE_INVALID, 206, "", (b"PK\x03\x04",), "bytes 1-4/5"),
            (unresolved, b"", h.FetchExit.DIRECT_RANGE_INVALID, 206, "", (b"PK\x03\x04",), "bytes 0-4/5"),
            (unresolved, b"", h.FetchExit.DIRECT_RANGE_INVALID, 206, "", (b"PK\x03\x04", b"ab"), "bytes 0-4/5"),
            (unresolved, b"", 0, 206, "", (b"PK\x03\x04", b"fixture"), "bytes 0-10/11"),
            (FileURLRetrievalError("Too many users have viewed or downloaded this file"), b"", 0,
             206, "application/octet-stream", (b"PK\x03\x04", b"fixture"), "bytes 0-10/11"),
            (FileURLRetrievalError("Too many users have viewed or downloaded this file"), b"", h.FetchExit.DIRECT_QUOTA,
             200, "text/html", (b"Download quota exceeded",)),
            (FileURLRetrievalError("Too many users have viewed or downloaded this file"), b"", h.FetchExit.DIRECT_THROTTLED,
             429, "", ()),
            (unresolved, b"", h.FetchExit.DIRECT_QUOTA, 200, "text/html", (b"Too many users have viewed or downloaded",)),
            (unresolved, b"", h.FetchExit.DIRECT_CONFIRMATION, 200, "text/html", (b'<form id="download-form">',)),
            (unresolved, b"", h.FetchExit.DIRECT_HTML, 200, "text/html; charset=UTF-8", ()),
            (unresolved, b"", h.FetchExit.DIRECT_NOT_ZIP, 200, "", (b"not ZIP",)),
            (unresolved, b"", 0, 200, "application/octet-stream", (b"PK\x03\x04", b"fixture")),
        )
        for err, payload, expected, *fallback in cases:
            with self.subTest(kind=type(err).__name__, expected=expected), tempfile.TemporaryFile() as file:
                def download(*, id, output, quiet, use_cookies):
                    self.assertEqual(id, "synthetic-test-locator")
                    self.assertTrue(quiet)
                    self.assertFalse(use_cookies)
                    output.write(payload)
                    if err is not None:
                        raise err
                    return output

                expected_fallback = isinstance(err, FileURLRetrievalError) and not payload
                status, mime, chunks, *range_header = fallback or (403, "", ())
                class Response:
                    status_code = status
                    headers = {"Content-Type": mime, "Content-Range": range_header[0] if range_header else ""}
                    def __enter__(self):
                        return self
                    def __exit__(self, *args):
                        pass
                    def iter_content(self, chunk_size):
                        return iter(chunks)

                byte_endpoint = Mock(return_value=Response())
                modules = {"gdown": types.SimpleNamespace(download=download),
                           "gdown.exceptions": types.SimpleNamespace(FileURLRetrievalError=FileURLRetrievalError),
                           "requests": types.SimpleNamespace(exceptions=net, get=byte_endpoint)}
                with patch.dict(sys.modules, modules), patch.object(sys, "argv", ["fixture", str(file.fileno())]), \
                        patch.dict(os.environ, {"PRIVATE_DRIVE_FILE_ID": "synthetic-test-locator"}):
                    if expected is None:
                        with self.assertRaises(RuntimeError):
                            exec(h.FETCH_CODE, {})
                    else:
                        with self.assertRaises(SystemExit) as outcome:
                            exec(h.FETCH_CODE, {})
                        self.assertEqual(outcome.exception.code, expected)
                    self.assertNotIn("PRIVATE_DRIVE_FILE_ID", os.environ)
                if expected_fallback:
                    byte_endpoint.assert_called_once_with(
                        "https://drive.usercontent.google.com/download?id=synthetic-test-locator&export=download&confirm=t",
                        stream=True, allow_redirects=False, timeout=(20, 30), headers={"Accept-Encoding": "identity", "Range": "bytes=0-"})
                else:
                    byte_endpoint.assert_not_called()
                if fallback and expected == 0:
                    file.seek(0)
                    self.assertEqual(file.read(), b"".join(chunks))

    def test_fetch_budget_is_shared_and_existing_paths_are_never_touched(self):
        with tempfile.TemporaryDirectory() as dirname:
            out = Path(dirname)/"owned"
            with patch.object(h.time, "monotonic", side_effect=[5, 5, 365]), \
                    patch.object(h.subprocess, "run", return_value=Mock(returncode=h.FetchExit.CONNECTION)) as child:
                with self.assertRaisesRegex(h.SourceFailure, "^source_download_timeout$"):
                    REAL_FETCH("A"*24, out, {}, "/unlaunched")
            child.assert_called_once()
            self.assertEqual(child.call_args.kwargs["timeout"], 360)
            out.write_bytes(b"unchanged")
            with patch.object(h.subprocess, "run") as child:
                with self.assertRaisesRegex(h.SourceFailure, "^source_download_local_io$"):
                    REAL_FETCH("A"*24, out, {}, "/unlaunched")
            child.assert_not_called()
            self.assertEqual(out.read_bytes(), b"unchanged")


class AptProvisionTest(unittest.TestCase):
    def run_helper(self, scenario, *flags):
        helper = Path(__file__).with_name("install_opening_apt.sh")
        # No actual sudo, apt, dpkg, disk mutation or network. Use the real GNU
        # timeout (scaled down) to check 124 handling separately from apt 100.
        mock = r"""
scenario=$1
opening_helper=$2
shift 2
attempts=0
python3() {
  printf 'profile\n' >&2
  if [[ "$scenario" == profile-refused ]]; then return 2; fi
  printf '%s\n' 'Types: deb' 'URIs: https://archive.ubuntu.com/ubuntu/'
}
sudo() {
  printf 'sudo %s\n' "$*" >&2
  case "$1" in
    mktemp) printf '/tmp/urgal-opening-apt.A1B2C3D4\n'; return 0 ;;
    tee) cat >/dev/null; return 0 ;;
  esac
  case " $* " in
    *" update "*)
      if [[ "$scenario" == index-fails || ( "$scenario" == direct-index-fails && "$*" == *A1B2C3D4* ) ]]; then
        return 100
      fi
      ;;
    *" --download-only "*)
      attempts=$((attempts + 1))
      if [[ "$scenario" == hung || ( ( "$scenario" == retry || "$scenario" == deadline-then-apt-fails ) && "$attempts" == 1 ) ]]; then
        timeout --kill-after=.05s .05s sleep 30
        return $?
      fi
      if [[ "$scenario" == retry-killed && "$attempts" == 1 ]]; then return 137; fi
      if [[ "$scenario" == deadline-exit ]]; then return 124; fi
      if [[ "$scenario" == killed-exit ]]; then return 137; fi
      if [[ "$scenario" == apt-fails || "$scenario" == deadline-then-apt-fails || ( "$scenario" == direct-index-fails && "$attempts" == 1 )
            || ( "$scenario" == profile-refused && "$attempts" == 1 )
            || ( "$scenario" == retry-apt && "$attempts" == 1 ) ]]; then return 100; fi
      if [[ "$scenario" == bad-status ]]; then return 126; fi
      ;;
    *" --no-download "*) if [[ "$scenario" == install-fails ]]; then return 100; fi ;;
  esac
  return 0
}
source "$opening_helper"
echo continued
"""
        proc = subprocess.run(["bash", "-c", mock, "mock-opening-apt", scenario, str(helper), *flags],
                              capture_output=True, text=True, check=False, timeout=5)
        calls = [line for line in proc.stderr.splitlines() if line.startswith("sudo ")]
        return proc, calls

    def test_index_then_acquire_then_one_offline_install(self):
        run, calls = self.run_helper("ok")
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertIn("continued", run.stdout)
        self.assertNotIn("profile\n", run.stderr)
        self.assertEqual(calls[:2], ["sudo test -s /etc/apt/sources.list.d/ubuntu.sources",
                                    "sudo dpkg --add-architecture i386"])
        self.assertEqual(len(calls), 5)
        self.assertTrue(calls[2].startswith("sudo timeout --kill-after=10s 90s apt-get "))
        self.assertTrue(calls[2].endswith(" update -qq"))
        self.assertTrue(calls[3].startswith("sudo timeout --kill-after=10s 180s apt-get "))
        self.assertTrue(calls[4].startswith("sudo apt-get "))
        for call in calls[2:]:
            self.assertIn("Dir::Etc::sourcelist=/etc/apt/sources.list.d/ubuntu.sources", call)
            self.assertIn("Dir::Etc::sourceparts=-", call)
            self.assertIn("Acquire::Retries=2", call)
            self.assertIn("Acquire::http::Timeout=30", call)
            self.assertIn("Acquire::https::Timeout=30", call)
        self.assertIn("-y --no-install-recommends wine wine32:i386 xvfb ", calls[3])
        self.assertEqual(calls[3].split(" --download-only ")[1], calls[4].split(" --no-download ")[1])
        self.assertNotIn("libpulse-dev", calls[3])

    def test_deadline_or_kill_retries_once_with_the_existing_signed_cache(self):
        for scenario in ("retry", "retry-killed"):
            with self.subTest(scenario=scenario):
                run, calls = self.run_helper(scenario, "--with-title-monitor")
                self.assertEqual(run.returncode, 0, run.stderr)
                self.assertNotIn("profile\n", run.stderr)
                apt = [x for x in calls if "apt-get " in x]
                self.assertEqual(len(apt), 4)
                self.assertTrue(apt[0].endswith(" update -qq"))
                self.assertEqual(apt[1].replace(" 180s apt-get ", " 300s apt-get "), apt[2])
                for call in apt:
                    self.assertIn("Dir::Etc::sourcelist=/etc/apt/sources.list.d/ubuntu.sources", call)
                    self.assertIn("Dir::Etc::sourceparts=-", call)
                    self.assertIn("APT::Get::AllowUnauthenticated=false", call)
                    self.assertIn("Acquire::https::Verify-Host=true", call)
                    self.assertNotIn("Dir::State::lists=", call)
                    self.assertNotIn("Dir::Cache::archives=", call)
                self.assertEqual(apt[2].split(" --download-only ")[1], apt[3].split(" --no-download ")[1])
                self.assertFalse(any("rm -rf" in call for call in calls))

    def test_retry_changes_only_to_refreshed_authenticated_direct_source(self):
        prefix = "/tmp/urgal-opening-apt.A1B2C3D4"
        run, calls = self.run_helper("retry-apt", "--with-title-monitor")
        self.assertEqual(run.returncode, 0, run.stderr)
        apt = [x for x in calls if "apt-get " in x]
        self.assertEqual(len(apt), 5)
        self.assertIn("/etc/apt/sources.list.d/ubuntu.sources", apt[0])
        self.assertIn("/etc/apt/sources.list.d/ubuntu.sources", apt[1])
        self.assertTrue(apt[2].endswith(" -o APT::Update::Error-Mode=any update -qq"))
        for call in apt[2:]:
            self.assertIn(f"Dir::Etc::sourcelist={prefix}/ubuntu.sources", call)
            self.assertIn(f"Dir::State::lists={prefix}/lists/", call)
            self.assertIn("Dir::Etc::sourceparts=-", call)
            self.assertIn("Acquire::AllowInsecureRepositories=false", call)
            self.assertIn("APT::Get::AllowUnauthenticated=false", call)
            self.assertIn("Acquire::Check-Valid-Until=true", call)
            self.assertIn("Acquire::https::Verify-Peer=true", call)
            self.assertIn("Acquire::https::AllowRedirect=false", call)
        self.assertTrue(apt[3].startswith("sudo timeout --kill-after=10s 300s apt-get "))
        self.assertEqual(apt[1].split(" --download-only ")[1], apt[3].split(" --download-only ")[1])
        self.assertEqual(apt[3].split(" --download-only ")[1], apt[4].split(" --no-download ")[1])
        self.assertIn("libpulse-dev", apt[4])
        self.assertEqual(calls[-1], f"sudo rm -rf -- {prefix}")

    def test_port_only_profile_never_prepares_native_runtime(self):
        run, calls = self.run_helper("retry-apt", "--port-seed-graphical")
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertIn("profile\n", run.stderr)
        self.assertFalse(any(" add-architecture " in row or " wine" in row or
                             "libpulse" in row or "pulseaudio" in row for row in calls))
        acquire = [row.split(" --download-only ")[1] for row in calls if " --download-only " in row]
        install = [row.split(" --no-download ")[1] for row in calls if " --no-download " in row]
        self.assertEqual(acquire, install * 2)
        self.assertIn("xvfb xauth", install[0])
        self.assertIn("libgl1-mesa-dri", install[0])
        refused, calls = self.run_helper("ok", "--port-seed-graphical", "--with-title-monitor")
        self.assertEqual(refused.returncode, 2)
        self.assertEqual(calls, [])

    def test_audio_monitor_dependencies_are_explicit(self):
        run, calls = self.run_helper("ok", "--with-title-monitor")
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertTrue(any(" --download-only " in x and " libpulse-dev" in x for x in calls))
        self.assertTrue(any(" --no-download " in x and " libpulse-dev" in x for x in calls))
        run, calls = self.run_helper("ok", "--unknown")
        self.assertEqual(run.returncode, 2)
        self.assertEqual(calls, [])

    def test_acquisition_failures_never_install_or_continue(self):
        rows = (("index-fails", 100, 0, False), ("hung", (124, 137), 2, False),
                ("deadline-exit", 124, 2, False), ("killed-exit", 137, 2, False),
                ("deadline-then-apt-fails", 100, 2, False),
                ("apt-fails", 100, 2, True), ("bad-status", 126, 1, False),
                ("direct-index-fails", 100, 1, True), ("profile-refused", 2, 1, False))
        for scenario, exit_code, attempts, cleanup in rows:
            with self.subTest(scenario=scenario):
                run, calls = self.run_helper(scenario)
                # Real GNU timeout can return 137 when its scaled-down
                # kill grace expires before the child is reaped. Both
                # are actual acquisition failures, not an apt failure
                # or a success. The deterministic rows separately require
                # propagation of each exact final status.
                if scenario == "hung":
                    self.assertIn(run.returncode, exit_code, run.stderr)
                else:
                    self.assertEqual(run.returncode, exit_code, run.stderr)
                self.assertNotIn("continued", run.stdout)
                self.assertEqual(sum(" --download-only " in call for call in calls), attempts)
                self.assertFalse(any(" --no-download " in call for call in calls))
                self.assertEqual(any("rm -rf -- " in call for call in calls), cleanup)

    def test_install_failure_does_not_retry_dpkg(self):
        run, calls = self.run_helper("install-fails")
        self.assertEqual(run.returncode, 100)
        self.assertNotIn("continued", run.stdout)
        self.assertEqual(sum(" --no-download " in call for call in calls), 1)

    def test_deb822_profile_authority(self):
        from opening_apt_profile import KEYRING, MIRROR, render
        source = (f"# Ubuntu release archive\nTypes: deb\nURIs: {MIRROR}\n"
                  f"Suites: noble noble-updates noble-backports\nComponents: main universe\n"
                  f"Signed-By: {KEYRING}\n\n"
                  f"Types: deb\nURIs: {MIRROR}\nSuites: noble-security\n"
                  f"Components: main restricted\nSigned-By: {KEYRING}\n")
        out = render(source)
        self.assertIn("URIs: https://archive.ubuntu.com/ubuntu/\nSuites: noble noble-updates noble-backports\nComponents: main universe\n", out)
        self.assertIn("URIs: https://security.ubuntu.com/ubuntu/\nSuites: noble-security\nComponents: main restricted\n", out)
        self.assertNotIn(MIRROR, out)
        self.assertEqual(out.count(f"Signed-By: {KEYRING}"), 2)
        azure = source.replace(MIRROR, "http://azure.archive.ubuntu.com/ubuntu", 1).replace(
            MIRROR, "http://security.ubuntu.com/ubuntu/")
        canonical = azure.replace("http://azure.archive.ubuntu.com/ubuntu", "https://archive.ubuntu.com/ubuntu/")
        self.assertEqual(render(azure), out)
        self.assertEqual(render(canonical), out)
        for bad in (source.replace(MIRROR, "https://example.com/ubuntu"),
                    azure.replace("http://azure.archive.ubuntu.com/ubuntu", "http://azure.archive.ubuntu.com.evil/ubuntu"),
                    azure.replace("http://azure.archive.ubuntu.com/ubuntu", "https://archive.ubuntu.com:443/ubuntu"),
                    source.replace(MIRROR, "http://security.ubuntu.com/ubuntu/"),
                    source.replace(KEYRING, "/tmp/foreign.gpg"),
                    source.replace("noble-updates", "plucky"),
                    source.replace("main universe", "main foreign"),
                    source.replace("main universe", "main main"),
                    source.replace("noble-updates", "noble"),
                    source.replace("noble-security", "noble-updates"),
                    source.replace("Types: deb", "Types: deb deb-src"),
                    source.replace("Types: deb", "Types: deb\nTrusted: yes"),
                    source.replace("Types: deb", "Types: deb\nCheck-Valid-Until: no"),
                    source.replace("Types: deb", "Types: deb\nArchitectures: amd64"),
                    source.replace("Types: deb", "Types: deb\nURIs: https://example.com"),
                    source.replace("Types: deb", "Types: deb\n Signed-By: alternate"),
                    source + "\x00"):
            with self.assertRaises(ValueError):
                render(bad)


    def test_profile_preflight_emits_fixed_reasons_only(self):
        import opening_apt_profile as p
        with patch.dict(p.os.environ, p.RUNNER), patch.object(p, "root_file") as file, \
                patch.object(p.subprocess, "run") as config, contextlib.redirect_stderr(io.StringIO()) as stderr:
            file.return_value = b"ID=ubuntu\nVERSION_CODENAME=noble\n"
            # Never leak a setting or path appended by the apt-config probe.
            config.return_value = Mock(stdout=b"NOT_FOR_OUTPUT", stderr=b"")
            self.assertEqual(p.main(), 2)
            self.assertEqual(stderr.getvalue(),
                             "Opening dependencies: direct Ubuntu archive profile refused (snapshot_configured).\n")
            stderr.seek(0)
            stderr.truncate()
            file.side_effect = [b"ID=ubuntu\nVERSION_CODENAME=noble\n", b"key", b"Foreign: NOT_FOR_OUTPUT\n"]
            config.return_value = Mock(stdout=b"", stderr=b"")
            self.assertEqual(p.main(), 2)
            self.assertEqual(stderr.getvalue(),
                             "Opening dependencies: direct Ubuntu archive profile refused (source_field).\n")


class PackageTest(unittest.TestCase):
    def isolate(self, entries, ref=False, digest=None, approved=False):
        tmp = self.enterContext(tempfile.TemporaryDirectory())
        p = Path(tmp)
        bundle = p/"source.zip"
        with zipfile.ZipFile(bundle, "w") as z:
            for name,data in entries:
                z.writestr(name,data)
        actual = hashlib.sha256(bundle.read_bytes()).hexdigest()
        # Bind the single reviewed exception to these generated fixture bytes.
        # Hash verification still reads the real on-disk ZIP.
        with patch.object(h, "TWO_WRAPPER_ORIGINAL_SHA256", actual) if approved else contextlib.nullcontext():
            h.unpack(bundle, p/"out", digest or actual, ref)
        return p/"out"

    def test_safe_scoped_extract(self):
        out = self.isolate([("game/SR.exe", b"not executable"), ("game/SR.pak", b"test"),
                            ("game/setup.exe", b"never extracted"), ("README.txt", b"outside game root")])
        self.assertEqual({p.name for p in out.iterdir()}, {"SR.exe", "SR.pak"})

    def test_two_wrappers_only_for_exact_reviewed_original(self):
        rows = [("outer/game/SR.exe", b"inert PE"), ("outer/game/SR.pak", b"asset"),
                ("outer/game/installer.exe", b"excluded"), ("outer/README.txt", b"excluded")]
        with self.assertRaisesRegex(ValueError, "^source_wrapper_depth$"):
            self.isolate(rows)
        out = self.isolate(rows, approved=True)
        self.assertEqual({p.name for p in out.iterdir()}, {"SR.exe", "SR.pak"})
        self.assertEqual((out/"SR.pak").read_bytes(), b"asset")
        with self.assertRaisesRegex(ValueError, "^source_pin_mismatch$"):
            self.isolate(rows, digest="1"*64, approved=True)

    def test_approved_digest_keeps_other_structure_checks(self):
        for entries, ref, cursor in (
            ([("outer/middle/game/SR.exe", b"x")], False, "wrapper_depth"),
            ([(f"outer/game/{name}", b"x") for name in h.REFS], True, "wrapper_depth"),
            ([("outer/game/SR.exe", b"x"), ("other/game/SR.exe", b"x")], False, "root_ambiguous"),
            ([("outer/game/SR.exe", b"x"), ("other/../out", b"x")], False, "entry_unsafe"),
            ([("outer/game/SR.exe", b"x"), ("outer/game/sr.exe", b"x")], False, "entry_duplicate"),
        ):
            with self.subTest(ref=ref, cursor=cursor):
                with self.assertRaisesRegex(ValueError, f"^source_{cursor}$"):
                    self.isolate(entries, ref=ref, approved=True)

    def test_escape_wrong_digest_and_links(self):
        link = zipfile.ZipInfo("link")
        link.create_system = 3
        link.external_attr = (stat.S_IFLNK | 0o755) << 16
        for entries, digest in (([("SR.exe", b"m"), ("../out", b"bad")], None),
                                ([("SR.exe", b"m"), (link, b"../elsewhere")], None),
                                ([("SR.exe", b"m")], "0"*64)):
            with self.assertRaises(ValueError):
                self.isolate(entries, digest=digest)

    def test_exact_references_and_filtered_status(self):
        self.assertEqual(len(list(self.isolate([(path, b"synthetic") for path in h.REFS], ref=True).iterdir())), 4)
        with self.assertRaises(ValueError):
            self.isolate([("title.png", b"test")], ref=True)
        self.assertEqual(h.published_status(124), ("NOT_RUN", "unverified"))

    def test_reference_layout_keeps_exact_four_entries(self):
        for entries in (
            [("title.png", b"inert")],
            [(name, b"inert") for name in h.REFS] + [("subdir/extra.png", b"inert")],
        ):
            with self.assertRaisesRegex(ValueError, "^source_reference_layout$"):
                self.isolate(entries, ref=True)

    def test_rain_probe_metadata_is_bounded_and_only_for_matched_nosync(self):
        path = Path(self.enterContext(tempfile.TemporaryDirectory())) / "report.json"
        base = dict(scope="sampled_opening_visual_checkpoints", status="OBSERVED_VISUAL_PASS",
                    checkpoints=h.EXPECTED_CHECKPOINTS, vm_wait="NOT_RUN", audio="NOT_RUN")
        proof = dict(status="DETECTED", first="rain.static", rain_onset_bounds_ms=[1000, 1100])
        for mode, hint, accepted in (
                (True, proof, proof), (False, proof, None),
                (True, {**proof, "bytes": "invalid"}, None),
                (True, {**proof, "rain_onset_bounds_ms": [0, True]}, None),
                (True, {**proof, "rain_onset_bounds_ms": [0, 501]}, None),
                (True, {**proof, "rain_onset_bounds_ms": [1200, 1100]}, None)):
            path.write_text(json.dumps({**base, "rain_control": hint}), encoding="utf-8")
            detail = {}
            self.assertEqual(h.published_status(0, path, matched_nosync=mode, opening_details=detail),
                             ("PASS", "first_visual_pause"))
            self.assertEqual(detail.get("rain_replay"), accepted)

    def test_ambiguous_or_malformed_child_json_cannot_publish_a_difference(self):
        path = Path(self.enterContext(tempfile.TemporaryDirectory())) / "report.json"
        fields = '"scope":"sampled_opening_visual_checkpoints","first":"rain.art"'
        for raw in (
            '{"status":"NOT_RUN","status":"OBSERVED_VISUAL_DIFFERENCE",' + fields + '}',
            '{"status":"OBSERVED_VISUAL_DIFFERENCE","first":"invalid",' + fields + '}',
            '{"status":"OBSERVED_VISUAL_DIFFERENCE",' + fields + ',"meta":{"x":1,"x":2}}',
            '{"status":"OBSERVED_VISUAL_DIFFERENCE",' + fields + ',"meta":NaN}',
            '{"status":"OBSERVED_VISUAL_DIFFERENCE",' + fields + ',"side":"original"}',
            '{"status":"OBSERVED_VISUAL_DIFFERENCE",' + fields + ',"meta":' + "["*1400 + "0" + "]"*1400 + '}',
        ):
            with self.subTest(raw=raw[:180]):
                path.write_text(raw, encoding="ascii")
                self.assertEqual(h.published_status(1, path), ("NOT_RUN", "unverified"))
        path.write_text('{"status":"OBSERVED_VISUAL_DIFFERENCE",' + fields + ',"side":"port"}',
                        encoding="ascii")
        self.assertEqual(h.published_status(1, path), ("DIFF", "rain.art"))

    def test_report_must_match_exit_and_expose_only_allowed_cursor(self):
        p = Path(self.enterContext(tempfile.TemporaryDirectory())) / "report.json"
        scope = "sampled_opening_visual_checkpoints"

        def evaluate(rc, **row):
            p.write_text(json.dumps(row), encoding="ascii")
            return h.published_status(rc, p)

        p.write_text("Traceback and private path", encoding="ascii")
        self.assertEqual(h.published_status(1, p), ("NOT_RUN", "unverified"))
        self.assertEqual(evaluate(1, scope=scope, status="OBSERVED_VISUAL_DIFFERENCE",
                                  first="rain.static", raw="private"), ("DIFF", "rain.static"))
        self.assertEqual(evaluate(1, scope=scope, status="OBSERVED_VISUAL_DIFFERENCE",
                                  first="/private/frame.png"), ("NOT_RUN", "unverified"))
        self.assertEqual(evaluate(2, scope=scope, status="NOT_RUN",
                                  first="preroll.wait_missing"), ("NOT_RUN", "preroll.wait_missing"))
        import opening_first_route as route
        for cause, label in route.COMPARE_EVIDENCE_FAILURES.items():
            for side in ("port", "original", "private/side"):
                role = side if side in ("port", "original") else "undefined_side"
                cursor = f"compare.{role}.{label}"
                mapped = route.sanitized({"status": "FAIL", "first": cause, "side": side}, scope)
                self.assertEqual(mapped, {"scope": scope, "status": "ENVIRONMENT_BLOCKED", "first": cursor})
                self.assertEqual(evaluate(2, **mapped), ("NOT_RUN", cursor))
                self.assertEqual(evaluate(1, **mapped), ("NOT_RUN", "unverified"))
                self.assertEqual(h.classify_report(2, mapped, allow_pair=False), ("NOT_RUN", "unverified"))
        for private in ("pause.lost /private/frame.png", "comparison.unknown", {"not": "a label"}):
            mapped = route.sanitized({"status": "FAIL", "first": private, "side": "private/side"}, scope)
            self.assertEqual(mapped["first"], "invalid_evidence")
            self.assertEqual(evaluate(2, **mapped), ("NOT_RUN", "invalid_evidence"))
        for phase in ("ORIGINAL_CAPTURE", "PORT_CAPTURE", "COMPARE"):
            with tempfile.TemporaryFile(mode="w+b") as report:
                report.write(json.dumps({"status": "ENVIRONMENT_BLOCKED",
                    "first": "compare.port.pause_lost"}).encode("ascii"))
                self.assertEqual(h.role_receipt(report, 2, phase,
                    capture_side="original" if phase != "COMPARE" else None), 2)
                report.seek(0)
                row = h.read_report(report)
                self.assertEqual(row["first"], "compare.port.pause_lost" if phase == "COMPARE"
                                 else "opening_child_report_invalid")
                self.assertEqual(row["opening_phase"], phase)
        for code in ("original.not_title", "port.not_title",
                     "original.title_readiness_unverified", "original.title_reference_mismatch",
                     "original.title_seal_not_neutral", "original.title_exact_neutral_reference_mismatch"):
            self.assertEqual(evaluate(2, status="ENVIRONMENT_BLOCKED", first=code), ("NOT_RUN", code))
            self.assertEqual(evaluate(1, scope=scope, status="OBSERVED_VISUAL_DIFFERENCE", first=code),
                             ("NOT_RUN", "unverified"))
        self.assertEqual(evaluate(2, status="ENVIRONMENT_BLOCKED", first="private.not_title"),
                         ("NOT_RUN", "unverified"))
        self.assertEqual(evaluate(0, scope=scope, status="OBSERVED_VISUAL_PASS",
                                  checkpoints=h.EXPECTED_CHECKPOINTS, vm_wait="NOT_RUN",
                                  audio="NOT_RUN"), ("PASS", "first_visual_pause"))
        self.assertEqual(evaluate(0, scope=scope, status="OBSERVED_VISUAL_PASS",
                                  checkpoints=h.EXPECTED_CHECKPOINTS[1:]), ("NOT_RUN", "unverified"))
        self.assertEqual(evaluate(0, status="RECORDED_PRIVATE_VISUAL", side="port"),
                         ("NOT_RUN", "unverified"))
        self.assertEqual(evaluate(0, scope=scope, status="OBSERVED_VISUAL_DIFFERENCE",
                                  first="rain.static"), ("NOT_RUN", "unverified"))
        for code in ("native_pause_unstable", "native_pause_art_changed", "native_pause_visual_gap",
                     "native_pause_bracket_lost", "native_pause_later_pc_observed",
                     "native_pause_left_text_gap", "native_pause_right_text_gap", "native_pause_body_text_gap",
                     "native_pause_book_gap", "native_pause_calendar_gap", "native_pause_art_gate_gap",
                     "native_pause_mixed_visual_gap", "native_pause_book_geometry_aligned",
                     "native_pause_book_geometry_outside", "native_pause_book_geometry_hidden",
                     "native_pause_book_geometry_overlap"):
            self.assertEqual(evaluate(2, status="NOT_RUN", first=code), ("NOT_RUN", code))
            self.assertEqual(evaluate(1, scope=scope, status="OBSERVED_VISUAL_DIFFERENCE", first=code),
                             ("NOT_RUN", "unverified"))
        self.assertEqual(evaluate(2, status="NOT_RUN", first="native_pause_raw_value"),
                         ("NOT_RUN", "unverified"))
        p.write_bytes(b"x" * (h.REPORT_MAX + 1))
        self.assertEqual(h.published_status(1, p), ("NOT_RUN", "unverified"))


class HostedReadinessTest(unittest.TestCase):
    def setUp(self):
        self.base = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.public_driver = self.base/"fixture-runner"
        self.public_driver.touch(mode=0o700)
        self.venv = self.base/"urgal-gdown"/"bin"/"python"
        self.venv.parent.mkdir(parents=True)
        self.venv.symlink_to(self.public_driver)
        self.env = {"RUNNER_TEMP": str(self.base), "GODOT_BIN": str(self.public_driver),
                    "SR_OPENING_DRIVE_FILE_ID": "synthetic-fixture-never-downloaded"}
        self.expected = {"reference_mode": "native-calibration", "original_zip_sha256": "1"*64}
        self.enterContext(patch.object(h, "pins", return_value=self.expected))
        self.fetch = self.enterContext(patch.object(h, "fetch"))
        self.unpack = self.enterContext(patch.object(h, "unpack"))
        mask = os.umask(0o077)
        self.addCleanup(os.umask, mask)

    def entry(self, mode, **overrides):
        out = io.StringIO()
        env = dict(self.env, **overrides)
        with patch.dict(os.environ, env, clear=True), patch.object(sys, "argv", ["script", mode]), \
                contextlib.redirect_stdout(out):
            rc = h.main()
        text = out.getvalue().strip()
        self.assertNotIn(str(self.base), text)
        self.assertNotIn(self.env["SR_OPENING_DRIVE_FILE_ID"], text)
        return rc, text

    def test_source_gate_without_pin_precedes_runtime(self):
        self.assertEqual(self.entry("rehearse", SR_OPENING_DRIVE_FILE_ID=""),
                         (0, "PREFLIGHT=PASS ORIGINAL_PAIR=NOT_RUN"))
        self.assertEqual(self.entry("check-source", GODOT_BIN=""),
                         (0, "SOURCE_GATE=PASS ORIGINAL_PAIR=NOT_RUN"))
        for mode in ("check-source", "real"):
            self.assertEqual(self.entry(mode, SR_OPENING_DRIVE_FILE_ID="", GODOT_BIN=""),
                             (2, "ORIGINAL_PAIR=NOT_RUN CURSOR=source_missing"))
        del self.expected["reference_mode"]
        self.expected["references_zip_sha256"] = "2"*64
        self.assertEqual(self.entry("check-source"), (2, "ORIGINAL_PAIR=NOT_RUN CURSOR=source_missing"))
        self.fetch.assert_not_called()
        self.unpack.assert_not_called()

    def test_optional_locator_pin_only_publishes_fixed_status(self):
        good = hashlib.sha256(self.env["SR_OPENING_DRIVE_FILE_ID"].encode()).hexdigest()
        env_key = "SR_OPENING_EXPECTED_DRIVE_ID_SHA256"
        self.assertEqual(self.entry("check-source", **{env_key: good}),
                         (0, "SOURCE_GATE=PASS ORIGINAL_PAIR=NOT_RUN"))
        for mode in ("check-source", "real"):
            for candidate, stage in (("a"*64, "source_locator_pin_mismatch"),
                                     ("bad_pin_do_not_print", "source_locator_pin_invalid")):
                with self.subTest(mode=mode, stage=stage):
                    self.assertEqual(self.entry(mode, **{env_key: candidate}),
                                     (2, f"ORIGINAL_PAIR=NOT_RUN CURSOR={stage}"))
        self.fetch.assert_not_called()
        self.unpack.assert_not_called()

    def test_bad_local_executable_aborts_before_fetch_for_admitted_source(self):
        for path in ("", str(self.base/"unavailable"), str(self.base)):
            with self.subTest(path=path), patch.object(h.subprocess, "run") as spawn:
                self.assertEqual(self.entry("real", GODOT_BIN=path),
                                 (2, "ORIGINAL_PAIR=NOT_RUN CURSOR=runtime_preflight"))
                spawn.assert_not_called()
        self.venv.unlink()
        self.assertEqual(self.entry("real"), (2, "ORIGINAL_PAIR=NOT_RUN CURSOR=runtime_preflight"))
        self.fetch.assert_not_called()
        self.unpack.assert_not_called()

    def test_fetch_and_unknown_failure_never_claim_comparison(self):
        self.fetch.side_effect = OSError("synthetic exception or source locator cannot escape")
        self.assertEqual(self.entry("real"), (2, "ORIGINAL_PAIR=NOT_RUN CURSOR=source"))
        self.unpack.assert_not_called()
        self.assertEqual(list(self.base.glob("urgal-opening-*")), [])
        self.fetch.side_effect = None

        def worker(argv, **kw):
            run = Path(argv[-2])
            self.assertEqual(kw["cwd"], h.ROOT)
            self.assertNotIn("SR_OPENING_DRIVE_FILE_ID", kw["env"])
            self.assertNotIn("SR_OPENING_REFS_DRIVE_FILE_ID", kw["env"])
            (run/"report.json").write_text("unverified fixture output")
            return Mock(returncode=1)

        with patch.object(h.subprocess, "run", side_effect=worker):
            self.assertEqual(self.entry("real"), (2, "ORIGINAL_PAIR=NOT_RUN CURSOR=opening_worker_report_unverified"))
        self.assertEqual(list(self.base.glob("urgal-opening-*")), [])
        self.assertEqual(self.fetch.call_args.args[-1], str(self.venv))

    def generated_zip(self, member="fixture/SR.exe", extra=()):
        artifact = io.BytesIO()
        with zipfile.ZipFile(artifact, "w") as archive:
            archive.writestr(member, b"generated inert fixture payload")
            for name, payload in extra:
                archive.writestr(name, payload)
        return artifact.getvalue()

    def source_case(self, result, cursor, blob=None, pin=None, runtime=False, **env):
        # Run the real Python wrapper without launching any actual child.
        self.fetch.side_effect = REAL_FETCH
        self.unpack.side_effect = REAL_UNPACK
        if blob is not None:
            self.expected["original_zip_sha256"] = pin or hashlib.sha256(blob).hexdigest()
        steps, owned = [], []
        outcomes = result if isinstance(result, list) else [result]

        def child(argv, **kw):
            if argv[1] == "-I":
                steps.append("fetch")
                self.assertEqual(argv[0], str(self.venv))
                self.assertGreater(kw["timeout"], 0)
                self.assertLessEqual(kw["timeout"], 360)
                fd = int(argv[-1])
                self.assertEqual(kw["pass_fds"], (fd,))
                info = os.fstat(fd)
                self.assertEqual(info.st_size, 0)
                self.assertEqual(os.lseek(fd, 0, os.SEEK_CUR), 0)
                owned.append((fd, info.st_dev, info.st_ino))
                if len(owned) > 1:
                    self.assertEqual(owned[-1], owned[0])
                self.assertEqual(kw["stderr"], subprocess.DEVNULL)
                self.assertEqual(kw["stdout"], subprocess.DEVNULL)
                self.assertNotIn("SR_OPENING_DRIVE_FILE_ID", kw["env"])
                self.assertEqual(kw["env"]["PRIVATE_DRIVE_FILE_ID"], self.env["SR_OPENING_DRIVE_FILE_ID"])
                outcome = outcomes[steps.count("fetch") - 1]
                if isinstance(outcome, BaseException):
                    raise outcome
                if outcome in h.FETCH_RETRYABLE:
                    os.write(fd, b"partial generated bytes to discard")
                elif blob is not None:
                    os.write(fd, blob)
                return Mock(returncode=outcome)
            steps.append("worker")
            self.assertEqual(kw["cwd"], h.ROOT)
            self.assertNotIn("PRIVATE_DRIVE_FILE_ID", kw["env"])
            self.assertNotIn("SR_OPENING_DRIVE_FILE_ID", kw["env"])
            run = Path(argv[-2])
            self.assertEqual((run/"game"/"SR.exe").read_bytes(), b"generated inert fixture payload")
            (run/"report.json").write_bytes(b'{"status":"NOT_RUN","first":"driver_startup"}')
            return Mock(returncode=2)

        with patch.object(h.subprocess, "run", side_effect=child):
            self.assertEqual(self.entry("real", **env), (2, f"ORIGINAL_PAIR=NOT_RUN CURSOR={cursor}"))
        expected = [] if cursor == "source_locator_invalid" else ["fetch"] * len(outcomes)
        self.assertEqual(steps, expected + (["worker"] if runtime else []))
        self.assertEqual(list(self.base.glob("urgal-opening-*")), [])

    def test_source_child_exit_timeout_and_locator_are_distinct_and_fixed(self):
        detail = "untrusted downloader details must not escape"
        for outcome, cursor in (
            (1, "source_download_unavailable"),
            (OSError(detail), "source_download_unavailable"),
            (subprocess.TimeoutExpired(detail, 360, output=detail, stderr=detail),
             "source_download_timeout"),
            (h.FetchExit.RETRIEVAL_UNCONFIRMED, "source_download_retrieval_unconfirmed"),
            (h.FetchExit.DIRECT_REDIRECT, "source_download_direct_redirect"),
            (h.FetchExit.DIRECT_DENIED, "source_download_direct_denied"),
            (h.FetchExit.DIRECT_MISSING, "source_download_direct_missing"),
            (h.FetchExit.DIRECT_THROTTLED, "source_download_direct_throttled"),
            (h.FetchExit.DIRECT_HTTP_STATUS, "source_download_direct_http_status"),
            (h.FetchExit.DIRECT_HTML, "source_download_direct_html"),
            (h.FetchExit.DIRECT_NOT_ZIP, "source_download_direct_not_zip"),
            (h.FetchExit.TLS_OR_PROXY, "source_download_tls_or_proxy"),
            (h.FetchExit.LOCAL_IO, "source_download_local_io"),
            (0, "source_pin_mismatch"),
        ):
            with self.subTest(cursor=cursor):
                self.source_case(outcome, cursor)
        self.source_case(0, "source_locator_invalid", SR_OPENING_DRIVE_FILE_ID="bad/value")

    def test_source_retry_is_typed_once_and_cannot_skip_pin(self):
        fixture = self.generated_zip()
        self.source_case([h.FetchExit.TIMEOUT, 0], "driver_startup", fixture, runtime=True)
        self.source_case([h.FetchExit.CONNECTION, h.FetchExit.CONNECTION], "source_download_connection")
        self.source_case([h.FetchExit.INTERRUPTED_BODY, h.FetchExit.INTERRUPTED_BODY],
                         "source_download_interrupted_body")
        self.source_case([h.FetchExit.TIMEOUT, h.FetchExit.RETRIEVAL_UNCONFIRMED],
                         "source_download_retrieval_unconfirmed")
        self.source_case([h.FetchExit.INTERRUPTED_BODY, 0], "source_pin_mismatch", fixture, pin="2"*64)

    def test_source_archive_pin_precedes_shape_and_valid_zip_reaches_only_worker(self):
        valid = self.generated_zip()
        pin = hashlib.sha256(valid).hexdigest()
        for raw, pin, cursor in (
            (valid, "2"*64, "source_pin_mismatch"),
            (valid[:-16], pin, "source_pin_mismatch"),
            (b"generated non-ZIP", "2"*64, "source_pin_mismatch"),
            (b"generated non-ZIP", None, "source_archive_format"),
            (self.generated_zip("outer-wrapper/ゲーム/SR.exe"), None, "source_wrapper_depth"),
            (self.generated_zip("../SR.exe"), None, "source_entry_unsafe"),
        ):
            with self.subTest(cursor=cursor, pin=pin):
                self.source_case(0, cursor, raw, pin=pin)
        self.source_case(0, "driver_startup", valid, runtime=True)

    def test_source_shape_separates_exact_root_and_entry_failures(self):
        link = zipfile.ZipInfo("outside-root-link")
        link.create_system = 3
        link.external_attr = (stat.S_IFLNK | 0o777) << 16
        for fixture, cursor in (
            (self.generated_zip("fixture/sr.exe"), "source_root_missing"),
            (self.generated_zip(extra=(("pack2/SR.exe", b"inert"),)), "source_root_ambiguous"),
            (self.generated_zip(extra=(("fixture/Note.txt", b"x"), ("fixture/NOTE.TXT", b"y"))),
             "source_entry_duplicate"),
            (self.generated_zip(extra=((link, b"elsewhere"),)), "source_entry_unsafe"),
            (self.generated_zip(extra=(("/absolute-entry", b"inert"),)), "source_entry_unsafe"),
            (self.generated_zip(extra=(("invalid" + chr(92) + "separator", b"inert"),)),
             "source_entry_unsafe"),
        ):
            with self.subTest(cursor=cursor):
                self.source_case(0, cursor, fixture)
        # Two roots stay ambiguous even if one of them would also be too
        # deeply wrapped; the selector must never guess a preferred root.
        self.source_case(0, "source_root_ambiguous", self.generated_zip(
            extra=(("extra/deep/SR.exe", b"inert"),)))
        for member in ("fixture/SR.exe", "SR.exe"):
            self.source_case(0, "driver_startup", self.generated_zip(member), runtime=True)

    def test_source_archive_limit_precedes_unpack_and_corrupt_member_is_extract_failure(self):
        valid = self.generated_zip()
        with patch.object(h, "MAX_ZIP", len(valid)-1):
            self.source_case(0, "source_archive_limit", valid)
        with patch.object(h, "MAX_TOTAL", 4):
            self.source_case(0, "source_archive_limit", valid)
        corrupt = valid.replace(b"generated inert fixture payload", b"generated inert fixture PAYLOAD")
        self.assertNotEqual(corrupt, valid)
        self.source_case(0, "source_extract_failed", corrupt)
        with patch.object(h.shutil, "copyfileobj", side_effect=OSError("generated output write failure")):
            self.source_case(0, "source_extract_failed", valid)

    def roles(self, mode, report, rc=0, *, with_phase=False):
        calls = []
        path = self.base/"report.json"

        @contextlib.contextmanager
        def owned(obs, run, role, *args):
            calls.append(("startup", role))
            if mode == "startup_fail" and role == "port":
                raise h.RoleStartupError("must not escape")
            yield Mock(pid=111), "99"

        def child(obs, argv, env, budget, stdout):
            phase = tuple(argv[3:])
            calls.append(phase)
            if phase == ("compare",) or (mode == "capture_fail" and phase == ("capture", "port")):
                if isinstance(report, bytes):
                    stdout.write(report)
                else:
                    stdout.write(json.dumps(report).encode("ascii"))
                return rc
            stdout.write(json.dumps({"status": "RECORDED_PRIVATE_VISUAL", "side": phase[1]}).encode("ascii"))
            return 0

        with patch.object(h, "owned_role", owned), patch.object(h, "private_child", child):
            with path.open("w+b") as output:
                exit_code = h.capture_roles(Mock(), self.base, "/unused", self.base, {}, output)
        detail = {}
        outcome = h.published_status(exit_code, path, opening_details=detail)
        return (exit_code, outcome, calls, detail) if with_phase else (exit_code, outcome, calls)

    def test_initial_editor_failure_always_writes_driver_startup_report(self):
        private_write = Mock()
        for outcome in (2, OSError("synthetic boot failure detail")):
            with self.subTest(outcome=repr(outcome)):
                run = Path(self.enterContext(tempfile.TemporaryDirectory(dir=self.base)))
                fake_observer = Mock()
                launch = (Mock(side_effect=outcome) if isinstance(outcome, OSError)
                          else Mock(return_value=outcome))
                with patch.dict(sys.modules, {"observe": fake_observer}), \
                        patch.object(sys, "path", sys.path.copy()), \
                        patch.object(h, "private_child", launch), patch.object(h, "check_game", private_write):
                    self.assertEqual(h.inner(run, "/generated-executable-not-run"), 2)
                self.assertEqual(h.published_status(2, run/"report.json"), ("NOT_RUN", "driver_startup"))
                self.assertNotIn("synthetic boot failure detail", (run/"report.json").read_text())
                fake_observer.enable_subreaper.assert_called_once_with()
                launch.assert_called_once()
        private_write.assert_not_called()

    def test_owned_role_startup_keeps_cleanup_and_post_yield_is_not_startup(self):
        obs = Mock()
        obs.isolated_display.side_effect = lambda *args: contextlib.nullcontext()
        proc = Mock(pid=321)
        with patch.dict(os.environ, self.env, clear=True), patch.object(h.subprocess, "Popen", return_value=proc):
            with patch.object(h, "role_window", side_effect=RuntimeError("generated no-window error")):
                with self.assertRaises(h.RoleStartupError):
                    with h.owned_role(obs, self.base, "no-window", "port", "/unused", self.base, {}):
                        self.fail("cannot capture before role startup")
            with patch.object(h, "role_window", return_value="91"):
                with self.assertRaisesRegex(ValueError, "generated post-yield error"):
                    with h.owned_role(obs, self.base, "capture-fails", "port", "/unused", self.base, {}):
                        raise ValueError("generated post-yield error")
        self.assertEqual(obs.terminate.call_count, 2)
        self.assertEqual(obs.terminate.call_args.args, (proc,))

    def test_distinguish_partial_capture_startup_and_capture_failure(self):
        early = [("startup", "original"), ("capture", "original"), ("startup", "port")]
        self.assertEqual(self.roles("startup_fail", {}, 0),
                         (2, ("NOT_RUN", "driver_startup"), early))
        self.assertEqual(self.roles("capture_fail",
                                    {"status": "ENVIRONMENT_BLOCKED", "first": "wrong_window_owner"}, 2),
                         (2, ("NOT_RUN", "wrong_window_owner"), early + [("capture", "port")]))
        self.assertEqual(self.roles("capture_fail", {"scope": "sampled_opening_visual_checkpoints",
                                                     "status": "OBSERVED_VISUAL_DIFFERENCE",
                                                     "first": "rain.art"}, 1),
                         (2, ("NOT_RUN", "opening_child_exit"), early + [("capture", "port")]))

    def test_child_report_failures_carry_only_the_worker_phase(self):
        expected = [("startup", "original"), ("capture", "original"),
                    ("startup", "port"), ("capture", "port")]
        for mode, phase in (("capture_fail", "PORT_CAPTURE"), ("pair", "COMPARE")):
            for raw, rc, first in (
                (b"", 0, "opening_child_report_missing"),
                (b"secret traceback", 2, "opening_child_report_invalid"),
                (b'{"status":"NOT_RUN","status":"other"}', 2, "opening_child_report_invalid"),
                (b"z" * (h.REPORT_MAX + 1), 2, "opening_child_report_invalid"),
                (b'{"status":"RECORDED_PRIVATE_VISUAL","side":"original"}', 0, "opening_child_report_invalid"),
                (b'{"status":"NOT_RUN","first":"invalid_evidence","opening_phase":"CALIBRATION"}',
                 2, "invalid_evidence"),
                (b'{"status":"NOT_RUN","first":"invalid_evidence"}',
                 h.ChildStop.TIMEOUT, "opening_child_timeout"),
                (b"", h.ChildStop.SIGNALLED, "opening_child_signalled"),
                (b"", 17, "opening_child_exit"),
            ):
                with self.subTest(mode=mode, rc=rc, first=first):
                    calls = expected if phase == "PORT_CAPTURE" else expected + [("compare",)]
                    self.assertEqual(self.roles(mode, raw, rc, with_phase=True),
                                     (2, ("NOT_RUN", first), calls, {"phase": phase}))
                    self.assertNotIn("secret traceback", (self.base/"report.json").read_text())

    def test_silent_original_after_calibration_never_starts_port(self):
        import native_opening_calibration as cal
        import opening_first_route as route
        calls = []

        @contextlib.contextmanager
        def owned(_obs, _run, name, side, *_args):
            calls.append(name)
            yield Mock(pid=21), "91"

        path = self.base/"report"
        with path.open("w+b") as output, patch.dict(os.environ, {"DISPLAY": ":99"}), \
                patch.object(h, "owned_role", owned), patch.object(h, "private_child", return_value=0) as child, \
                patch.object(route, "OwnedOpeningWindow"), patch.object(cal, "calibrate") as calibrate, \
                patch.object(h, "restore_game") as restore:
            self.assertEqual(h.capture_roles(Mock(), self.base, "godot", self.base, {}, output,
                                             atlas=self.base/"atlas", original_digest="pin"), 2)
        self.assertEqual(calls, ["calibration", "original"])
        calibrate.assert_called_once()
        restore.assert_called_once()
        child.assert_called_once()
        details = {}
        self.assertEqual(h.published_status(2, path, opening_details=details),
                         ("NOT_RUN", "opening_child_report_missing"))
        self.assertEqual(details, {"phase": "ORIGINAL_CAPTURE"})

    def test_restore_failure_has_own_fixed_phase_and_no_capture(self):
        import native_opening_calibration as cal
        import opening_first_route as route

        @contextlib.contextmanager
        def owned(*args, **kwargs):
            yield Mock(pid=21), "91"

        path = self.base/"report"
        with path.open("w+b") as output, patch.dict(os.environ, {"DISPLAY": ":99"}), \
                patch.object(h, "owned_role", owned), patch.object(h, "private_child") as child, \
                patch.object(route, "OwnedOpeningWindow"), patch.object(cal, "calibrate"), \
                patch.object(h, "restore_game", side_effect=OSError("secret restore detail")):
            self.assertEqual(h.capture_roles(Mock(), self.base, "godot", self.base, {}, output,
                                             atlas=self.base/"atlas", original_digest="pin"), 2)
        child.assert_not_called()
        details = {}
        self.assertEqual(h.published_status(2, path, opening_details=details), ("NOT_RUN", "opening_stage_failed"))
        self.assertEqual(details, {"phase": "RESTORE_AFTER_CALIBRATION"})
        self.assertNotIn("secret restore detail", path.read_text())

    def test_virtual_pair_only_uses_virtual_original_roles_and_clean_restores(self):
        import native_opening_calibration as cal
        import opening_first_route as route

        archive = self.base / "original_zip_sha256.zip"
        archive.touch()
        report, calls = io.BytesIO(), []

        @contextlib.contextmanager
        def owned(_obs, _run, name, side, *_rest, **options):
            calls.append(("start", name, side, options))
            yield Mock(pid=71 if name == "calibration" else 72), "97"
            calls.append(("close", name))

        def child(_obs, argv, env, _budget, stdout):
            phase = tuple(argv[3:])
            calls.append(phase)
            if phase == ("capture", "original"):
                self.assertEqual(env["SR_OPENING_VIRTUAL_PAIR"], "1")
                self.assertEqual((env["SR_OPENING_VIRTUAL_ROOT"], env["SR_OPENING_VIRTUAL_PARENT"]),
                                 ("31", "32"))
            elif phase == ("capture", "port"):
                self.assertEqual(env["SR_OPENING_VIRTUAL_PAIR"], "1")
                self.assertNotIn("SR_OPENING_VIRTUAL_ROOT", env)
                self.assertNotIn("SR_OPENING_VIRTUAL_PARENT", env)
            else:
                self.assertEqual(phase, ("compare",))
                self.assertEqual(env["SR_OPENING_VIRTUAL_PAIR"], "1")
                self.assertNotIn("SR_OPENING_VIRTUAL_ROOT", env)
                self.assertNotIn("SR_OPENING_VIRTUAL_PARENT", env)
            row = ({"status": "RECORDED_PRIVATE_VISUAL", "side": phase[1]} if phase[0] == "capture" else
                   {"scope": "sampled_opening_visual_checkpoints", "status": "OBSERVED_VISUAL_PASS",
                    "checkpoints": h.EXPECTED_CHECKPOINTS, "vm_wait": "NOT_RUN", "audio": "NOT_RUN"})
            stdout.write(json.dumps(row).encode("ascii"))
            return 0

        with patch.dict(os.environ, {"DISPLAY": ":99"}), patch.object(h, "owned_role", owned), \
                patch.object(h, "private_child", child), patch.object(h, "restore_game",
                             side_effect=lambda *_: calls.append(("restore",))), \
                patch.object(route, "VirtualOpeningWindow", return_value=Mock(desktop_binding=(31, 32))) as window, \
                patch.object(cal, "calibrate", side_effect=lambda *_: calls.append(("calibrate",))), \
                patch.object(cal, "owned_wait", return_value=contextlib.nullcontext(Mock())) as pe:
            self.assertEqual(h.capture_roles(Mock(), self.base, "godot", self.base, {}, report,
                                             atlas=self.base/"atlas", original_digest="pin", virtual=True), 0)
        self.assertEqual(calls, [
            ("start", "calibration", "original", {"virtual": True}), ("calibrate",), ("close", "calibration"),
            ("restore",), ("start", "original", "original", {"virtual": True}), ("capture", "original"),
            ("close", "original"), ("restore",), ("start", "port", "port", {}), ("capture", "port"),
            ("close", "port"), ("compare",),
        ])
        self.assertEqual([c.args[-1] for c in window.call_args_list], [71, 72])
        pe.assert_called_once_with(72, self.base/"SR.exe")
        self.assertFalse(archive.exists())

    def test_story_prefix_protected_cache_only_output_and_no_download(self):
        from opening_zip_cache import OriginalCache
        import opening_story_prefix as story

        self.venv.unlink()
        base = {h.CACHE_ONLY_NAME: "1", h.NOSYNC_NAME: "1", "SR_OPENING_DRIVE_FILE_ID": ""}

        for bad in ({h.CACHE_ONLY_NAME: "0"}, {h.NOSYNC_NAME: "0"}):
            with self.subTest(bad=bad), patch.object(OriginalCache, "restore") as restore:
                args = dict(base, **bad)
                self.assertEqual(self.entry(h.STORY_PREFIX_MODE, **args),
                                 (2, "ORIGINAL_PAIR=NOT_RUN CURSOR=source_diagnostic_nosync_invalid"))
                restore.assert_not_called()

        with patch.object(OriginalCache, "restore", return_value=False), \
                patch.object(OriginalCache, "seal") as seal, patch("opening_evidence.publish") as publish, \
                patch.object(h.subprocess, "run") as child:
            self.assertEqual(self.entry(h.STORY_PREFIX_MODE, **base),
                             (2, "ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified"))
            seal.assert_not_called()
            publish.assert_not_called()
            child.assert_not_called()
        self.fetch.assert_not_called()
        self.unpack.assert_not_called()

        def worker(argv, **kw):
            run = Path(argv[-2])
            self.assertFalse((run/".seal-enabled").exists())
            self.assertEqual(kw["env"][h.STORY_PREFIX_WORKER], "1")
            self.assertEqual(kw["env"][h.MATCHED_NOSYNC_WORKER], "1")
            self.assertNotIn("SR_OPENING_DRIVE_FILE_ID", kw["env"])
            (run/"report.json").write_text(json.dumps(story.OBSERVED))
            return Mock(returncode=2)

        with patch.object(OriginalCache, "restore", return_value=True), \
                patch.object(OriginalCache, "seal") as seal, patch("opening_evidence.publish") as publish, \
                patch.object(h, "set_diagnostic_nosync") as profile, patch.object(h.subprocess, "run", worker):
            rc, output = self.entry(h.STORY_PREFIX_MODE, **base)
            self.assertEqual(rc, 2)
            self.assertIn("OPENING_FPS_PROFILE=story_prefix_nosync", output)
            self.assertIn('OPENING_STORY_PREFIX={"status":"OBSERVED","stage":"a01_prefix_through_342"}', output)
            self.assertIn("ORIGINAL_PAIR=NOT_RUN CURSOR=story_prefix", output)
            profile.assert_called_once()
            seal.assert_not_called()
            publish.assert_not_called()
        self.fetch.assert_not_called()
        self.unpack.assert_called_once()

    def test_story_extension_requires_cache_only_nosync_and_its_exact_receipt(self):
        from opening_zip_cache import OriginalCache
        import opening_story_prefix as story
        mode = h.STORY_EXTENDED_MODE
        self.venv.unlink()
        base = {h.CACHE_ONLY_NAME: "1", h.NOSYNC_NAME: "1", "SR_OPENING_DRIVE_FILE_ID": ""}
        for key in (h.CACHE_ONLY_NAME, h.NOSYNC_NAME):
            with patch.object(OriginalCache, "restore") as restore:
                self.assertEqual(self.entry(mode, **dict(base, **{key: "0"})),
                                 (2, "ORIGINAL_PAIR=NOT_RUN CURSOR=source_diagnostic_nosync_invalid"))
                restore.assert_not_called()

        for row, eligible in ((story.OBSERVED,False),(story.OBSERVED_EXTENDED,True)):
            def worker(argv, **kwargs):
                run=Path(argv[-2])
                self.assertEqual(kwargs["env"][h.STORY_PREFIX_WORKER],"2")
                self.assertFalse((run/".seal-enabled").exists())
                (run/"report.json").write_text(json.dumps(row))
                return Mock(returncode=2)

            with patch.object(OriginalCache,"restore",return_value=True), \
                 patch.object(OriginalCache,"seal") as seal, patch("opening_evidence.publish") as publish, \
                 patch.object(h,"set_diagnostic_nosync"), patch.object(h.subprocess,"run",worker):
                rc,output=self.entry(mode,**base)
                self.assertEqual(rc,2)
                self.assertIn("OPENING_FPS_PROFILE=story_prefix_next_nosync",output)
                self.assertEqual("a01_prefix_through_444" in output,eligible)
                self.assertNotIn("a01_prefix_through_342",output)
                self.assertIn("ORIGINAL_PAIR=NOT_RUN",output)
                seal.assert_not_called()
                publish.assert_not_called()
        self.fetch.assert_not_called()

        source=(h.ROOT/".github/workflows/manual-opening-draft.yml").read_text()
        guard=next(line for line in source.splitlines() if "inputs.mode == 'real'" in line)
        self.assertIn("|| inputs.mode == 'story-prefix-next-virtual'",guard)
        for step in ("Check source presence without fetching", "Save verified encrypted original ZIP",
                     "Upload encrypted opening evidence"):
            self.assertIn("inputs.mode != 'story-prefix-next-virtual'",source.split("- name: "+step,1)[1].splitlines()[1])

    def test_story_clear_mode_requires_protected_cache_and_fixed_optical_receipt(self):
        from opening_zip_cache import OriginalCache
        mode=h.STORY_CLEAR_MODE
        base={h.CACHE_ONLY_NAME:"1",h.NOSYNC_NAME:"1","SR_OPENING_DRIVE_FILE_ID":""}
        self.venv.unlink()
        for key in (h.CACHE_ONLY_NAME,h.NOSYNC_NAME):
            with patch.object(OriginalCache,"restore") as restore:
                self.assertEqual(self.entry(mode,**dict(base,**{key:"0"})),
                                 (2,"ORIGINAL_PAIR=NOT_RUN CURSOR=source_diagnostic_nosync_invalid"))
                restore.assert_not_called()
        with patch.object(OriginalCache,"restore",return_value=False):
            self.assertEqual(self.entry(mode,**base),(2,"ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified"))
        for with_erase in (False,True):
            def worker(argv,**kwargs):
                run=Path(argv[-2])
                self.assertEqual(kwargs["env"][h.STORY_PREFIX_WORKER],"3")
                self.assertFalse((run/".seal-enabled").exists())
                row={"status":"OBSERVED","stage":"a01_prefix_through_536"}
                if with_erase:
                    row["erase"]={"first_sample_from_down_ms":[8,14],
                                  "first_sample_from_up_ms":[-48,-41],"relation":"held"}
                (run/"report.json").write_text(json.dumps(row))
                return Mock(returncode=2)
            with patch.object(OriginalCache,"restore",return_value=True), \
                 patch.object(OriginalCache,"seal") as seal, patch("opening_evidence.publish") as publish, \
                 patch.object(h,"set_diagnostic_nosync"), patch.object(h.subprocess,"run",worker):
                rc,out=self.entry(mode,**base)
                self.assertEqual(rc,2)
                self.assertIn("OPENING_FPS_PROFILE=story_prefix_clear_nosync",out)
                self.assertEqual("a01_prefix_through_536" in out,with_erase)
                self.assertIn("ORIGINAL_PAIR=NOT_RUN",out)
                seal.assert_not_called()
                publish.assert_not_called()
        self.fetch.assert_not_called()
        source=(h.ROOT/".github/workflows/manual-opening-draft.yml").read_text()
        guard=next(line for line in source.splitlines() if "inputs.mode == 'real'" in line)
        self.assertIn("|| inputs.mode == 'story-prefix-clear-virtual'",guard)
        for step in ("Check source presence without fetching","Save verified encrypted original ZIP",
                     "Upload encrypted opening evidence"):
            self.assertIn("inputs.mode != 'story-prefix-clear-virtual'",source.split("- name: "+step,1)[1].splitlines()[1])

    def test_clear_pair_entry_cache_only_no_download_or_public_media(self):
        for long_hold in (False, True):
            with self.subTest(long_hold=long_hold):
                self.assert_clear_pair_entry(long_hold=long_hold)

    def assert_clear_pair_entry(self, *, long_hold):
        from hosted_story_clear_pair import paired
        from opening_zip_cache import OriginalCache
        mode=h.STORY_CLEAR_HOLD_MODE if long_hold else h.STORY_CLEAR_PAIR_MODE
        base={h.CACHE_ONLY_NAME:"1",h.NOSYNC_NAME:"1","SR_OPENING_DRIVE_FILE_ID":""}
        stopped={"status":"NOT_RUN","stage":"story_prefix_wait_unobserved","expected_pc":444}
        row=paired({"original": stopped,"port": stopped}, long_hold=long_hold)
        self.venv.unlink(missing_ok=True)
        for key in (h.CACHE_ONLY_NAME,h.NOSYNC_NAME):
            with patch.object(OriginalCache,"restore") as restore:
                self.assertEqual(self.entry(mode,**dict(base,**{key:"0"})),
                                 (2,"ORIGINAL_PAIR=NOT_RUN CURSOR=source_diagnostic_nosync_invalid"))
                restore.assert_not_called()
        with patch.object(OriginalCache,"restore",return_value=False):
            self.assertEqual(self.entry(mode,**base),(2,"ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified"))

        def worker(argv,**kwargs):
            run=Path(argv[-2])
            self.assertEqual(kwargs["env"][h.STORY_PREFIX_WORKER],"6" if long_hold else "4")
            self.assertFalse((run/".seal-enabled").exists())
            (run/"report.json").write_text(json.dumps(row))
            return Mock(returncode=2)

        with patch.object(OriginalCache,"restore",return_value=True), \
             patch.object(OriginalCache,"seal") as seal, patch("opening_evidence.publish") as upload, \
             patch.object(h,"set_diagnostic_nosync"), patch.object(h.subprocess,"run",worker):
            rc,out=self.entry(mode,**base)
        self.assertEqual(rc,2)
        self.assertIn("OPENING_FPS_PROFILE=story_clear_pair_hold_nosync" if long_hold else "OPENING_FPS_PROFILE=story_clear_pair_nosync",out)
        self.assertIn("OPENING_STORY_CLEAR_PAIR=",out)
        self.assertIn("ORIGINAL_PAIR=NOT_RUN CURSOR=story_clear_pair_hold" if long_hold else "ORIGINAL_PAIR=NOT_RUN CURSOR=story_clear_pair",out)
        self.fetch.assert_not_called()
        seal.assert_not_called()
        upload.assert_not_called()
        source=(h.ROOT/".github/workflows/manual-opening-draft.yml").read_text()
        guard=next(line for line in source.splitlines() if "inputs.mode == 'real'" in line)
        self.assertIn(f"|| inputs.mode == '{mode}'",guard)
        for token in ("inputs.cache_only","inputs.diagnostic_nosync","refs/heads/main","github.repository_owner"):
            self.assertIn(token,guard)
        for step in ("Check source presence without fetching","Save verified encrypted original ZIP",
                     "Upload encrypted opening evidence"):
            self.assertIn(f"inputs.mode != '{mode}'",source.split("- name: "+step,1)[1].splitlines()[1])

    def test_clear_pair_worker_binds_distinct_owned_roles_fresh_restore_and_port_projection(self):
        import native_opening_calibration as cal
        import opening_first_route as route
        import hosted_story_clear_pair as cp

        report, launches, captures, restores = io.BytesIO(), [], [], []
        (self.base/"original_zip_sha256.zip").touch()

        @contextlib.contextmanager
        def owned(_obs, _run, name, side, *_rest, **options):
            launches.append((name,side,options))
            yield Mock(pid=72 if side=="original" else 73), "97" if side=="original" else "98"

        def child(_obs, argv, env, _budget, stdout):
            _, side = argv[3:]
            self.assertEqual(env["SR_OPENING_VIRTUAL_PAIR"], "1")
            stdout.write(json.dumps({"status":"RECORDED_PRIVATE_VISUAL","side":side}).encode("ascii"))
            return 0

        def capture(_obs, _run, _game, role, process, xid, *, nonce):
            captures.append((role,process.pid,xid,nonce))
            return {"status":"NOT_RUN","stage":"story_prefix_wait_unobserved","expected_pc":444}

        with patch.dict(os.environ, {"DISPLAY": ":99"}), patch.object(h, "owned_role", owned), \
                patch.object(h, "private_child", child), patch.object(h, "restore_game", lambda *a,**k:restores.append(k)), \
                patch.object(route, "VirtualOpeningWindow", return_value=Mock(desktop_binding=(31, 32))), \
                patch.object(cal, "calibrate"), patch.object(cal, "owned_wait", return_value=contextlib.nullcontext(Mock())), \
                patch.object(cp, "capture", capture), patch.object(h, "role_receipt", return_value=0):
            self.assertEqual(h.capture_roles(Mock(), self.base, "godot", self.base, {}, report,
                             atlas=self.base/"atlas", original_digest="pin", virtual=True,
                             matched_nosync=True, story_prefix=True,story_clear_pair=True), 2)
        self.assertEqual([(n,s) for n,s,_ in launches],[("calibration","original"),("original","original"),("port","port")])
        self.assertEqual(captures[0],("original",72,"97",None))
        nonce=launches[2][2]["clear_pair_nonce"]
        self.assertRegex(nonce,r"^[0-9a-f]{32}$")
        self.assertIs(launches[2][2]["letter_state"],True)
        self.assertEqual(captures[1],("port",73,"98",nonce))
        self.assertEqual(restores,[{"nosync":True},{"nosync":True}])
        self.assertNotIn(nonce,report.getvalue().decode("ascii"))
        self.assertEqual(json.loads(report.getvalue())["status"],"NOT_RUN")

    def test_env12_monitor_entry_only_runs_pinned_cache_scope_worker12(self):
        from opening_zip_cache import OriginalCache
        import hosted_story_env12_monitor as mon

        mode=h.STORY_ENV12_MONITOR_MODE
        base={h.CACHE_ONLY_NAME:"1",h.NOSYNC_NAME:"1","SR_OPENING_DRIVE_FILE_ID":""}
        self.venv.unlink()
        for bad in ({h.CACHE_ONLY_NAME:"0"},{h.NOSYNC_NAME:"0"},{"SR_OPENING_DRIVE_FILE_ID":"x"},
                    {"SR_OPENING_EXPECTED_DRIVE_ID_SHA256":"x"},{"SR_OPENING_REFS_DRIVE_FILE_ID":"x"}):
            with patch.object(OriginalCache,"restore") as restore:
                rc,text=self.entry(mode,**(base|bad))
                self.assertEqual(rc,2)
                self.assertIn("env12_monitor_unverified",text)
                restore.assert_not_called()
        with patch.object(OriginalCache,"restore",return_value=False), patch.object(h.subprocess,"run") as launch:
            rc,text=self.entry(mode,**base)
            self.assertEqual(rc,2)
            self.assertIn("source_cache_only_unverified",text)
            launch.assert_not_called()

        source=self.base/mon.INSTALLED
        source.write_bytes(b"generated executable placeholder never run")
        source.chmod(0o700)
        good={"status":"OBSERVED","stage":"OWNED_MONITOR_SIGNAL","clock":"UNMAPPED"}
        rows=(good,dict(good, stage="OWNED_MONITOR_NEAR_QUIET"),
              dict(good, waveform="private"),dict(good, clock="MAPPED"),dict(good,stage="AUDIBLE"),
              {"status":"NOT_RUN","stage":"private-process-id"})
        for i,row in enumerate(rows):
            def worker(argv,**kwargs):
                run=Path(argv[-2])
                env=kwargs["env"]
                self.assertEqual(env[h.STORY_PREFIX_WORKER],"12")
                self.assertEqual(env[h.MATCHED_NOSYNC_WORKER],"1")
                self.assertEqual((run/mon.PRIVATE).read_bytes(),source.read_bytes())
                self.assertEqual(stat.S_IMODE((run/mon.PRIVATE).stat().st_mode),0o700)
                for name in (h.TITLE_MIX_WORKER,"SR_OPENING_DRIVE_FILE_ID","SR_OPENING_REFS_DRIVE_FILE_ID"):
                    self.assertNotIn(name,env)
                self.assertIn("420s",argv)
                self.assertFalse((run/".seal-enabled").exists())
                (run/"report.json").write_text(json.dumps(row))
                return Mock(returncode=2)

            with patch.object(OriginalCache,"restore",return_value=True), \
                 patch.object(OriginalCache,"seal") as seal, patch("opening_evidence.publish") as upload, \
                 patch.object(h,"set_diagnostic_nosync") as calibration, patch.object(h.subprocess,"run",worker):
                rc,out=self.entry(mode,**base)
            self.assertEqual(rc,2)
            self.assertIn("OPENING_FPS_PROFILE=story_env12_monitor_nosync",out)
            self.assertIn("OPENING_STORY_ENV12_MONITOR="+json.dumps(row if i<2 else mon.REFUSAL,
                                                                  separators=(",",":")),out)
            self.assertNotIn("private-process-id",out)
            self.assertIn("ORIGINAL_PAIR=NOT_RUN",out)
            calibration.assert_called_once()
            seal.assert_not_called()
            upload.assert_not_called()
        self.fetch.assert_not_called()

        yaml=(h.ROOT/".github/workflows/manual-opening-draft.yml").read_text()
        guard=next(line for line in yaml.splitlines() if "inputs.mode == 'real'" in line)
        self.assertIn(f"inputs.mode == '{mode}'",guard)
        for label in ("github.repository == 'SMlc666/urgal'","github.ref == 'refs/heads/main'",
                      "github.actor == github.repository_owner","github.triggering_actor == github.repository_owner",
                      ") && inputs.cache_only && inputs.diagnostic_nosync"):
            self.assertIn(label,guard)
        for step in ("Check source presence without fetching","Save verified encrypted original ZIP",
                     "Upload encrypted opening evidence"):
            self.assertIn(f"inputs.mode != '{mode}'",yaml.split("- name: "+step,1)[1].splitlines()[1])
        for key in ("OPENING_TITLE_AUDIO","OPENING_STORY_CACHE_ONLY"):
            self.assertIn(f"inputs.mode == '{mode}'",next(line for line in yaml.splitlines() if key+":" in line))
        for name in ("SR_OPENING_DRIVE_FILE_ID","SR_OPENING_EXPECTED_DRIVE_ID_SHA256","SR_OPENING_REFS_DRIVE_FILE_ID"):
            self.assertIn(f"inputs.mode != '{mode}'",next(line for line in yaml.splitlines()
                                                        if name+":" in line and "story-prefix-virtual" in line))

    def test_env12_explicit_controls_are_distinct_and_worker_input_is_closed(self):
        from opening_zip_cache import OriginalCache
        import hosted_story_env12_monitor as mon

        mode=h.STORY_ENV12_MONITOR_MODE
        base={h.CACHE_ONLY_NAME:"1",h.NOSYNC_NAME:"1","SR_OPENING_DRIVE_FILE_ID":""}
        self.venv.unlink()
        with patch.object(OriginalCache,"restore") as restore:
            for selected,arm in ((mode,"bad"),(h.STORY_ROOM_MODE,"no-click"),("rehearse","game-muted")):
                self.assertEqual(self.entry(selected,**(base|{h.ENV12_ARM_INPUT:arm}))[0],2)
            restore.assert_not_called()
        for arm in ("no-click","game-muted"):
            receipt={"status":"OBSERVED","stage":"OWNED_MONITOR_NEAR_QUIET","clock":"UNMAPPED","arm":arm}
            refused=mon.refusal(arm)
            with patch.object(OriginalCache,"restore",return_value=False):
                rc,out=self.entry(mode,**(base|{h.ENV12_ARM_INPUT:arm}))
            self.assertEqual(rc,2)
            self.assertIn(json.dumps(refused,separators=(",",":")),out)
            def worker(argv,**kwargs):
                run=Path(argv[-2])
                self.assertEqual(kwargs["env"][h.STORY_PREFIX_WORKER],"12")
                self.assertEqual(kwargs["env"][h.ENV12_ARM_WORKER],arm)
                self.assertNotIn(h.ENV12_ARM_INPUT,kwargs["env"])
                self.assertIn("420s",argv)
                self.assertFalse((run/".seal-enabled").exists())
                (run/"report.json").write_text(json.dumps(receipt))
                return Mock(returncode=2)
            with patch.object(OriginalCache,"restore",return_value=True), \
                 patch.object(OriginalCache,"seal") as seal, patch("opening_evidence.publish") as upload, \
                 patch.object(mon,"stage_monitor"), patch.object(h,"set_diagnostic_nosync"), \
                 patch.object(h.subprocess,"run",worker):
                rc,out=self.entry(mode,**(base|{h.ENV12_ARM_INPUT:arm}))
            self.assertEqual(rc,2)
            self.assertIn(json.dumps(receipt,separators=(",",":")),out)
            seal.assert_not_called()
            upload.assert_not_called()
        self.fetch.assert_not_called()
        yaml=(h.ROOT/".github/workflows/manual-opening-draft.yml").read_text()
        self.assertIn("options: [enabled, no-click, game-muted]",yaml)
        self.assertIn(f"inputs.mode == '{mode}' && inputs.env12_arm || ''",yaml)

    def test_env12_monitor_uses_only_post_calibration_pristine_enabled_copy(self):
        import native_opening_calibration as cal
        import opening_first_route as route
        import hosted_story_env12_monitor as mon

        report, calls = io.BytesIO(), []
        game=self.base/"game"
        (self.base/"original_zip_sha256.zip").touch()
        @contextlib.contextmanager
        def owned(_obs,_run,name,side,*_rest,**options):
            calls.append((name,side,options))
            yield Mock(pid=72), "97"

        def capture(_obs,fixture,run,root,process,xid,enabled):
            calls.append(("capture",process.pid,xid,enabled))
            self.assertEqual(run,self.base)
            self.assertEqual(root,game)
            self.assertTrue(callable(fixture.launch))
            return dict(mon.REFUSAL)

        def restore(run,root,digest,**kwargs):
            self.assertEqual((run,root,digest,kwargs),(self.base,game,"pin",{}))
            calls.append("restore-full")

        def prepare(run):
            self.assertEqual(run,self.base)
            calls.append("prepare-enabled")
            return "fixture profile"
        with patch.dict(os.environ,{"DISPLAY":":99"}), patch.object(h,"owned_role",owned), \
                patch.object(h,"private_child",return_value=0), patch.object(h,"restore_game",restore), \
                patch.object(route,"VirtualOpeningWindow",return_value=Mock(desktop_binding=(31,32))), \
                patch.object(cal,"calibrate"), patch.object(cal,"owned_wait",return_value=contextlib.nullcontext(Mock())), \
                patch.object(mon,"capture",capture), patch.object(mon,"prepare_enabled",prepare), \
                patch.object(h,"role_receipt",return_value=0):
            self.assertEqual(h.capture_roles(Mock(),self.base,"godot",game,{},report,
                             atlas=self.base/"atlas",original_digest="pin",virtual=True,
                             matched_nosync=True,story_prefix=True,story_env12_monitor=True),2)
        self.assertEqual(calls,[("calibration","original",{"virtual":True}),"restore-full","prepare-enabled",
                                ("original","original",{"virtual":True}),("capture",72,"97","fixture profile")])
        self.assertEqual(json.loads(report.getvalue()),mon.REFUSAL)

    def test_env12_controls_use_pristine_profile_and_no_second_measuring_role(self):
        import native_opening_calibration as cal
        import opening_first_route as route
        import hosted_story_env12_monitor as mon

        for arm in ("no-click","game-muted"):
            game=self.base/"game"
            report,calls=io.BytesIO(),[]
            @contextlib.contextmanager
            def owned(_obs,_run,name,side,*_rest,**options):
                invokes=(name,side,options)
                calls.append(invokes)
                yield Mock(pid=72),"97"

            def capture(_obs,_fixture,run,root,process,xid,prepared,*,arm):
                self.assertEqual((run,root,process.pid,xid),(self.base,game,72,"97"))
                calls.append(("capture",arm,prepared))
                return mon.refusal(arm)
            with patch.dict(os.environ,{"DISPLAY":":99"}), patch.object(h,"owned_role",owned), \
                    patch.object(h,"private_child",return_value=0), patch.object(h,"restore_game") as restore, \
                    patch.object(route,"VirtualOpeningWindow",return_value=Mock(desktop_binding=(31,32))), \
                    patch.object(cal,"calibrate"), patch.object(cal,"owned_wait",return_value=contextlib.nullcontext(Mock())), \
                    patch.object(mon,"capture",capture), patch.object(mon,"prepare_arm",return_value="fixture") as prepare, \
                    patch.object(h,"role_receipt",return_value=0):
                self.assertEqual(h.capture_roles(Mock(),self.base,"godot",game,{},report,
                                 atlas=self.base/"atlas",original_digest="pin",virtual=True,
                                 matched_nosync=True,story_prefix=True,story_env12_monitor=True,
                                 story_env12_arm=arm),2)
            restore.assert_called_once_with(self.base,game,"pin")
            prepare.assert_called_once_with(self.base,arm)
            self.assertEqual(calls,[("calibration","original",{"virtual":True}),
                                    ("original","original",{"virtual":True}),("capture",arm,"fixture")])
            self.assertEqual(json.loads(report.getvalue()),mon.refusal(arm))

    def test_first_actor_entry_scope_cache_only_worker11_and_report(self):
        from opening_zip_cache import OriginalCache
        import opening_a01_first_actor as actor

        mode = h.STORY_FIRST_ACTOR_MODE
        base = {h.CACHE_ONLY_NAME:"1",h.NOSYNC_NAME:"1","SR_OPENING_DRIVE_FILE_ID":""}
        self.venv.unlink()
        for name in (h.CACHE_ONLY_NAME,h.NOSYNC_NAME):
            with patch.object(OriginalCache,"restore") as restore:
                self.assertEqual(self.entry(mode,**dict(base,**{name:"0"})),
                                 (2,"ORIGINAL_PAIR=NOT_RUN CURSOR=source_diagnostic_nosync_invalid"))
                restore.assert_not_called()
        with patch.object(OriginalCache,"restore",return_value=False), patch.object(h.subprocess,"run") as launch:
            self.assertEqual(self.entry(mode,**base),(2,"ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified"))
            launch.assert_not_called()
        row = {"status":"OBSERVED","stage":actor.SUCCESS,"effects":actor.EFFECT_STATUS}

        def worker(argv,**kwargs):
            run=Path(argv[-2])
            env=kwargs["env"]
            self.assertEqual(env[h.STORY_PREFIX_WORKER],"11")
            self.assertEqual(env[h.MATCHED_NOSYNC_WORKER],"1")
            for name in (h.TITLE_MIX_WORKER,"SR_OPENING_DRIVE_FILE_ID","SR_OPENING_REFS_DRIVE_FILE_ID"):
                self.assertNotIn(name,env)
            self.assertIn("420s",argv)
            self.assertFalse((run/".seal-enabled").exists())
            (run/"report.json").write_text(json.dumps(row))
            return Mock(returncode=2)

        with patch.object(OriginalCache,"restore",return_value=True), \
             patch.object(OriginalCache,"seal") as seal, patch("opening_evidence.publish") as upload, \
             patch.object(h,"set_diagnostic_nosync"), patch.object(h.subprocess,"run",worker):
            rc,out=self.entry(mode,**base)
        self.assertEqual(rc,2)
        self.assertIn("OPENING_FPS_PROFILE=story_first_actor_nosync",out)
        self.assertIn("OPENING_STORY_FIRST_ACTOR="+json.dumps(row,separators=(",",":")),out)
        self.assertIn("ORIGINAL_PAIR=NOT_RUN CURSOR=story_first_actor",out)
        self.fetch.assert_not_called()
        seal.assert_not_called()
        upload.assert_not_called()

        yaml=(h.ROOT/".github/workflows/manual-opening-draft.yml").read_text()
        guard=next(line for line in yaml.splitlines() if "inputs.mode == 'real'" in line)
        self.assertIn(f"inputs.mode == '{mode}'",guard)
        for label in ("github.repository == 'SMlc666/urgal'","github.ref == 'refs/heads/main'",
                      "github.actor == github.repository_owner","github.triggering_actor == github.repository_owner",
                      ") && inputs.cache_only && inputs.diagnostic_nosync"):
            self.assertIn(label,guard)
        source_gate = yaml.split("- name: Check source presence without fetching",1)[1].split("- name:",1)[0]
        self.assertIn(f"inputs.mode != '{mode}'",source_gate.split("env:",1)[0])
        for line in yaml.split("- name: Observe the reviewed opening",1)[1].splitlines():
            if any(x in line for x in ("SR_OPENING_DRIVE_FILE_ID:","SR_OPENING_EXPECTED_DRIVE_ID_SHA256:",
                                       "SR_OPENING_REFS_DRIVE_FILE_ID:","outputs.cache_sealed == 'true'",
                                       "outputs.sealed == 'true'")):
                self.assertIn(f"inputs.mode != '{mode}'",line)

    def test_first_actor_continuation_has_only_same_original_role(self):
        import native_opening_calibration as cal
        import opening_first_route as route
        import opening_a01_first_actor as actor

        report, launches, captures, restores = io.BytesIO(), [], [], []
        (self.base/"original_zip_sha256.zip").touch()

        @contextlib.contextmanager
        def owned(_obs, _run, name, side, *_rest, **options):
            launches.append((name,side,options))
            yield Mock(pid=72), "97"

        def capture(_obs, _run, _game, process, xid):
            captures.append((process.pid,xid))
            return {"status":"OBSERVED","stage":actor.SUCCESS,"effects":actor.EFFECT_STATUS}

        with patch.dict(os.environ, {"DISPLAY": ":99"}), patch.object(h, "owned_role", owned), \
                patch.object(h, "private_child", return_value=0), \
                patch.object(h, "restore_game", lambda *a,**k:restores.append(k)), \
                patch.object(route, "VirtualOpeningWindow", return_value=Mock(desktop_binding=(31,32))), \
                patch.object(cal, "calibrate"), patch.object(cal, "owned_wait", return_value=contextlib.nullcontext(Mock())), \
                patch.object(actor, "capture", capture), patch.object(h, "role_receipt", return_value=0):
            self.assertEqual(h.capture_roles(Mock(), self.base, "godot", self.base, {}, report,
                             atlas=self.base/"atlas", original_digest="pin", virtual=True,
                             matched_nosync=True, story_prefix=True,story_first_actor=True), 2)
        self.assertEqual([(n,s) for n,s,_ in launches],[("calibration","original"),("original","original")])
        self.assertEqual(captures,[(72,"97")])
        self.assertEqual(restores,[{"nosync":True}])
        self.assertEqual(json.loads(report.getvalue())["effects"],actor.EFFECT_STATUS)

    def test_actor_pair_public_entry_is_cache_only_nosync_and_fixed_budget(self):
        from opening_zip_cache import OriginalCache
        import hosted_story_actor_pair as pair
        mode=h.STORY_ACTOR_PAIR_MODE
        base={h.CACHE_ONLY_NAME:"1",h.NOSYNC_NAME:"1","SR_OPENING_DRIVE_FILE_ID":""}
        self.venv.unlink()
        for bad in ({h.CACHE_ONLY_NAME:"0"},{h.NOSYNC_NAME:"0"},{h.ACTOR_EFFECTS_INPUT:"1"},
                    {h.ENV12_ARM_INPUT:"enabled"},{"SR_OPENING_REFS_DRIVE_FILE_ID":"not-empty"}):
            with patch.object(OriginalCache,"restore") as restore, patch.object(h.subprocess,"run") as worker:
                rc,out=self.entry(mode,**(base|bad))
                self.assertEqual(rc,2)
                self.assertIn("ORIGINAL_PAIR=NOT_RUN",out)
                restore.assert_not_called()
                worker.assert_not_called()
        with patch.object(OriginalCache,"restore",return_value=False), patch.object(h.subprocess,"run") as worker:
            rc,out=self.entry(mode,**base)
            self.assertEqual(rc,2)
            self.assertIn("source_cache_only_unverified",out)
            worker.assert_not_called()
        row=pair.fallback()
        for code in (2,124):
            def launch(argv,**kwargs):
                run=Path(argv[-2])
                env=kwargs["env"]
                self.assertEqual(env[h.STORY_PREFIX_WORKER],"15")
                self.assertEqual(env[h.MATCHED_NOSYNC_WORKER],"1")
                self.assertIn("540s",argv)
                self.assertFalse((run/"game").exists())  # The worker extracts after pin verification.
                self.assertFalse((run/".seal-enabled").exists())
                for key in (h.ACTOR_EFFECTS_WORKER,h.ENV12_ARM_WORKER,h.TITLE_MIX_WORKER,
                            "SR_OPENING_DRIVE_FILE_ID","SR_OPENING_REFS_DRIVE_FILE_ID"):
                    self.assertNotIn(key,env)
                (run/"report.json").write_text(json.dumps(row))
                return Mock(returncode=code)
            with patch.object(OriginalCache,"restore",return_value=True), \
                 patch.object(OriginalCache,"seal") as seal, patch("opening_evidence.publish") as upload, \
                 patch.object(h,"set_diagnostic_nosync"), patch.object(h.subprocess,"run",launch):
                rc,out=self.entry(mode,**base)
            self.assertEqual(rc,2)
            self.assertIn("OPENING_STORY_ACTOR_MOTION_PAIR="+json.dumps(row,separators=(",",":")),out)
            self.assertIn("ORIGINAL_PAIR=NOT_RUN",out)
            self.assertIn("story_actor_motion_pair" if code==2 else "opening_worker_timeout",out)
            self.assertNotIn("OPENING_STORY_FIRST_ACTOR=",out)
            seal.assert_not_called()
            upload.assert_not_called()
        self.fetch.assert_not_called()
        self.unpack.assert_not_called()
        yaml=(h.ROOT/".github/workflows/manual-opening-draft.yml").read_text()
        real=next(line for line in yaml.splitlines() if "inputs.mode == 'real'" in line)
        self.assertIn(f"inputs.mode == '{mode}'",real)
        for text in ("github.actor == github.repository_owner","github.triggering_actor == github.repository_owner",
                     "github.ref == 'refs/heads/main'",") && inputs.cache_only && inputs.diagnostic_nosync"):
            self.assertIn(text,real)
        for item in ("Check source presence without fetching","Save verified encrypted original ZIP",
                     "Upload encrypted opening evidence"):
            self.assertIn(f"inputs.mode != '{mode}'",yaml.split("- name: "+item,1)[1].splitlines()[1])
        for key in ("SR_OPENING_DRIVE_FILE_ID","SR_OPENING_EXPECTED_DRIVE_ID_SHA256","SR_OPENING_REFS_DRIVE_FILE_ID"):
            line=next(line for line in yaml.split("- name: Observe the reviewed opening",1)[1].splitlines()
                      if key+":" in line)
            self.assertIn(f"inputs.mode != '{mode}'",line)

    def test_port_env12_entry_is_fixed_worker14_cache_only_no_artifact(self):
        from opening_zip_cache import OriginalCache
        import hosted_port_env12_monitor as port
        from hosted_story_env12_monitor import INSTALLED, PRIVATE

        mode=h.STORY_PORT_ENV12_MONITOR_MODE
        base={h.CACHE_ONLY_NAME:"1",h.NOSYNC_NAME:"1","SR_OPENING_DRIVE_FILE_ID":""}
        self.venv.unlink()
        for bad in ({h.CACHE_ONLY_NAME:"0"},{h.NOSYNC_NAME:"0"},
                    {"SR_OPENING_DRIVE_FILE_ID":"nonempty"},
                    {h.ENV12_ARM_INPUT:"enabled"},{h.ACTOR_EFFECTS_INPUT:"1"}):
            with patch.object(OriginalCache,"restore") as restore, patch.object(h.subprocess,"run") as worker:
                rc,out=self.entry(mode,**(base|bad))
                self.assertEqual(rc,2)
                self.assertIn("port_env12_monitor_unverified",out)
                restore.assert_not_called()
                worker.assert_not_called()
        with patch.object(OriginalCache,"restore",return_value=False), patch.object(h.subprocess,"run") as worker:
            rc,out=self.entry(mode,**base)
            self.assertEqual(rc,2)
            self.assertIn("source_cache_only_unverified",out)
            worker.assert_not_called()
        source=self.base/INSTALLED
        source.write_bytes(b"generated monitor never executed")
        source.chmod(0o700)
        row={"status":"OBSERVED","stage":"OWNED_MONITOR_SIGNAL","role":"port","clock":"UNMAPPED"}
        for i,value in enumerate((row,dict(row,role="original"),dict(row,clock="MAPPED"),
                                  dict(row,waveform="private"))):
            def worker(argv,**kwargs):
                run=Path(argv[-2])
                env=kwargs["env"]
                self.assertEqual(env[h.STORY_PREFIX_WORKER],"14")
                self.assertEqual(env[h.MATCHED_NOSYNC_WORKER],"1")
                self.assertEqual((run/PRIVATE).read_bytes(),source.read_bytes())
                for key in (h.TITLE_MIX_WORKER,h.ENV12_ARM_WORKER,"SR_OPENING_DRIVE_FILE_ID",
                            "SR_OPENING_REFS_DRIVE_FILE_ID","PULSE_SERVER","SR_OPENING_PORT_ENV12_STATE"):
                    self.assertNotIn(key,env)
                self.assertFalse((run/".seal-enabled").exists())
                self.assertIn("420s",argv)
                (run/"report.json").write_text(json.dumps(value))
                return Mock(returncode=2)
            with patch.object(OriginalCache,"restore",return_value=True), \
                 patch.object(OriginalCache,"seal") as seal, patch("opening_evidence.publish") as upload, \
                 patch.object(h,"set_diagnostic_nosync"), patch.object(h.subprocess,"run",worker):
                rc,out=self.entry(mode,**base)
            self.assertEqual(rc,2)
            expected=row if i==0 else port.REFUSAL
            self.assertIn("OPENING_STORY_PORT_ENV12_MONITOR="+json.dumps(expected,separators=(",",":")),out)
            self.assertIn("ORIGINAL_PAIR=NOT_RUN",out)
            self.assertNotIn("OPENING_STORY_ENV12_MONITOR=",out)
            self.assertNotIn("waveform",out)
            seal.assert_not_called()
            upload.assert_not_called()
        self.fetch.assert_not_called()
        yaml=(h.ROOT/".github/workflows/manual-opening-draft.yml").read_text()
        condition=next(line for line in yaml.splitlines() if "inputs.mode == 'real'" in line)
        self.assertIn(f"inputs.mode == '{mode}'",condition)
        for fragment in ("github.actor == github.repository_owner","github.triggering_actor == github.repository_owner",
                         "github.ref == 'refs/heads/main'",") && inputs.cache_only && inputs.diagnostic_nosync"):
            self.assertIn(fragment,condition)
        for step in ("Check source presence without fetching","Save verified encrypted original ZIP",
                     "Upload encrypted opening evidence"):
            self.assertIn(f"inputs.mode != '{mode}'",yaml.split("- name: "+step,1)[1].splitlines()[1])
        for key in ("OPENING_TITLE_AUDIO","OPENING_STORY_CACHE_ONLY"):
            self.assertIn(f"inputs.mode == '{mode}'",next(line for line in yaml.splitlines() if key+":" in line))

    def test_port_env12_private_calibration_then_only_one_prepared_port_role(self):
        import native_opening_calibration as cal
        import opening_first_route as route
        import hosted_port_env12_monitor as port
        from hosted_story_env12_monitor import PRIVATE

        report,calls=io.BytesIO(),[]
        game=self.base/"game"
        @contextlib.contextmanager
        def owned(_obs,_run,name,role,*_args,**kw):
            calls.append((name,role,kw))
            yield Mock(pid=32),"93"
        def restore(run,folder,pin,**kw):
            self.assertEqual((run,folder,pin,kw),(self.base,game,"pin",{}))
            calls.append("restore-pristine")
        def prepare(run):
            self.assertEqual(run,self.base)
            calls.append("port-profile")
            return "fixture"
        def live(_obs,fixture,run,process,xid,*,nonce,monitor,prepared):
            self.assertEqual((run,process.pid,xid,monitor,prepared),
                             (self.base,32,"93",self.base/PRIVATE,"fixture"))
            self.assertTrue(callable(fixture.launch))
            self.assertEqual(nonce,calls[3][2]["clear_pair_nonce"])
            return port.REFUSAL.copy()
        with patch.dict(os.environ,{"DISPLAY":":99"}), patch.object(h,"owned_role",owned), \
             patch.object(h,"restore_game",restore), patch.object(h,"private_child",return_value=0), \
             patch.object(route,"VirtualOpeningWindow",return_value=Mock()),patch.object(cal,"calibrate"), \
             patch.object(h,"role_receipt",return_value=0), \
             patch.object(port,"prepare_port_enabled",prepare), patch.object(port,"capture_port",live):
            self.assertEqual(h.capture_roles(Mock(),self.base,"godot",game,{},report,
                atlas=self.base/"atlas",original_digest="pin",virtual=True,matched_nosync=True,
                story_prefix=True,story_port_env12=True),2)
        self.assertEqual(calls[:3],[("calibration","original",{"virtual":True}),"restore-pristine","port-profile"])
        self.assertEqual(calls[3][:2],("port","port"))
        kw=calls[3][2]
        self.assertRegex(kw["clear_pair_nonce"],r"^[0-9a-f]{32}$")
        for key in ("port_room_state","port_env12_state","letter_state"):
            self.assertIs(kw[key],True)
        self.assertNotIn(kw["clear_pair_nonce"].encode(),report.getvalue())
        self.assertEqual(json.loads(report.getvalue()),port.REFUSAL)

    def test_ordinary_pair_entry_has_strict_cache_scope_and_separate_receipt(self):
        from opening_zip_cache import OriginalCache
        import hosted_story_room_pair as pair

        mode=h.STORY_ORDINARY_PAIR_MODE
        base={h.CACHE_ONLY_NAME:"1",h.NOSYNC_NAME:"1","SR_OPENING_DRIVE_FILE_ID":""}
        self.venv.unlink()
        for denied in ({h.CACHE_ONLY_NAME:"0"},{h.NOSYNC_NAME:"0"},
                       {"SR_OPENING_DRIVE_FILE_ID":"nonempty"},{"SR_OPENING_REFS_DRIVE_FILE_ID":"nonempty"},
                       {h.ENV12_ARM_INPUT:"game-muted"},{h.ACTOR_EFFECTS_INPUT:"1"}):
            with patch.object(OriginalCache,"restore") as restore, patch.object(h.subprocess,"run") as worker:
                rc,out=self.entry(mode,**(base|denied))
                self.assertEqual(rc,2)
                self.assertNotIn("ORIGINAL_PAIR=PASS",out)
                restore.assert_not_called()
                worker.assert_not_called()
        with patch.object(OriginalCache,"restore",return_value=False), patch.object(h.subprocess,"run") as worker:
            self.assertEqual(self.entry(mode,**base),(2,"ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified"))
            worker.assert_not_called()
        row=pair.paired({"original":pair.ORDINARY_SUCCESS,
                          "port":{"status":"NOT_RUN","stage":"ordinary_wait_lost","expected_pc":956}},
                         through_956=True)
        def worker(argv,**kwargs):
            run=Path(argv[-2])
            env=kwargs["env"]
            self.assertEqual(env[h.STORY_PREFIX_WORKER],"13")
            self.assertEqual(env[h.MATCHED_NOSYNC_WORKER],"1")
            self.assertNotIn(h.ENV12_ARM_WORKER,env)
            self.assertNotIn(h.TITLE_MIX_WORKER,env)
            self.assertIn("420s",argv)
            self.assertFalse((run/".seal-enabled").exists())
            (run/"report.json").write_text(json.dumps(row))
            return Mock(returncode=2)
        with patch.object(OriginalCache,"restore",return_value=True), \
             patch.object(OriginalCache,"seal") as seal, patch("opening_evidence.publish") as upload, \
             patch.object(h,"set_diagnostic_nosync"), patch.object(h.subprocess,"run",worker):
            rc,out=self.entry(mode,**base)
        self.assertEqual(rc,2)
        self.assertIn("OPENING_FPS_PROFILE=story_ordinary_pair_nosync",out)
        self.assertIn("OPENING_STORY_ORDINARY_PAIR="+json.dumps(row,separators=(",",":")),out)
        self.assertIn("ORIGINAL_PAIR=NOT_RUN CURSOR=story_ordinary_pair",out)
        self.assertNotIn("OPENING_STORY_ROOM_PAIR=",out)
        self.fetch.assert_not_called()
        seal.assert_not_called()
        upload.assert_not_called()

        yaml=(h.ROOT/".github/workflows/manual-opening-draft.yml").read_text()
        guard=next(line for line in yaml.splitlines() if "inputs.mode == 'real'" in line)
        self.assertIn(f"inputs.mode == '{mode}'",guard)
        self.assertIn(") && inputs.cache_only && inputs.diagnostic_nosync",guard)
        for step in ("Check source presence without fetching","Save verified encrypted original ZIP",
                     "Upload encrypted opening evidence"):
            self.assertIn(f"inputs.mode != '{mode}'",yaml.split("- name: "+step,1)[1].splitlines()[1])

    def test_ordinary_pair_uses_fresh_separate_roles_and_same_956_cut(self):
        import native_opening_calibration as cal
        import opening_first_route as route
        import hosted_story_room_pair as pair
        import hosted_port_room_route as port

        calls=[]
        (self.base/"original_zip_sha256.zip").touch()
        report=io.BytesIO()
        @contextlib.contextmanager
        def owned(_obs,_run,name,role,*_args,**kw):
            calls.append((name,role,kw))
            yield Mock(pid=100+len(calls)),str(900+len(calls))
        def restored(*_args,**kw):
            self.assertEqual(kw,{"nosync":True})
            calls.append("restored")
        with patch.dict(os.environ,{"DISPLAY":":99"}), patch.object(h,"owned_role",owned), \
             patch.object(h,"restore_game",restored), patch.object(h,"private_child",return_value=0), \
             patch.object(route,"VirtualOpeningWindow",return_value=Mock(desktop_binding=(31,32))), \
             patch.object(cal,"calibrate"), patch.object(cal,"owned_wait",return_value=contextlib.nullcontext(Mock())), \
             patch.object(h,"role_receipt",return_value=0), \
             patch.object(pair,"capture_original",return_value=pair.ORDINARY_SUCCESS) as original, \
             patch.object(port,"capture_port",return_value=pair.ORDINARY_SUCCESS) as port_role:
            self.assertEqual(h.capture_roles(Mock(),self.base,"godot",self.base,{},report,
                atlas=self.base/"atlas",original_digest="pin",virtual=True,matched_nosync=True,
                story_prefix=True,story_room_pair=True,story_ordinary_pair=True),2)
        self.assertEqual(calls[:4],[("calibration","original",{"virtual":True}),"restored",
                                   ("original","original",{"virtual":True}),"restored"])
        self.assertEqual(calls[4][:2],("port","port"))
        self.assertEqual(original.call_args.kwargs,{"through_956":True})
        self.assertEqual(port_role.call_args.kwargs,{"through_956":True,"nonce":calls[4][2]["clear_pair_nonce"]})
        self.assertEqual(json.loads(report.getvalue())["stage"],pair.ORDINARY_STAGE)
        self.assertNotIn(calls[4][2]["clear_pair_nonce"].encode(),report.getvalue())

    def test_room_pair_entry_scope_cache_only_and_worker10(self):
        from opening_zip_cache import OriginalCache
        import hosted_story_room_pair as pair

        mode = h.STORY_ROOM_PAIR_MODE
        base = {h.CACHE_ONLY_NAME:"1",h.NOSYNC_NAME:"1","SR_OPENING_DRIVE_FILE_ID":""}
        self.venv.unlink()
        for name in (h.CACHE_ONLY_NAME,h.NOSYNC_NAME):
            with patch.object(OriginalCache,"restore") as restore:
                self.assertEqual(self.entry(mode,**dict(base,**{name:"0"})),
                                 (2,"ORIGINAL_PAIR=NOT_RUN CURSOR=source_diagnostic_nosync_invalid"))
                restore.assert_not_called()
        with patch.object(OriginalCache,"restore",return_value=False), patch.object(h.subprocess,"run") as launch:
            self.assertEqual(self.entry(mode,**base),(2,"ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified"))
            launch.assert_not_called()
        side = pair.SIDE_SUCCESS
        scopes = [
            (2,pair.paired({"original":side,"port":side}),True),
            (2,pair.paired({"original":side,"port":{"status":"NOT_RUN","stage":"room_pair_opening_prefix"}}),True),
            (0,{"status":"OBSERVED_VISUAL_PASS","scope":"sampled_opening_visual_checkpoints",
                "checkpoints":h.EXPECTED_CHECKPOINTS,"vm_wait":"NOT_RUN","audio":"NOT_RUN"},False),
        ]
        for code,row,paired in scopes:
            def worker(argv,**kwargs):
                run=Path(argv[-2])
                env=kwargs["env"]
                self.assertEqual(env[h.STORY_PREFIX_WORKER],"10")
                self.assertEqual(env[h.MATCHED_NOSYNC_WORKER],"1")
                for name in (h.TITLE_MIX_WORKER,"SR_OPENING_DRIVE_FILE_ID","SR_OPENING_REFS_DRIVE_FILE_ID"):
                    self.assertNotIn(name,env)
                self.assertIn("420s",argv)
                self.assertFalse((run/".seal-enabled").exists())
                (run/"report.json").write_text(json.dumps(row))
                return Mock(returncode=code)
            with patch.object(OriginalCache,"restore",return_value=True), \
                 patch.object(OriginalCache,"seal") as seal, patch("opening_evidence.publish") as upload, \
                 patch.object(h,"set_diagnostic_nosync"), patch.object(h.subprocess,"run",worker):
                rc,out=self.entry(mode,**base)
            self.assertEqual(rc,2)
            self.assertIn("OPENING_FPS_PROFILE=story_room_pair_nosync",out)
            if paired:
                self.assertIn("OPENING_STORY_ROOM_PAIR="+json.dumps(row,separators=(",",":")),out)
                self.assertIn("ORIGINAL_PAIR=NOT_RUN CURSOR=story_room_pair",out)
            else:
                self.assertNotIn("OPENING_STORY_ROOM_PAIR",out)
                self.assertNotIn("ORIGINAL_PAIR=PASS",out)
            self.fetch.assert_not_called()
            seal.assert_not_called()
            upload.assert_not_called()

        yaml=(h.ROOT/".github/workflows/manual-opening-draft.yml").read_text()
        guard=next(line for line in yaml.splitlines() if "inputs.mode == 'real'" in line)
        self.assertIn("inputs.mode == 'story-room-pair-virtual' || inputs.mode == 'album-exit-virtual') && inputs.cache_only && inputs.diagnostic_nosync)",guard)
        for label in ("github.repository == 'SMlc666/urgal'","github.ref == 'refs/heads/main'",
                      "github.actor == github.repository_owner","github.triggering_actor == github.repository_owner"):
            self.assertIn(label,guard)
        source_gate = yaml.split("- name: Check source presence without fetching",1)[1].split("- name:",1)[0]
        self.assertIn("inputs.mode != 'story-room-pair-virtual'",source_gate.split("env:",1)[0])
        for line in yaml.split("- name: Observe the reviewed opening",1)[1].splitlines():
            if any(x in line for x in ("SR_OPENING_DRIVE_FILE_ID:","SR_OPENING_EXPECTED_DRIVE_ID_SHA256:",
                                       "SR_OPENING_REFS_DRIVE_FILE_ID:","outputs.cache_sealed == 'true'",
                                       "outputs.sealed == 'true'")):
                self.assertIn("inputs.mode != 'story-room-pair-virtual'",line)

    def test_room_pair_uses_restored_independent_roles_even_if_one_refuses(self):
        import native_opening_calibration as cal
        import opening_first_route as route
        import hosted_story_room_pair as pair
        import hosted_port_room_route as port

        for fail in ("none","prefix","restore"):
            with self.subTest(fail=fail):
                (self.base/"original_zip_sha256.zip").touch()
                report=io.BytesIO()
                launches, events = [], []
                @contextlib.contextmanager
                def owned(_obs,_run,name,role,*_args,**kw):
                    launches.append((name,role,kw))
                    events.append(("start",name))
                    try:
                        yield Mock(pid=70+len(launches)),str(90+len(launches))
                    finally:
                        events.append(("close",name))

                def child(_obs,argv,env,_budget,stdout):
                    _,role=argv[3:]
                    self.assertEqual(env["SR_OPENING_VIRTUAL_PAIR"],"1")
                    if fail == "prefix" and role == "original":
                        return 2
                    stdout.write(json.dumps({"status":"RECORDED_PRIVATE_VISUAL","side":role}).encode())
                    return 0

                def restore(*_args,**kwargs):
                    self.assertEqual(kwargs,{"nosync":True})
                    events.append(("restore",))
                    if fail == "restore" and events.count(("restore",)) == 2:
                        raise OSError("private restore info")

                observer=Mock()
                with patch.dict(os.environ,{"DISPLAY":":99"}), patch.object(h,"owned_role",owned), \
                     patch.object(h,"restore_game",restore), patch.object(h,"private_child",child), \
                     patch.object(route,"VirtualOpeningWindow",return_value=Mock(desktop_binding=(31,32))), \
                     patch.object(cal,"calibrate"), patch.object(cal,"owned_wait",return_value=contextlib.nullcontext(Mock())), \
                     patch.object(pair,"capture_original",return_value=pair.SIDE_SUCCESS) as original, \
                     patch.object(port,"capture_port",return_value=pair.SIDE_SUCCESS) as port_role:
                    self.assertEqual(h.capture_roles(observer,self.base,"godot",self.base,{},report,
                        atlas=self.base/"atlas",original_digest="pin",virtual=True,matched_nosync=True,
                        story_prefix=True,story_room_pair=True),2)
                row=json.loads(report.getvalue())
                self.assertEqual(row["status"],"OBSERVED" if fail=="none" else "NOT_RUN")
                self.assertEqual(launches[:2],[("calibration","original",{"virtual":True}),
                                              ("original","original",{"virtual":True})])
                self.assertEqual(events[:6],[("start","calibration"),("close","calibration"),
                                             ("restore",),("start","original"),("close","original"),("restore",)])
                self.assertEqual(original.call_count,int(fail!="prefix"))
                if fail=="restore":
                    port_role.assert_not_called()
                    self.assertEqual(row["port"]["stage"],"room_pair_restore_before_port")
                else:
                    nonce=launches[2][2]["clear_pair_nonce"]
                    self.assertRegex(nonce,r"^[0-9a-f]{32}$")
                    self.assertIs(launches[2][2]["letter_state"],True)
                    self.assertIs(launches[2][2]["port_room_state"],True)
                    self.assertEqual(port_role.call_args.args[2],"port")
                    self.assertEqual(port_role.call_args.args[-2].pid,73)
                    self.assertEqual(port_role.call_args.kwargs,{"nonce":nonce})  # no through_956
                    self.assertNotIn(nonce,report.getvalue().decode())
                    if fail == "prefix":
                        self.assertEqual(row["original"]["stage"],"room_pair_opening_prefix")

    def test_env12_selection_entry_uses_only_cache_and_worker9(self):
        from opening_zip_cache import OriginalCache
        mode=h.STORY_ENV12_MODE
        base={h.CACHE_ONLY_NAME:"1",h.NOSYNC_NAME:"1","SR_OPENING_DRIVE_FILE_ID":""}
        self.venv.unlink()
        for key in (h.CACHE_ONLY_NAME,h.NOSYNC_NAME):
            with patch.object(OriginalCache,"restore") as restore:
                self.assertEqual(self.entry(mode,**dict(base,**{key:"0"})),
                                 (2,"ORIGINAL_PAIR=NOT_RUN CURSOR=source_diagnostic_nosync_invalid"))
                restore.assert_not_called()
        with patch.object(OriginalCache,"restore",return_value=False):
            self.assertEqual(self.entry(mode,**base),(2,"ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified"))

        rows=(
            '{"status":"OBSERVED","stage":"a01_env12_selected_through_994"}',
            '{"status":"NOT_RUN","stage":"env_wrong_selection"}',
        )
        for row in rows:
            def worker(argv,**kwargs):
                run=Path(argv[-2])
                env=kwargs["env"]
                self.assertEqual(env[h.STORY_PREFIX_WORKER],"9")
                self.assertNotIn(h.TITLE_MIX_WORKER,env)
                self.assertIn("420s",argv)
                self.assertFalse((run/".seal-enabled").exists())
                (run/"report.json").write_text(row)
                return Mock(returncode=2)

            with patch.object(OriginalCache,"restore",return_value=True), \
                 patch.object(OriginalCache,"seal") as seal, patch("opening_evidence.publish") as upload, \
                 patch.object(h,"set_diagnostic_nosync"), patch.object(h.subprocess,"run",worker):
                rc,out=self.entry(mode,**base)
            self.assertEqual(rc,2)
            self.assertIn("OPENING_FPS_PROFILE=story_env12_selection_nosync",out)
            self.assertIn("OPENING_STORY_ENV12_SELECTION="+row,out)
            self.assertIn("ORIGINAL_PAIR=NOT_RUN CURSOR=story_env12_selection",out)
            self.fetch.assert_not_called()
            seal.assert_not_called()
            upload.assert_not_called()
        yaml=(h.ROOT/".github/workflows/manual-opening-draft.yml").read_text()
        guard=next(line for line in yaml.splitlines() if "inputs.mode == 'real'" in line)
        for token in ("|| inputs.mode == 'story-env12-selection-virtual'","inputs.cache_only",
                      "inputs.diagnostic_nosync","refs/heads/main","github.repository_owner"):
            self.assertIn(token,guard)

    def test_env12_worker_only_uses_the_original_owned_session(self):
        import native_opening_calibration as cal
        import opening_first_route as route
        import opening_a01_env12 as env12

        report, roles = io.BytesIO(), []
        proc=Mock(pid=72)
        @contextlib.contextmanager
        def owned(_obs, _run, name, side, *_rest, **options):
            roles.append((name,side,options))
            yield proc, "97"

        def child(_obs, argv, env, _budget, stdout):
            self.assertEqual(tuple(argv[3:]), ("capture","original"))
            self.assertEqual(env["SR_OPENING_OWNER_PID"],"72")
            stdout.write(b'{"status":"RECORDED_PRIVATE_VISUAL","side":"original"}')
            return 0

        wanted={"status":"OBSERVED","stage":env12.SUCCESS}
        observer=Mock()
        with patch.dict(os.environ, {"DISPLAY": ":99"}), patch.object(h,"owned_role",owned), \
             patch.object(h,"private_child",child), patch.object(h,"restore_game") as restore, \
             patch.object(route,"VirtualOpeningWindow",return_value=Mock(desktop_binding=(31,32))), \
             patch.object(cal,"calibrate"), patch.object(cal,"owned_wait",return_value=contextlib.nullcontext(Mock())), \
             patch.object(env12,"capture",return_value=wanted) as continuation:
            self.assertEqual(h.capture_roles(observer,self.base,"godot",self.base,{},report,
                atlas=self.base/"atlas",original_digest="pin",virtual=True,matched_nosync=True,
                story_prefix=True,story_env12=True),2)
        self.assertEqual(roles,[("calibration","original",{"virtual":True}),("original","original",{"virtual":True})])
        restore.assert_called_once_with(self.base,self.base,"pin",nosync=True)
        continuation.assert_called_once_with(observer,self.base,self.base,proc,"97")
        self.assertEqual(json.loads(report.getvalue()),wanted)

    def test_ordinary_room_entry_uses_only_cache_and_worker8(self):
        from opening_zip_cache import OriginalCache
        mode=h.STORY_ORDINARY_MODE
        base={h.CACHE_ONLY_NAME:"1",h.NOSYNC_NAME:"1","SR_OPENING_DRIVE_FILE_ID":""}
        self.venv.unlink()
        for key in (h.CACHE_ONLY_NAME,h.NOSYNC_NAME):
            with patch.object(OriginalCache,"restore") as restore:
                self.assertEqual(self.entry(mode,**dict(base,**{key:"0"})),
                                 (2,"ORIGINAL_PAIR=NOT_RUN CURSOR=source_diagnostic_nosync_invalid"))
                restore.assert_not_called()
        with patch.object(OriginalCache,"restore",return_value=False):
            self.assertEqual(self.entry(mode,**base),(2,"ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified"))

        def worker(argv,**kwargs):
            run=Path(argv[-2])
            self.assertEqual(kwargs["env"][h.STORY_PREFIX_WORKER],"8")
            self.assertIn("420s",argv)
            self.assertFalse((run/".seal-enabled").exists())
            (run/"report.json").write_text('{"status":"OBSERVED","stage":"a01_ordinary_through_956"}')
            return Mock(returncode=2)

        with patch.object(OriginalCache,"restore",return_value=True), \
             patch.object(OriginalCache,"seal") as seal, patch("opening_evidence.publish") as upload, \
             patch.object(h,"set_diagnostic_nosync"), patch.object(h.subprocess,"run",worker):
            rc,out=self.entry(mode,**base)
        self.assertEqual(rc,2)
        self.assertIn("OPENING_FPS_PROFILE=story_ordinary_room_nosync",out)
        self.assertIn("OPENING_STORY_ORDINARY_ROOM=",out)
        self.assertIn("ORIGINAL_PAIR=NOT_RUN CURSOR=story_ordinary_room",out)
        self.fetch.assert_not_called()
        seal.assert_not_called()
        upload.assert_not_called()
        yaml=(h.ROOT/".github/workflows/manual-opening-draft.yml").read_text()
        guard=next(line for line in yaml.splitlines() if "inputs.mode == 'real'" in line)
        for token in ("|| inputs.mode == 'story-ordinary-room-virtual'","inputs.cache_only",
                      "inputs.diagnostic_nosync","refs/heads/main","github.repository_owner"):
            self.assertIn(token,guard)

    def test_room_entry_preserves_cache_only_original_and_fixed_report(self):
        from opening_zip_cache import OriginalCache
        mode=h.STORY_ROOM_MODE
        base={h.CACHE_ONLY_NAME:"1",h.NOSYNC_NAME:"1","SR_OPENING_DRIVE_FILE_ID":""}
        self.venv.unlink()
        for key in (h.CACHE_ONLY_NAME,h.NOSYNC_NAME):
            with patch.object(OriginalCache,"restore") as restore:
                self.assertEqual(self.entry(mode,**dict(base,**{key:"0"})),
                                 (2,"ORIGINAL_PAIR=NOT_RUN CURSOR=source_diagnostic_nosync_invalid"))
                restore.assert_not_called()
        with patch.object(OriginalCache,"restore",return_value=False):
            self.assertEqual(self.entry(mode,**base),(2,"ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified"))

        def worker(argv,**kwargs):
            run=Path(argv[-2])
            self.assertEqual(kwargs["env"][h.STORY_PREFIX_WORKER],"7")
            self.assertIn("420s",argv)
            self.assertFalse((run/".seal-enabled").exists())
            (run/"report.json").write_text('{"status":"OBSERVED","stage":"a01_room_wait_790"}')
            return Mock(returncode=2)

        with patch.object(OriginalCache,"restore",return_value=True), \
             patch.object(OriginalCache,"seal") as seal, patch("opening_evidence.publish") as upload, \
             patch.object(h,"set_diagnostic_nosync"), patch.object(h.subprocess,"run",worker):
            rc,out=self.entry(mode,**base)
        self.assertEqual(rc,2)
        self.assertIn("OPENING_FPS_PROFILE=story_room_handoff_nosync",out)
        self.assertIn("OPENING_STORY_ROOM_HANDOFF=",out)
        self.assertIn("ORIGINAL_PAIR=NOT_RUN CURSOR=story_room_handoff",out)
        self.fetch.assert_not_called()
        seal.assert_not_called()
        upload.assert_not_called()
        yaml=(h.ROOT/".github/workflows/manual-opening-draft.yml").read_text()
        guard=next(line for line in yaml.splitlines() if "inputs.mode == 'real'" in line)
        for token in ("|| inputs.mode == 'story-room-handoff-virtual'","inputs.cache_only",
                      "inputs.diagnostic_nosync","refs/heads/main","github.repository_owner"):
            self.assertIn(token,guard)

    def test_last_letter_entry_preserves_cache_only_original_and_reports_not_run(self):
        from opening_zip_cache import OriginalCache
        mode=h.STORY_LAST_LETTER_MODE
        base={h.CACHE_ONLY_NAME:"1",h.NOSYNC_NAME:"1","SR_OPENING_DRIVE_FILE_ID":""}
        self.venv.unlink()
        for key in (h.CACHE_ONLY_NAME,h.NOSYNC_NAME):
            with patch.object(OriginalCache,"restore") as restore:
                self.assertEqual(self.entry(mode,**dict(base,**{key:"0"})),
                                 (2,"ORIGINAL_PAIR=NOT_RUN CURSOR=source_diagnostic_nosync_invalid"))
                restore.assert_not_called()
        with patch.object(OriginalCache,"restore",return_value=False):
            self.assertEqual(self.entry(mode,**base),(2,"ORIGINAL_PAIR=NOT_RUN CURSOR=source_cache_only_unverified"))

        def worker(argv,**kwargs):
            run=Path(argv[-2])
            self.assertEqual(kwargs["env"][h.STORY_PREFIX_WORKER],"5")
            self.assertIn("420s",argv)
            self.assertFalse((run/".seal-enabled").exists())
            (run/"report.json").write_text('{"status":"NOT_RUN","stage":"last_letter_timer_unobserved","expected_pc":718}')
            return Mock(returncode=2)

        with patch.object(OriginalCache,"restore",return_value=True), \
             patch.object(OriginalCache,"seal") as seal, patch("opening_evidence.publish") as upload, \
             patch.object(h,"set_diagnostic_nosync"), patch.object(h.subprocess,"run",worker):
            rc,out=self.entry(mode,**base)
        self.assertEqual(rc,2)
        self.assertIn("OPENING_FPS_PROFILE=story_last_letter_nosync",out)
        self.assertIn("OPENING_STORY_LAST_LETTER=",out)
        self.assertIn("ORIGINAL_PAIR=NOT_RUN CURSOR=story_last_letter",out)
        self.fetch.assert_not_called()
        seal.assert_not_called()
        upload.assert_not_called()
        yaml=(h.ROOT/".github/workflows/manual-opening-draft.yml").read_text()
        guard=next(line for line in yaml.splitlines() if "inputs.mode == 'real'" in line)
        for token in ("|| inputs.mode == 'story-last-letter-virtual'","inputs.cache_only",
                      "inputs.diagnostic_nosync","refs/heads/main","github.repository_owner"):
            self.assertIn(token,guard)
        for step in ("Check source presence without fetching","Save verified encrypted original ZIP",
                     "Upload encrypted opening evidence"):
            self.assertIn("inputs.mode != 'story-last-letter-virtual'",yaml.split("- name: "+step,1)[1].splitlines()[1])

    def test_story_prefix_only_calibrates_and_captures_original_after_owned_start(self):
        import native_opening_calibration as cal
        import opening_first_route as route
        import opening_story_prefix as story

        report, launches, commands = io.BytesIO(), [], []

        @contextlib.contextmanager
        def owned(_obs, _run, name, side, *_rest, **options):
            launches.append(("open", name, side, options))
            yield Mock(pid=72), "97"
            launches.append(("close", name))

        def child(_obs, argv, env, _budget, stdout):
            command = tuple(argv[3:])
            commands.append(command)
            self.assertEqual(command, ("capture", "original"))
            self.assertEqual(env["SR_OPENING_VIRTUAL_PAIR"], "1")
            stdout.write(b'{"status":"RECORDED_PRIVATE_VISUAL","side":"original"}')
            return 0

        with patch.dict(os.environ, {"DISPLAY": ":99"}), patch.object(h, "owned_role", owned), \
                patch.object(h, "private_child", child), patch.object(h, "restore_game") as restore, \
                patch.object(route, "VirtualOpeningWindow", return_value=Mock(desktop_binding=(31, 32))), \
                patch.object(cal, "calibrate"), patch.object(cal, "owned_wait", return_value=contextlib.nullcontext(Mock())), \
                patch.object(story, "receipt", return_value=story.OBSERVED) as record:
            self.assertEqual(h.capture_roles(Mock(), self.base, "godot", self.base, {}, report,
                             atlas=self.base/"atlas", original_digest="pin", virtual=True,
                             matched_nosync=True, story_prefix=True), 2)
        self.assertEqual(launches, [
            ("open", "calibration", "original", {"virtual": True}), ("close", "calibration"),
            ("open", "original", "original", {"virtual": True}), ("close", "original"),
        ])
        self.assertEqual(commands, [("capture", "original")])
        restore.assert_called_once_with(self.base, self.base, "pin", nosync=True)
        record.assert_called_once()
        self.assertEqual(json.loads(report.getvalue()), story.OBSERVED)

    def test_story_workflow_owner_and_secret_constraints(self):
        source = (h.ROOT/".github/workflows/manual-opening-draft.yml").read_text()
        guard = next(line for line in source.splitlines() if "inputs.mode == 'real'" in line)
        for token in ("github.repository == 'SMlc666/urgal'", "github.ref == 'refs/heads/main'",
                      "github.actor == github.repository_owner", "github.triggering_actor == github.repository_owner",
                      "|| inputs.mode == 'story-prefix-virtual'", "&& inputs.cache_only && inputs.diagnostic_nosync"):
            self.assertIn(token, guard)
        for step in ("Check source presence without fetching", "Save verified encrypted original ZIP",
                     "Upload encrypted opening evidence"):
            self.assertIn("inputs.mode != 'story-prefix-virtual'", source.split("- name: "+step,1)[1].splitlines()[1])
        step = source.split("- name: Observe the reviewed opening",1)[1].split("- name: Save verified encrypted",1)[0]
        for credential in ("SR_OPENING_DRIVE_FILE_ID", "SR_OPENING_EXPECTED_DRIVE_ID_SHA256",
                           "SR_OPENING_REFS_DRIVE_FILE_ID"):
            self.assertIn(credential+": ${{ inputs.mode != 'story-prefix-virtual'", step)

    def test_matched_worker_consumes_internal_marker_before_runtime_children(self):
        env = {h.MATCHED_NOSYNC_WORKER: "1", "SR_OPENING_REAL_VIRTUAL": "1"}
        fake_obs = Mock()
        def child(_obs, _argv, child_env, _seconds):
            self.assertNotIn(h.MATCHED_NOSYNC_WORKER, os.environ)
            self.assertNotIn(h.MATCHED_NOSYNC_WORKER, child_env)
            return 0

        with patch.dict(os.environ, env, clear=True), patch.dict(sys.modules, {"observe": fake_obs}), \
                patch.object(h, "check_game"), patch.object(h, "private_child", side_effect=child) as launch, \
                patch.object(h, "capture_roles", return_value=2) as capture, \
                patch.object(sys, "path", list(sys.path)):
            self.assertEqual(h.inner(self.base, "godot"), 2)
            self.assertEqual(launch.call_count, 2)
            self.assertTrue(capture.call_args.kwargs["virtual"])
            self.assertTrue(capture.call_args.kwargs["matched_nosync"])

        for invalid in ({h.MATCHED_NOSYNC_WORKER: "bogus"},
                        {h.MATCHED_NOSYNC_WORKER: "1"},
                        dict(env, SR_OPENING_NATIVE_PRESENT_TRACE="core")):
            with self.subTest(invalid=invalid), patch.dict(os.environ, invalid, clear=True), \
                    patch.object(h, "private_child") as launch:
                with self.assertRaisesRegex(ValueError, "invalid matched profile worker"):
                    h.inner(self.base, "godot")
                launch.assert_not_called()

    def test_virtual_matched_profile_is_reapplied_after_each_isolated_role(self):
        self.unpack.side_effect = REAL_UNPACK
        import native_opening_calibration as cal
        import opening_first_route as route

        authored = b"[SR]\r\nFPSMode=Full\r\nCaption=\x83\x65\r\n"
        nosync = authored.replace(b"=Full", b"=NoSync")
        pe = b"generated fixture binary"
        archive = self.base / "original_zip_sha256.zip"
        game = self.base / "game"
        for matched, bad_handoff in ((False, None), (True, None), (True, 1), (True, 2)):
            with self.subTest(matched=matched, bad_handoff=bad_handoff):
                if game.exists():
                    h.shutil.rmtree(game)
                with zipfile.ZipFile(archive, "w") as bundle:
                    bundle.writestr("fixture/SR.exe", pe)
                    bundle.writestr("fixture/SR.ini", authored)
                pin = hashlib.sha256(archive.read_bytes()).hexdigest()
                h.unpack(archive, game, pin)
                output = self.base / "profile-report"
                roles, edits, completed = [], [], []

                @contextlib.contextmanager
                def owned(_obs, run, name, side, _godot, root, common, **options):
                    self.assertEqual(completed, roles)
                    self.assertEqual(root, game)
                    self.assertNotIn(h.MATCHED_NOSYNC_WORKER, common)
                    self.assertEqual(options, {"virtual": True} if side == "original" else {})
                    self.assertEqual((game / "SR.ini").read_bytes(), nosync if matched else authored)
                    self.assertFalse((game / "prior-role-write").exists())
                    role_home = run / ("generated-home-" + name)
                    role_home.mkdir()
                    roles.append(name)
                    yield Mock(pid=len(roles) + 71), "97"
                    (game / "SR.ini").write_bytes(b"previous instance changed preferences")
                    (game / "prior-role-write").touch()
                    completed.append(name)

                def child(_obs, argv, env, _budget, stdout):
                    self.assertNotIn(h.MATCHED_NOSYNC_WORKER, env)
                    if argv[3] == "capture":
                        row = {"status": "RECORDED_PRIVATE_VISUAL", "side": argv[4]}
                    else:
                        self.assertEqual(completed, ["calibration", "original", "port"])
                        row = {"status": "OBSERVED_VISUAL_PASS", "scope": "sampled_opening_visual_checkpoints",
                               "checkpoints": h.EXPECTED_CHECKPOINTS, "vm_wait": "NOT_RUN", "audio": "NOT_RUN"}
                    stdout.write(json.dumps(row).encode("ascii"))
                    return 0

                edit = h.set_diagnostic_nosync

                def rewritten(root):
                    self.assertEqual((game / "SR.ini").read_bytes(), authored)
                    self.assertFalse((game / "prior-role-write").exists())
                    edits.append(tuple(completed))
                    if bad_handoff is not None and len(edits) == bad_handoff + 1:
                        (game / "SR.ini").write_bytes(b"[SR]\r\nFPSMode=unexpected\r\n")
                    edit(root)

                with patch.dict(os.environ, {"DISPLAY": ":99"}, clear=True), \
                        patch.object(h, "ORIGINAL_WINDOW_INI", hashlib.sha256(authored).hexdigest()), \
                        patch.object(h, "ORIGINAL_PE", hashlib.sha256(pe).hexdigest()), \
                        patch.object(h, "owned_role", owned), patch.object(h, "private_child", child), \
                        patch.object(h, "set_diagnostic_nosync", side_effect=rewritten), \
                        patch.object(route, "VirtualOpeningWindow", return_value=Mock(desktop_binding=(31, 32))), \
                        patch.object(cal, "calibrate"), \
                        patch.object(cal, "owned_wait", return_value=contextlib.nullcontext(Mock())), \
                        output.open("w+b") as report:
                    if matched:
                        h.set_diagnostic_nosync(game)
                    rc = h.capture_roles(Mock(), self.base, "godot", game, {}, report, atlas=self.base/"atlas",
                                         original_digest=pin, virtual=True, matched_nosync=matched)
                if bad_handoff is None:
                    self.assertEqual(rc, 0)
                    self.assertEqual(roles, ["calibration", "original", "port"])
                    self.assertEqual(edits, [(), ("calibration",), ("calibration", "original")] if matched else [])
                    self.assertFalse(archive.exists())
                else:
                    self.assertEqual(rc, 2)
                    self.assertEqual(roles, ["calibration", "original"][:bad_handoff])
                    details = {}
                    self.assertEqual(h.published_status(2, output, matched_nosync=True, opening_details=details),
                                     ("NOT_RUN", "source_diagnostic_nosync_ini_unverified"))
                    self.assertEqual(details, {"phase": ("RESTORE_AFTER_CALIBRATION" if bad_handoff == 1
                                                         else "RESTORE_AFTER_ORIGINAL")})
                    self.assertEqual(h.published_status(2, output), ("NOT_RUN", "unverified"))
                for name in roles:
                    (self.base / ("generated-home-" + name)).rmdir()

    def test_virtual_calibration_hover_failure_cannot_be_a_measured_hover_failure(self):
        import native_opening_calibration as cal
        import opening_first_route as route

        @contextlib.contextmanager
        def owned(*args, **kwargs):
            yield Mock(pid=71), "97"

        out = self.base/"report"
        with out.open("w+b") as report, patch.dict(os.environ, {"DISPLAY": ":99"}), \
                patch.object(h, "owned_role", owned), patch.object(h, "private_child") as child, \
                patch.object(route, "VirtualOpeningWindow"), patch.object(cal, "calibrate",
                       side_effect=cal.CalibrationError("native_start_hover_unverified")):
            self.assertEqual(h.capture_roles(Mock(), self.base, "godot", self.base, {}, report,
                                             atlas=self.base/"atlas", original_digest="pin", virtual=True), 2)
        child.assert_not_called()
        self.assertEqual(h.published_status(2, out),
                         ("NOT_RUN", "native_calibration_start_hover_unverified"))
        out.write_text(json.dumps({"status": "ENVIRONMENT_BLOCKED",
                                   "first": "original.start_hover_unverified"}))
        self.assertEqual(h.published_status(2, out), ("NOT_RUN", "original.start_hover_unverified"))

    def test_virtual_mode_does_not_accept_a_port_desktop(self):
        obs = Mock()
        with self.assertRaisesRegex(ValueError, "^wrong virtual original role$"):
            with h.owned_role(obs, self.base, "port", "port", "godot", self.base, {}, virtual=True):
                self.fail("port must stay direct")
        obs.isolated_display.assert_not_called()

    def test_virtual_comparison_requires_native_calibration_before_source_fetch(self):
        with patch.object(sys, "argv", ["hosted_opening.py", "real-virtual-desktop"]), \
                patch.dict(os.environ, {"SR_OPENING_DRIVE_FILE_ID": "not-used-by-test"}, clear=True), \
                patch.object(Path, "is_file", return_value=True), patch.object(h, "pins", return_value={
                    "original_zip_sha256": "a"*64, "references_zip_sha256": "b"*64,
                }), patch.object(h, "fetch") as fetch, contextlib.redirect_stdout(io.StringIO()) as reply:
            self.assertEqual(h.main(), 2)
        fetch.assert_not_called()
        self.assertIn("ORIGINAL_PAIR=NOT_RUN", reply.getvalue())

    def test_report_only_compares_after_both_captures(self):
        scope = "sampled_opening_visual_checkpoints"
        ordered = [("startup", "original"), ("capture", "original"), ("startup", "port"),
                   ("capture", "port"), ("compare",)]
        for name in ("rain.art", "letter.calendar", "pause.timing"):
            self.assertEqual(self.roles("pair", {"scope": scope, "status": "OBSERVED_VISUAL_DIFFERENCE",
                                                 "first": name, "ignored": "fixture text"}, 1),
                             (1, ("DIFF", name), ordered))
        self.assertEqual(self.roles("pair", {"scope": scope, "status": "OBSERVED_VISUAL_PASS",
                                              "checkpoints": h.EXPECTED_CHECKPOINTS,
                                              "vm_wait": "NOT_RUN", "audio": "NOT_RUN"}),
                         (0, ("PASS", "first_visual_pause"), ordered))
        self.assertEqual(self.roles("pair", {"scope": scope, "status": "OBSERVED_VISUAL_DIFFERENCE",
                                              "first": "letter.calendar"}, 124),
                         (2, ("NOT_RUN", "opening_child_exit"), ordered))


if __name__ == "__main__":
    unittest.main()
