#!/usr/bin/env python3
"""Inspect a Godot --export-pack ZIP, not an APK or proof of device support."""
import configparser
import sys
from pathlib import Path
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[4]
TABLE = "assets/codepages/cp932.tbl"


def inspect(path):
    with ZipFile(path) as pack:
        names = set(pack.namelist())
        required = {
            TABLE, "project.binary", ".godot/extension_list.cfg", "tools/yzk_codec.gdextension",
            "addons/urgal_core/platform/android_safe_area.gdc",
            "addons/urgal_core/platform/android_tree_grant.gdc",
            "addons/urgal_core/platform/android_java_value.gdc",
            "addons/urgal_core/vfs/urgal_resource_path.gdc",
            "scenes/adv_player.tscn.remap", "scripts/adv_player.gdc",
            "scripts/android_game_import.gdc", "scripts/android_import_screen.gdc",
            "scripts/cp932_decoder.gdc", "scripts/custom_font_profile.gdc",
            "scripts/native_android_insets.gdc", "assets/fonts/OFL.txt", "assets/fonts/NOTICE.txt",
        }
        if required - names:
            raise ValueError(f"Missing Android resources: {sorted(required - names)}")
        for name in names:
            lower = name.lower()
            if (lower.startswith(("assets/system/", "assets/movie/", "tests/", "tools/bin/linux/")) or
                    lower.endswith((".noa", ".csx", ".eri", ".mei", ".mio", ".pak", ".so", "staged_game_assets.sha256"))):
                raise ValueError(f"Unexpected game, test or native file in resource pack: {name}")
        if pack.testzip() or len(names) != len(pack.namelist()):
            raise ValueError("Damaged or duplicate resource entries")
        if pack.read(TABLE) != (ROOT / TABLE).read_bytes():
            raise ValueError("CP932 table differs from canonical source")
        if b"res://tools/yzk_codec.gdextension" not in pack.read(".godot/extension_list.cfg").splitlines():
            raise ValueError("Native codec registration missing")
        config = configparser.ConfigParser()
        config.read_string(pack.read("tools/yzk_codec.gdextension").decode())
        for mode in ("debug", "release"):
            if config["libraries"][f"android.{mode}.arm64"] != '"res://android/libs/arm64-v8a/libyzk_codec.so"':
                raise ValueError("Wrong ARM64 GDExtension target")
        config.read_string(pack.read("scenes/adv_player.tscn.remap").decode())
        scene = config["remap"]["path"].strip('"').removeprefix("res://")
        if scene not in names:
            raise ValueError("AdvPlayer scene remap has no target")
        print(f"PASS Android ARM64 resources: {len(names)} entries (ZIP only, not APK)")


if __name__ == "__main__":
    inspect(sys.argv[1])
