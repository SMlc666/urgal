"""Exercise the full outer Bash script using generated package and Apt transports."""
from pathlib import Path
import re
import shlex
import subprocess
from tempfile import TemporaryDirectory
import unittest

HERE = Path(__file__).resolve().parent
OUTER = HERE / "apt-noble-outer.sh"
SOURCE = "/etc/apt/sources.list.d/ubuntu.sources"
HOSTED = HERE / "hosted-build-noble-i386.sh"
WORKFLOW = HERE.parents[2] / ".github/workflows/synthetic-wine-noble-i386.yml"

MOCK = r'''
fake_config() { if [[ "${FAIL:-}" == snapshot ]]; then echo 'snapshot configured'; fi; }
fake_dpkg() { [[ "$1" == --print-architecture ]] && echo amd64; }
fake_query() { printf 'forbidden dpkg-query\n' >&2; return 99; }
sudo() {
    case "$1" in
    /usr/bin/dpkg) printf 'ARCH %q\n' "$*" >> "$MOCK_LOG";;
    /usr/bin/env|/usr/bin/timeout)
        printf 'APT' >> "$MOCK_LOG"; printf ' %q' "$@" >> "$MOCK_LOG"; printf '\n' >> "$MOCK_LOG"
        for item; do
            if [[ "$item" == "${FAIL:-}" ]]; then
                if [[ "${ONCE:-}" == yes && "$(grep -Fc -- "$item" "$MOCK_LOG")" -gt 1 ]]; then
                    return 0
                fi
                printf '%s /private/host/detail must never reach receipt\n' "${APT_ERROR:-}" >&2
                return "${APT_RC:-100}"
            fi
        done
        ;;
    *) return 97;;
    esac
}
'''


