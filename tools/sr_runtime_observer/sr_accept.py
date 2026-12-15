#!/usr/bin/env python3
"""Private SR Wine witness. Stdlib + Pillow on live hosts, no network."""
import argparse
import ctypes as ct
import array
import collections
import hashlib
import json
import os
from pathlib import Path
import re
import selectors
import shutil
import subprocess as sp
import sys
import tempfile
import time
from pcm_summary import MixerSummary

EXE_SHA = "2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f"
NEUTRAL = "eaba6ae949319077faedf611d98707126ff8a584664f98c534d4f76af75f6455"
HOVER = "da2604ec1a8fbaf5df70d88934368057c8ec453bac60ecdfeb8b53de5128dc6b"
PRESSED = "5cc184c9f5821a4b4f48bd888c4739598268f8eba0fcae4bd024d7022f6a12a6"
STATIC = ("d8bed44223dbd0f72b278cfafad16672b6b781411776884d15ba59c2c92b83fa",
          "2d081bf0f3798db43540002ee48f69528f419bad004a1a61540e249fd274cb1c")
BUTTONS = ("f2e008bdc45439eb72aad4d3d6ea921e147adf782cccc30e7ba98a17b066ab4a",
           "cff68e2d6a3c54cb2ecb3eff6a51c850ed0aeb9a43f3017f7e3827d52b9038d6",
           "4acb8932871b7753ffe4a00f53290d559768feba12132b6fe5daeaf1e220b7a4")
MAX_EVENTS = 5000
MAX_BYTES = 8 * 1024 * 1024
MAX_WINE = 48 * 1024 * 1024
MAX_LINE = 8192
RGB565 = re.compile(r"[0-9a-f]{64}")

def rgb565(image):
    pixels = image.convert("RGB")
    stream = pixels.get_flattened_data() if hasattr(pixels, "get_flattened_data") else pixels.getdata()
    words = array.array("H", (((r & 248) << 8) | ((g & 252) << 3) | (b >> 3) for r, g, b in stream))
    if sys.byteorder != "little":
        words.byteswap()
    return hashlib.sha256(words.tobytes()).hexdigest()

class XImage(ct.Structure):
    _fields_ = [(k, ct.c_int) for k in ("width","height","xoffset","format")] + [
        ("data",ct.c_void_p)] + [(k, ct.c_int) for k in (
         "byte_order","bitmap_unit","bitmap_bit_order","bitmap_pad","depth",
         "bytes_per_line","bits_per_pixel")] + [(k,ct.c_ulong) for k in (
         "red_mask","green_mask","blue_mask")]


def _bind_image_api(api):
    api.XOpenDisplay.argtypes = [ct.c_char_p]
    api.XOpenDisplay.restype = ct.c_void_p
    api.XDefaultRootWindow.argtypes = [ct.c_void_p]
    api.XDefaultRootWindow.restype = ct.c_ulong
    api.XGetImage.argtypes = [ct.c_void_p, ct.c_ulong, ct.c_int, ct.c_int,
                              ct.c_uint, ct.c_uint, ct.c_ulong, ct.c_int]
    api.XGetImage.restype = ct.POINTER(XImage)
    api.XDestroyImage.argtypes = [ct.POINTER(XImage)]
    api.XCloseDisplay.argtypes = [ct.c_void_p]


def _grab565(api, d, drawable, x, y, width, height):
    from PIL import Image
    img = api.XGetImage(d, drawable, x,y,width,height,ct.c_ulong(-1),2)
    if not img:
        raise ValueError("no_test_image")
    try:
        h = img.contents
        if ((h.width,h.height,h.bits_per_pixel,h.byte_order,h.red_mask,h.green_mask,h.blue_mask)
                != (width,height,16,0,0xF800,0x07E0,0x001F) or not h.data
                or not width * 2 <= h.bytes_per_line <= width * 2 + 8):
            raise ValueError("unexpected_x11_visual")
        buf = ct.string_at(h.data, h.bytes_per_line * height)
        return Image.frombytes("RGB", (width,height), buf, "raw", "BGR;16",h.bytes_per_line,1)
    finally:
        api.XDestroyImage(img)


def grab16(display, x, y, width, height):
    # Pillow's XCB grab path can reject non-24-bit X visuals. Query only the
    # visible client rectangle on this newly created test display.
    api = ct.CDLL("libX11.so.6")
    _bind_image_api(api)
    d = api.XOpenDisplay(display.encode("ascii"))
    if not d:
        raise ValueError("cannot_open_test_display")
    try:
        return _grab565(api, d, api.XDefaultRootWindow(d), x, y, width, height)
    finally:
        api.XCloseDisplay(d)


def title_regions(image):
    return [rgb565(image.crop(box)) for box in ((22, 88, 247, 475), (350, 0, 639, 478), (21, 21, 221, 85))]


def title_proven(row, state):
    index = ("neutral", "hover", "pressed").index(state)
    return (row.get("frame_hash") == (NEUTRAL, HOVER, PRESSED)[index] or
            row.get("regions") == [*STATIC, BUTTONS[index]])


