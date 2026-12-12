#!/usr/bin/env python3
"""Regenerate fixed original-SDK-format controls and verify their ordered hashes."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile

from compare import WIBO_BIN, check_pin, hash_file
from inventory import Span, sections, unique_table
from sweep_legacy_eri import oracle_eri, shape

HERE = Path(__file__).resolve().parent
FILTERS = (0, 1024, 2048)


def run(command, cwd, **kwargs):
    return subprocess.run(command, cwd=cwd, timeout=50, stdin=subprocess.DEVNULL, **kwargs)


def canonical_pixels(data, components):
    normalized = bytearray(len(data) // 4 * components)
    for i, j in enumerate((2, 1, 0, 3)[:components]):
        normalized[i::components] = data[j::4]
    return normalized


def playback(case, cfg, encoded, a, work):
    where = work / f"filter-{cfg}"
    where.mkdir()
    shutil.copyfile(encoded, where / "opening.mei")
    (where / "frame-plan.bin").write_bytes(struct.pack("<3I", cfg, 0, 7))
    result = run((a.wibo, a.oracle_player), where, capture_output=True, check=True)
    width, height = case["info"][4], abs(case["info"][5])
    fmt = case["info"][3]
    frame_bytes = width * height * 4
    if len(result.stdout) != 7 * (44 + 2 * frame_bytes):
        raise ValueError("unexpected vendor sequential capture length")
    rows, alpha = [], set()
    for i in range(7):
        offset = i * (44 + 2 * frame_bytes)
        version, cursor, w, h, bpp, pitch, actual_fmt, flags, _, _, cpu = struct.unpack_from(
            "<11I", result.stdout, offset)
        if (version, cursor, w, h, bpp, pitch, actual_fmt, flags, cpu) != (
                2, i, width, height, 32, width * 4, fmt, cfg | 1, 26):
            raise ValueError("unexpected SDK sequential image or CPU profile")
        offset += 44
        display = result.stdout[offset:offset + frame_bytes]
        reference = result.stdout[offset + frame_bytes:offset + 2 * frame_bytes]
        components = 4 if fmt & 0x04000000 else 3
        if components == 4:
            alpha.update(display[3::4])
        rows.append(dict(index=i,
                         display=hashlib.sha256(canonical_pixels(display, components)).hexdigest(),
                         reference=hashlib.sha256(canonical_pixels(reference, components)).hexdigest(),
                         format=fmt))
    return dict(frames=rows, alpha_levels=len(alpha))


def port_project(a, work):
    project = work / "codec-project"
    (project / "scripts").mkdir(parents=True)
    (project / ".godot").mkdir()
    (project / "project.godot").write_text('config_version=5\n[application]\nconfig/name="SDK format witness"\n')
    (project / ".godot/extension_list.cfg").write_text("res://codec.gdextension\n")
    (project / "codec.gdextension").write_text(
        '[configuration]\nentry_symbol="yzk_codec_init"\ncompatibility_minimum="4.1"\n'
        '[libraries]\nlinux="res://libyzk_codec.so"\n')
    shutil.copyfile(a.port_codec, project / "libyzk_codec.so")
    shutil.copyfile(HERE.parent.parent / "scripts/mei_group_decoder.gd",
                    project / "scripts/mei_group_decoder.gd")
    return project


def verify_port(a, encoded, project, work, witness, flags):
    width, height = witness["info"][4], abs(witness["info"][5])
    layout = witness["info"][8]
    alpha = bool(witness["info"][3] & 0x04000000)
    blocks = (16 if alpha else 12) if layout == 0x40404 else (10 if alpha else 6)
    coefficients = ((width + 15) // 16) * ((height + 15) // 16) * blocks * 64
    check = work / f"checks-{flags}.json"
    check.write_text(json.dumps(dict(width=width, height=height, coefficients=coefficients, alpha=alpha,
                                     frames=witness["profiles"][str(flags)]["frames"])))
    env = dict(PATH=os.defpath, HOME=str(project), XDG_CACHE_HOME=str(project),
               XDG_CONFIG_HOME=str(project), XDG_DATA_HOME=str(project))
    run((a.godot, "--headless", "--audio-driver", "Dummy", "--path", project, "--script",
         HERE / "verify_sdk_dct_profile.gd", "--", encoded, check, str(flags)),
        project, env=env, check=True)


def main():
    arg = argparse.ArgumentParser(description=__doc__)

    def path(s):
        return Path(s).resolve(strict=True)

    for key in ("wibo", "generator", "oracle-player", "oracle-eri", "work-root"):
        arg.add_argument(f"--{key}", required=True, type=path)
    arg.add_argument("--godot", type=path)
    arg.add_argument("--port-codec", type=path)
    a = arg.parse_args()
    if bool(a.godot) != bool(a.port_codec):
        arg.error("--godot and --port-codec must be provided together")
    check_pin(a.wibo, WIBO_BIN)
    matrix = json.loads((HERE / "reference_sdk_formats_v1.json").read_text())["cases"]
    with tempfile.TemporaryDirectory(dir=a.work_root, prefix="original-sdk-matrix-") as tmp:
        scratch = Path(tmp)
        project = port_project(a, scratch) if a.port_codec else None
        for expected in matrix:
            name, case_id = expected["name"], expected["id"]
            work = scratch / f"case-{case_id:02d}"
            work.mkdir()
            (work / "sdk-profile.bin").write_bytes(struct.pack("<I", case_id))
            authored = run((a.wibo, a.generator), work, capture_output=True)
            if (authored.returncode != expected["writer_exit"]
                    or authored.stderr.decode("utf-8").strip() != name):
                raise ValueError(f"{name}: author result changed")
            encoded = work / "sdk-generated-media"
            if authored.returncode:
                if encoded.exists():
                    raise ValueError(f"{name}: refused author created media")
                print(f"{name}: original encoder refused at initialize")
                continue
            if hash_file(encoded) != expected["sha256"]:
                raise ValueError(f"{name}: SDK-authored asset changed")
            with encoded.open("rb") as src:
                span = Span(src, 0, encoded.stat().st_size)
                root = unique_table(span, 64)
                info = unique_table(root["Header"])["ImageInf"].unpack("<IIIIiiIIIIIIIIIII")
                pictures = [dict(tag=tag, flags=body.read(1, 1)[0], bytes=body.size)
                            for tag, body in sections(root["Stream"]) if tag in ("ImageFrm", "DiffeFrm")]
                if list(info) != expected["info"] or pictures != expected["pictures"]:
                    raise ValueError(f"{name}: format or frame-level flags changed")
                if "still_rgb_sha256" in expected:
                    metadata, count = shape(span)
            if "still_rgb_sha256" in expected:
                hashes, _ = oracle_eri(work, encoded, metadata, count, a.wibo, a.oracle_eri)
                if hashes != expected["still_rgb_sha256"]:
                    raise ValueError(f"{name}: original still output changed")
            else:
                for flags in FILTERS:
                    if playback(expected, flags, encoded, a, work) != expected["profiles"][str(flags)]:
                        raise ValueError(f"{name}: original picture hashes changed for flags={flags}")
                    if project and expected["implemented_control"]:
                        verify_port(a, encoded, project, work, expected, flags)
            print(f"{name}: independent authored/decode witness exact")


if __name__ == "__main__":
    main()
