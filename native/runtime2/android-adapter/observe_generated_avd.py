#!/usr/bin/env python3
"""Dedicated API36 AVD witness: actual native receipts AND observed Flutter pixels."""
from dataclasses import dataclass
from io import BytesIO
from pathlib import Path
import argparse
import re
import subprocess
import time
from xml.etree import ElementTree

from PIL import Image, ImageChops

PACKAGE = "org.urgal.player.preview.native2"
ACTIVITY = PACKAGE + "/.MainActivity"
TAG = "UrgalGenerated"
LOG = re.compile(r"^([VDIWEF])/" + TAG + r"\(\s*(\d+)\): (.*)$")
PATTERNS = {
    "PRESENTED": re.compile(r"PRESENTED session=(\d+) epoch=(\d+) confirm=([01]) width=(\d+) height=(\d+)$"),
    "READY": re.compile(r"READY session=(\d+) epoch=(\d+) texture=(\d+)$"),
    "INVALIDATED": re.compile(r"INVALIDATED session=(\d+) epoch=(\d+)$"),
    "RETIRED": re.compile(r"RETIRED session=(\d+) epoch=(\d+)$"),
    "CLOSED": re.compile(r"CLOSED session=(\d+) clean=([01])$"),
}


def require(ok, message):
    if not ok:
        raise RuntimeError(message)


@dataclass(frozen=True)
class Event:
    kind: str
    session: int
    fields: tuple

    @property
    def epoch(self):
        require(self.kind != "CLOSED", "closed has no epoch")
        return self.fields[0]


def parse_log(text, pid):
    events = []
    for line in text.splitlines():
        match = LOG.fullmatch(line)
        if not match or int(match.group(2)) != pid:
            continue
        level, _, payload = match.groups()
        require(level == "I", f"native host failure: {payload}")
        for kind, pattern in PATTERNS.items():
            result = pattern.fullmatch(payload)
            if result:
                session, *fields = map(int, result.groups())
                require(session > 0, "invalid session receipt")
                events.append(Event(kind, session, tuple(fields)))
                break
        else:
            raise RuntimeError(f"unexpected native receipt: {payload}")
    return events


def validate_trace(events, count):
    active = None
    last = 0
    current = None
    sessions = []
    for event in events:
        if active is None:
            require(event.kind == "PRESENTED" and event.session > last, "session did not begin with a new actual frame")
            active = event.session
            last = active
            current = {"presented": set(), "invalid": set(), "retired": set(), "ready": 0, "confirm": 0, "frames": 0}
        require(event.session == active, "overlapping/stale session event")
        if event.kind == "CLOSED":
            require(event.fields == (1,) and current["ready"] == 1 and current["confirm"] == 1 and current["frames"] >= 4,
                    "unclean close or missing generated frame/input witnesses")
            require(current["invalid"] == current["retired"] and current["presented"] <= current["retired"], "unretired native target at close")
            sessions.append(current)
            active = None
            continue
        epoch = event.epoch
        require(epoch > 0, "invalid epoch")
        if event.kind == "PRESENTED":
            _, confirm, width, height = event.fields
            require(0 < width <= 4096 and 0 < height <= 4096, "invalid actual presented extent")
            require(epoch not in current["invalid"] and epoch not in current["retired"], "presented retired epoch")
            # A newly accepted target is monotonic and old targets are retired.
            if epoch not in current["presented"]:
                require(not current["presented"] or epoch > max(current["presented"]), "target epoch regressed")
                require(current["presented"] <= current["retired"], "new target overlaps old live epoch")
            current["presented"].add(epoch)
            current["frames"] += 1
            current["confirm"] += confirm
        elif event.kind == "READY":
            require(epoch in current["presented"] and epoch not in current["invalid"], "READY without live actual frame")
            current["ready"] += 1
        elif event.kind == "INVALIDATED":
            require(epoch not in current["invalid"], "duplicate invalidation receipt")
            current["invalid"].add(epoch)
        elif event.kind == "RETIRED":
            require(epoch in current["invalid"] and epoch not in current["retired"], "retire without fresh invalidation")
            current["retired"].add(epoch)
    require(active is None and len(sessions) == count, "incomplete lifecycle trace")
    return len(events)


def count_on(mask, box=None):
    return (mask.crop(box) if box else mask).histogram()[255]