def classify(image):
    if image.size != (640, 480):
        return "wrong_geometry", None
    digest = rgb565(image)
    if digest in (NEUTRAL, HOVER, PRESSED):
        return ("neutral", "hover", "pressed")[(NEUTRAL, HOVER, PRESSED).index(digest)], digest
    # Mouse graphics elsewhere on the screen may shift with a Wine display.
    for box, h in zip(((22, 88, 247, 475), (350, 0, 639, 478)), STATIC):
        if rgb565(image.crop(box)) != h:
            return "unknown", digest
    controls = rgb565(image.crop((21, 21, 221, 85)))
    if controls not in BUTTONS:
        return "unknown", digest
    return ("neutral", "hover", "pressed")[BUTTONS.index(controls)], digest

def sha(path):
    with path.open("rb") as f:
        h = hashlib.sha256()
        for block in iter(lambda: f.read(65536), b""):
            h.update(block)
        return h.hexdigest()

def real_int(x):
    return type(x) is int and x > 0

def handle(value):
    if isinstance(value, str) and re.fullmatch(r"(?:0x)?[0-9a-fA-F]{1,16}", value):
        return int(value, 16 if value.startswith("0x") else 10) if value.isdigit() or value.startswith("0x") else 0
    return value if real_int(value) else 0

def source_record(line):
    """Never forward arbitrary window titles, paths, arguments, or game text."""
    try:
        item = json.loads(line)
    except (ValueError, RecursionError, UnicodeDecodeError):
        return None
    if not isinstance(item, dict) or item.get("v") != 1:
        return None
    ev = item.get("event")
    if ev == "dll_loaded" and item.get("host") == "sr_observer.exe" and item.get("module") == "sr_probe.dll" and item.get("scope") == "observer_only" and real_int(item.get("pid")):
        return dict(event="observer_loaded", pid=item["pid"])
    if ev not in ("window_seen", "window_frame"):
        return None
    keys = ("width", "height", "target_pid", "pid")
    if not all(real_int(item.get(k)) for k in keys) or not handle(item.get("hwnd")):
        return None
    result = {k: item[k] for k in keys}
    result.update(event=ev, hwnd=handle(item["hwnd"]), visible=item.get("visible") is True)
    if ev == "window_frame":
        digest = item.get("frame_hash")
        if not isinstance(digest, str) or not RGB565.fullmatch(digest):
            return None
        result.update(frame_hash=digest, focused=item.get("focused") is True)
        for key in ("foreground", "left_down", "capture"):
            if type(item.get(key)) is bool:
                result[key] = item[key]
        for key in ("capture_ms","tick_ms","sample_start_ms","x","y"):
            if type(item.get(key)) is int:
                result[key] = item[key]
    return result

TREE_SR = re.compile(rb'^\s*(0x[0-9a-f]+)\s+"(Error|Splash)"\s*:\s*\("sr\.exe"\s+"sr\.exe"\)\s+(\d+)x(\d+)\b', re.I | re.M)


def sr_windows(tree):
    """Explicit SR-owned, class-bound titles only; no window names emitted."""
    for match in TREE_SR.finditer(tree):
        xid, label, width, height = match.groups()
        yield int(xid, 16), label.lower() == b"error", int(width), int(height)


def startup_modal(env):
    # Wine may keep X focus on the desktop while an owned dialog is active.
    # A tree entry is not sufficient: require the candidate to be viewable.
    if not shutil.which("xwininfo"):
        return None
    def query(*cmd):
        try:
            r = sp.run(["xwininfo", *cmd], env=dict(env, LC_ALL="C"), stdout=sp.PIPE,
                       stderr=sp.DEVNULL, timeout=1.25)
            return r.stdout[:65536] if r.returncode == 0 else b""
        except sp.TimeoutExpired:
            return b""
    for xid, is_error, width, height in sr_windows(query("-root", "-tree")):
        if is_error and width > 1 and height > 1 and b"Map State: IsViewable" in query("-id", hex(xid), "-stats"):
            return {"width":width, "height":height, "xid":xid, "evidence":"sr_x11_tree"}
    return None


SR_FULLSCREEN = re.compile(rb'^\s*(0x[0-9a-f]+)\s+[^\n]*?\s*:\s*\("sr\.exe"\s+"sr\.exe"\)\s+640x480\+0\+0\s+\+0\+0\s*$', re.I|re.M)

def fullscreen_candidate(tree):
    """Wine can report X PointerRoot (1) though the original owns Win32 focus."""
    hits=SR_FULLSCREEN.findall(tree)
    return int(hits[0],16) if len(hits)==1 else None

def fullscreen_window(env):
    try:
        def query(*args):
            p=sp.run(["xwininfo",*args],env=dict(env,LC_ALL="C"),capture_output=True,timeout=1)
            return p.stdout[:65536] if p.returncode==0 else b""
        candidate=fullscreen_candidate(query("-root","-tree"))
        if candidate and b"Map State: IsViewable" in query("-id",hex(candidate),"-stats"):
            return candidate
    except (OSError,sp.TimeoutExpired):
        pass
    return None


