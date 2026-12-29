#!/usr/bin/env python3
"""Check the exported Godot debug APK; apksigner is a separate mandatory CI step."""
from hashlib import sha256
from pathlib import Path
import sys
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[4]
LIB = "lib/arm64-v8a/libyzk_codec.so"
TABLE = "assets/codepages/cp932.tbl"


def inspect(path, extension):
    expected = Path(extension).read_bytes()
    # ELF64, little endian, ET_DYN, EM_AARCH64.
    if (len(expected) < 64 or expected[:6] != b"\x7fELF\x02\x01" or
            expected[16:20] != b"\x03\x00\xb7\x00"):
        raise ValueError("Expected an ARM64 ELF shared library")
    with ZipFile(path) as apk:
        names = set(apk.namelist())
        if apk.testzip() or len(names) != len(apk.namelist()):
            raise ValueError("Damaged or duplicate APK entries")
        required = {"AndroidManifest.xml", "classes.dex", "assets/project.binary",
                    "assets/.godot/extension_list.cfg", "assets/tools/yzk_codec.gdextension",
                    "assets/addons/urgal_core/platform/android_safe_area.gdc",
                    "assets/addons/urgal_core/platform/android_tree_grant.gdc",
                    "assets/addons/urgal_core/platform/android_java_value.gdc",
                    "assets/addons/urgal_core/vfs/urgal_resource_path.gdc",
                    "assets/scripts/android_game_import.gdc", "assets/scripts/adv_player.gdc",
                    "assets/scripts/cp932_decoder.gdc", "assets/scripts/custom_font_profile.gdc",
                    "assets/scripts/native_android_insets.gdc", "assets/assets.sparsepck",
                    "assets/" + TABLE, LIB, "lib/arm64-v8a/libgodot_android.so"}
        if required - names:
            raise ValueError(f"Missing APK entries: {sorted(required - names)}")
        for name in names:
            lower = name.lower()
            if (lower.endswith((".noa", ".csx", ".eri", ".mei", ".mio", ".pak", ".keystore",
                                ".jks", "staged_game_assets.sha256")) or
                    lower.startswith(("assets/assets/system/", "assets/assets/movie/",
                                      "assets/tools/bin/linux/", "assets/tests/")) or
                    (lower.endswith(".so") and not lower.startswith("lib/arm64-v8a/"))):
                raise ValueError(f"Unexpected APK entry: {name}")
        if apk.read(LIB) != expected:
            raise ValueError("Packaged codec differs from this job's ARM64 build")
        if apk.read("assets/" + TABLE) != (ROOT / TABLE).read_bytes():
            raise ValueError("Noncanonical CP932 table")
        if b"res://tools/yzk_codec.gdextension" not in apk.read("assets/.godot/extension_list.cfg").splitlines():
            raise ValueError("Missing GDExtension registration")
        print(f"PASS Android APK structure: {len(names)} files; codec SHA256 {sha256(expected).hexdigest()}")


if __name__ == "__main__":
    inspect(*sys.argv[1:])