def texture_box(image, right, extent):
    """Independent generated-color witness, not a physical-GPU pixel oracle."""
    r, g, b = image.convert("RGB").split()
    high = [255 if i >= 240 else 0 for i in range(256)]
    low = [255 if i <= 15 else 0 for i in range(256)]
    red = ImageChops.multiply(ImageChops.multiply(r.point(high), g.point(low)), b.point(low))
    green = ImageChops.multiply(ImageChops.multiply(g.point(high), r.point(low)), b.point(low))
    box = ImageChops.lighter(red, green).getbbox()
    if box is None:
        return None
    x0, y0, x1, y1 = box
    width, height = x1 - x0, y1 - y0
    expected_w, expected_h = extent
    if width < 128 or height < 72 or abs(width - expected_w) > max(4, expected_w * .03) or abs(height - expected_h) > max(4, expected_h * .03):
        return None
    mid = x0 + width // 2
    left, right_box = (x0, y0, mid, y1), (mid, y0, x1, y1)
    green_box, red_box = (right_box, left) if right else (left, right_box)
    green_area = (green_box[2] - green_box[0]) * height
    red_area = (red_box[2] - red_box[0]) * height
    if count_on(green, green_box) < .95 * green_area or count_on(red, red_box) < .95 * red_area:
        return None
    return box


def verify_avd_name(receipt, expected):
    require(re.fullmatch(r"urgal2-generated-[A-Za-z0-9]+", expected), "invalid owned AVD name")
    require(receipt.splitlines() == [expected, "OK"], "AVD ownership mismatch; refusing device mutation")