def wine_event(line):
    """A peek is queue evidence only. A mask or posted message is not delivery."""
    m = re.search(rb":trace:msg:(\w+).*?\b(WM_LBUTTONDOWN|WM_LBUTTONUP)\b.*?\bhwnd\s*[=:]?\s*(0x[0-9a-fA-F]+)", line)
    if not m:
        return None
    fn, msg, hwnd = m.groups()
    if fn == b"peek_message":
        verb = "queued"
    elif fn.lower() in (b"dispatch_message", b"dispatchmessagew", b"dispatchmessagea"):
        verb = "dispatched"
    else:
        return None
    return {"event": verb + ("_down" if msg == b"WM_LBUTTONDOWN" else "_up"), "hwnd": int(hwnd, 16)}

def read_jsonl(path):
    if path.is_symlink() or not path.is_file() or path.stat().st_size > MAX_BYTES:
        raise ValueError("bad_trace_file")
    rows = []
    with path.open("rb") as f:
        for line in f:
            if len(line) > MAX_LINE or len(rows) >= MAX_EVENTS or not line.endswith(b"\n"):
                raise ValueError("bad_trace_framing")
            record = json.loads(line)
            if not isinstance(record, dict):
                raise ValueError("bad_record")
            rows.append(record)
    return rows

def verdict(manifest, rows, vm=None):
    try:
        if not isinstance(manifest, dict) or len(rows) > MAX_EVENTS:
            raise ValueError
        return _verdict(manifest, rows, vm)
    except (TypeError, ValueError, KeyError, IndexError, AttributeError):
        return {"status": "INVALID", "at": "malformed_capture"}


def _verdict(manifest, rows, vm):
    if manifest.get("schema") != 1 or manifest.get("exe_sha256") != EXE_SHA or not isinstance(manifest.get("run"), str) or not re.fullmatch(r"[0-9a-f]{24}", manifest["run"]):
        return {"status": "INVALID", "at": "identity"}
    if manifest.get("complete") is not True or manifest.get("row_count") != len(rows):
        return {"status": "INVALID", "at": "incomplete_capture"}
    if manifest.get("mode") not in ("baseline", "instrumented") or type(manifest.get("pointer")) is not bool:
        return {"status": "INVALID", "at": "manifest"}
    expected = ["verified_title"]
    instrumented = manifest["mode"] == "instrumented"
    if instrumented:
        expected = ["observer_loaded", "verified_title", "observer_title"]
    if manifest["pointer"]:
        expected += ["verified_hover", "gesture_down", "gesture_up"]
    last = -1
    marks = {}
    loaded = target = observed = 0
    title_hashes = {r.get("frame_hash") for r in rows if r.get("event") == "verified_title" and title_proven(r, "neutral")}
    delivered = []
    bound_pid = None
    prev_time = 0
    game_frame = False
    counts = collections.Counter()
    for i, row in enumerate(rows, 1):
        if (row.get("seq") != i or type(row.get("ms")) is not int or row["ms"] < last
                or row.get("run") != manifest.get("run") or not manifest.get("run")):
            return {"status": "INVALID", "at": "trace_order"}
        stamp = row.get("host_ns")
        if not real_int(stamp) or not manifest["host_start_ns"] <= stamp <= manifest["host_end_ns"] or stamp < prev_time:
            return {"status":"INVALID", "at":"trace_time"}
        prev_time = stamp
        last = row["ms"]
        event = row.get("event")
        if not isinstance(event, str):
            return {"status": "INVALID", "at": "event"}
        counts[event] += 1
        if event == "observer_loaded":
            if not instrumented or loaded or not real_int(row.get("pid")):
                return {"status": "INVALID", "at": "observer_identity"}
            loaded = row["pid"]
            marks[event] = i
        if event == "verified_title" and row.get("matches", 0) >= 2 and row.get("width") == 640 and row.get("height") == 480 and row.get("focused") is True and row.get("state") == "neutral" and real_int(row.get("xid")):
            if target and target != row["xid"]:
                return {"status":"INVALID","at":"ambiguous_window"}
            if not isinstance(row.get("frame_hash"),str) or not RGB565.fullmatch(row["frame_hash"]) or not title_proven(row, "neutral"):
                return {"status":"INVALID","at":"title_frame"}
            target = row["xid"]
            marks.setdefault(event, i)
        if event == "window_frame" and loaded and row.get("pid") == loaded and row.get("width") == 640 and row.get("height") == 480 and row.get("visible") is True and row.get("focused") is True and row.get("frame_hash") in title_hashes and real_int(row.get("hwnd")) and real_int(row.get("target_pid")) and row["target_pid"] != loaded:
            if (observed and observed != row["hwnd"]) or (bound_pid and bound_pid != row["target_pid"]):
                return {"status": "INVALID", "at": "ambiguous_window"}
            observed = row["hwnd"]
            bound_pid = row["target_pid"]
            marks.setdefault("observer_title", i)
        if event == "verified_hover" and target and row.get("xid") == target and row.get("state") == "hover" and row.get("focused") is True and title_proven(row, "hover"):
            marks.setdefault(event, i)
        if event in ("gesture_down", "gesture_up"):
            if not manifest["pointer"] or not target or row.get("xid") != target or counts[event] != 1:
                return {"status":"INVALID","at":"gesture_target"}
            marks.setdefault(event, i)
        if event in ("dispatched_down", "dispatched_up") and observed and row.get("hwnd") == observed and "gesture_down" in marks:
            if event == "dispatched_up" and stamp < manifest.get("up_started_ns", stamp+1):
                return {"status":"INVALID", "at":"premature_release"}
            delivered.append(event)
        if event == "startup_error_modal":
            return {"status":"BLOCKED", "at":"startup_error_modal", "windows_observer_loaded":bool(loaded),
                    "in_game_dll_proven":False, "gesture_sent":"gesture_up" in marks, "verified_title":bool(target)}
        if event == "game_exit":
            return {"status":"INVALID", "at":"game_exit"}
    result = {"mode": manifest["mode"], "windows_observer_loaded": bool(loaded), "in_game_dll_proven": False,
              "queued": [counts["queued_down"], counts["queued_up"]], "observations": len(rows),
              "gesture_sent": "gesture_up" in marks, "verified_title": bool(target), "matched_scene_frame": game_frame,
              "observed_slots": counts["slot_observed"], "native_save_interoperability_proven":False}
    if manifest.get("capped") or manifest.get("error"):
        return dict(result, status="INVALID", at="capture_limit" if manifest.get("capped") else "capture_error")
    if "verified_hover" in marks and marks["verified_hover"] < marks.get("verified_title", 0):
        return dict(result, status="INVALID", at="gesture_order")
    for name in expected:
        if name not in marks:
            return dict(result, status="TIMEOUT", at=name)
    if manifest["pointer"]:
        if not (marks["verified_title"] < marks["verified_hover"] < marks["gesture_down"] < marks["gesture_up"]) or (instrumented and max(marks["observer_loaded"], marks["observer_title"]) > marks["gesture_down"]):
            return dict(result, status="INVALID", at="gesture_order")
        if delivered[:2] != ["dispatched_down", "dispatched_up"]:
            return dict(result, status="TIMEOUT", at="dispatch_down" if not delivered or delivered[0] != "dispatched_down" else "dispatch_up")
        return opening(result, manifest, rows, vm or [], target)
    return dict(result, status="TITLE_ONLY", at="pointer_not_requested")


