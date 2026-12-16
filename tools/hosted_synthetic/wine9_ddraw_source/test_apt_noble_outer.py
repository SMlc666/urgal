"""Exercise the full outer Bash script using generated package and Apt transports."""
from pathlib import Path
import re
import shlex
import subprocess
from tempfile import TemporaryDirectory
import unittest

HERE = Path(__file__).resolve().parent
OUTER = HERE / "apt-noble-outer.sh"
CANONICAL = HERE / "apt-noble-canonical.sources"
HOSTED = HERE / "hosted-build-noble-i386.sh"
WORKFLOW = HERE.parents[2] / ".github/workflows/synthetic-wine-noble-i386.yml"

MOCK = r'''
fake_config() { if [[ "${FAIL:-}" == snapshot ]]; then echo 'snapshot configured'; fi; }
fake_dpkg() { [[ "$1" == --print-architecture ]] && echo amd64; }
fake_query() { printf 'forbidden dpkg-query\n' >&2; return 99; }
sudo() {
    case "$1" in
    mktemp) printf '%s' "$MOCK_APT";;
    install) /bin/cp -- "${5}" "$MOCK_STORE/ubuntu.sources";;
    /usr/bin/sha256sum) /usr/bin/sha256sum -- "$MOCK_STORE/ubuntu.sources";;
    mkdir|chmod|rm) ;;
    /usr/bin/dpkg) printf 'ARCH %q\n' "$*" >> "$MOCK_LOG";;
    /usr/bin/apt-get|/usr/bin/timeout)
        printf 'APT' >> "$MOCK_LOG"; printf ' %q' "$@" >> "$MOCK_LOG"; printf '\n' >> "$MOCK_LOG"
        for item; do
            if [[ "$item" == "${FAIL:-}" ]]; then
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
    def run_mock(self, mode, *, fault="", error="", code=100, owner=True):
        with (TemporaryDirectory() as directory, TemporaryDirectory() as store):
            indexes="/tmp/urgal-noble-outer.A1234567"
            root=Path(directory)
            release=root/"os-release"
            release.write_text("ID=ubuntu\nVERSION_CODENAME=noble\n")
            (root/CANONICAL.name).write_bytes(CANONICAL.read_bytes()+(b"changed\n" if fault=="profile" else b""))
            script=OUTER.read_text()
            for before,after in (
                    (". /etc/os-release",f'. "{release}"'),
                    ("/usr/bin/dpkg --print-architecture","fake_dpkg --print-architecture"),
                    ("/usr/bin/apt-config ","fake_config ")):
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
                     RUNNER_OS="Linux",RUNNER_ARCH="X64",MOCK_APT=indexes,
                     MOCK_LOG=str(log),MOCK_STORE=store,FAIL=fault,APT_ERROR=error,APT_RC=str(code))
            result=subprocess.run(["/bin/bash",str(executable),mode],env=env,check=False,
                                  text=True,capture_output=True,timeout=5)
            return result, [shlex.split(line) for line in log.read_text().splitlines()] if log.exists() else [], indexes

    def test_exact_profile_fixed_keyring_and_noble_suites(self):
        stanzas=CANONICAL.read_text().strip().split("\n\n")
        self.assertEqual(len(stanzas),2)
        for text,url,suites in zip(stanzas,["https://archive.ubuntu.com/ubuntu/","https://security.ubuntu.com/ubuntu/"],
                                    ["noble noble-updates","noble-security"]):
            self.assertEqual(text.splitlines(),["Types: deb",f"URIs: {url}",f"Suites: {suites}",
                "Components: main restricted universe multiverse",
                "Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg"])
        self.assertNotIn("/etc/apt/sources.list.d/",OUTER.read_text())
        self.assertNotIn("apt-mirrors",OUTER.read_text())

    def test_no_outer_raw_apt_path_remains(self):
        script=HOSTED.read_text()
        visual=script.split("visual_tools() {\n",1)[1].split("\n}",1)[0]
        self.assertEqual(visual.splitlines(),["    no_outer_wine || return 1",
            '    bash "$here/apt-noble-outer.sh" visual-tools || return 1',"    no_outer_wine"])
        self.assertIn('    checked_outer_apt visual_tools visual_tools',script)
        self.assertIn('    checked_outer_apt visual_install bash "$here/apt-noble-outer.sh" visual-install',script)
        raw=[line for line in script.splitlines() if "apt-get" in line]
        self.assertEqual(len(raw),5)
        self.assertTrue(all(re.match(r"\s*checked [\w_]+ chroot_admin apt-get ",row) for row in raw),raw)
        yaml=WORKFLOW.read_text()
        self.assertIn("run: bash tools/hosted_synthetic/wine9_ddraw_source/apt-noble-outer.sh bootstrap",yaml)
        self.assertNotIn("apt-get",yaml)

    def test_all_actual_bash_modes_share_signed_private_options(self):
        for mode in ("bootstrap","visual-tools","visual-install"):
            with self.subTest(mode=mode):
                result,rows,scratch=self.run_mock(mode)
                self.assertEqual(result.returncode,0,result.stderr)
                self.assertEqual(result.stdout.splitlines(),[f"NOBLE_OUTER_APT=VERIFIED:{stage}"
                                                                for stage in ("profile","update","install")])
                self.assertEqual(result.stderr,"")
                self.assertEqual(sum(row[0]=="ARCH" for row in rows),int(mode=="visual-tools"))
                update,install=[row for row in rows if row[0]=="APT"]
                self.assertIn("update",update)
                self.assertIn("install",install)
                expected={f"Dir::Etc::sourcelist={scratch}/ubuntu.sources","Dir::Etc::sourceparts=-",
                    f"Dir::State::lists={scratch}/lists/","Acquire::AllowInsecureRepositories=false",
                    "Acquire::AllowDowngradeToInsecureRepositories=false","Acquire::AllowWeakRepositories=false",
                    "APT::Get::AllowUnauthenticated=false","Acquire::Check-Valid-Until=true",
                    "Acquire::https::Verify-Peer=true","Acquire::https::Verify-Host=true",
                    "Acquire::http::AllowRedirect=false","Acquire::https::AllowRedirect=false",
                    "Acquire::Retries=2","Acquire::http::Timeout=30","Acquire::https::Timeout=30"}
                for command in (update,install):
                    options={command[i+1] for i,v in enumerate(command[:-1]) if v=="-o"}
                    self.assertEqual(options-{"APT::Update::Error-Mode=any"},expected)

    def test_fixed_refusal_codes_and_no_raw_apt_error(self):
        for fault,stage in (("profile","profile"),("snapshot","apt_config")):
            with self.subTest(fault=fault):
                result,rows,_=self.run_mock("bootstrap",fault=fault)
                self.assertNotEqual(result.returncode,0)
                self.assertEqual(result.stderr,f"NOBLE_OUTER_APT=REFUSED:{stage}\n")
                self.assertFalse(rows)
        result,rows,_=self.run_mock("bootstrap",owner=False)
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

    def test_apt_is_authoritative_on_missing_or_unsigned_keyring_and_common_failures(self):
        cases=(
            ("update","NO_PUBKEY (keyring missing)",100,"signature"),
            ("update","The repository is not signed",100,"signature"),
            ("update","TLS handshake failed",100,"tls"),
            ("update","Release file for the archive is expired",100,"release"),
            ("update","Failed to fetch 403 Forbidden",100,"transport"),
            ("update","",127,"launch"),
            ("update","",124,"timeout"),
            ("install","Version unavailable",100,"other"),
            ("install","Unable to locate package",100,"package"),
            ("install","Could not get lock",100,"lock"),
        )
        for stage,error,code,cause in cases:
            with self.subTest(stage=stage,error=error,code=code):
                result,rows,_=self.run_mock("bootstrap",fault=stage,error=error,code=code)
                self.assertEqual(result.returncode,code)
                self.assertEqual(result.stderr,
                    f"NOBLE_OUTER_APT_CAUSE={stage}:{cause}\nNOBLE_OUTER_APT=REFUSED:{stage}\n")
                self.assertEqual(sum(row[0]=="APT" for row in rows),1+(stage=="install"))


if __name__ == "__main__":
    unittest.main()
