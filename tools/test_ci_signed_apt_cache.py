"""Generated, asset-free controls for the opaque signed-package byte cache."""
import hashlib
import json
import os
from pathlib import Path
import tempfile
import subprocess
import sys
import unittest

from ci_signed_apt_cache import parse_plan, plan_fingerprint, transfer


def row(name, payload, url="http://archive.ubuntu.com/ubuntu/pool/pkg.deb"):
    return f"'{url}' {name} {len(payload)} SHA256:{hashlib.sha256(payload).hexdigest()}\n".encode()


class SignedPackageCache(unittest.TestCase):
    def setUp(self):
        self.a = b"generated package bytes A"
        self.b = b"generated package bytes B"
        self.rows = parse_plan(b"Reading package lists...\n" + row("a_1_amd64.deb", self.a)
                               + row("b_2_all.deb", self.b))
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.archives = self.root / "archives"
        self.cache = self.root / "cache"
        self.archives.mkdir()
        self.cache.mkdir()

    def blob(self, index):
        return self.cache / (self.rows[index].digest + ".deb")

    def test_actual_mirrorlist_uri_shape_preserves_exact_signed_fields(self):
        direct = row("a_1_amd64.deb", self.a)
        mirror = row("a_1_amd64.deb", self.a,
                     "mirror+file:/etc/apt/apt-mirrors.txt/pool/main/a/pkg.deb")
        self.assertEqual(parse_plan(mirror), parse_plan(direct))
        for bad in (
            mirror.replace(b"mirror+file:/", b"mirror+https://"),
            mirror.replace(b"mirror+file:/", b"mirror+http://"),
            mirror.replace(b"mirror+file:/", b"mirror+file:relative"),
            mirror.replace(b"a_1_amd64.deb", b"../a_1_amd64.deb"),
            mirror.replace(b"SHA256:", b"SHA1:"),
            mirror.replace(b"SHA256:", b"MD5Sum:"),
        ):
            with self.subTest(bad=bad[:60]), self.assertRaises(ValueError):
                parse_plan(bad)

    def test_rejection_diagnostics_are_typed_and_do_not_echo_record_data(self):
        script = Path(__file__).with_name("ci_signed_apt_cache.py")
        plan = self.root / "plan"
        valid = row("a_1_amd64.deb", self.a)
        private_record_text = "do-not-echo-path"
        wrong_scheme = row("b_2_all.deb", self.b,
                           f"other://example.invalid/{private_record_text}.deb")
        wrong_hash = row("b_2_all.deb", self.b).replace(b"SHA256:", b"MD5Sum:")
        for bad, diagnostic in (
            (valid + wrong_scheme, b"reason=uri line=2 accepted=1 scheme=other hash=SHA256"),
            (valid + wrong_hash, b"reason=sha256 line=2 accepted=1 scheme=http hash=MD5Sum"),
            (valid + row("b_2_all.deb", self.b).replace(b"b_2_all.deb", b"../b_2_all.deb"),
             b"reason=filename line=2 accepted=1 scheme=http hash=SHA256"),
        ):
            plan.write_bytes(bad)
            result = subprocess.run([sys.executable, "-I", str(script), "restore", str(plan),
                                     str(self.archives), str(self.cache)],
                                    capture_output=True, check=False, timeout=5)
            self.assertEqual(result.returncode, 2)
            self.assertIn(diagnostic, result.stderr)
            self.assertNotIn(private_record_text.encode(), result.stderr)
            self.assertNotIn(b"b_2_all.deb", result.stderr)
            self.assertNotIn(hashlib.sha256(self.b).hexdigest().encode(), result.stderr)
            self.assertEqual(list(self.archives.iterdir()), [])
        plan.write_bytes(valid)
        # An absent cache does not make the fresh signed plan unavailable.
        missing = self.root / "missing"
        result = subprocess.run([sys.executable, "-I", str(script), "restore", str(plan),
                                 str(self.archives), str(missing)],
                                capture_output=True, check=False, timeout=5)
        self.assertEqual(result.returncode, 0)
        self.assertIn(b"package plan qualified: 1 packages", result.stdout)
        self.assertIn(b"input directory absent", result.stdout)
        self.assertIn(b"verified 0/1 packages", result.stdout)

    def test_fingerprint_normalizes_transport_and_order_not_signed_identity(self):
        reverse = parse_plan(row("b_2_all.deb", self.b, "https://example.invalid/pool/b.deb")
                             + row("a_1_amd64.deb", self.a, "file:/other/pool/a.deb"))
        key = plan_fingerprint(self.rows)
        self.assertRegex(key, r"^[0-9a-f]{64}$")
        self.assertEqual(key, plan_fingerprint(reverse))
        for changed in (row("a_2_amd64.deb", self.a) + row("b_2_all.deb", self.b),
                        row("a_1_amd64.deb", self.a + b"!") + row("b_2_all.deb", self.b),
                        row("a_1_amd64.deb", b"x" + self.a[1:]) + row("b_2_all.deb", self.b)):
            self.assertNotEqual(key, plan_fingerprint(parse_plan(changed)))

    def test_fingerprint_cli_refuses_unqualified_plan_without_emitting_key(self):
        script = Path(__file__).with_name("ci_signed_apt_cache.py")
        plan = self.root / "plan"
        data = row("a_1_amd64.deb", self.a)
        plan.write_bytes(data)
        result = subprocess.run([sys.executable, "-I", str(script), "fingerprint", str(plan)],
                                capture_output=True, check=False, timeout=5)
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout.strip().decode(), plan_fingerprint(parse_plan(data)))
        plan.write_bytes(data.replace(b"SHA256:", b"MD5Sum:"))
        result = subprocess.run([sys.executable, "-I", str(script), "fingerprint", str(plan)],
                                capture_output=True, check=False, timeout=5)
        self.assertEqual(result.returncode, 2)
        self.assertEqual(result.stdout, b"")

    def test_exact_bytes_roundtrip(self):
        self.blob(0).write_bytes(self.a)
        self.blob(1).write_bytes(self.b)
        self.assertEqual(transfer(self.rows, self.archives, self.cache, restore=True),
                         (2, len(self.a) + len(self.b)))
        self.assertEqual((self.archives / self.rows[0].name).read_bytes(), self.a)
        self.assertEqual((self.archives / self.rows[1].name).read_bytes(), self.b)
        saved = self.root / "save"
        saved.mkdir()
        self.assertEqual(transfer(self.rows, self.archives, saved, restore=False),
                         (2, len(self.a) + len(self.b)))
        self.assertEqual((saved / self.blob(0).name).read_bytes(), self.a)
        self.assertEqual((saved / self.blob(1).name).read_bytes(), self.b)

    def test_same_size_changed_stale_and_missing_are_cache_misses(self):
        self.blob(0).write_bytes(self.b)  # Same byte count, different digest.
        (self.cache / "stale_1_amd64.deb").write_bytes(self.a)
        (self.cache / "unrelated.deb").write_bytes(self.b)
        self.assertEqual(transfer(self.rows, self.archives, self.cache, restore=True), (0, 0))
        self.assertEqual(list(self.archives.iterdir()), [])
        self.blob(1).write_bytes(self.b[:-1])  # Truncated.
        self.assertEqual(transfer(self.rows, self.archives, self.cache, restore=True), (0, 0))
        self.assertEqual(list(self.archives.iterdir()), [])

    def test_refuse_symlink_soft_directory_and_hardlink_inputs(self):
        external = self.root / "external.deb"
        external.write_bytes(self.a)
        self.blob(0).symlink_to(external)
        self.blob(1).mkdir()
        self.assertEqual(transfer(self.rows, self.archives, self.cache, restore=True), (0, 0))
        self.blob(0).unlink()
        self.blob(0).hardlink_to(external)
        self.assertEqual(transfer(self.rows, self.archives, self.cache, restore=True), (0, 0))
        self.assertEqual(list(self.archives.iterdir()), [])
        linked_cache = self.root / "linked_cache"
        linked_cache.symlink_to(self.cache, target_is_directory=True)
        self.assertEqual(transfer(self.rows, self.archives, linked_cache, restore=True), (0, 0))

    def test_parse_only_explicit_unique_bounded_sha256_rows(self):
        a = row("a_1_amd64.deb", self.a)
        for bad in (
            b"", b"Reading package lists...\n", b"not a signed plan\n",
            a.replace(b"SHA256:", b"MD5Sum:"), a.replace(b"SHA256:", b"SHA1:"),
            a.replace(b"SHA256:", b""), a.replace(b"\n", b" extra\n"),
            a.replace(b"a_1_amd64.deb", b"../a_1_amd64.deb"),
            a.replace(b"a_1_amd64.deb", b"/a_1_amd64.deb"),
            a.replace(b"25 SHA", b"1234567890 SHA"),  # over budget
            a.replace(b"http://", b"ftp://"),
            a + a, a + row("a_1_amd64.deb", self.b),
            a + row("different_1_all.deb", self.a),
            a + b"http://bad/team.deb token SHA256:bogus\n",
        ):
            with self.subTest(bad=bad[:100]), self.assertRaises(ValueError):
                parse_plan(bad)

    def test_missing_corrupt_or_linked_fresh_plan_uses_no_cache(self):
        self.blob(0).write_bytes(self.a)
        plan = self.root / "plan"
        valid = self.root / "actual"
        valid.write_bytes(row("a_1_amd64.deb", self.a))
        script = Path(__file__).with_name("ci_signed_apt_cache.py")
        def use_plan():
            result = subprocess.run([sys.executable, "-I", str(script), "restore", str(plan),
                                     str(self.archives), str(self.cache)],
                                    capture_output=True, check=False, timeout=5)
            self.assertEqual(result.returncode, 2)
            self.assertIn(b"cache unavailable", result.stderr)
            self.assertEqual(list(self.archives.iterdir()), [])
        use_plan()  # absent fresh plan
        plan.write_bytes(b"unrecognized or stale data")
        use_plan()
        plan.unlink()
        plan.symlink_to(valid)
        use_plan()

    def test_export_rechecks_current_plan_and_ignores_other_files(self):
        (self.archives / self.rows[0].name).write_bytes(self.b)
        (self.archives / self.rows[1].name).write_bytes(self.b)
        (self.archives / "extra_1_all.deb").write_bytes(self.a)
        self.assertEqual(transfer(self.rows, self.archives, self.cache, restore=False), (1, len(self.b)))
        self.assertEqual([x.name for x in self.cache.iterdir()], [self.blob(1).name])

