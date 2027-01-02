#!/usr/bin/env python3
"""Inspect the actual unified APK, not an export preset or a loose build."""
import argparse
import json
from hashlib import sha256
from pathlib import Path
import struct
from xml.etree import ElementTree
from zipfile import ZipFile
from stage_android_font import FILE, LICENSE, verify
from android_saf_probe.stage_fixture import ETHORNELL_ARC_SHA, ETHORNELL_MARKER

ROOT = Path(__file__).resolve().parents[1]
ENTIS = "engines/entis_gls/generated/"
LIBS = {
    "liburgal_native.so": "native/bin/android/arm64-v8a/liburgal_native.so",
    "libyzk_codec.so": "apps/entis/godot_port/android/libs/arm64-v8a/libyzk_codec.so",
}
OPTIONAL_LIBS = {
    "liburgal_siglus_core.so": "native/bin/android/arm64-v8a/liburgal_siglus_core.so",
    "liburgal_ethornell_core.so": "native/bin/android/arm64-v8a/liburgal_ethornell_core.so",
}
EXTENSIONS = ("urgal.gdextension", ENTIS + "tools/yzk_codec.gdextension")
SAF = "assets/diagnostics/android_saf_probe/"
PROTECTED = (".noa", ".pak", ".arc", ".bmp", ".csx", ".eri", ".mei", ".mio", ".adp",
             ".exe", ".mpg", ".bgm", ".sav", ".keystore", ".jks", ".zip", ".7z")


def check_manifest(path, perf=False, saf=False, ethornell_preview=False):
    if sum((perf, saf, ethornell_preview)) > 1:
        raise ValueError("diagnostic modes are mutually exclusive")
    package = "org.urgal.player.preview" + (".perf" if perf else ".saf" if saf else ".ethornell" if ethornell_preview else "")
    manifest = ElementTree.parse(path).getroot()
    android = "{http://schemas.android.com/apk/res/android}"
    app = manifest.find("application")
    if (manifest.get("package") != package or app is None or
            app.get(android + "debuggable") != "true" or app.get(android + "allowBackup") != "false"):
        raise ValueError(f"Expected {package} debug app with backup disabled")
    permissions = {node.get(android + "name") for node in manifest
                   if node.tag.startswith("uses-permission")}
    allowed_permissions = {"android.permission.INTERNET"}
    print(f"Manifest: {package}, debug, no backup; requested permissions:", permissions)
    unexpected = permissions - allowed_permissions
    if unexpected:
        raise ValueError(f"Preview requested disallowed permissions: {unexpected}")
    if "android.permission.INTERNET" not in permissions:
        raise ValueError(f"Preview manifest missing required android.permission.INTERNET: {permissions}")
    for provider in app.findall("provider"):
        for authority in provider.get(android + "authorities", "").split(";"):
            if (not authority.startswith(package + ".") or
                    (not perf and not saf and not ethornell_preview and authority.startswith(
                        ("org.urgal.player.preview.perf.", "org.urgal.player.preview.saf.",
                         "org.urgal.player.preview.ethornell.")))):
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


