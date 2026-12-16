"""Derive a disposable SFX-only comparison profile from the authored Full pin."""
import os
import re
import stat

import hosted_opening as opening


CASES = {"enabled_hover":100, "enabled_idle":100, "muted_hover":0}
FIELDS = {b"volumebgm":b"VolumeBGM", b"volumese":b"VolumeSE"}
CANONICAL_VOLUME = re.compile(rb"(?:0|[1-9][0-9]?|100)")


def derivation(raw, case):
    """Only edits bytes in memory; never accepts arbitrary filenames or file IDs."""
    if case not in CASES or len(raw) > 4096 or not raw.endswith(b"\r\n"):
        raise ValueError("hover_profile_unverified")
    # Verifies exact authored hash, canonical FPS field and unique SR header.
    lines = opening.diagnostic_nosync_ini(raw).split(b"\r\n")
    section = b""
    found = {}
    for i, row in enumerate(lines):
        if row.strip().startswith(b"["):
            section = row.strip().lower()
            continue
        field, sep, val = row.partition(b"=")
        key = field.strip().lower()
        if key not in FIELDS:
            continue
        if (key in found or not sep or field != FIELDS[key] or section != b"[sr]"
                or not CANONICAL_VOLUME.fullmatch(val)):
            raise ValueError("hover_profile_unverified")
        found[key] = i
    if set(found) != set(FIELDS):
        raise ValueError("hover_profile_unverified")
    lines[found[b"volumebgm"]] = b"VolumeBGM=0"
    lines[found[b"volumese"]] = b"VolumeSE=" + str(CASES[case]).encode("ascii")
    return b"\r\n".join(lines)


def set_disposable(game, case):
    """Use only a fresh role's private extraction; do not call on a user checkout."""
    stage = ".diagnostic-hover-profile"
    try:
        directory = os.open(game, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            meta = os.fstat(directory)
            if meta.st_uid != os.geteuid() or stat.S_IMODE(meta.st_mode) != 0o700:
                raise ValueError("hover_profile_unverified")
            handle = os.open("SR.ini", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
            with os.fdopen(handle, "rb") as source:
                node = os.fstat(source.fileno())
                if (not stat.S_ISREG(node.st_mode) or node.st_uid != os.geteuid() or node.st_nlink != 1
                        or not 0 < node.st_size <= 4096):
                    raise ValueError("hover_profile_unverified")
                value = derivation(source.read(4097), case)
            fd = os.open(stage, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=directory)
            try:
                with os.fdopen(fd, "wb") as output:
                    output.write(value)
                current = os.stat("SR.ini", dir_fd=directory, follow_symlinks=False)
                if (current.st_dev, current.st_ino, current.st_size, current.st_mtime_ns, current.st_ctime_ns) != (
                        node.st_dev, node.st_ino, node.st_size, node.st_mtime_ns, node.st_ctime_ns):
                    raise ValueError("hover_profile_unverified")
                os.replace(stage, "SR.ini", src_dir_fd=directory, dst_dir_fd=directory)
            finally:
                try:
                    os.unlink(stage, dir_fd=directory)
                except FileNotFoundError:
                    pass
        finally:
            os.close(directory)
    except OSError as err:
        raise ValueError("hover_profile_unverified") from err