class RuntimeMesaProfile(unittest.TestCase):
    # Execute the real helper against a private generated filesystem and
    # fake sudo/APT commands, never host package state or a remote mirror.
    PROFILE = "runtime-mesa"
    DOWNLOAD_MARKER = "RUNTIME_MESA_APT_PHASE=download START budget_s=360"
    PACKAGES = "build-essential binutils cmake curl git patch python3 unzip xvfb xauth libgl1-mesa-dri libglx-mesa0 mesa-utils".split()

    def test_runtime_mesa_cold_partial_warm_and_unqualified_plan(self):
        helper = Path(__file__).with_name("ci_wine32_apt.sh")
        base = helper.parent.parent
        modes = ("cold", "partial", "warm", "invalid")
        if self.PROFILE in ("wine-input", "copyarea"):
            modes += ("wrong-pin", "not-seed")
        if self.PROFILE == "copyarea":
            modes += ("metadata-fail",)
        if self.PROFILE == "siglus-oracle":
            modes += ("changed", "not-seed")
        for mode in modes:
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                sources = root / "ubuntu.sources"
                sources.write_text("generated-only")
                scripts = root / "bin"
                scripts.mkdir()
                cache = root / "cache"
                cache.mkdir()
                seed = root / "seed"
                output = root / "outputs"
                output.touch()
                log = root / "commands.jsonl"
                payloads = (b"generated mesa first", b"generated mesa second")
                for idx, payload in enumerate(payloads):
                    blob = cache / (hashlib.sha256(payload).hexdigest() + ".deb")
                    if mode in ("warm", "changed") or (mode == "partial" and idx == 0):
                        blob.write_bytes(payload)
                    elif mode == "partial":
                        blob.write_bytes(b"x" * len(payload))
                sudo = scripts / "sudo"
                sudo.write_text(r"""#!/usr/bin/env bash
if [[ "$1" == install ]]; then
    shift
    args=()
    while (($#)); do
        case $1 in -o|-g) shift 2 ;; *) args+=("$1"); shift ;; esac
    done
    exec install "${args[@]}"
fi
exec "$@"
""")
                # Fake only execution boundaries; packet verification executes
                # the real SHA256 helper against the generated apt plan/files.
                apt = scripts / "apt-get"
                apt.write_text(r"""#!/usr/bin/env python3
import hashlib, json, os, pathlib, sys
a = sys.argv[1:]
with open(os.environ["MOCK_APT_LOG"], "a") as f:
    f.write(json.dumps(a) + "\n")
archive = next((pathlib.Path(x.split("=",1)[1]) for x in a if x.startswith("Dir::Cache::Archives=")), None)
payloads = (b"generated mesa first", b"generated mesa second")
if os.environ["MOCK_MODE"] == "changed":
    payloads = (payloads[0], b"generated mesa update")
if "update" in a and os.environ["MOCK_MODE"] == "metadata-fail":
    sys.exit(124)
elif "--print-uris" in a:
    for i,p in enumerate(payloads):
        sha = hashlib.sha256(p).hexdigest()
        kind = "SHA1" if os.environ["MOCK_MODE"] == "invalid" else "SHA256"
        print(f"'http://archive.example/pkg{i}.deb' pkg{i}_1_amd64.deb {len(p)} {kind}:{sha}")
elif "--download-only" in a:
    for i,p in enumerate(payloads):
        path = archive / f"pkg{i}_1_amd64.deb"
        if path.exists():
            assert path.read_bytes() == p
        else:
            path.write_bytes(p)
elif "--no-download" in a:
    for i,p in enumerate(payloads):
        assert (archive / f"pkg{i}_1_amd64.deb").read_bytes() == p
""")
                for exe in (sudo, apt):
                    exe.chmod(0o755)
                dpkg = scripts / "dpkg"
                if self.PROFILE in ("wine-input", "copyarea"):
                    dpkg.write_text(r"""#!/usr/bin/env python3
import json, os, pathlib, sys
name = pathlib.Path(sys.argv[0]).name
a = sys.argv[1:]
with open(os.environ["MOCK_DPKG_LOG"], "a") as f:
    f.write(json.dumps([name, *a]) + "\n")
if name == "dpkg":
    assert a == ["--add-architecture", "i386"]
elif a == ["-W", "-f=${Architecture}:${db:Status-Abbrev}", "wine32:i386"]:
    print("i386:ii ")
elif a[:2] == ["-W", "-f=${db:Status-Abbrev}:${Version}"] and a[2:] in (["wine"], ["wine32:i386"], ["libwine:i386"]):
    if a[2] == "libwine:i386" and os.environ["MOCK_MODE"] == "wrong-pin":
        print("ii :9.0~repack-4build4")
    else:
        print("ii :9.0~repack-4build3")
else:
    raise AssertionError(a)
""")
                else:
                    dpkg.write_text("#!/bin/sh\necho forbidden-architecture >&2\nexit 9\n")
                dpkg.chmod(0o755)
                for name in ("dpkg-query",):
                    (scripts / name).symlink_to(dpkg)
                body = helper.read_text()
                body = body.replace("/var/cache/apt/", str(root) + "/")
                body = body.replace("/etc/apt/sources.list.d/ubuntu.sources", str(sources))
                body = body.replace('== 0 ]]', f'== {os.getuid()} ]]')
                script = root / "helper.sh"
                script.write_text(body)
                env = {**os.environ, "PATH": str(scripts) + os.pathsep + os.environ["PATH"],
                       "GITHUB_OUTPUT": str(output), "MOCK_MODE": mode,
                       "MOCK_APT_LOG": str(log), "MOCK_DPKG_LOG": str(root / "dpkg.jsonl")}
                def run(phase, status=0):
                    result = subprocess.run(["bash", str(script), phase, self.PROFILE],
                                             cwd=base, env=env, capture_output=True, text=True, timeout=10)
                    self.assertEqual(result.returncode, status, result.stderr)
                    return result
                planned = run("plan", 124 if mode == "metadata-fail" else 0)
                if self.PROFILE == "copyarea":
                    self.assertIn("WINE_APT_SOURCE=CANONICAL_NOBLE_DIRECT", planned.stderr)
                    self.assertIn("WINE_APT_PHASE=metadata START budget_s=90", planned.stderr)
                if mode == "metadata-fail":
                    self.assertEqual(output.read_text(), "")
                    commands = [json.loads(line) for line in log.read_text().splitlines()]
                    self.assertEqual(len(commands), 1)
                    self.assertIn("update", commands[0])
                    self.assertIn("-q", commands[0])
                    self.assertNotIn("-qq", commands[0])
                    self.assertIn("APT::Update::Error-Mode=any", commands[0])
                    self.assertIn(f"Dir::Etc::sourcelist={base / 'tools/ci_wine_input.sources'}", commands[0])
                    self.assertFalse(seed.exists())
                    continue
                values = dict(x.split("=", 1) for x in output.read_text().splitlines())
                qualified = mode != "invalid"
                self.assertEqual(values["qualified"], str(qualified).lower())
                env.update(WINE_APT_WORK=values["work"], WINE_APT_QUALIFIED=values["qualified"],
                           WINE_APT_CACHE_DIR=str(cache), WINE_APT_SEED_DIR=str(seed),
                           WINE_APT_SEED=str(mode != "not-seed").lower())
                completed = run("install", 1 if mode == "wrong-pin" else 0)
                self.assertIn(self.DOWNLOAD_MARKER, completed.stderr)
                if qualified and mode not in ("wrong-pin", "not-seed"):
                    count = {"cold":0,"partial":1,"warm":2,"changed":1}[mode]
                    self.assertIn(f"verified {count}/2 packages", completed.stdout)
                    self.assertIn("cache_ready=true", output.read_text())
                    self.assertEqual(len(list(seed.iterdir())), 2)
                    if mode == "changed":
                        expected = {hashlib.sha256(payloads[0]).hexdigest() + ".deb",
                                    hashlib.sha256(b"generated mesa update").hexdigest() + ".deb"}
                        self.assertEqual({entry.name for entry in seed.iterdir()}, expected)
                else:
                    self.assertFalse(seed.exists())
                    self.assertNotIn("cache_ready=true", output.read_text())
                self.assertFalse(Path(values["work"]).exists())
                commands = [json.loads(line) for line in log.read_text().splitlines()]
                self.assertEqual(len(commands), 4)
                for command in commands:
                    selected_sources = (base / "tools/ci_wine_input.sources"
                                        if self.PROFILE in ("wine-input", "copyarea") else sources)
                    self.assertIn(f"Dir::Etc::sourcelist={selected_sources}", command)
                    self.assertIn("Dir::Etc::sourceparts=-", command)
                    self.assertIn("Acquire::AllowWeakRepositories=false", command)
                    self.assertIn("Acquire::AllowInsecureRepositories=false", command)
                    self.assertIn("APT::Get::AllowUnauthenticated=false", command)
                    retries, wait = ("2", "45") if self.PROFILE == "siglus-oracle" else ("1", "20")
                    for option in (f"Acquire::Retries={retries}", f"Acquire::http::Timeout={wait}",
                                   f"Acquire::https::Timeout={wait}"):
                        if self.PROFILE in ("siglus-oracle", "copyarea"):
                            self.assertIn(option, command)
                    if "install" in command:
                        self.assertEqual(command[-len(self.PACKAGES):], self.PACKAGES)
                        self.assertIn("--no-install-recommends", command)
                if self.PROFILE == "copyarea":
                    self.assertIn("APT::Update::Error-Mode=any", commands[0])
                    self.assertIn("-q", commands[0])
                    self.assertNotIn("-qq", commands[0])
                self.assertIn("Acquire::ForceHash=SHA256", commands[1])
                self.assertIn("--download-only", commands[2])
                self.assertIn("--no-download", commands[3])
                if self.PROFILE in ("wine-input", "copyarea"):
                    checks = [json.loads(line) for line in (root / "dpkg.jsonl").read_text().splitlines()]
                    self.assertEqual(checks, [["dpkg", "--add-architecture", "i386"],
                        ["dpkg-query", "-W", "-f=${Architecture}:${db:Status-Abbrev}", "wine32:i386"],
                        *[["dpkg-query", "-W", "-f=${db:Status-Abbrev}:${Version}", name]
                          for name in ("wine", "wine32:i386", "libwine:i386")]])



