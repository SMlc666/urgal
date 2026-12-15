"""Export only the observed screens and manifests, never the game tree."""
from collections import deque
import os
from pathlib import Path
import re
import stat
import subprocess
import tarfile
import tempfile


ARCHIVE_NAME = "opening-evidence.tar.gpg"
KEY_NAME = "SR_OPENING_EVIDENCE_PASSPHRASE"
MAX_TOTAL = 512 * 1024 * 1024
CAPTURE_FILE = re.compile(r"(?:[0-9a-f]{64}\.png|manifest\.json)\Z")


class CalibrationFrames:
    """Copy no pixels and do no disk I/O inside the timed observer loop."""

    def __init__(self, destination):
        self.destination = destination
        self.last = deque(maxlen=16)
        self.title = self.first_wait = None

    def pause(self, frame, exact_wait):
        self.last.append(frame)
        if exact_wait and self.first_wait is None:
            self.first_wait = frame

    def finish(self):
        self.destination.mkdir(mode=0o700, exist_ok=False)
        frames = {"title": self.title, "first-bracketed-wait": self.first_wait}
        frames.update({f"tail-{i:02d}": frame for i, frame in enumerate(self.last)})
        for name, frame in frames.items():
            if frame is not None:
                frame.save(self.destination / (name + ".png"))


def candidates(run):
    groups = {
        "pair/refs": re.compile(r"(?:title|pause)\.png\Z"),
        "pair/opening/original": CAPTURE_FILE,
        "pair/opening/port": CAPTURE_FILE,
        "calibration-evidence": re.compile(r"(?:title|first-bracketed-wait|tail-(?:0[0-9]|1[0-5]))\.png\Z"),
    }
    for group, allow in groups.items():
        folder = run / group
        if any(p.is_symlink() for p in (folder, *folder.parents) if p.is_relative_to(run)):
            raise ValueError("linked evidence directory")
        if folder.is_dir():
            for path in sorted(folder.iterdir()):
                if allow.fullmatch(path.name):
                    yield path


def publish(run, destination, key):
    """Write a single encrypted file atomically, or write nothing."""
    if not re.fullmatch(r"[A-Za-z0-9_-]{16}", key):
        raise ValueError("invalid evidence passphrase")
    members = list(candidates(run))
    if not members:
        return False
    if len(members) > 1800:
        raise ValueError("excess evidence files")
    with tempfile.TemporaryDirectory(prefix="seal-", dir=destination.parent) as scratch:
        scratch = Path(scratch)
        plaintext = scratch / "screens.tar"
        encrypted = scratch / "screens.gpg"
        total = 0
        with tarfile.open(plaintext, "w") as archive:
            for path in members:
                fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
                with os.fdopen(fd, "rb") as src:
                    info = os.fstat(src.fileno())
                    total += info.st_size
                    if not stat.S_ISREG(info.st_mode) or info.st_nlink != 1 or total > MAX_TOTAL:
                        raise ValueError("invalid evidence member")
                    item = tarfile.TarInfo(path.relative_to(run).as_posix())
                    item.size, item.mode = info.st_size, 0o600
                    archive.addfile(item, src)
        subprocess.run(
            ["/usr/bin/gpg", "--no-options", "--homedir", str(scratch), "--batch",
             "--pinentry-mode", "loopback", "--passphrase-fd", "0",
             "--symmetric", "--cipher-algo", "AES256", "--s2k-digest-algo", "SHA512", "--s2k-count", "65011712",
             "--compress-algo", "none", "--output", str(encrypted), str(plaintext)],
            input=(key + "\n").encode("ascii"), check=True, timeout=50,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        if not encrypted.stat().st_size:
            raise ValueError("empty sealed evidence")
        os.replace(encrypted, destination)
    return True
