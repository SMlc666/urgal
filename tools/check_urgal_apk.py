#!/usr/bin/env python3
"""Inspect the actual unified APK, not an export preset or a loose build."""
from hashlib import sha256
from pathlib import Path
import sys
import struct
from xml.etree import ElementTree
from zipfile import ZipFile
from stage_android_font import FILE, LICENSE, verify

ROOT = Path(__file__).resolve().parents[1]
ENTIS = "engines/entis_gls/generated/"
LIBS = {
    "liburgal_native.so": "native/bin/android/arm64-v8a/liburgal_native.so",
    "libyzk_codec.so": "apps/entis/godot_port/android/libs/arm64-v8a/libyzk_codec.so",
}
EXTENSIONS = ("urgal.gdextension", ENTIS + "tools/yzk_codec.gdextension")
PROTECTED = (".noa", ".pak", ".bmp", ".csx", ".eri", ".mei", ".mio", ".adp",
             ".exe", ".mpg", ".bgm", ".sav", ".keystore", ".jks", ".zip", ".7z")


def check_manifest(path):
    manifest = ElementTree.parse(path).getroot()
    android = "{http://schemas.android.com/apk/res/android}"
    app = manifest.find("application")
    if (manifest.get("package") != "org.urgal.player.lettertiming" or app is None or
            app.get(android + "debuggable") != "true" or app.get(android + "allowBackup") != "false"):
        raise ValueError("Expected org.urgal.player.lettertiming debug app with backup disabled")
    permissions = {node.get(android + "name") for node in manifest
                   if node.tag.startswith("uses-permission")}
    print("Manifest: org.urgal.player.lettertiming, debug, no backup; requested permissions:", permissions)
    if permissions:
        raise ValueError(f"Preview must not request permissions: {permissions}")
    for provider in app.findall("provider"):
        for authority in provider.get(android + "authorities", "").split(";"):
            if not authority.startswith("org.urgal.player.lettertiming."):
                raise ValueError("Provider authority must be scoped to the preview app")


def check_elf(name, elf):
    if len(elf) < 64 or elf[:6] != b"\x7fELF\x02\x01" or elf[16:20] != b"\x03\x00\xb7\x00":
        raise ValueError(f"Not a little-endian ARM64 shared object: {name}")
    offset, = struct.unpack_from("<Q", elf, 32)
    stride, count = struct.unpack_from("<HH", elf, 54)
    if stride != 56 or not count or offset + count * stride > len(elf):
        raise ValueError(f"Invalid program header: {name}")
    loads = 0
    for i in range(count):
        kind, _, pos, addr, _, size, _, alignment = struct.unpack_from("<IIQQQQQQ", elf, offset + i * stride)
        if kind == 1:
            loads += 1
            if alignment < 16384 or (addr - pos) % 16384 or pos + size > len(elf):
                raise ValueError(f"Invalid or unaligned 16 KiB PT_LOAD: {name}")
    if not loads:
        raise ValueError(f"No PT_LOAD in {name}")
    print(f"{name}: ARM64, {loads} aligned load segments, SHA-256 {sha256(elf).hexdigest()}")


def inspect(path, manifest, template, root=ROOT):
    check_manifest(manifest)
    with ZipFile(path) as apk:
        names = set(apk.namelist())
        if apk.testzip() or len(names) != len(apk.namelist()):
            raise ValueError("Corrupted or duplicate zip entry")
        required = {"AndroidManifest.xml", "classes.dex", "assets/project.binary",
                    "assets/.godot/extension_list.cfg", "assets/assets.sparsepck",
                    "assets/assets/codepages/cp932.tbl", "lib/arm64-v8a/libgodot_android.so",
                    "assets/core/launcher/urgal_launcher.gdc",
                    "assets/core/launcher/mobile/library.gdc", "assets/core/launcher/mobile/session.gdc",
                    "assets/core/launcher/mobile/rhythm_recovery.gdc",
                    "assets/engines/kogado_hy/hy_pe_forms.gdc",
                    "assets/engines/kogado_hy/main_player.gdc", "assets/" + ENTIS + "hosted_player.gdc",
                    "assets/" + ENTIS + "scripts/android_game_import.gdc",
                    "assets/" + ENTIS + "scripts/adv_player.gdc"}
        required.update(("assets/" + FILE, "assets/" + LICENSE, "assets/core/launcher/mobile/font_panel.gdc",
                         "assets/addons/urgal_core/text/game_fonts.gdc"))
        required.update("assets/" + item for item in EXTENSIONS)
        required.update("lib/arm64-v8a/" + item for item in LIBS)
        if required - names:
            raise ValueError(f"Missing files: {sorted(required - names)}")
        for name in names:
            lower = name.lower()
            if (lower.endswith(PROTECTED) or lower.startswith(("assets/tests/", "assets/apps/entis/",
                    "assets/native/bin/linux/", "assets/tools/")) or
                    (lower.endswith(".so") and not lower.startswith("lib/arm64-v8a/"))):
                raise ValueError(f"Unexpected APK entry: {name}")
        if apk.read("assets/assets/codepages/cp932.tbl") != (root / "assets/codepages/cp932.tbl").read_bytes():
            raise ValueError("Wrong CP932 table")
        verify(apk.read("assets/" + FILE), apk.read("assets/" + LICENSE))
        print("APK contains the exact Noto Sans CJK JP 2.004 face, copyright and OFL 1.1")
        registrations = apk.read("assets/.godot/extension_list.cfg").decode().splitlines()
        if sorted(registrations) != sorted("res://" + item for item in EXTENSIONS):
            raise ValueError(f"Unexpected extension list: {registrations}")
        prefix = "lib/arm64-v8a/"
        with ZipFile(template) as official:
            stock = {item for item in official.namelist() if item.startswith(prefix) and item.endswith(".so")}
            if {item for item in names if item.endswith(".so")} != stock | {prefix + item for item in LIBS}:
                raise ValueError("Unexpected native library set")
            for item in sorted(stock):
                binary = apk.read(item)
                if binary != official.read(item):
                    raise ValueError(f"Modified template library: {item}")
                check_elf(item, binary)
        for lib, source in LIBS.items():
            elf = (root / source).read_bytes()
            check_elf(lib, elf)
            if apk.read("lib/arm64-v8a/" + lib) != elf:
                raise ValueError(f"Packaged library differs from build: {lib}")
        print(f"PASS unified APK: {len(names)} entries, both extensions registered")


if __name__ == "__main__":
    inspect(*sys.argv[1:])