class CopyAreaProvisioning(RuntimeMesaProfile):
    PROFILE = "copyarea"
    DOWNLOAD_MARKER = "WINE_APT_PHASE=download START budget_s=180"
    PACKAGES = ("wine=9.0~repack-4build3 wine32:i386=9.0~repack-4build3 "
                "libwine:i386=9.0~repack-4build3 gcc-mingw-w64-i686-win32 xvfb xauth x11-utils xdotool "
                "libgl1-mesa-dri libglx-mesa0 python3-pil python3-numpy libxtst6 libxres1 libx11-dev libxext-dev").split()

    def test_copyarea_preserves_exact_profile_and_witness(self):
        root = Path(__file__).resolve().parents[1]
        helper = (root / "tools/ci_wine32_apt.sh").read_text()
        setup = helper.split("\nbounded() {", 1)[0]
        command = setup + '\nprintf "%s\\n" "${packages[@]}" -- "$metadata_budget/$plan_budget/$restore_budget/$download_seconds/$install_budget" "$work_prefix" "$source_list"'
        self.assertEqual(subprocess.check_output(["bash", "-c", command, "profile", "plan", "copyarea"], cwd=root, text=True).splitlines(),
                         [*self.PACKAGES, "--", "90/30/30/180/180", "urgal-wine32-copyarea", str(root / "tools/ci_wine_input.sources")])
        workflow = (root / ".github/workflows/platform-probes.yml").read_text()
        lane = workflow.split("  copyarea:\n", 1)[1].split("  synthetic-input:\n", 1)[0]
        self.assertIn("plan copyarea", lane)
        self.assertIn("install copyarea", lane)
        self.assertIn("urgal-apt-noble-x64-wine32-copyarea-debs-v1-${{ steps.wine_plan.outputs.fingerprint }}", lane)
        self.assertIn("if: success() && github.repository", lane)
        witness = lane.split("Verify the actual generated Wine transfer route and independently read both windows", 1)[1].split("Prepare verified Wine bytes", 1)[0]
        self.assertIn('check_wine_gdi.py --copyarea "$work"', witness)
        self.assertNotIn("continue-on-error", witness)


