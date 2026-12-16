import contextlib
import io
from pathlib import Path
import re
import subprocess
import unittest
from unittest.mock import patch

import apt_noble_outer_profile as profile

HERE = Path(__file__).resolve().parent
OUTER = HERE / "apt-noble-outer.sh"
HOSTED = HERE / "hosted-build-noble-i386.sh"
WORKFLOW = HERE.parents[2] / ".github/workflows/synthetic-wine-noble-i386.yml"
TEMPLATE = f"""Types: deb
URIs: {profile.MIRROR}
Suites: noble noble-updates noble-backports
Components: main restricted universe multiverse
Signed-By: {profile.KEYRING}

Types: deb
URIs: {profile.MIRROR}
Suites: noble-security
Components: main universe
Signed-By: {profile.KEYRING}
"""


class OuterApt(unittest.TestCase):
    def test_private_profile_never_follows_mirror_list(self):
        out = io.StringIO()

        def file(path, _cap):
            if path == profile.SOURCE:
                return TEMPLATE.encode()
            if path == profile.KEYRING:
                return b"synthetic key"
            self.fail("unexpected mirror list or other path read")

        with patch.object(profile, "root_file", side_effect=file), contextlib.redirect_stdout(out):
            self.assertEqual(profile.main(), 0)
        self.assertEqual(re.findall(r"^URIs: (.+)$", out.getvalue(), re.M), [profile.ARCHIVE, profile.SECURITY])
        self.assertEqual(re.findall(r"^Signed-By: (.+)$", out.getvalue(), re.M), [profile.KEYRING]*2)
        self.assertNotIn(profile.MIRROR, out.getvalue())
        combined = TEMPLATE.split("\n\n", 1)[0].replace("noble-backports", "noble-backports noble-security")
        rendered = profile.render(combined)
        self.assertIn(f"URIs: {profile.SECURITY}\nSuites: noble-security\n",rendered)
        direct = TEMPLATE.replace(profile.MIRROR,"http://azure.archive.ubuntu.com/ubuntu/")
        self.assertEqual(profile.render(direct), out.getvalue())

    def test_foreign_sources_and_trust_overrides_refused(self):
        variants = [
            TEMPLATE.replace(profile.MIRROR, url, 1)
            for url in ("https://packages.microsoft.com/ubuntu/", profile.MIRROR+"-other",
                        "https://archive.ubuntu.com.evil.test/ubuntu/",
                        "https://archive.ubuntu.com:443/ubuntu/", "https://user@archive.ubuntu.com/ubuntu/",
                        "https://archive.ubuntu.com/ubuntu/?source=other",
                        profile.MIRROR+" https://archive.ubuntu.com/ubuntu/")
        ]
        variants.extend([
            TEMPLATE.replace(profile.KEYRING, "/tmp/foreign.gpg",1),
            TEMPLATE.replace("noble-security", "jammy-security"),
            TEMPLATE.replace("noble-security", "noble"),
            TEMPLATE.replace("Suites: noble ", "  other\nSuites: noble ",1),
            TEMPLATE.replace("Types: deb", "Types: deb-src",1),
            TEMPLATE.replace("Types: deb", "Types: deb\nTrusted: yes",1),
            TEMPLATE.replace("Types: deb", "Types: deb\nAllow-Insecure: yes",1),
            TEMPLATE.replace("Types: deb", "Types: deb\nArchitectures: amd64",1),
            TEMPLATE.replace("Types: deb", "Types: deb\nEnabled: no",1),
            TEMPLATE.split("\n\n",1)[0], "",
        ])
        for data in variants:
            with self.subTest(data=data), self.assertRaises(ValueError):
                profile.render(data)

    def test_no_outer_raw_apt_path_remains(self):
        script = HOSTED.read_text()
        visual = script.split("visual_tools() {\n",1)[1].split("\n}",1)[0]
        self.assertEqual(visual.splitlines(),[
            "    no_outer_wine || return 1",
            '    bash "$here/apt-noble-outer.sh" visual-tools || return 1',
            "    no_outer_wine"])
        self.assertIn('    checked visual_install bash "$here/apt-noble-outer.sh" visual-install',script)
        rows = [line for line in script.splitlines() if "apt-get" in line]
        self.assertEqual(len(rows),5)
        self.assertTrue(all(re.match(r"\s*checked [\w_]+ chroot_admin apt-get ",row) for row in rows),rows)
        yaml = WORKFLOW.read_text()
        self.assertIn("run: bash tools/hosted_synthetic/wine9_ddraw_source/apt-noble-outer.sh bootstrap",yaml)
        self.assertNotIn("apt-get", yaml)

    def test_exact_shell_modes_share_private_signed_apt_options(self):
        script = OUTER.read_text()
        self.assertEqual(profile.MIRROR, "mirror+file:/etc/apt/apt-mirrors.txt")
        self.assertIn('sudo mktemp -d /tmp/urgal-noble-outer.XXXXXXXX',script)
        self.assertIn('sudo tee "$apt_tmp/ubuntu.sources"',script)
        self.assertIn('sudo mkdir -m 0755 -- "$apt_tmp/lists"',script)
        # Run the literal dispatch and command functions with sudo shadowed:
        # this executable mock cannot launch APT or manipulate host state.
        tail=script[script.index("signed=(\n"):]
        stub='apt_tmp=/tmp/urgal-noble-outer.fixture\nsudo() { printf "%s " "$@"; printf "\\n"; }\n'
        expected={
            "Dir::Etc::sourcelist=/tmp/urgal-noble-outer.fixture/ubuntu.sources",
            "Dir::Etc::sourceparts=-","Dir::State::lists=/tmp/urgal-noble-outer.fixture/lists/",
            "Acquire::AllowInsecureRepositories=false","Acquire::AllowDowngradeToInsecureRepositories=false",
            "Acquire::AllowWeakRepositories=false","APT::Get::AllowUnauthenticated=false",
            "Acquire::Check-Valid-Until=true","Acquire::https::Verify-Peer=true","Acquire::https::Verify-Host=true",
            "Acquire::http::AllowRedirect=false","Acquire::https::AllowRedirect=false",
            "Acquire::Retries=2","Acquire::http::Timeout=30","Acquire::https::Timeout=30",
        }
        for mode in ("bootstrap","visual-tools","visual-install"):
            with self.subTest(mode=mode):
                runs=subprocess.run(["/bin/bash","-eu","-c",stub+tail,"mock-apt",mode],
                                    check=True, text=True, capture_output=True, timeout=3).stdout.splitlines()
                commands=[row.split() for row in runs if "/usr/bin/apt-get " in row]
                self.assertEqual(len(commands),2)
                self.assertIn("update",commands[0])
                self.assertIn("install",commands[1])
                for call in commands:
                    options={call[i+1] for i,v in enumerate(call[:-1]) if v=="-o"}
                    self.assertEqual(options-{"APT::Update::Error-Mode=any"},expected)
                self.assertEqual(any(row.startswith("dpkg ") for row in runs),mode=="visual-tools")


if __name__ == "__main__":
    unittest.main()