def opening(result, manifest, rows, vm, target):
    at = "start_callback"
    previous = 0
    pending = manifest["up_started_ns"]
    for seq, row in enumerate(vm, 1):
        stamp = row["host_monotonic_ns"]
        if (row.get("v") != 1 or row.get("source") != "sr_vm" or row.get("profile") != "opening"
            or row.get("exe_sha256") != EXE_SHA or row["target_pid"] != manifest["game_host_pid"]
            or not real_int(stamp) or stamp < previous or not manifest["host_start_ns"] <= stamp <= manifest["host_end_ns"]
            or row.get("seq") != seq):
            return dict(result, status="INVALID", at="vm_identity_or_order")
        previous = stamp
        if stamp < pending or row["event"] != at:
            continue
        if at == "start_callback" and row["site"] == "0x00442ea8":
            at = "a01_request"
        elif at == "a01_request" and row["site"] == "0x00420744":
            at = "scene_loaded"
        elif at in ("scene_loaded", "first_wait"):
            if (row.get("script_id") != 1 or row.get("script_checksum") != 0x306b85e3
                or row.get("halted") != 0 or row.get("a01") is not True):
                continue
            if at == "scene_loaded" and row["site"] == "0x00435453" and row.get("return_byte") == 1 and row.get("alias") == "a01":
                at = "first_wait"
            elif at == "first_wait" and row["site"] == "0x00424abd" and row.get("kind") == 1 and row.get("pending") == 0 and row.get("pc") == 0x86:
                at = "first_dialogue_frame"
                pending = stamp
    if at == "first_dialogue_frame":
        evidence = manifest.get("first_frame_sha256")
        if isinstance(evidence, str) and RGB565.fullmatch(evidence) and evidence not in (
                NEUTRAL, HOVER, PRESSED, hashlib.sha256(bytes(640 * 480 * 2)).hexdigest()):
            if any(e["event"] == "x_sample" and e["host_ns"] >= pending and e.get("xid") == target
                   and e.get("state") == "unknown" and e.get("frame_hash") == evidence for e in rows):
                return dict(result, status="OPENING_OBSERVED", at="first_dialogue_frame",
                            matched_scene_frame=True)
    return dict(result, status="TIMEOUT", at=at)