class OuterApt(unittest.TestCase):
    def run_mock(self, mode, *, fault="", error="", code=100, owner=True, once=False):
        with TemporaryDirectory() as directory:
            root=Path(directory)
            release=root/"os-release"
            release.write_text("ID=ubuntu\nVERSION_CODENAME=noble\n")
            script=OUTER.read_text()
            for before,after in (
                    (". /etc/os-release",f'. "{release}"'),
                    ("/usr/bin/dpkg --print-architecture","fake_dpkg --print-architecture"),
                    ("/usr/bin/apt-config ","fake_config "),
                    ('[[ -r "$source_file" && -s "$source_file" ]]','[[ "${FAIL:-}" != profile ]]')):
                self.assertIn(before,script)
                script=script.replace(before,after)
            self.assertNotIn("dpkg-query",script)
            self.assertNotIn("md5",script)
            self.assertNotIn("keyring=",script)
            executable=root/"generated-test.sh"
            executable.write_text(MOCK+script)
            log=root/"calls"
            env=dict(PATH="/usr/bin:/bin",GITHUB_ACTIONS="true",GITHUB_REPOSITORY="SMlc666/urgal",
                     RUNNER_ENVIRONMENT="github-hosted" if owner else "self-hosted",
                     RUNNER_OS="Linux",RUNNER_ARCH="X64",MOCK_LOG=str(log),
                     FAIL=fault,APT_ERROR=error,APT_RC=str(code),ONCE="yes" if once else "no")
            result=subprocess.run(["/bin/bash",str(executable),mode],env=env,check=False,
                                  text=True,capture_output=True,timeout=5)
            return result, [shlex.split(line) for line in log.read_text().splitlines()] if log.exists() else []

    def test_fixed_runner_source_only_no_private_state_or_template(self):
        script=OUTER.read_text()
        self.assertIn(f"source_file={SOURCE}",script)
        for forbidden in ("apt-noble-canonical", "apt-mirrors", "Dir::State::lists", "Microsoft"):
            self.assertNotIn(forbidden,script)

    def test_no_outer_raw_apt_path_remains(self):
        script=HOSTED.read_text()
        visual=script.split("visual_tools() {\n",1)[1].split("\n}",1)[0]
        self.assertEqual(visual.splitlines(),["    no_outer_wine || return 1",
            '    bash "$here/apt-noble-outer.sh" visual-tools || return 1',"    no_outer_wine"])
        self.assertIn('    checked_outer_apt visual_tools visual_tools',script)
        self.assertIn('    [[ "$visual_tools_ready" == 1 ]]\n    checked_outer_apt visual_install bash "$here/apt-noble-outer.sh" visual-install',script)
        self.assertEqual(script.count("visual_tools_ready=1"),1)
        self.assertIn("    checked_outer_apt visual_tools visual_tools\n    visual_tools_ready=1",script)
        raw=[line for line in script.splitlines() if "apt-get" in line]
        self.assertEqual(len(raw),5)
        self.assertTrue(all(re.match(r"\s*checked [\w_]+ chroot_admin apt-get ",row) for row in raw),raw)
        yaml=WORKFLOW.read_text()
        self.assertIn("run: bash tools/hosted_synthetic/wine9_ddraw_source/apt-noble-outer.sh bootstrap",yaml)
        self.assertNotIn("apt-get",yaml)
        gate=script.split("visual_preflight() {\n",1)[1].split("\n}",1)[0]
        self.assertIn('bash "$here/test-apt-local-deb-posargs.sh" || return 1',gate)
        self.assertLess(script.index("    checked visual_preflight visual_preflight"),
                        script.index("checked package_build chroot_build"))

    def test_actual_modes_reuse_signed_state_and_leave_dpkg_untimed(self):
        for mode in ("bootstrap","visual-tools","visual-install"):
            with self.subTest(mode=mode):
                result,rows=self.run_mock(mode)
                self.assertEqual(result.returncode,0,result.stderr)
                refresh=mode!="visual-install"
                stages=("profile","update","download","install") if refresh else ("profile","download","install")
                self.assertEqual(result.stdout.splitlines(),[f"NOBLE_OUTER_APT=VERIFIED:{stage}" for stage in stages])
                self.assertEqual(result.stderr,"")
                self.assertEqual(sum(row[0]=="ARCH" for row in rows),int(mode=="visual-tools"))
                if mode=="visual-tools":
                    self.assertEqual(rows[0],["ARCH","/usr/bin/dpkg --add-architecture i386"])
                calls=[row for row in rows if row[0]=="APT"]
                self.assertEqual(sum("update" in row for row in calls),int(refresh))
                self.assertEqual(len(calls),2+int(refresh))
                download,install=calls[-2:]
                self.assertIn("--download-only",download)
                self.assertEqual("--no-download" in install,mode!="visual-install")
                self.assertEqual(install[1:4],["/usr/bin/env","DEBIAN_FRONTEND=noninteractive","/usr/bin/apt-get"])
                if mode=="visual-install":
                    local=["/run/urgal-ddraw-visual/"+name+"_9.0~repack-4build3_i386.deb"
                           for name in ("libwine","wine32")]
                    self.assertEqual(download[-2:],local)
                    self.assertEqual(install[-2:],local)
                    self.assertNotIn("--download-only",install)
                for command in calls[:-1]:
                    self.assertEqual(command[1:8],["/usr/bin/timeout","--kill-after=10s","180s",
                        "/usr/bin/env","DEBIAN_FRONTEND=noninteractive","/usr/bin/apt-get","-o"])
                expected={f"Dir::Etc::sourcelist={SOURCE}","Dir::Etc::sourceparts=-",
                    "Acquire::AllowInsecureRepositories=false","Acquire::AllowDowngradeToInsecureRepositories=false",
                    "Acquire::AllowWeakRepositories=false","APT::Get::AllowUnauthenticated=false",
                    "Acquire::Check-Valid-Until=true","Acquire::https::Verify-Peer=true",
                    "Acquire::https::Verify-Host=true","Acquire::Retries=2",
                    "Acquire::http::Timeout=30","Acquire::https::Timeout=30"}
                for command in calls:
                    options={command[i+1] for i,v in enumerate(command[:-1]) if v=="-o"}
                    self.assertEqual(options-{"APT::Update::Error-Mode=any"},expected)

    def test_fixed_refusal_codes_and_no_raw_apt_error(self):
        for fault,stage in (("profile","profile"),("snapshot","apt_config")):
            with self.subTest(fault=fault):
                result,rows=self.run_mock("bootstrap",fault=fault)
                self.assertNotEqual(result.returncode,0)
                self.assertEqual(result.stderr,f"NOBLE_OUTER_APT=REFUSED:{stage}\n")
                self.assertFalse(rows)
        result,rows=self.run_mock("bootstrap",owner=False)
        self.assertEqual(result.stderr,"NOBLE_OUTER_APT=REFUSED:runner\n")
        self.assertFalse(rows)

    def test_hosted_bridge_only_reports_safe_apt_categories_and_preserves_failure(self):
        script=HOSTED.read_text()
        function="checked_outer_apt() {\n"+script.split("checked_outer_apt() {\n",1)[1].split("\n}",1)[0]+"\n}"
        mock="""
checked() {
    printf '%s\n' 'NOBLE_OUTER_APT=VERIFIED:profile' \
      'NOBLE_OUTER_APT_CAUSE=update:signature' \
      'NOBLE_OUTER_APT=REFUSED:update' \
      'NOBLE_OUTER_APT_CAUSE=update:private/path' \
      'unbounded package error or private runner detail' > "$work/$1.log"
    return 19
}
"""
        with TemporaryDirectory() as directory:
            result=subprocess.run(["/bin/bash","-eu","-c",mock+function+"\nchecked_outer_apt visual_tools stub"],
                env={"PATH":"/usr/bin:/bin","work":directory},check=False,capture_output=True,text=True,timeout=3)
        self.assertEqual(result.returncode,19)
        self.assertEqual(result.stdout.splitlines(),["NOBLE_OUTER_APT=VERIFIED:profile",
            "NOBLE_OUTER_APT_CAUSE=update:signature","NOBLE_OUTER_APT=REFUSED:update"])

    def test_only_timeout_retries_and_reuses_exact_argv(self):
        for marker,stage,n in (("update","update",0),("--download-only","download",1)):
            for once in (False, True):
                with self.subTest(stage=stage,once=once):
                    result,rows=self.run_mock("bootstrap",fault=marker,code=124,once=once)
                    self.assertEqual(result.returncode,0 if once else 124)
                    self.assertEqual(rows[n],rows[n+1])
                    self.assertEqual(result.stdout.count(f"NOBLE_OUTER_APT_RETRY={stage}:timeout"),1)
                    self.assertEqual(result.stderr.count(f"NOBLE_OUTER_APT_CAUSE={stage}:timeout"),1 if once else 2)
                    if not once:
                        self.assertEqual(len(rows),n+2)
                        self.assertIn(f"NOBLE_OUTER_APT=REFUSED:{stage}",result.stderr)

    def test_signature_and_other_failures_do_not_retry(self):
        cases=(
            ("update","update","NO_PUBKEY (keyring missing)",100,"signature"),
            ("update","update","The repository is not signed",100,"signature"),
            ("update","update","TLS handshake failed",100,"tls"),
            ("update","update","Release file for the archive is expired",100,"release"),
            ("update","update","Failed to fetch 403 Forbidden",100,"transport"),
            ("update","update","",127,"launch"),
            ("--download-only","download","Unable to locate package",100,"package"),
            ("--no-download","install","Version unavailable",100,"other"),
            ("--no-download","install","Could not get lock",100,"lock"),
            ("--no-download","install","Internal Error, Pathname to install is not absolute",100,"local_archive"),
            ("--no-download","install","Sub-process /usr/bin/dpkg returned an error code (1)",100,"dpkg"),
        )
        for marker,stage,error,code,cause in cases:
            with self.subTest(stage=stage,error=error,code=code):
                result,rows=self.run_mock("bootstrap",fault=marker,error=error,code=code)
                self.assertEqual(result.returncode,code)
                self.assertEqual(result.stderr,
                    f"NOBLE_OUTER_APT_CAUSE={stage}:{cause}\nNOBLE_OUTER_APT=REFUSED:{stage}\n")
                self.assertNotIn("NOBLE_OUTER_APT_RETRY=",result.stdout)
                self.assertEqual(sum(row[0]=="APT" for row in rows),("update","download","install").index(stage)+1)


if __name__ == "__main__":
    unittest.main()
