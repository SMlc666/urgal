#!/usr/bin/env python3
"""Build the private Entis ERISA-Library 1.07e portable audio oracle."""
import argparse
import ctypes as c
from ctypes.util import find_library
import json
from pathlib import Path, PurePosixPath
import re
import shutil
import subprocess
import tempfile

from compare import check_pin, hash_file

ARCHIVE_URL = "https://www.entis.jp/eridev/download/bin/erisa107e.lzh"
ARCHIVE_SHA256 = "c923f6fb8661d005a76336a997c43598dd09b77155db6eebfc2aa8cb408cb6ad"
ORACLE_ID = "entis-erisa-library-1.07e-portable-cpp-audio"
TRANSLATION_UNITS = (
    "erisasound.cpp", "erisamatrix.cpp", "erisacontext.cpp", "decerisa.cpp",
    "encerisa.cpp", "cpp/erisacontextc.cpp", "cpp/erisamatrixc.cpp",
)


def extract_sources(archive, output):
    """Extract only the exact archive's whitelisted headers and source units."""
    name = find_library("archive")
    if not name:
        raise ValueError("libarchive with LHA support is required")
    lib = c.CDLL(name)

    def bind(symbol, result, *parameters):
        fn = getattr(lib, symbol)
        fn.restype, fn.argtypes = result, parameters
        return fn

    ptr = c.c_void_p
    new = bind("archive_read_new", ptr)
    support_lha = bind("archive_read_support_format_lha", c.c_int, ptr)
    open_file = bind("archive_read_open_filename", c.c_int, ptr, c.c_char_p, c.c_size_t)
    next_header = bind("archive_read_next_header", c.c_int, ptr, c.POINTER(ptr))
    pathname = bind("archive_entry_pathname", c.c_char_p, ptr)
    filetype = bind("archive_entry_filetype", c.c_uint, ptr)
    size = bind("archive_entry_size", c.c_int64, ptr)
    read = bind("archive_read_data", c.c_ssize_t, ptr, ptr, c.c_size_t)
    close = bind("archive_read_free", c.c_int, ptr)
    handle = new()
    if not handle:
        raise ValueError("could not allocate LHA reader")
    try:
        if support_lha(handle) != 0 or open_file(handle, bytes(archive), 65536) != 0:
            raise ValueError("could not open vendor LHA")
        entry = ptr()
        for _ in range(2048):
            status = next_header(handle, c.byref(entry))
            if status == 1:
                return
            if status != 0:
                raise ValueError("vendor LHA header could not be read")
            try:
                member = PurePosixPath(pathname(entry).decode("ascii"))
            except UnicodeDecodeError:
                continue
            parts = member.parts
            if len(parts) < 3 or parts[0] != "erisalib" or ".." in parts:
                continue
            include = len(parts) == 3 and parts[1] == "Include" and member.suffix == ".h"
            source = parts[1:3] == ("Source", "ERISA") and "/".join(parts[3:]) in TRANSLATION_UNITS
            if not (include or source):
                continue
            length = size(entry)
            if not 0 < length <= 256 * 1024 or filetype(entry) != 0o100000:
                raise ValueError("unexpected SDK source member")
            target = output.joinpath(*parts[1:])
            target.parent.mkdir(parents=True, exist_ok=True)
            buf = c.create_string_buffer(length)
            if read(handle, buf, length) != length:
                raise ValueError("short SDK source member")
            with target.open("xb") as stream:
                stream.write(buf.raw)
        raise ValueError("too many files in SDK package")
    finally:
        close(handle)


def compile_oracle(archive, work, compiler, output):
    check_pin(archive, ARCHIVE_SHA256)
    adapter = Path(__file__).resolve().parent / "erisa_mio"
    compiler_version = subprocess.run([compiler, "--version"], check=True, timeout=10,
                                      capture_output=True, text=True).stdout.splitlines()[0]
    flags = ["-std=c++20", "-O2", "-march=x86-64", "-mtune=generic", "-ffp-contract=off",
             "-w", "-fpermissive", "-ffunction-sections", "-fdata-sections", "-D_DISABLE_ESL_NEW"]
    with tempfile.TemporaryDirectory(dir=work, prefix="erisa-mio-build-") as path:
        root = Path(path)
        extract_sources(archive, root)
        includes = root / "Include"
        array_header = includes / "eslarray.h"
        data = array_header.read_bytes()
        prefix, marker, suffix = data.partition(b"class\tEObjArray")
        if not marker:
            raise ValueError("expected dependent template in vendor source")
        array_header.write_bytes(prefix + marker + re.sub(rb"(?<![>.:])\b(m_nLength|GetAt)\b", rb"this->\1", suffix))
        types_header = includes / "eritypes.h"
        data = types_header.read_bytes()
        typedef = b"typedef\tsigned long int\t\t\tSDWORD ;"
        if data.count(typedef) != 1:
            raise ValueError("expected Win32 nominal 32-bit signed type")
        types_header.write_bytes(data.replace(typedef, b"typedef\tint32_t\t\t\tSDWORD ;"))
        sources = [root / "Source/ERISA" / rel for rel in TRANSLATION_UNITS]
        # The trailing VGA/image helpers in the 2005 portable matrix unit don't
        # compile and are outside the audio path. Leave its audio functions as-is.
        matrix = sources[-1]
        audio_source, marker, _image_source = matrix.read_bytes().partition(b"ESLError eriCopyImage")
        if not marker:
            raise ValueError("could not separate portable audio math from image helpers")
        matrix.write_bytes(audio_source)
        binary = root / "oracle-mio"
        subprocess.run([compiler, *flags, "-I", str(adapter), "-I", str(includes),
                        str(adapter / "oracle_mio.cc"), *(str(x) for x in sources),
                        "-Wl,--gc-sections", "-o", str(binary)],
                       check=True, cwd=root, stdin=subprocess.DEVNULL, timeout=120)
        with binary.open("rb") as origin, output.open("xb") as destination:
            shutil.copyfileobj(origin, destination)
        output.chmod(0o700)
    return dict(id=ORACLE_ID, package_url=ARCHIVE_URL, package_sha256=ARCHIVE_SHA256,
                executable_sha256=hash_file(output), compiler=compiler_version, flags=flags,
                adapter_sha256={x: hash_file(adapter / x) for x in ("oracle_mio.cc", "windows.h")})


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--source", type=Path, required=True, help="unmodified official erisa107e.lzh")
    p.add_argument("--work-root", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True, help="new output executable in private scratch")
    p.add_argument("--metadata", type=Path, required=True, help="new provenance JSON beside the executable")
    p.add_argument("--compiler", default="g++")
    a = p.parse_args()
    work = a.work_root.resolve(strict=True)
    if a.output.resolve() == a.metadata.resolve():
        p.error("executable and provenance need distinct paths")
    for target in (a.output.resolve(), a.metadata.resolve()):
        if not target.is_relative_to(work) or target.exists():
            p.error("build outputs must be new files inside the private work root")
    provenance = compile_oracle(a.source.resolve(strict=True), work, a.compiler, a.output.resolve())
    with a.metadata.open("x", encoding="utf-8") as stream:
        json.dump(provenance, stream, indent=2)
        stream.write("\n")
    print("Built private portable ERISA 1.07e audio oracle")


if __name__ == "__main__":
    main()
