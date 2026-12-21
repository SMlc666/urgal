"""Stage the pinned Entis fixture, or only its executable for offline analysis."""
import hashlib
from pathlib import Path, PurePosixPath
import shutil
import stat
import sys
import zipfile

ZIP_SIZE = 2_717_528_042
ZIP_SHA256 = "4b01f2f3ff708bb15218fb755eb5e4076d90ea5a18ef7aa165aae577905a2f59"
MEMBERS = ("yosuga.exe", "system/yosuga.csx", "system/title.noa", "system/frame.noa",
           "system/option.noa", "data1.noa", "data2.noa", "sound.noa", "voice.noa", "opening.mei")


def stage(archive, output, *, include_input_filter=False, native_static_only=False):
    if include_input_filter and native_static_only:
        raise ValueError("stage_mode")
    if archive.is_symlink() or archive.stat().st_size != ZIP_SIZE:
        raise ValueError("source_size")
    with archive.open("rb") as f:
        if hashlib.file_digest(f, "sha256").hexdigest() != ZIP_SHA256:
            raise ValueError("source_pin")
        f.seek(0)
        with zipfile.ZipFile(f) as z:
            table = z.infolist()
            roots = [PurePosixPath(i.filename).parent for i in table
                     if PurePosixPath(i.filename).name == "yosuga.exe" and not i.is_dir()]
            if len(roots) != 1 or len(table) != 45 or roots[0].is_absolute() or ".." in roots[0].parts:
                raise ValueError("source_root")
            files = {}
            members = (("yosuga.exe",) if native_static_only else
                       MEMBERS + (("system/input.xml",) if include_input_filter else ()))
            for name in members:
                found = [i for i in table if i.filename == str(roots[0] / name)]
                if len(found) != 1 or found[0].flag_bits & 1 or stat.S_ISLNK(found[0].external_attr >> 16):
                    raise ValueError("source_member")
                if name == "system/input.xml" and not 0 < found[0].file_size <= 65536:
                    raise ValueError("source_member")
                files[name] = found[0]
            output.mkdir(mode=0o700)
            for name, source in files.items():
                dest = output.joinpath(*name.split("/"))
                dest.parent.mkdir(mode=0o700, exist_ok=True)
                with z.open(source) as inp, dest.open("xb") as out:
                    shutil.copyfileobj(inp, out, 1024 * 1024)
                if dest.stat().st_size != source.file_size:
                    raise ValueError("source_size")


if __name__ == "__main__":
    if len(sys.argv) not in (3, 4) or (len(sys.argv) == 4 and sys.argv[3] not in (
            "--include-input-filter", "--native-static-only")):
        raise SystemExit(2)
    mode = sys.argv[3] if len(sys.argv) == 4 else ""
    try:
        stage(Path(sys.argv[1]), Path(sys.argv[2]),
              include_input_filter=mode == "--include-input-filter", native_static_only=mode == "--native-static-only")
    except (OSError, ValueError, zipfile.BadZipFile):
        print("ENTIS_SOURCE=UNVERIFIED")
        raise SystemExit(2)
    print("ENTIS_SOURCE=VERIFIED")