class RGB565Provisioning(RuntimeMesaProfile):
    PROFILE = "rgb565"
    DOWNLOAD_MARKER = "RGB565_APT_PHASE=download START budget_s=40"
    PACKAGES = "build-essential libx11-dev xvfb xauth x11-utils".split()

    def test_profile_preserves_original_native_packages_and_existing_budgets(self):
        root = Path(__file__).resolve().parents[1]
        helper = (root / "tools/ci_wine32_apt.sh").read_text()
        setup = helper.split("\nbounded() {", 1)[0]
        command = setup + '\nprintf "%s\\n" "${packages[@]}" -- "$metadata_budget/$plan_budget/$restore_budget/$download_seconds/$install_budget" "$work_prefix"'
        def profile(name):
            return subprocess.check_output(["bash", "-c", command, "profile", "plan", name], text=True).splitlines()
        self.assertEqual(profile("rgb565"), ["build-essential", "libx11-dev", "xvfb",
                         "xauth", "x11-utils", "--", "60/20/20/40/40", "urgal-rgb565-apt"])
        for name in ("synthetic", "copyarea"):
            self.assertEqual(profile(name)[-2], "90/30/30/180/180")
        self.assertIn('if [[ "$profile" == synthetic || "$profile" == copyarea || "$profile" == wine-input ]]; then\n      bounded architecture', helper)
        self.assertIn('if [[ "$profile" == synthetic || "$profile" == copyarea || "$profile" == wine-input ]]; then\n      test "$(dpkg-query', helper)

    def test_rgb565_metadata_retry_requires_full_authenticated_update(self):
        self.metadata_retry("rgb565", "RGB565_APT", 60, "urgal-rgb565-apt")

    def metadata_retry(self, profile, prefix, budget, work_prefix):
        helper = Path(__file__).with_name("ci_wine32_apt.sh")
        base = helper.parent.parent
        for mode, status, attempts in (
            ("first", 0, 1), ("progress_first", 0, 1), ("error_retry", 0, 2),
            ("both_fail", 100, 2), ("first_outer_timeout", 124, 1),
            ("retry_outer_timeout", 124, 2), ("refused", 7, 1), ("refused_timeout", 124, 1),
        ):
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as tmp:
                root = Path(tmp)
                sources = root / "ubuntu.sources"
                sources.write_text("generated-only")
                scripts = root / "bin"
                scripts.mkdir()
                output = root / "outputs"
                output.touch()
                log = root / "commands.jsonl"
                sudo = scripts / "sudo"
                sudo.write_text(r"""#!/usr/bin/env bash
if [[ "$1" == install ]]; then
    shift
    args=()
    while (($#)); do
        case $1 in -o|-g) shift 2 ;; *) args+=("$1"); shift ;; esac
    done
    exec install "${args[@]}"
fi
exec "$@"
""")
                apt = scripts / "apt-get"
                apt.write_text(r"""#!/usr/bin/env python3
import hashlib, json, os, pathlib, sys, time
a = sys.argv[1:]
log = pathlib.Path(os.environ["MOCK_APT_LOG"])
prior = [json.loads(x) for x in log.read_text().splitlines()] if log.exists() else []
with log.open("a") as f:
    f.write(json.dumps(a) + "\n")
mode = os.environ["MOCK_MODE"]
if "update" in a:
    first = not any("update" in x for x in prior)
    if mode == "progress_first":
        # Longer than the old scaled 0.25s inner cutoff but still within the
        # existing outer deadline. Progress must not force a second update.
        time.sleep(0.5)
    if mode == "first_outer_timeout" or (mode == "retry_outer_timeout" and not first):
        time.sleep(5)
    if mode == "both_fail" or (mode in ("error_retry", "retry_outer_timeout") and first):
        sys.exit(100)
    if mode == "refused":
        sys.exit(7)
    if mode == "refused_timeout":
        sys.exit(124)
    # Only a completed fresh update can admit subsequent plan; a partial
    # or stale index intentionally cannot create this receipt.
    pathlib.Path(os.environ["MOCK_AUTHENTICATED"]).touch()
elif "--print-uris" in a:
    assert pathlib.Path(os.environ["MOCK_AUTHENTICATED"]).exists()
    payload = b"generated signed package"
    print(f"'http://archive.example/pkg.deb' pkg_1_amd64.deb {len(payload)} SHA256:{hashlib.sha256(payload).hexdigest()}")
else:
    sys.exit(9)
""")
                dpkg = scripts / "dpkg"
                dpkg.write_text("#!/bin/sh\ntest \"$*\" = '--add-architecture i386'\n" if profile == "wine-input"
                                else "#!/bin/sh\nexit 9\n")
                for exe in (sudo, apt, dpkg):
                    exe.chmod(0o755)
                body = helper.read_text()
                body = body.replace("/var/cache/apt/", str(root) + "/")
                body = body.replace("/etc/apt/sources.list.d/ubuntu.sources", str(sources))
                body = body.replace('== 0 ]]', f'== {os.getuid()} ]]')
                # Accelerate only the real outer GNU timeout boundary.
                self.assertIn(f"metadata_budget={budget}", body)
                self.assertNotIn("--foreground --kill-after=2s 25s", body)
                body = body.replace(f"metadata_budget={budget}", "metadata_budget=1")
                body = body.replace("--kill-after=5s", "--kill-after=0.1s")
                script = root / "helper.sh"
                script.write_text(body)
                env = {**os.environ, "PATH": str(scripts) + os.pathsep + os.environ["PATH"],
                       "GITHUB_OUTPUT": str(output), "MOCK_MODE": mode,
                       "MOCK_APT_LOG": str(log), "MOCK_AUTHENTICATED": str(root / "authenticated")}
                completed = subprocess.run(["bash", str(script), "plan", profile],
                                           cwd=base, env=env, capture_output=True, text=True, timeout=5)
                self.assertEqual(completed.returncode, status, completed.stderr)
                commands = [json.loads(line) for line in log.read_text().splitlines()]
                self.assertEqual(sum("update" in c for c in commands), attempts)
                for command in commands[:attempts]:
                    self.assertIn("APT::Update::Error-Mode=any", command)
                    self.assertIn("Acquire::AllowInsecureRepositories=false", command)
                    self.assertIn("Acquire::AllowWeakRepositories=false", command)
                    self.assertIn("APT::Get::AllowUnauthenticated=false", command)
                    selected_sources = (base / "tools/ci_wine_input.sources"
                                        if profile == "wine-input" else sources)
                    self.assertIn(f"Dir::Etc::sourcelist={selected_sources}", command)
                    self.assertIn("Dir::Etc::sourceparts=-", command)
                    self.assertIn("-q", command)
                    self.assertNotIn("-qq", command)
                if attempts == 2:
                    self.assertIn(f"{prefix}_METADATA=FIRST_FAIL", completed.stderr)
                    self.assertIn(f"{prefix}_METADATA=RETRY_FRESH", completed.stderr)
                if status == 0:
                    self.assertEqual(len(commands), attempts + 1)
                    self.assertIn("--print-uris", commands[-1])
                    self.assertIn("Acquire::ForceHash=SHA256", commands[-1])
                    self.assertIn("qualified=true", output.read_text())
                    if attempts == 1:
                        self.assertIn(f"{prefix}_METADATA=FIRST_PASS", completed.stderr)
                else:
                    self.assertEqual(len(commands), attempts)
                    self.assertEqual(output.read_text(), "")
                    self.assertFalse((root / "authenticated").exists())
                    self.assertFalse(list(root.glob(f"{work_prefix}.*")))
                    self.assertIn(f"{prefix}_PHASE=metadata FAIL", completed.stderr)

    def test_rgb565_transport_is_optional_and_fixture_is_required(self):
        root = Path(__file__).resolve().parents[1]
        workflow = (root / ".github/workflows/platform-probes.yml").read_text()
        lane = workflow.split("  rgb565-source:\n", 1)[1].split("  synthetic-pointer:\n", 1)[0]
        self.assertIn("needs.route.outputs.rgb565 == 'true'", lane)
        self.assertIn("plan rgb565", lane)
        self.assertIn("install rgb565", lane)
        self.assertEqual(lane.count("path: ${{ runner.temp }}/urgal-rgb565-apt-restore-v1"), 2)
        self.assertNotIn("urgal-apt-noble-x64-wine32", lane)
        self.assertIn("continue-on-error: true # Only package-byte transport is optional.", lane)
        witness = lane.split("Verify layout and complete versus unjoined generated source submissions", 1)[1].split("Prepare verified RGB565 bytes", 1)[0]
        self.assertNotIn("continue-on-error", witness)
        self.assertIn('"$1/witness" --generated-xvfb', witness)
        self.assertIn('if: success() && github.repository', lane)