def compare(a, b):
    (left, x), (right, y) = a, b
    if (left.get("mode"), right.get("mode")) != ("baseline", "instrumented") or left.get("run") == right.get("run"):
        return {"status":"INVALID", "at":"pair_identity"}
    for key in ("exe_sha256", "ini_sha256", "script_sha256", "profile_sha256", "display", "pointer", "timeout_s", "first_frame_sha256"):
        if key not in left or key not in right or left[key] != right[key]:
            return {"status":"INVALID", "at":"pair_inputs"}
    if any(left.get(k, False) != right.get(k, False) for k in ("null_audio", "mix_summary")):
        return {"status":"INVALID", "at":"pair_inputs"}
    one, two = verdict(left, x), verdict(right, y)
    if "INVALID" in (one["status"], two["status"]):
        return {"status":"INVALID", "at":"pair_capture"}
    result = {"baseline":one["status"], "instrumented":two["status"]}
    if "BLOCKED" in (one["status"], two["status"]):
        return dict(result, status="BLOCKED", at="startup_error_modal")
    if not one["verified_title"] or not two["verified_title"] or not two["windows_observer_loaded"] or two["at"] in ("observer_loaded","observer_title"):
        return dict(result, status="TIMEOUT", at="paired_title")
    if left["pointer"] and not all(e["gesture_sent"] for e in (one,two)):
        return dict(result, status="TIMEOUT", at="paired_gesture")
    def samples(records):
        return [e.get("frame_hash") for e in records if e.get("event") in ("verified_title", "verified_hover")]
    if samples(x) != samples(y) or any(not h for h in samples(x)):
        return dict(result, status="DIVERGED", at="title_or_hover_pixels")
    return dict(result, status="PAIRED_TITLE_ONLY", at="neutral_and_hover" if left["pointer"] else "neutral")


def capture_files(folder):
    mf = folder / "manifest.json"
    if mf.is_symlink() or not mf.is_file() or mf.stat().st_size > 16384:
        raise ValueError("manifest_size")
    return json.loads(mf.read_text(encoding="utf8")), read_jsonl(folder / "events.jsonl")

def copied_ini(source, windowed):
    if not windowed:
        return source
    pattern = rb"(?m)^WindowMode=(?:OFF|ON)(?=\r?$)"
    if len(re.findall(pattern, source)) != 1:
        raise ValueError("unrecognized_windowmode_ini")
    return re.sub(pattern, b"WindowMode=ON", source, count=1)


