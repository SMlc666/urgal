"""Fail-closed fallback source profile for the hosted Noble archive only."""
import os
import re
import stat
import subprocess
import sys

MIRROR = "mirror+file:/etc/apt/apt-mirrors.txt"
KEYRING = "/usr/share/keyrings/ubuntu-archive-keyring.gpg"
FIELDS = {"Types", "URIs", "Suites", "Components", "Signed-By"}
SUITES = {"noble", "noble-updates", "noble-backports", "noble-security"}
COMPONENTS = {"main", "restricted", "universe", "multiverse"}
RUNNER = {"GITHUB_ACTIONS": "true", "RUNNER_ENVIRONMENT": "github-hosted",
          "RUNNER_OS": "Linux", "RUNNER_ARCH": "X64"}


def render(text):
    if len(text) > 8192 or not text.isascii() or not re.fullmatch(r"[ -~\t\n]*", text):
        raise ValueError("unsupported deb822 bytes")
    stanzas = []
    stanza = {}
    for line in [*text.splitlines(), ""]:
        if not line.strip():
            if stanza:
                stanzas.append(stanza)
                stanza = {}
            continue
        if line.startswith("#"):
            continue
        key, sep, value = line.partition(":")
        if not sep or key not in FIELDS or key in stanza:
            raise ValueError("unsupported deb822 field")
        stanza[key] = value.split()
    seen = set()
    output = []
    for stanza in stanzas:
        if (stanza.keys() != FIELDS or stanza["Types"] != ["deb"]
                or stanza["URIs"] != [MIRROR] or stanza["Signed-By"] != [KEYRING]):
            raise ValueError("unsupported mirror authority")
        suites, components = stanza["Suites"], stanza["Components"]
        if (len(set(suites)) != len(suites) or not set(suites) <= SUITES or seen.intersection(suites)
                or len(set(components)) != len(components) or not set(components) <= COMPONENTS
                or not suites or "main" not in components):
            raise ValueError("unsupported mirror suites/components")
        seen.update(suites)
        for security in (False, True):
            selected = [suite for suite in suites if (suite == "noble-security") == security]
            if not selected:
                continue
            host = "security.ubuntu.com" if security else "archive.ubuntu.com"
            output.extend(("Types: deb", f"URIs: https://{host}/ubuntu/",
                           "Suites: " + " ".join(selected), "Components: " + " ".join(components),
                           "Signed-By: " + KEYRING, ""))
    if not {"noble", "noble-security"} <= seen:
        raise ValueError("required suites missing")
    return "\n".join(output) + "\n"


def root_file(path, max_bytes):
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as f:
        s = os.fstat(f.fileno())
        if (s.st_uid != 0 or s.st_mode & 0o022 or not stat.S_ISREG(s.st_mode)
                or not 0 < s.st_size <= max_bytes):
            raise ValueError("unsupported file authority")
        data = f.read(max_bytes + 1)
        if len(data) != s.st_size:
            raise ValueError("file size changed")
        return data


def main():
    try:
        if any(os.environ.get(key) != value for key, value in RUNNER.items()):
            raise ValueError("unsupported runner")
        release = root_file("/usr/lib/os-release", 8192).decode("ascii").splitlines()
        if ([line for line in release if line.startswith("ID=")] != ["ID=ubuntu"]
                or [line for line in release if line.startswith("VERSION_CODENAME=")] != ["VERSION_CODENAME=noble"]):
            raise ValueError("unsupported OS")
        snapshot = subprocess.run(["/usr/bin/apt-config", "shell", "SNAPSHOT", "APT::Snapshot"],
                                  capture_output=True, check=True, timeout=5)
        if snapshot.stdout or snapshot.stderr:
            raise ValueError("unsupported snapshot configuration")
        root_file(KEYRING, 64 * 1024)
        sys.stdout.write(render(root_file("/etc/apt/sources.list.d/ubuntu.sources", 8192).decode("ascii")))
    except (OSError, ValueError, subprocess.SubprocessError):
        print("Opening dependencies: direct Ubuntu archive profile refused.", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