class Adb:
    def __init__(self, executable, serial, avd_name):
        require(re.fullmatch(r"emulator-\d+", serial), "only explicit dedicated emulators are admitted")
        self.prefix = [str(executable), "-s", serial]
        verify_avd_name(self.text("emu", "avd", "name"), avd_name)
        require(self.text("shell", "getprop", "ro.kernel.qemu").strip() == "1", "not a virtual device")
        require(self.text("shell", "getprop", "ro.build.version.sdk").strip() == "36", "not API36")
        require(self.text("shell", "getprop", "ro.product.cpu.abi").strip() == "x86_64", "not x86_64 AVD")

    def run(self, *args, timeout=20):
        return subprocess.run(self.prefix + [str(a) for a in args], check=True, timeout=timeout, stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout

    def text(self, *args, timeout=20):
        return self.run(*args, timeout=timeout).decode("utf-8", errors="replace")

    def tap(self, x, y):
        self.run("shell", "input", "tap", x, y)

    def label(self, exact, timeout=40):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            try:
                self.run("shell", "uiautomator", "dump", "/sdcard/urgal-generated-ui.xml", timeout=8)
                root = ElementTree.fromstring(self.text("exec-out", "cat", "/sdcard/urgal-generated-ui.xml"))
                nodes = [node for node in root.iter("node") if exact in (node.get("text"), node.get("content-desc")) and node.get("enabled") == "true"]
                if len(nodes) == 1:
                    bounds = re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", nodes[0].get("bounds", ""))
                    if bounds:
                        a, b, c, d = map(int, bounds.groups())
                        self.tap((a + c) // 2, (b + d) // 2)
                        return
            except (subprocess.SubprocessError, ElementTree.ParseError):
                pass
            time.sleep(.25)
        raise RuntimeError(f"enabled exact UI label not found: {exact}")

    def pixels(self, right, extent, path, timeout=40):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            raw = self.run("exec-out", "screencap", "-p", timeout=10)
            image = Image.open(BytesIO(raw))
            box = texture_box(image, right, extent)
            if box:
                path.write_bytes(raw)
                return box
            time.sleep(.25)
        raise RuntimeError(f"generated texture not observed: right={right} extent={extent}")


def wait_event(adb, pid, start, predicate, timeout=45):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        events = parse_log(adb.text("logcat", "-d", "--pid", pid, "-v", "brief", "-s", TAG), pid)
        for i, event in enumerate(events[start:], start):
            if predicate(event):
                return i + 1, event
        time.sleep(.2)
    raise RuntimeError("actual native event not observed")


def run(args):
    adb = Adb(args.adb, args.serial, args.avd_name)
    args.output.mkdir(parents=True, exist_ok=True)
    adb.run("install", "-r", args.apk, timeout=120)
    adb.run("shell", "am", "force-stop", PACKAGE)
    adb.run("logcat", "-c")
    adb.run("shell", "am", "start", "-W", "-n", ACTIVITY, timeout=40)
    pid_text = adb.text("shell", "pidof", PACKAGE).strip()
    require(pid_text.isdecimal(), "expected exactly one app process")
    pid = int(pid_text)
    cursor = 0
    old_session = 0
    old_rotation = adb.text("shell", "settings", "get", "system", "user_rotation").strip()
    old_auto = adb.text("shell", "settings", "get", "system", "accelerometer_rotation").strip()
    require(old_rotation in {"0", "1", "2", "3", "null"} and old_auto in {"0", "1", "null"}, "unexpected dedicated AVD rotation settings")
    rotation = 0 if old_rotation in {"0", "2", "null"} else 1
    adb.run("shell", "settings", "put", "system", "accelerometer_rotation", "0")
    try:
        for cycle in range(args.cycles):
            adb.label("Start generated demo")
            cursor, first = wait_event(adb, pid, cursor, lambda e: e.kind == "PRESENTED" and e.session > old_session and e.fields[1] == 0)
            session, epoch = first.session, first.epoch
            extent = first.fields[2:]
            cursor, _ = wait_event(adb, pid, cursor, lambda e: e.kind == "READY" and e.session == session and e.epoch == epoch)
            box = adb.pixels(False, extent, args.output / f"cycle-{cycle:02d}-left.png")
            adb.tap((box[0] + box[2]) // 2, (box[1] + box[3]) // 2)
            cursor, _ = wait_event(adb, pid, cursor, lambda e: e.kind == "PRESENTED" and e.session == session and e.epoch == epoch and e.fields[1] == 1)
            adb.pixels(True, extent, args.output / f"cycle-{cycle:02d}-right.png")
            rotation ^= 1
            adb.run("shell", "settings", "put", "system", "user_rotation", rotation)
            cursor, _ = wait_event(adb, pid, cursor, lambda e: e.kind == "INVALIDATED" and e.session == session and e.epoch == epoch)
            cursor, _ = wait_event(adb, pid, cursor, lambda e: e.kind == "RETIRED" and e.session == session and e.epoch == epoch)
            cursor, rotated = wait_event(adb, pid, cursor, lambda e: e.kind == "PRESENTED" and e.session == session and e.epoch > epoch and e.fields[1] == 0 and e.fields[2:] != extent)
            epoch, extent = rotated.epoch, rotated.fields[2:]
            adb.pixels(True, extent, args.output / f"cycle-{cycle:02d}-rotated.png")
            adb.run("shell", "input", "keyevent", "KEYCODE_HOME")
            cursor, _ = wait_event(adb, pid, cursor, lambda e: e.kind == "INVALIDATED" and e.session == session and e.epoch == epoch)
            cursor, _ = wait_event(adb, pid, cursor, lambda e: e.kind == "RETIRED" and e.session == session and e.epoch == epoch)
            adb.run("shell", "am", "start", "-W", "-n", ACTIVITY, timeout=40)
            require(adb.text("shell", "pidof", PACKAGE).strip() == str(pid), "process restarted instead of surviving lifecycle")
            cursor, resumed = wait_event(adb, pid, cursor, lambda e: e.kind == "PRESENTED" and e.session == session and e.epoch > epoch and e.fields[1] == 0)
            epoch, extent = resumed.epoch, resumed.fields[2:]
            adb.pixels(True, extent, args.output / f"cycle-{cycle:02d}-resumed.png")
            adb.label("Close native owner")
            cursor, _ = wait_event(adb, pid, cursor, lambda e: e.kind == "CLOSED" and e.session == session and e.fields == (1,))
            old_session = session
            print(f"ANDROID_AVD_CYCLE=PASS cycle={cycle + 1} session={session}", flush=True)
        raw_log = adb.text("logcat", "-d", "--pid", pid, "-v", "brief", "-s", TAG)
        (args.output / "generated-native-receipts.txt").write_text(raw_log)
        count = validate_trace(parse_log(raw_log, pid), args.cycles)
        print(f"ANDROID_AVD_GENERATED_VULKAN=PASS api=36 abi=x86_64 cycles={args.cycles} receipts={count}")
    finally:
        for name, value in (("user_rotation", old_rotation), ("accelerometer_rotation", old_auto)):
            if value == "null":
                adb.run("shell", "settings", "delete", "system", name)
            else:
                adb.run("shell", "settings", "put", "system", name, value)
        adb.run("shell", "rm", "-f", "/sdcard/urgal-generated-ui.xml")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--adb", type=Path, required=True)
    parser.add_argument("--serial", required=True)
    parser.add_argument("--avd-name", required=True)
    parser.add_argument("--apk", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--cycles", type=int, default=20)
    args = parser.parse_args()
    require(1 <= args.cycles <= 20, "invalid cycle bound")
    require(args.apk.is_file(), "missing actual generated APK")
    run(args)


if __name__ == "__main__":
    main()
