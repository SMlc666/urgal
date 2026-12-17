"""Prepare the approved Symphonic Rain build in a disposable native fixture."""
import hashlib
from pathlib import Path, PurePosixPath
import re
import shutil
import stat
import sys
import zipfile
from adapters import hy_sr_native as hy

ARCHIVE = "ce1b10491809e2fcf4a27e8cbaf798e0427d3c8344b6e9caf78ff8eceb496dc6"
INI = "2b982adc2d84f9a14a2632b4a68e81390a13e3268983dad0ad973d513e923a6d"
ROOT = {"EvBG.pak", "EvCG.pak", "EvSE.pak", "SR.exe", "SR.ini", "SR.pak", "SROP.mpg", "Script.pak"}
LOOSE = re.compile(r"[A-Za-z0-9_. +()-]+\.(?:pak|bgm|adp)\Z", re.I)


def stage(archive, game):
    if archive.is_symlink() or archive.stat().st_size != 2460626478:
        raise ValueError("archive_size")
    with archive.open("rb") as f:
        if hashlib.file_digest(f, "sha256").hexdigest() != ARCHIVE:
            raise ValueError("archive_pin")
        f.seek(0)
        with zipfile.ZipFile(f) as z:
            rows = z.infolist()
            roots = [PurePosixPath(i.filename).parent for i in rows
                     if PurePosixPath(i.filename).name == "SR.exe" and not i.is_dir()]
            if len(roots) != 1 or roots[0].is_absolute() or ".." in roots[0].parts or len(rows) != 283:
                raise ValueError("game_root")
            files = {}
            for i in rows:
                q = PurePosixPath(i.filename)
                if not q.is_relative_to(roots[0]) or q == roots[0] or i.is_dir():
                    continue
                p = q.relative_to(roots[0])
                if (len(p.parts) == 1 and p.name in ROOT or
                        len(p.parts) == 2 and p.parts[0] in ("BGM", "Song", "Voice") and LOOSE.fullmatch(p.name)):
                    if p in files or i.flag_bits & 1 or stat.S_ISLNK(i.external_attr >> 16):
                        raise ValueError("game_member")
                    files[p] = i
            if ({p.name for p in files if len(p.parts) == 1} != ROOT
                    or len(files) != 204 or sum(i.file_size for i in files.values()) != 2249106182):
                raise ValueError("game_members")
            game.mkdir(mode=0o700)
            for path, member in files.items():
                dest = game.joinpath(*path.parts)
                dest.parent.mkdir(mode=0o700, exist_ok=True)
                with z.open(member) as src, dest.open("xb") as out:
                    shutil.copyfileobj(src, out, 1024 * 1024)
    with (game / "SR.exe").open("rb") as exe:
        if hashlib.file_digest(exe, "sha256").hexdigest() != hy.EXE_SHA256:
            raise ValueError("executable_pin")
    cursor = game / "SR.ini"
    data = cursor.read_bytes()
    if hashlib.sha256(data).hexdigest() != INI or data.count(b"\r\nWindowMode=OFF\r\n") != 1:
        raise ValueError("original_config")
    # This is the runner's disposable copy, not an original file in place.
    cursor.write_bytes(data.replace(b"\r\nWindowMode=OFF\r\n", b"\r\nWindowMode=ON\r\n", 1))


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit(2)
    try:
        stage(Path(sys.argv[1]), Path(sys.argv[2]))
    except (OSError, ValueError, zipfile.BadZipFile):
        print("HY_SOURCE=UNVERIFIED")
        raise SystemExit(2)
    print("HY_SOURCE=VERIFIED windowed=true")
