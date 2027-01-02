#!/usr/bin/env python3
"""Build the small, entirely generated Android SAF witness and trusted manifest.

Use the already-built, pinned public Siglus fixture generator. Do not take a
game/archive path, scan installations, read private assets or build Rust here.
"""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import subprocess
import tempfile
import zipfile

MARKER = b"urgal-saf-witness-v1\n"
ETHORNELL_MARKER = b"urgal-saf-ethornell-v1\n"
ETHORNELL_ARC_SHA = "033cb94994a1878b261ee0f3591b35863e0e8afd5446019344c90b34c4ba8d39"
ETHORNELL_TONE_SHA = "2fffea1406534113711883b13680a38218a3ee9d61d1ef34ebd42a3496914e99"
NAMES = ("red_tile", "green_tile", "blue_tile")
COLORS = ((255, 0, 0), (0, 255, 0), (0, 0, 255))
PROBE = "probe/譜面 +%.txt"


def tile(rgb):
    r, g, b = rgb
    groups = 32 * 32 // 8
    return struct.pack("<BHHII", 0, 32, 32, 8 + groups * 25, 32 * 32 * 4) + (b"\xff" + bytes((b, g, r)) * 8) * groups


def fixture(generator):
    with tempfile.TemporaryDirectory(prefix="urgal-saf-generated-") as temp:
        root = Path(temp) / "raster"
        subprocess.run([str(generator.resolve(strict=True)), "--engine", "siglus_raster", "--out", str(root)],
                       check=True, timeout=30)
        expected = {"Scene.pck", "Gameexe.ini"}
        if {p.name for p in root.iterdir()} != expected:
            raise ValueError("unexpected generated raster inventory")
        files = {}
        for name in sorted(expected):
            path = root / name
            if path.is_symlink() or not path.is_file() or not 0 < path.stat().st_size <= 65536:
                raise ValueError("unexpected generated raster file")
            files[name] = path.read_bytes()
    for name, rgb in zip(NAMES, COLORS):
        files["g00/" + name + ".g00"] = tile(rgb)
    files["urgal-saf-witness-v1.txt"] = MARKER
    files["slot.txt"] = b"SOURCE"
    files["probe/empty.bin"] = b""
    probe = bytearray(8192)
    probe[:4] = b"PACK"
    probe[4096:4100] = b"SAF!"
    probe[-4:] = b"DONE"
    files[PROBE] = bytes(probe)
    return files


def ethornell_fixture(generator, tone):
    # Exact authored fixture from the ordinary native bridge, no installed
    # game archive is accepted. Only the pinned public synthetic tone.
    if (not tone.is_file() or tone.is_symlink() or tone.stat().st_size != 4630
            or hashlib.sha256(tone.read_bytes()).hexdigest() != ETHORNELL_TONE_SHA):
        raise ValueError("exact generated Ethornell test tone required")
    with tempfile.TemporaryDirectory(prefix="urgal-saf-generated-eth-") as temp:
        root = Path(temp) / "ethornell"
        subprocess.run([str(generator.resolve(strict=True)), "--fixture", str(root),
                        str(tone.resolve(strict=True)), "touch"], check=True, timeout=30)
        if {p.name for p in root.iterdir()} != {"system.arc"}:
            raise ValueError("unexpected generated BGI inventory")
        archive = root / "system.arc"
        if archive.is_symlink() or not archive.is_file() or archive.stat().st_size != 4990:
            raise ValueError("unexpected generated BGI length")
        data = archive.read_bytes()
        if hashlib.sha256(data).hexdigest() != ETHORNELL_ARC_SHA:
            raise ValueError("unexpected generated BGI hash")
    return {"urgal-saf-ethornell-v1.txt": ETHORNELL_MARKER, "system.arc": data, "slot.txt": b"SOURCE"}


def write_witness(files, out, ethornell=None):
    # Files in the ZIP are exclusively our generated payloads plus explicit
    # empty directories. The trusted manifest goes with the diagnostic APK,
    # not into a tree whose data is being validated.
    manifest = {
        "schema": 1,
        "files": {name: {"size": len(data), "sha256": hashlib.sha256(data).hexdigest()}
                  for name, data in sorted(files.items())},
    }
    if ethornell is not None:
        manifest["ethornell_files"] = {
            name: {"size": len(data), "sha256": hashlib.sha256(data).hexdigest()}
            for name, data in sorted(ethornell.items())
        }
    out.mkdir(parents=True, exist_ok=True)
    archive = out / "urgal-saf-witness.zip"
    trusted = out / "fixture_manifest.json"
    if any(path.exists() or path.is_symlink() for path in (archive, trusted)):
        raise FileExistsError("fixture output must be new")
    with zipfile.ZipFile(archive, "x", compression=zipfile.ZIP_DEFLATED) as zf:
        prefix = "urgal-saf-witness/"
        for directory in ("", "empty/", "g00/", "probe/"):
            info = zipfile.ZipInfo(prefix + directory, (1980, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = (0o40755 << 16) | 0x10
            zf.writestr(info, b"")
        for name, data in sorted(files.items()):
            info = zipfile.ZipInfo(prefix + name, (1980, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            zf.writestr(info, data, compress_type=zipfile.ZIP_DEFLATED)
        if ethornell is not None:
            prefix = "urgal-saf-ethornell/"
            info = zipfile.ZipInfo(prefix, (1980, 1, 1, 0, 0, 0))
            info.create_system = 3
            info.external_attr = (0o40755 << 16) | 0x10
            zf.writestr(info, b"")
            for name, data in sorted(ethornell.items()):
                info = zipfile.ZipInfo(prefix + name, (1980, 1, 1, 0, 0, 0))
                info.create_system = 3
                info.external_attr = 0o100644 << 16
                zf.writestr(info, data, compress_type=zipfile.ZIP_DEFLATED)
    with trusted.open("x", encoding="utf-8") as f:
        json.dump(manifest, f, sort_keys=True, separators=(",", ":"))
        f.write("\n")
    return archive, trusted


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--fixture-generator", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--ethornell-fixture-generator", type=Path)
    parser.add_argument("--ethornell-tone", type=Path)
    args = parser.parse_args()
    if bool(args.ethornell_fixture_generator) != bool(args.ethornell_tone):
        parser.error("supply both authored Ethornell generator and exact public tone")
    ethornell = (ethornell_fixture(args.ethornell_fixture_generator, args.ethornell_tone)
                 if args.ethornell_fixture_generator else None)
    archive, manifest = write_witness(fixture(args.fixture_generator), args.out, ethornell)
    print(f"Generated SAF witness: ZIP {archive.stat().st_size} bytes, manifest {manifest.stat().st_size} bytes")


if __name__ == "__main__":
    main()
