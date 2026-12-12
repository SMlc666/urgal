#!/usr/bin/env python3
"""Build a namespaced Entis player overlay for the root Godot project."""
import argparse
import hashlib
import re
import sys
import tempfile
from pathlib import Path

from prepare_entis import ROOT, require_local, stage_tree

PORT = ROOT / "apps/entis/godot_port"
TARGET = ROOT / "engines/entis_gls/generated"
PREFIX = "res://" + TARGET.relative_to(ROOT).as_posix() + "/"
STATIC = {
    "assets/fonts/EntisCJKSymbols-Regular.otf",
    "assets/fonts/NOTICE.txt",
    "assets/fonts/OFL.txt",
    "platform/android/art/entis_icon.svg",
}
REF = re.compile(r'''(["'])res://((?:scripts|shaders|assets/fonts|platform/android/art)/[^"']+)\1''')


def collect(out, linux_codec):
    # Follow the player dependency graph, never the whole project or game directory.
    pending = set(STATIC)
    pending.add("scripts/adv_player.gd")
    covered = set()

    def rewrite(match):
        name = match[2]
        pending.add(name)
        return match[1] + PREFIX + name + match[1]

    def write(name, data):
        target = out / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)

    while pending:
        name = pending.pop()
        if name in covered:
            continue
        if name not in STATIC and (
            not re.fullmatch(r"scripts/[a-z0-9_]+\.gd|shaders/[a-z0-9_]+\.gdshader(?:inc)?", name)
            or name == "scripts/entis_urgal_engine.gd"
        ):
            raise ValueError(f"Unsupported Entis dependency: {name}")
        covered.add(name)
        src = PORT / name
        require_local(src)
        data = src.read_bytes()
        if name not in STATIC:
            data = REF.sub(rewrite, data.decode("utf-8")).encode("utf-8")
        write(name, data)

    wrapper = ROOT / "tools/entis_hosted_player.gd.in"
    require_local(wrapper)
    write("hosted_player.gd", wrapper.read_text(encoding="utf-8").replace(
        "res://scripts/adv_player.gd", PREFIX + "scripts/adv_player.gd").encode("utf-8"))

    if linux_codec:
        # The small UrgalEntisCodec only probes files. Use the actual built
        # extension for media and Cotomi; never stage an unverified library.
        library = PORT / "tools/bin/linux/libyzk_codec.so"
        manifest = library.parent / "SHA256SUMS"
        extension = PORT / "tools/yzk_codec.gdextension"
        for path in (library, manifest, extension):
            require_local(path)
        data = library.read_bytes()
        digest = hashlib.sha256(data).hexdigest()
        if f"{digest}  {library.name}" not in manifest.read_text().splitlines():
            raise ValueError("Linux YzkCodec does not match its build manifest")
        write("tools/bin/linux/libyzk_codec.so", data)
        config = extension.read_text(encoding="utf-8").splitlines()
        declaration = "\n".join(line.replace("res://tools/bin/linux/", PREFIX + "tools/bin/linux/")
                                for line in config if not line.startswith("android."))
        write("tools/yzk_codec.gdextension", (declaration + "\n").encode("utf-8"))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--linux-codec", action="store_true", help="stage the built Linux YzkCodec")
    options = parser.parse_args()
    require_local(TARGET)
    with tempfile.TemporaryDirectory(dir=TARGET.parent, prefix=".entis-deps-") as directory:
        build = Path(directory)
        collect(build, options.linux_codec)
        stage_tree(build, TARGET, options.check, "Entis player", "prepare_entis_player.py")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as exc:
        sys.exit(str(exc))