def run_live(args):
    from PIL import ImageGrab
    game_src, prefix_src, out = (getattr(args, k).resolve() for k in ("game", "prefix", "out"))
    if any(out.is_relative_to(p) or p.is_relative_to(out) for p in (game_src, prefix_src)):
        raise ValueError("output_must_be_separate")
    if sha(game_src / "SR.exe") != EXE_SHA:
        raise ValueError("unrecognized_game_version")
    with (prefix_src / "system.reg").open("rb") as f:
        if b"#arch=win32" not in f.read(256):
            raise ValueError("prepared_win32_prefix_required")
    if (prefix_src / "dosdevices/c:").resolve() != (prefix_src / "drive_c").resolve():
        raise ValueError("bad_prefix_drive")
    if any(p.suffix.lower() == ".sav" for p in (prefix_src / "drive_c/users").rglob("*")):
        raise ValueError("test_prefix_must_be_save_free")
    if args.observer and (args.observer.name != "sr_observer.exe" or not args.observer.with_name("sr_probe.dll").is_file()):
        raise ValueError("observer_pair_required")
    if not 5 <= args.timeout <= 180:
        raise ValueError("timeout_range")
    sw, sh, depth = map(int, args.screen.split("x"))
    ini = copied_ini((game_src / "SR.ini").read_bytes(), args.windowed)
    if args.mix_summary and not args.null_audio:
        raise ValueError("mix_requires_private_sink")
    out.mkdir(mode=0o700)
    start = time.monotonic()
    run_id = os.urandom(12).hex()
    mode = "instrumented" if args.observer else "baseline"
    manifest = dict(schema=1, run=run_id, mode=mode, exe_sha256=EXE_SHA, pointer=args.pointer,
                    timeout_s=args.timeout, capped=False, error=None, ini_sha256=hashlib.sha256(ini).hexdigest(), windowed=args.windowed,
                    script_sha256=sha(game_src / "Script.pak"), host_start_ns=time.monotonic_ns(),
                    profile_sha256=sha(prefix_src / "system.reg"), display=args.screen, first_frame_sha256=args.first_frame_sha256)
    rows = []
    def emit(event, **data):
        if len(rows) >= MAX_EVENTS:
            manifest["capped"] = True
            return
        rows.append(dict(run=run_id, host_ns=time.monotonic_ns(), seq=len(rows)+1, ms=int((time.monotonic()-start)*1000), event=event, **data))
    manifest["null_audio"] = args.null_audio
    manifest["mix_summary"] = args.mix_summary
    procs, env, clone_usable, pulse = [], {}, False, None
    try:
        with tempfile.TemporaryDirectory(prefix="hy-witness-") as temp:
            work = Path(temp)
            game = work / "game"
            prefix = work / "prefix"
            game.mkdir()
            for src in game_src.iterdir():
                if src.name == "SR.exe":
                    shutil.copyfile(src, game / src.name)
                elif src.name == "SR.ini":
                    (game / src.name).write_bytes(ini)
                elif src.suffix.lower() in (".pak", ".mpg") or src.name in ("BGM", "Song", "Voice"):
                    (game / src.name).symlink_to(src.resolve(), target_is_directory=src.is_dir())
            sp.run(["cp", "-a", "--reflink=auto", str(prefix_src), str(prefix)], check=True, timeout=90,
                   stderr=sp.DEVNULL, stdout=sp.DEVNULL)
            if (prefix / "dosdevices/c:").resolve() != (prefix / "drive_c").resolve():
                raise ValueError("isolated_c_drive_required")
            r, w = os.pipe()
            try:
                xvfb = sp.Popen(["Xvfb", "-displayfd", str(w), "-screen", "0", args.screen, "-nolisten", "tcp"],
                                pass_fds=(w,), stdout=sp.DEVNULL, stderr=sp.DEVNULL)
                procs.append(xvfb)
            finally:
                os.close(w)
            try:
                with selectors.DefaultSelector() as watch:
                    watch.register(r, selectors.EVENT_READ)
                    display = os.read(r, 16).strip() if watch.select(5.0) else b""
                if not display.isdigit():
                    raise ValueError("xvfb_not_ready")
                env = dict(os.environ, DISPLAY=":"+display.decode(), WINEPREFIX=str(prefix), WINEARCH="win32",
                           WINEDEBUG="-all,+msg", LANG="ja_JP.UTF-8", LC_ALL="ja_JP.UTF-8", WINEDLLOVERRIDES="winemenubuilder.exe=d;mscoree,mshtml=")
                clone_usable = True
                if args.null_audio:
                    pulse_dir = work / "pulse"
                    pulse_dir.mkdir(mode=0o700)
                    sock = pulse_dir / "native"
                    env.update(PULSE_RUNTIME_PATH=str(pulse_dir), PULSE_SERVER="unix:" + str(sock))
                    # No host PulseAudio changes, TCP listener, or shared recording device.
                    pulse = sp.Popen(["pulseaudio", "-n", "--daemonize=no", "--exit-idle-time=-1",
                                     "--disable-shm=true", "--log-target=stderr",
                                     "--load=module-native-protocol-unix socket=" + str(sock) + " auth-anonymous=1",
                                     "--load=module-null-sink sink_name=sr_probe rate=44100 channels=2"],
                                    env=env, stdin=sp.DEVNULL, stdout=sp.DEVNULL, stderr=sp.DEVNULL)
                    for _ in range(30):
                        if sock.exists() or pulse.poll() is not None:
                            break
                        time.sleep(.2)
                    check = sp.run(["pactl", "list", "short", "sinks"], env=env, capture_output=True,
                                   timeout=5)
                    if check.returncode or b"sr_probe" not in check.stdout:
                        raise ValueError("private_null_sink_unavailable")
                    emit("private_null_sink")
                def launch(argv, cwd, e):
                    p = sp.Popen(argv, cwd=cwd, env=e, stdout=sp.PIPE, stderr=sp.STDOUT, stdin=sp.DEVNULL)
                    procs.append(p)
                    os.set_blocking(p.stdout.fileno(), False)
                    return p
                def xdo(*cmd):
                    try:
                        r = sp.run(["xdotool", *map(str, cmd)], env=env, stdout=sp.PIPE, stderr=sp.DEVNULL, timeout=1.25)
                        return r.stdout[:4096].decode("ascii", "ignore").strip() if r.returncode == 0 else None
                    except sp.TimeoutExpired:
                        return None
                def capture(xid, fullscreen=False):
                    if not fullscreen and xdo("getwindowfocus", "-f") != str(xid):
                        return None
                    if fullscreen:
                        image = grab16(env["DISPLAY"], 0, 0, 640, 480)
                        state, digest = classify(image)
                        return (state,digest,0,0,640,480,title_regions(image) if state in ("neutral","hover") and digest not in (NEUTRAL,HOVER) else [])
                    g = xdo("getwindowgeometry", "--shell", xid)
                    if not g:
                        return None
                    fields = dict(re.findall(r"^(X|Y|WIDTH|HEIGHT)=(-?\d+)$", g, re.M))
                    if len(fields) != 4:
                        return None
                    x, y, w, h = map(int, (fields["X"], fields["Y"], fields["WIDTH"], fields["HEIGHT"]))
                    if not (x >= 0 and y >= 0 and x+w <= sw and y+h <= sh):
                        return ("clipped", None, x, y, w, h)
                    if (w, h) != (640, 480):
                        return ("wrong_geometry", None, x, y, w, h)
                    image = (grab16(env["DISPLAY"], x,y,w,h) if depth == 16 else
                             ImageGrab.grab(bbox=(x,y,x+w,y+h), xdisplay=env["DISPLAY"]))
                    state, digest = classify(image)
                    return (state, digest, x,y,w,h, title_regions(image) if state in ("neutral","hover") and digest not in (NEUTRAL,HOVER) else [])
                game_proc = launch(["wine", "SR.exe"], game, env)
                manifest["game_host_pid"] = game_proc.pid
                reader = selectors.DefaultSelector()
                reader.register(game_proc.stdout, selectors.EVENT_READ, "wine")
                if args.observer:
                    helper = work / "observer"
                    helper.mkdir()
                    for name in ("sr_observer.exe", "sr_probe.dll"):
                        shutil.copyfile(args.observer.with_name(name), helper / name)
                    manifest["observer_sha256"] = sha(helper / "sr_observer.exe")
                    manifest["dll_sha256"] = sha(helper / "sr_probe.dll")
                    observer = launch(["wine", "sr_observer.exe", "--observe", str(args.timeout), "100"], helper,
                                      dict(env, WINEDEBUG="-all"))
                    reader.register(observer.stdout, selectors.EVENT_READ, "helper")
                mix = MixerSummary()
                if args.mix_summary:
                    monitor = launch(["parec", "--raw", "--device=sr_probe.monitor",
                                      "--format=s16le", "--rate=44100", "--channels=2"], game, env)
                    reader.register(monitor.stdout, selectors.EVENT_READ, "pcm")
                buffers = {"wine": b"", "helper": b""}
                nbytes = collections.Counter()
                deadline = time.monotonic() + args.timeout
                next_frame = 0
                target, matches, stage, prior = None, 0, "discover", None
                held_until = 0
                seen = set()
                while time.monotonic() < deadline and not manifest["capped"]:
                    for key, _ in reader.select(0.025):
                        chunk = os.read(key.fd, 65536)
                        if not chunk:
                            reader.unregister(key.fileobj)
                            continue
                        kind = key.data
                        nbytes[kind] += len(chunk)
                        if kind == "pcm":
                            # PCM is bounded by the test time and never persisted.
                            if nbytes[kind] > (args.timeout+2)*44100*4:
                                manifest["capped"] = True
                                break
                            for block in mix.feed(chunk):
                                emit("private_mix_block", **block)
                            continue
                        if nbytes[kind] > (MAX_WINE if kind == "wine" else MAX_BYTES):
                            manifest["capped"] = True
                            break
                        lines = (buffers[kind] + chunk).split(b"\n")
                        buffers[kind] = lines.pop()
                        if len(buffers[kind]) > MAX_LINE:
                            manifest["capped"] = True
                            break
                        for line in lines:
                            if len(line) > MAX_LINE:
                                manifest["capped"] = True
                                break
                            record = source_record(line) if kind == "helper" else wine_event(line)
                            if record:
                                emit(**record)
                    now = time.monotonic()
                    if stage == "held" and now >= held_until:
                        manifest["up_started_ns"] = time.monotonic_ns()
                        if xdo("mouseup", "1") is None:
                            raise ValueError("release_failed")
                        emit("gesture_up", xid=target)
                        stage = "observe"
                    if now < next_frame:
                        continue
                    next_frame = now + .25
                    if game_proc.poll() is not None:
                        emit("game_exit", code=game_proc.returncode)
                        break
                    if stage in ("discover", "hover"):
                        modal = startup_modal(env)
                        if modal:
                            emit("startup_error_modal", **modal)
                            break
                    focus = xdo("getwindowfocus", "-f")
                    if not focus or not focus.isdigit():
                        continue
                    fullscreen = focus == "1" and (sw,sh,depth)==(640,480,16)
                    xid = fullscreen_window(env) if fullscreen else int(focus)
                    if xid is None:
                        continue
                    snap = capture(xid, fullscreen)
                    if not snap:
                        continue
                    state, digest, x, y, w, h = snap[:6]
                    regions = snap[6] if len(snap) > 6 else []
                    if fullscreen and args.pointer and stage in ("discover","hover"):
                        # For a real gesture, require second-source Win32 ownership in
                        # addition to the single viewable game client and X pixels.
                        if not args.observer or not any(r["event"]=="window_frame" and r.get("focused")
                                and r.get("foreground") and r.get("visible") and r.get("width")==640
                                and r.get("height")==480 and r.get("x")==0 and r.get("y")==0
                                and time.monotonic_ns()-r["host_ns"]<1_000_000_000
                                for r in reversed(rows)):
                            continue
                    if (xid, state, w, h) not in seen:
                        seen.add((xid, state, w, h))
                        emit("x_window", xid=xid, state=state, width=w, height=h, frame_hash=digest)
                    if stage == "observe" and state == "unknown" and xid == target:
                        emit("x_sample", xid=xid, state=state, frame_hash=digest)
                    if stage == "discover":
                        if state != "neutral":
                            prior, matches = None, 0
                            continue
                        matches = matches+1 if prior == (xid, x, y, digest) else 1
                        prior = (xid, x, y, digest)
                        if matches < 2:
                            continue
                        target = xid
                        if matches == 2:
                            emit("verified_title", xid=xid, width=w, height=h, state=state, matches=matches, focused=True, frame_hash=digest, regions=regions, ownership="verified_fullscreen" if fullscreen else "x_focus")
                        if args.observer and not any(row["event"] == "window_frame" and row.get("focused") and
                            row.get("visible") and row["width"] == 640 and row["height"] == 480 and
                            row.get("frame_hash") == digest and time.monotonic_ns() - row["host_ns"] < 1_000_000_000 and
                            any(e["event"] == "observer_loaded" and e["pid"] == row["pid"] for e in rows)
                            for row in reversed(rows)):
                            continue
                        if not args.pointer:
                            break
                        if xdo("mousemove", x+80, y+48) is None:
                            raise ValueError("hover_failed")
                        stage = "hover"
                    elif stage == "hover" and xid == target and state == "hover" and (x, y) == prior[1:3]:
                        emit("verified_hover", xid=xid, focused=True, state=state, frame_hash=digest)
                        focus_now = xdo("getwindowfocus", "-f")
                        same = (focus_now=="1" and fullscreen_window(env)==target) if fullscreen else focus_now==str(target)
                        if not same or xdo("mousedown", 1) is None:
                            raise ValueError("press_failed")
                        emit("gesture_down", xid=target)
                        stage, held_until = "held", time.monotonic() + .35
                if stage == "held":
                    xdo("mouseup", 1)
                    emit("release_cleanup")
                manifest["captured_bytes"] = dict(nbytes)
                for file in game.iterdir():
                    if not re.fullmatch(r"SR[0-9]{2}\.sav", file.name, re.I) or file.is_symlink() or not file.is_file():
                        continue
                    size = file.stat().st_size
                    with file.open("rb") as f:
                        header = f.read(4)
                    if 4 < size < 1048576 and header == b"SR10":
                        digest = sha(file)
                        time.sleep(.04)
                        if file.stat().st_size == size and sha(file) == digest:
                            if args.keep_test_slots:
                                dest = out / "private-slots"
                                dest.mkdir(mode=0o700, exist_ok=True)
                                data = file.read_bytes()
                                if len(data) != size or hashlib.sha256(data).hexdigest() != digest:
                                    continue
                                with (dest / file.name).open("xb") as f:
                                    f.write(data)
                            emit("slot_observed", slot=int(file.name[2:4]), size=size, sha256=digest, retained=args.keep_test_slots)
                reader.close()
            finally:
                os.close(r)
                for p in reversed(procs[1:]):
                    if p.poll() is None:
                        p.terminate()
                if clone_usable:
                    try:
                        sp.run(["wineserver", "-k"], env=env, cwd=game, timeout=5, stdout=sp.DEVNULL, stderr=sp.DEVNULL)
                    except (sp.TimeoutExpired, OSError):
                        pass
                for p in reversed(procs):
                    if p.poll() is None:
                        p.terminate()
                    try:
                        p.wait(2)
                    except sp.TimeoutExpired:
                        p.kill()
                        p.wait(2)
                if pulse is not None and pulse.poll() is None:
                    pulse.terminate()
                    try:
                        pulse.wait(3)
                    except sp.TimeoutExpired:
                        pulse.kill()
                        pulse.wait(2)
    except (OSError, ValueError, sp.SubprocessError, ImportError) as err:
        manifest["error"] = type(err).__name__
    manifest["host_end_ns"] = time.monotonic_ns()
    manifest["complete"] = True
    manifest["row_count"] = len(rows)
    manifest["duration_ms"] = int((time.monotonic()-start)*1000)
    report = verdict(manifest, rows)
    for name, data in (("manifest.json", json.dumps(manifest)), ("events.jsonl", "".join(json.dumps(row)+"\n" for row in rows)),
                       ("report.json", json.dumps(report))):
        (out / name).write_text(data, encoding="utf8")
    return report

