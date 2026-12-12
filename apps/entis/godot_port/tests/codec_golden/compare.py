#!/usr/bin/env python3
"""Run a pinned, independent ERI RGB witness and report differences, not asset bytes."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile

from inventory import MAX_ASSET, Span, media_info, noa_entries

ORACLE_ID = "official-entis-ericvt-cl-1.02-rgb-only"
ORACLE_BIN = "33b73c65a9ce851c95ee4e89bf791ee2233031f42e68c3ea5257db4ba7cbef4b"
ORACLE_PACKAGE = "400d9ad3a22d244f30cca975e656637756e614a01056a7e706fe5e8d96c68497"
ORACLE_SOURCE = "https://www.entis.jp/eridev/download/bin/ericvt.lzh"
WIBO_BIN = "13f86a2d618f0dbe67179d349625345eabf9b46450295cb4c904e49f6aff85af"


def digest(value):
    return hashlib.sha256(value).hexdigest()


def hash_file(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def check_pin(path, expected):
    if hash_file(path) != expected:
        raise ValueError(f"unexpected binary for {path.name}")


def read_bounded(path):
    with path.open("rb") as f:
        data = f.read(MAX_ASSET + 1)
        if not 0 < len(data) <= MAX_ASSET:
            raise ValueError("output is empty or exceeds size limit")
        return data


def canonicalize_bmp(data):
    if len(data) < 54 or data[:2] != b"BM":
        raise ValueError("not a BMP header")
    declared, offset, dib = struct.unpack_from("<I4xII", data, 2)
    width, height, planes, depth, compression = struct.unpack_from("<iiHHI", data, 18)
    if declared != len(data) or not 40 <= dib <= offset - 14 or offset > len(data):
        raise ValueError("invalid BMP header ranges")
    if width <= 0 or height == 0 or planes != 1 or depth not in (8, 24, 32) or compression != 0:
        raise ValueError("unsupported BMP representation")
    stride = ((width * depth + 31) // 32) * 4
    rows = abs(height)
    if stride * rows != len(data) - offset or width * rows * 3 > MAX_ASSET:
        raise ValueError("invalid BMP raster bounds")
    palette = None
    if depth == 8:
        count, = struct.unpack_from("<I", data, 46)
        count = min(256, count or (offset - 14 - dib) // 4)
        if not count or 14 + dib + count * 4 > offset:
            raise ValueError("invalid BMP palette")
        palette = [data[14 + dib + i * 4: 17 + dib + i * 4][::-1] for i in range(count)]
    rgb = bytearray(width * rows * 3)
    for y in range(rows):
        src = (rows - 1 - y if height > 0 else y) * stride + offset
        dst = y * width * 3
        if palette is not None:
            indexes = data[src:src + width]
            if max(indexes) >= len(palette):
                raise ValueError("index outside BMP palette")
            rgb[dst:dst + width * 3] = b"".join(palette[i] for i in indexes)
        else:
            step = depth // 8
            end = src + width * step
            rgb[dst:dst + width * 3:3] = data[src + 2:end:step]
            rgb[dst + 1:dst + width * 3:3] = data[src + 1:end:step]
            rgb[dst + 2:dst + width * 3:3] = data[src:end:step]
    return width, rows, depth, bytes(rgb)


def port_rgb(rgba, width, height):
    if width <= 0 or height <= 0 or width * height * 4 != len(rgba):
        raise ValueError("invalid port RGBA byte length")
    result = bytearray(width * height * 3)
    for ch in range(3):
        result[ch::3] = rgba[ch::4]
    return bytes(result)


def compare_values(a, b):
    if not len(a) == len(b) or not len(a) or len(a) % 3:
        raise ValueError("incompatible RGB byte lengths")
    changed_pixels, changed_channels, max_delta = 0, 0, 0
    if a != b:
        for i in range(0, len(a), 3):
            delta = [abs(a[j] - b[j]) for j in range(i, i + 3)]
            changed_pixels += any(delta)
            changed_channels += sum(x > 0 for x in delta)
            max_delta = max(max_delta, *delta)
    return dict(equal=a == b, pixels=len(a) // 3, differing_pixels=changed_pixels,
                differing_color_channels=changed_channels, max_channel_absolute_error=max_delta)


def export_case(root, archive, index, dest):
    path = (root / archive).resolve(strict=True)
    if not path.is_relative_to(root) or path.suffix != ".noa":
        raise ValueError("case archive must be an original NOA inside resource root")
    with path.open("rb") as f:
        blob = Span(f, 0, os.fstat(f.fileno()).st_size)
        entries = noa_entries(blob)
        if not 0 <= index < len(entries):
            raise ValueError("case media index outside archive")
        _name, kind, stored, encoding, unpacked = entries[index]
        if kind != "eri" or encoding != 0:
            raise ValueError("this witness accepts only raw, non-ERISAN ERI members")
        bounded = stored.sub(0, unpacked)
        metadata = media_info(bounded, kind, detail=False)["video"]
        with dest.open("xb") as out:
            bounded.dump(out)
    return hash_file(dest), metadata


def qualify_rgb(metadata, oracle_size, port_size):
    """Cannot treat a first-frame RGB export as an animation or alpha oracle."""
    width, signed_height = metadata["width"], metadata["signed_height"]
    height = abs(signed_height)
    stored = sum(metadata["stored_picture_kinds"].values())
    if (metadata["external_reference_marker"] or oracle_size != (width, height)
            or stored < 1 or metadata.get("declared_frames") != stored):
        return None
    if port_size != (width, height * stored):
        return None
    return "single_frame_rgb" if stored == 1 else "first_frame_rgb_only"


def verify_reference(expected, observed):
    """Check identical assets and reference observations; a known gap is not a pass."""
    if expected["schema"] != observed["schema"] or expected["oracle"] != observed["oracle"]:
        return ["oracle schema or provenance changed"]
    if expected["port"]["godot_sha256"] != observed["port"]["godot_sha256"]:
        return ["Godot executable pin changed"]
    keys = ("case", "input_sha256", "input_image", "oracle_status", "oracle_exit_code",
            "width", "height", "oracle_bmp_depth", "oracle_rgb_sha256", "comparison_scope",
            "compared", "port_status", "port_width", "port_height", "equal",
            "compared_port_rgb_sha256")
    if len(expected["evidence"]) != len(observed["evidence"]):
        return ["case count changed"]
    differences = []
    for want, got in zip(expected["evidence"], observed["evidence"], strict=True):
        mismatches = [key for key in keys if want.get(key) != got.get(key)]
        if mismatches:
            differences.append(f'{want["case"]}: {", ".join(mismatches)}')
    return differences


def capture_port(w, codec, godot, jobs):
    """Run the same native extension in an expendable asset-free Godot project."""
    w = w.resolve(strict=True)
    project = w / "project"
    (project / ".godot").mkdir(parents=True)
    (project / "project.godot").write_text('config_version=5\n[application]\nconfig/name="Codec golden witness"\n')
    (project / ".godot/extension_list.cfg").write_text("res://codec.gdextension\n")
    (project / "codec.gdextension").write_text(
        '[configuration]\nentry_symbol="yzk_codec_init"\ncompatibility_minimum="4.1"\n[libraries]\nlinux="res://libyzk_codec.so"\n')
    copied_library = project / "libyzk_codec.so"
    port_bin = hash_file(codec)
    shutil.copyfile(codec, copied_library)
    check_pin(copied_library, port_bin)
    env = dict(PATH=os.defpath, HOME=str(w), XDG_CACHE_HOME=str(w),
               XDG_CONFIG_HOME=str(w), XDG_DATA_HOME=str(w))
    plan_path, observations = w / "plan.json", w / "port-observations.json"
    plan_path.write_text(json.dumps(jobs), encoding="utf-8")
    adapter = Path(__file__).resolve().parent / "port_capture.gd"
    subprocess.run([str(godot.resolve()), "--headless", "--path", str(project), "--script", str(adapter),
                    "--", str(plan_path), str(observations)], check=True, cwd=w, env=env,
                   stdin=subprocess.DEVNULL, timeout=180)
    results = json.loads(read_bounded(observations))
    if len(results) != len(jobs):
        raise ValueError("port observations don't correspond to requested inputs")
    return port_bin, results


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--godot", type=Path, required=True)
    p.add_argument("--port-codec", type=Path, required=True, help="built port shared library, copied into an isolated Godot project")
    p.add_argument("--port-commit", required=True, help="base commit if using an uncommitted build")
    p.add_argument("--port-label", default="committed", help="use a distinct label for uncommitted candidates")
    p.add_argument("--game-root", type=Path, required=True)
    p.add_argument("--work-root", type=Path, required=True, help="writable, user-private scratch directory")
    p.add_argument("--wibo", type=Path, required=True)
    p.add_argument("--ericvt", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True, help="new metadata-only result file")
    cases = p.add_mutually_exclusive_group(required=True)
    cases.add_argument("--case", action="append", help="relative/noa/archive.noa:media_index")
    cases.add_argument("--committed-reference", action="store_true",
                       help="run and verify the committed metadata-only witness, including recorded no-output gaps")
    a = p.parse_args()
    reference = None
    if a.committed_reference:
        reference = json.loads(Path(__file__).with_name("reference_rgb_v2.json").read_text(encoding="utf-8"))
        a.case = [x["case"] for x in reference["evidence"]]
    original = a.game_root.resolve(strict=True)
    out = a.output.resolve()
    work = a.work_root.resolve(strict=True)
    if out.is_relative_to(original) or work.is_relative_to(original):
        p.error("work/output must not modify original resource files")
    if not re.fullmatch("[0-9a-f]{40}", a.port_commit) or len(a.case) > 64 or len(set(a.case)) != len(a.case):
        p.error("expected a full commit SHA and 1–64 unique cases")
    try:
        check_pin(a.ericvt, ORACLE_BIN)
        check_pin(a.wibo, WIBO_BIN)
    except ValueError as err:
        p.error(str(err))
    with tempfile.TemporaryDirectory(dir=work, prefix="codec-golden-rgb-") as scratch:
        w = Path(scratch)
        env = dict(PATH=os.defpath, HOME=scratch, XDG_CACHE_HOME=scratch,
                   XDG_CONFIG_HOME=scratch, XDG_DATA_HOME=scratch)
        evidence = []
        ports = []
        for n, case in enumerate(a.case):
            archive, index = case.rsplit(":", 1)
            source, output = w / f"{n}.eri", w / f"{n}.bmp"
            input_sha, video = export_case(original, archive, int(index), source)
            row = dict(case=case, input_sha256=input_sha, input_image=video,
                       oracle_status="no_output", compared=False)
            try:
                child = subprocess.run([str(a.wibo.resolve()), str(a.ericvt.resolve()), "-d",
                                        source.name, output.name], cwd=w, env=env,
                                       stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                       stderr=subprocess.DEVNULL, timeout=20)
                row["oracle_exit_code"] = child.returncode
                if child.returncode == 0 and output.is_file():
                    width, height, fmt, rgb = canonicalize_bmp(read_bounded(output))
                    row.update(oracle_status="decoded_rgb", width=width, height=height,
                               oracle_bmp_depth=fmt, oracle_rgb_sha256=digest(rgb))
                elif child.returncode:
                    row["oracle_status"] = "failed"
            except (ValueError, subprocess.TimeoutExpired):
                row["oracle_status"] = "failed"
            evidence.append(row)
            ports.append(dict(input=str(source), kind="eri", output=str(w / f"{n}.rgba")))
        port_bin, port_rows = capture_port(w, a.port_codec, a.godot, ports)
        for i, (row, got) in enumerate(zip(evidence, port_rows, strict=True)):
            row["port_status"] = "decoded_rgba" if got["ok"] else "failed"
            if not got["ok"]:
                row["port_failure"] = got.get("error", "?")
                continue
            port = port_rgb(read_bounded(Path(ports[i]["output"])), got["width"], got["height"])
            row.update(port_width=got["width"], port_height=got["height"], port_rgb_sha256=digest(port))
            if row["oracle_status"] != "decoded_rgb":
                continue
            scope = qualify_rgb(row["input_image"], (row["width"], row["height"]),
                                (got["width"], got["height"]))
            if scope is None:
                row["comparison_gap"] = "unqualified_geometry_or_frame_metadata"
                continue
            _, _, _, rgb = canonicalize_bmp(read_bounded(w / f"{i}.bmp"))
            first = port[:len(rgb)]
            row.update(compared=True, comparison_scope=scope, compared_port_rgb_sha256=digest(first),
                       **compare_values(rgb, first))
    report = dict(schema="entis.codec.qualified-witness.v2", oracle=dict(
        id=ORACLE_ID, package_url=ORACLE_SOURCE, package_sha256=ORACLE_PACKAGE,
        executable_sha256=ORACLE_BIN, wibo_sha256=WIBO_BIN,
        qualification="top-down interleaved RGB8 only, one frame per input; excludes alpha and audio"),
        port=dict(base_commit=a.port_commit, source_label=a.port_label, library_sha256=port_bin,
                  godot_sha256=hash_file(a.godot)),
        evidence=evidence, complete_corpus=False)
    with out.open("x", encoding="utf-8") as f:
        json.dump(report, f, indent=2)
        f.write("\n")
    passed = sum(x.get("equal", False) for x in evidence)
    gaps = sum(x["oracle_status"] == "no_output" for x in evidence)
    print(f"RGB exact match: {passed}/{len(evidence)}; legacy no-output gaps: {gaps}; complete corpus remains false")
    if reference:
        differences = verify_reference(reference, report)
        for difference in differences:
            print(f"Reference mismatch: {difference}")
        return bool(differences)
    return 0 if passed == len(evidence) else 1


if __name__ == "__main__":
    raise SystemExit(main())