class WineInputProvisioning(RuntimeMesaProfile):
    PROFILE = "wine-input"
    DOWNLOAD_MARKER = "WINE_INPUT_APT_PHASE=download START budget_s=230"
    PACKAGES = ("wine=9.0~repack-4build3 wine32:i386=9.0~repack-4build3 "
                "libwine:i386=9.0~repack-4build3 gcc-mingw-w64-i686-win32 xvfb xauth "
                "x11-utils xdotool libgl1-mesa-dri libglx-mesa0 python3-pil python3-numpy libxtst6").split()

    def test_wine_input_metadata_only_retries_real_apt_error(self):
        RGB565Provisioning.metadata_retry(self, "wine-input", "WINE_INPUT_APT", 70,
                                          "urgal-wine32-input")

    def test_wine_input_uses_exact_canonical_signed_noble_pockets(self):
        root = Path(__file__).resolve().parents[1]
        sources = (root / "tools/ci_wine_input.sources").read_text()
        stanzas = [dict(line.split(": ", 1) for line in section.splitlines()
                        if line and not line.startswith("#"))
                   for section in sources.strip().split("\n\n")]
        self.assertEqual(stanzas, [
            {"Types": "deb", "URIs": "http://archive.ubuntu.com/ubuntu/",
             "Suites": "noble noble-updates noble-backports",
             "Components": "main restricted universe multiverse",
             "Signed-By": "/usr/share/keyrings/ubuntu-archive-keyring.gpg"},
            {"Types": "deb", "URIs": "http://security.ubuntu.com/ubuntu/",
             "Suites": "noble-security",
             "Components": "main restricted universe multiverse",
             "Signed-By": "/usr/share/keyrings/ubuntu-archive-keyring.gpg"},
        ])
        helper = (root / "tools/ci_wine32_apt.sh").read_text()
        self.assertIn("WINE_INPUT_APT_SOURCE=CANONICAL_NOBLE_DIRECT", helper)
        # No other profile's source policy is changed and no moving override
        # is read from the job environment.
        setup = helper.split("\nbounded() {", 1)[0]
        command = setup + '\nprintf "%s\\n" "$source_list"'
        for name in ("synthetic", "runtime-mesa", "rgb565", "siglus-oracle"):
            self.assertEqual(subprocess.check_output(["bash", "-c", command, "profile", "plan", name],
                                                    text=True).strip(),
                             "/etc/apt/sources.list.d/ubuntu.sources")

    def test_wine_input_preserves_exact_pins_packages_and_cache_ownership(self):
        root = Path(__file__).resolve().parents[1]
        helper = (root / "tools/ci_wine32_apt.sh").read_text()
        setup = helper.split("\nbounded() {", 1)[0]
        command = setup + '\nprintf "%s\\n" "${packages[@]}" -- "$metadata_budget/$plan_budget/$restore_budget/$download_seconds/$install_budget" "$work_prefix"'
        self.assertEqual(subprocess.check_output(["bash", "-c", command, "profile", "plan", "wine-input"],
                                                 text=True).splitlines(),
                         [*self.PACKAGES, "--", "70/30/30/230/180", "urgal-wine32-input"])
        workflow = (root / ".github/workflows/platform-probes.yml").read_text()
        lane = workflow.split("  synthetic-input:\n", 1)[1].split("  rgb565-source:\n", 1)[0]
        self.assertIn("needs.route.outputs.wine_input == 'true'", lane)
        self.assertIn("plan wine-input", lane)
        self.assertIn("id: install_wine", lane)
        self.assertIn("install wine-input", lane)
        self.assertEqual(lane.count("path: ${{ runner.temp }}/urgal-wine-input-apt-restore-v1"), 2)
        self.assertNotIn("urgal-apt-noble-x64-wine32", lane)
        witness = lane.split("Independently check Win32 receipt and the Wine trace", 1)[1].split(
            "Prepare verified Wine input bytes", 1)[0]
        self.assertNotIn("continue-on-error", witness)
        self.assertEqual(witness.count("steps.install_wine.outcome == 'success'"), 2)
        for required in ("check_wine_input.py", "check_escape_x11.py", "check_wine_gdi.py"):
            self.assertIn(required, witness)
        self.assertIn("if: success() && github.repository == 'SMlc666/urgal' && github.event_name == 'push' && github.ref == 'refs/heads/main'", lane)
        self.assertIn("steps.install_wine.outputs.cache_ready == 'true'", lane)
        self.assertIn("if: steps.wine_publish.outcome == 'success'", lane)