def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="action", required=True)
    live = sub.add_parser("run")
    live.add_argument("--game", type=Path, required=True)
    live.add_argument("--prefix", type=Path, required=True)
    live.add_argument("--out", type=Path, required=True)
    live.add_argument("--observer", type=Path)
    live.add_argument("--pointer", action="store_true")
    live.add_argument("--mix-summary", action="store_true", help="retain block hashes and levels from the private null sink only")
    live.add_argument("--null-audio", action="store_true", help="use a private PulseAudio null sink for DirectSound startup")
    live.add_argument("--windowed", action="store_true", help="set WindowMode=ON only in the fresh test copy")
    live.add_argument("--keep-test-slots", action="store_true", help="retain only new, stable SRnn.sav in private output")
    live.add_argument("--timeout", type=int, default=50)
    live.add_argument("--screen", choices=["640x480x16", "800x600x16", "1280x960x16", "640x480x24", "800x600x24", "1280x960x24"], default="1280x960x24")
    live.add_argument("--first-frame-sha256", help="trusted independent RGB565 first-dialogue reference")
    pair = sub.add_parser("compare")
    pair.add_argument("baseline", type=Path)
    pair.add_argument("instrumented", type=Path)
    check = sub.add_parser("check")
    check.add_argument("--vm-jsonl", type=Path)
    check.add_argument("out", type=Path)
    args = parser.parse_args()
    try:
        if args.action == "run":
            result = run_live(args)
        elif args.action == "compare":
            result = compare(capture_files(args.baseline), capture_files(args.instrumented))
        else:
            result = verdict(*capture_files(args.out), read_jsonl(args.vm_jsonl) if args.vm_jsonl else [])
    except (ValueError, OSError, RecursionError, ImportError, TypeError, KeyError) as e:
        result = {"status":"INVALID", "at":"preflight", "error":type(e).__name__}
    print(json.dumps(result, sort_keys=True))
    return 0 if result["status"] in ("TITLE_ONLY", "PAIRED_TITLE_ONLY", "OPENING_OBSERVED") else (2 if result["status"] == "INVALID" else 3)

if __name__ == "__main__":
    raise SystemExit(main())
