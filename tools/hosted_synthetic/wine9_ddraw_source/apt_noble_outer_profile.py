"""Render only the known hosted Noble source profile onto Canonical HTTPS."""
import os
import re
import stat
import sys

SOURCE = "/etc/apt/sources.list.d/ubuntu.sources"
MIRROR = "mirror+file:/etc/apt/apt-mirrors.txt"
KEYRING = "/usr/share/keyrings/ubuntu-archive-keyring.gpg"
ARCHIVE = "https://archive.ubuntu.com/ubuntu/"
SECURITY = "https://security.ubuntu.com/ubuntu/"
ARCHIVE_URIS = {f"{scheme}://{host}/ubuntu{slash}"
                for scheme in ("http", "https")
                for host in ("archive.ubuntu.com", "azure.archive.ubuntu.com", "us-east-2.ec2.archive.ubuntu.com")
                for slash in ("", "/")}
SECURITY_URIS = {f"{scheme}://security.ubuntu.com/ubuntu{slash}"
                 for scheme in ("http", "https") for slash in ("", "/")}
FIELDS = {"Types", "URIs", "Suites", "Components", "Signed-By"}
SUITES = {"noble", "noble-updates", "noble-backports", "noble-security"}
COMPONENTS = {"main", "restricted", "universe", "multiverse"}


def render(text):
    # Match the strict profile already used by the hosted signed direct
    # transport. The literal mirror reference is an identity only.
    if len(text) > 8192 or not re.fullmatch(r"[ -~\t\n]*", text):
        raise ValueError("encoding")
    stanzas, current = [], {}
    for line in (*text.splitlines(), ""):
        if not line.strip():
            if current:
                stanzas.append(current)
                current = {}
        elif not line.startswith("#"):
            key, sep, value = line.partition(":")
            if not sep or key not in FIELDS or key in current:
                raise ValueError("field")
            current[key] = value.split()

    seen, output = set(), []
    for stanza in stanzas:
        if stanza.keys() != FIELDS or stanza["Types"] != ["deb"] or stanza["Signed-By"] != [KEYRING]:
            raise ValueError("schema")
        uris, suites, components = stanza["URIs"], stanza["Suites"], stanza["Components"]
        if (len(uris) != 1 or not (uris[0] == MIRROR or uris[0] in ARCHIVE_URIS
                                   or (uris[0] in SECURITY_URIS and suites == ["noble-security"]))):
            raise ValueError("authority")
        if (not suites or len(set(suites)) != len(suites) or not set(suites) <= SUITES
                or seen.intersection(suites) or len(set(components)) != len(components)
                or not set(components) <= COMPONENTS or "main" not in components):
            raise ValueError("scope")
        seen.update(suites)
        for security, uri in ((False, ARCHIVE), (True, SECURITY)):
            selected = [s for s in suites if (s == "noble-security") == security]
            if selected:
                output.extend(("Types: deb", f"URIs: {uri}", "Suites: " + " ".join(selected),
                               "Components: " + " ".join(components), "Signed-By: " + KEYRING, ""))
    if not {"noble", "noble-security"} <= seen:
        raise ValueError("missing_suites")
    return "\n".join(output) + "\n"


def root_file(path, cap):
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as file:
        info = os.fstat(file.fileno())
        if (not stat.S_ISREG(info.st_mode) or info.st_uid != 0
                or info.st_mode & 0o022 or not 0 < info.st_size <= cap):
            raise ValueError("file_authority")
        data = file.read(cap+1)
        if len(data) != info.st_size:
            raise ValueError("file_size")
        return data


def main():
    try:
        root_file(KEYRING, 64*1024)
        # Deliberately no read of /etc/apt/apt-mirrors.txt or additional feeds.
        sys.stdout.write(render(root_file(SOURCE, 8192).decode("ascii")))
    except (OSError, ValueError):
        print("NOBLE_OUTER_PROFILE=REFUSED", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