class SiglusOracleProvisioning(RuntimeMesaProfile):
    PROFILE = "siglus-oracle"
    DOWNLOAD_MARKER = "SIGLUS_ORACLE_APT_PHASE=download START budget_s=720"
    PACKAGES = ("build-essential cmake pkg-config libasound2-dev xvfb xauth libx11-6 libx11-xcb1 "
                "libxcb-dri3-0 libxcb-present0 libxkbcommon-x11-0 libxkbcommon0 libvulkan1 "
                "mesa-vulkan-drivers vulkan-tools libegl1 libgles2 libgl1-mesa-dri libglx-mesa0 "
                "unzip curl fonts-dejavu-core ffmpeg").split()

    def test_exact_original_oracle_profile_with_bounded_real_observed_margin(self):
        root = Path(__file__).resolve().parents[1]
        helper = (root / "tools/ci_wine32_apt.sh").read_text()
        setup = helper.split("\nbounded() {", 1)[0]
        command = setup + '\nprintf "%s\\n" "${packages[@]}" -- "$metadata_budget/$plan_budget/$restore_budget/$download_seconds/$install_budget" "$work_prefix" "$source_list" "$apt_retries/$apt_transport_timeout"'
        self.assertEqual(subprocess.check_output(["bash", "-c", command, "profile", "plan", self.PROFILE],
                                                 text=True).splitlines(),
                         [*self.PACKAGES, "--", "180/30/30/720/180", "urgal-siglus-oracle",
                          "/etc/apt/sources.list.d/ubuntu.sources", "2/45"])
        self.assertIn('elif [[ "$profile" == siglus-oracle ]]; then\n      bounded metadata "$metadata_budget" apt-get "${apt_sources[@]}" -o APT::Update::Error-Mode=any update -q', helper)


if __name__ == "__main__":
    unittest.main()
