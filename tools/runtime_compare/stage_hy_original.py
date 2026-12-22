"""Extract the pinned Hy original into a disposable game directory."""
from collections import Counter
import hashlib
from pathlib import Path
import re
import shutil
import stat
import sys
import zipfile

from native.hy_sr_dispatch import EXE_SHA256
from native.hy_sr_codepage import FLAG, stage_manifest

ZIP_SIZE = 2_460_626_478
ZIP_SHA256 = "ce1b10491809e2fcf4a27e8cbaf798e0427d3c8344b6e9caf78ff8eceb496dc6"
INI_SHA256 = "2b982adc2d84f9a14a2632b4a68e81390a13e3268983dad0ad973d513e923a6d"
TOP = {"EvBG.pak", "EvCG.pak", "EvSE.pak", "SR.exe", "SR.ini", "SR.pak", "SROP.mpg", "Script.pak"}
FOLDERS = {"BGM": (31, {"bgm"}), "Voice": (165, {"pak"}), "Song": (71, {"adp", "pak"})}
FILE = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_.-]{0,99}[.][A-Za-z0-9]{2,4}\Z")


def files(z):
    table = z.infolist()
    roots = [i.filename[:-7] for i in table if i.filename.endswith("/SR.exe")]
    if len(roots) != 1 or len(table) != 283:
        raise ValueError("source_root")
    root = roots[0]
    if any(not p or p in (".", "..") or "\\" in p or ":" in p for p in root.split("/")):
        raise ValueError("source_root")
    matches, groups, aliases, top = [], Counter(), set(), set()
    for info in table:
        if not info.filename.startswith(root + "/"):
            continue
        name = info.filename[len(root) + 1:]
        if info.is_dir():
            continue
        split = name.split("/")
        leaf = split[-1]
        group = split[0]
        folder_ok = (
            len(split) == 2 and group in ("BGM", "Voice")
            or len(split) == 3 and group == "Song" and re.fullmatch(r"SR(?:0[1-9]|1[02-8])", split[1])
        )
        if len(split) == 1 and leaf in TOP:
            top.add(leaf)
        elif folder_ok and FILE.fullmatch(leaf) and leaf.rsplit(".", 1)[-1].lower() in FOLDERS[group][1]:
            groups[group] += 1
        else:
            raise ValueError("source_member")
        if name.casefold() in aliases or info.flag_bits & 1 or stat.S_ISLNK(info.external_attr >> 16):
            raise ValueError("source_member")
        aliases.add(name.casefold())
        matches.append((split, info))
    if top != TOP or groups != {k: count for k, (count, _) in FOLDERS.items()} or sum(
        info.file_size for _, info in matches
    ) != 2_459_748_800:
        raise ValueError("source_layout")
    return matches


def stage(archive, output, *, adapted=False, native_static_only=False):
    if adapted and native_static_only:
        raise ValueError("stage_mode")
    if archive.is_symlink() or archive.stat().st_size != ZIP_SIZE:
        raise ValueError("source_size")
    with archive.open("rb") as f:
        if hashlib.file_digest(f, "sha256").hexdigest() != ZIP_SHA256:
            raise ValueError("source_pin")
        f.seek(0)
        with zipfile.ZipFile(f) as z:
            entries = files(z)
            exe = next(info for parts, info in entries if parts == ["SR.exe"])
            config = next(info for parts, info in entries if parts == ["SR.ini"])
            with z.open(exe) as stream:
                if hashlib.file_digest(stream, "sha256").hexdigest() != EXE_SHA256:
                    raise ValueError("source_executable")
            if native_static_only:
                output.mkdir()
                with z.open(exe) as stream, (output / "SR.exe").open("xb") as dest:
                    shutil.copyfileobj(stream, dest)
                return
            if config.file_size != 350:
                raise ValueError("source_ini")
            ini = z.read(config)
            old, new = b"WindowMode=OFF", b"WindowMode=ON"
            if hashlib.sha256(ini).hexdigest() != INI_SHA256 or ini.count(old) != 1 or new in ini:
                raise ValueError("source_ini")
            output.mkdir()
            for parts, info in entries:
                dest = output.joinpath(*parts)
                dest.parent.mkdir(parents=True, exist_ok=True)
                with dest.open("xb") as out:
                    if parts == ["SR.ini"]:
                        out.write(ini.replace(old, new))
                    else:
                        with z.open(info) as inp:
                            shutil.copyfileobj(inp, out, 1024 * 1024)
                expected = info.file_size - (1 if parts == ["SR.ini"] else 0)
                if dest.stat().st_size != expected:
                    raise ValueError("source_size")
            if adapted:
                stage_manifest(output)


if __name__ == "__main__":
    if sys.argv[3:] not in ([], [FLAG], ["--native-static-only"]) or len(sys.argv) < 3:
        raise SystemExit(2)
    adapted = sys.argv[3:] == [FLAG]
    try:
        stage(Path(sys.argv[1]), Path(sys.argv[2]), adapted=adapted,
              native_static_only=sys.argv[3:] == ["--native-static-only"])
    except (OSError, ValueError, zipfile.BadZipFile):
        print("HY_SOURCE=UNVERIFIED")
        raise SystemExit(2)
    print("HY_COMPATIBILITY_SOURCE=VERIFIED" if adapted else "HY_SOURCE=VERIFIED")