def inspect(path, manifest, template, root=ROOT, *, perf=False, saf_manifest=None, ethornell_preview=False):
    check_manifest(manifest, perf, saf_manifest is not None, ethornell_preview)
    with ZipFile(path) as apk:
        names = set(apk.namelist())
        if apk.testzip() or len(names) != len(apk.namelist()):
            raise ValueError("Corrupted or duplicate zip entry")
        required = {"AndroidManifest.xml", "classes.dex", "assets/project.binary",
                    "assets/.godot/extension_list.cfg", "assets/assets.sparsepck",
                    "assets/assets/codepages/cp932.tbl", "lib/arm64-v8a/libgodot_android.so",
                    "assets/core/launcher/urgal_launcher.gdc",
                    "assets/core/launcher/mobile/library.gdc", "assets/core/launcher/mobile/session.gdc",
                                        "assets/engines/builtin_launcher.gdc", "assets/engines/kogado_hy/mobile/overlay.gdc",
                    "assets/engines/kogado_hy/mobile/rhythm_recovery.gdc",
                    "assets/addons/urgal_core/platform/android_tree_grant.gdc",
                    "assets/addons/urgal_core/platform/android_java_value.gdc",
                    "assets/addons/urgal_core/platform/android_safe_area.gdc",
                    "assets/engines/kogado_hy/hy_pe_forms.gdc",
                    "assets/engines/kogado_hy/main_player.gdc",
                    "assets/engines/kogado_hy/hy_surface_renderer.gdc",
                    "assets/engines/kogado_hy/profiles/sr_subwin.gdc",
                    "assets/addons/urgal_core/render/urgal_framebuffer.gdc", "assets/" + ENTIS + "hosted_player.gdc",
                    "assets/engines/entis_gls/profiles/yosuga_hosted_player.gdc",
                    "assets/" + ENTIS + "scripts/android_game_import.gdc",
                    "assets/" + ENTIS + "scripts/adv_player.gdc"}
        required.update(("assets/" + FILE, "assets/" + LICENSE, "assets/core/launcher/mobile/font_panel.gdc",
                         "assets/core/launcher/mobile/cover_cache.gdc",
                         "assets/core/launcher/mobile/cover_search.gdc",
                         "assets/core/launcher/mobile/filter_panel.gdc",
                         "assets/addons/urgal_core/render/filters/filter_catalog.gdc",
                         "assets/addons/urgal_core/render/filters/mpv_hook_parser.gdc",
                         "assets/addons/urgal_core/render/filters/mpv_hook_transpiler.gdc",
                         "assets/addons/urgal_core/render/filters/post_filter_chain.gdc",
                         "assets/addons/urgal_core/render/filters/post_filter_host.gdc",
                         "assets/addons/urgal_core/render/render_backend.gdc",
                         "assets/addons/urgal_core/render/filters/mpv_hook_compute_transpiler.gdc",
                         "assets/addons/urgal_core/render/filters/rd_compute_filter.gdc",
                         "assets/addons/urgal_core/render/filters/shaders/vnsr/vnsr-c08-x2.mpv.txt",
                         "assets/addons/urgal_core/render/filters/shaders/vnsr-mrt/vnsr-c08-x2.mpv.txt",
                         "assets/addons/urgal_core/render/filters/shaders/vnsr-mrt/vnsr-c12-x2.mpv.txt",
                         "assets/addons/urgal_core/render/filters/shaders/vnsr-mrt/vnsr-c16-x2.mpv.txt",
                         "assets/addons/urgal_core/render/filters/shaders/vnsr/LICENSE.txt",
                         "assets/addons/urgal_core/render/filters/shaders/anime4k/Anime4K_Clamp_Highlights.mpv.txt",
                         "assets/addons/urgal_core/render/filters/shaders/anime4k/LICENSE.txt",
                         "assets/addons/urgal_core/text/game_fonts.gdc"))
        required.update("assets/" + item for item in EXTENSIONS)
        required.update("lib/arm64-v8a/" + item for item in LIBS)
        ethornell_saf = False
        required.update(("assets/addons/urgal_core/platform/urgal_android_documents.gdc",
                         "assets/addons/urgal_core/platform/urgal_document_read_provider.gdc"))
        if saf_manifest is not None:
            required.update(SAF + name for name in ("read_provider.gdc", "android_documents.gdc",
                            "witness.gdc", "screen.gdc", "fixture_manifest.json"))
            required.add("lib/arm64-v8a/liburgal_siglus_core.so")
            if not ({SAF + "screen.tscn", SAF + "screen.tscn.remap"} & names):
                raise ValueError("Missing standalone SAF debug scene")
            trusted = Path(saf_manifest).read_bytes()
            if len(trusted) > 16384 or apk.read(SAF + "fixture_manifest.json") != trusted:
                raise ValueError("Wrong packaged trusted SAF fixture manifest")
            fixture = json.loads(trusted)
            ethornell_saf = "ethornell_files" in fixture
            if ethornell_saf:
                eth_files = fixture["ethornell_files"]
                expected_eth = {
                    "system.arc": {"size": 4990, "sha256": ETHORNELL_ARC_SHA},
                    "slot.txt": {"size": 6, "sha256": sha256(b"SOURCE").hexdigest()},
                    "urgal-saf-ethornell-v1.txt": {"size": len(ETHORNELL_MARKER),
                                                  "sha256": sha256(ETHORNELL_MARKER).hexdigest()},
                }
                if eth_files != expected_eth:
                    raise ValueError("Invalid packaged Ethornell witness manifest")
                required.add("lib/arm64-v8a/liburgal_ethornell_core.so")
        elif any(name.startswith(SAF) for name in names):
            raise ValueError("SAF debug files leaked into ordinary export")
        if ethornell_preview:
            required.update(("lib/arm64-v8a/liburgal_ethornell_core.so",
                             "assets/engines/ethornell/ethornell_engine.gdc",
                             "assets/addons/urgal_core/engine/urgal_native_core_support.gdc",
                             "assets/addons/urgal_core/render/urgal_affine_rd_renderer.gdc"))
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
        active_optional = {
            lib: source
            for lib, source in OPTIONAL_LIBS.items()
            if (root / source).is_file() or (prefix + lib) in names
        }
        if ("liburgal_ethornell_core.so" in active_optional) != (ethornell_saf or ethornell_preview):
            raise ValueError("Ethornell core belongs only to the separate SAF witness or playable preview")
        if ethornell_preview and "liburgal_siglus_core.so" in active_optional:
            raise ValueError("Ethornell playable preview must not inherit the Siglus packaging lane")
        with ZipFile(template) as official:
            stock = {item for item in official.namelist() if item.startswith(prefix) and item.endswith(".so")}
            expected_libs = stock | {prefix + item for item in LIBS} | {prefix + item for item in active_optional}
            if {item for item in names if item.endswith(".so")} != expected_libs:
                raise ValueError("Unexpected native library set")
            for item in sorted(stock):
                binary = apk.read(item)
                if binary != official.read(item):
                    raise ValueError(f"Modified template library: {item}")
                check_elf(item, binary)
        for lib, source in LIBS.items():
            elf = (root / source).read_bytes()
            check_elf(lib, elf)
            if lib == "liburgal_native.so" and b"partial_alpha_rgba\x00" not in elf:
                raise ValueError("ARM64 Urgal native renderer API is missing")
            if apk.read(prefix + lib) != elf:
                raise ValueError(f"Packaged library differs from build: {lib}")
        for lib, source in active_optional.items():
            build_path = root / source
            if not build_path.is_file():
                raise ValueError(f"Optional library packaged in APK but missing build artifact: {source}")
            elf = build_path.read_bytes()
            check_elf(lib, elf)
            if b"urgal_core_get_api\x00" not in elf:
                raise ValueError(f"ARM64 native core C ABI entry urgal_core_get_api is missing: {lib}")
            if apk.read(prefix + lib) != elf:
                raise ValueError(f"Packaged optional library differs from build: {lib}")
        print(f"PASS unified APK: {len(names)} entries, both extensions registered")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk")
    parser.add_argument("manifest")
    parser.add_argument("template")
    diagnostic = parser.add_mutually_exclusive_group()
    diagnostic.add_argument("--perf", action="store_true", help="require the side-by-side performance package")
    diagnostic.add_argument("--saf-manifest", type=Path, help="require the separate SAF diagnostic and exact generated manifest")
    diagnostic.add_argument("--ethornell-preview", action="store_true",
                            help="require the separate ordinary Ethornell SAF playable preview")
    args = parser.parse_args()
    inspect(args.apk, args.manifest, args.template, perf=args.perf, saf_manifest=args.saf_manifest,
            ethornell_preview=args.ethornell_preview)
