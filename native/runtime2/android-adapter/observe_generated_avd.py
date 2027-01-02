#!/usr/bin/env python3
"""Dedicated API36 AVD witness: actual native receipts AND observed Flutter pixels."""
from dataclasses import dataclass
from io import BytesIO
from pathlib import Path
import argparse
import re
import subprocess
import threading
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
    "STORED": re.compile(r"STORED session=(\d+) epoch=(\d+)$"),
    "ENTIS_STAGE": re.compile(r"ENTIS_STAGE session=(\d+) epoch=(\d+) stage=([012]) revision=([123])$"),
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


MAX_RECEIPTS = 8192
MAX_LINE_BYTES = 1024
MAX_FENCE_BYTES = MAX_RECEIPTS * MAX_LINE_BYTES
LOG_HEADER = "--------- beginning of main"
SEQUENCE = re.compile(r"seq=([1-9][0-9]{0,18}) (.+)$")
INVALIDATE_DIAGNOSTIC = re.compile(r"native_invalidate session=[0-9]+ epoch=[0-9]+ source=(?:app|cleanup|detach) phase=[A-Z_]+ status=-?[0-9]+ reason=(?:deadline|poisoned_guard|admission) gpu_phase=[0-9]+ elapsed_ms=[0-9]+$")


GENERATED_ERROR_CODES = frozenset({
    "direct_close_unverified", "direct_followup", "direct_input_interrupted",
    "direct_missing_store", "direct_retire_poisoned", "direct_unexpected_store",
    "entis_missing_stage", "entis_stage_mismatch", "epoch", "native_close", "native_draw", "native_replace", "native_retire",
    "native_retry", "native_stale", "owner", "surface", "surface_callback",
    "surface_release", "timeout",
})


def failure_payload(level, payload):
    if level == "E" and (payload in GENERATED_ERROR_CODES or INVALIDATE_DIAGNOSTIC.fullmatch(payload)):
        return payload
    if level == "W" and payload == "reply_delivery_failed":
        return payload
    return None


@dataclass(frozen=True)
class Receipt:
    sequence: int
    event: Event
    line: str


def parse_receipt(line, pid):
    if line == LOG_HEADER:
        return None
    require(len(line.encode("utf-8")) <= MAX_LINE_BYTES, "native receipt line exceeded bound")
    match = LOG.fullmatch(line)
    require(match is not None, "malformed filtered native receipt")
    level, receipt_pid, payload = match.groups()
    require(int(receipt_pid) == pid, "native receipt PID mismatch")
    sequence = SEQUENCE.fullmatch(payload)
    require(sequence is not None, "missing/malformed native receipt sequence")
    serial, payload = sequence.groups()
    require(level == "I", "native host failure: " + (
        failure_payload(level, payload) or "generated error receipt"))
    for kind, pattern in PATTERNS.items():
        result = pattern.fullmatch(payload)
        if result:
            session, *fields = map(int, result.groups())
            require(session > 0, "invalid session receipt")
            return Receipt(int(serial), Event(kind, session, tuple(fields)), line)
    raise RuntimeError("unexpected native receipt kind")


def parse_records(text, pid, first_sequence=None):
    require(len(text.encode("utf-8")) <= MAX_FENCE_BYTES, "native receipt snapshot exceeded bound")
    require(not text or text.endswith("\n"), "truncated native receipt snapshot")
    records = []
    expected = first_sequence
    for line in text.splitlines():
        receipt = parse_receipt(line, pid)
        if receipt is None:
            continue
        if expected is not None:
            require(receipt.sequence == expected, "missing/duplicate/out-of-order native receipt sequence")
        expected = receipt.sequence + 1
        require(len(records) < MAX_RECEIPTS, "native receipt snapshot exceeded event bound")
        records.append(receipt)
    return records


def parse_log(text, pid):
    return [record.event for record in parse_records(text, pid, first_sequence=1)]


class ReceiptLedger:
    """Append-only bounded ledger from a single actual logcat stream.

    Ring dumps are only observation fences. They cannot fill a gap, replace
    history, advance the stream cursor, or qualify missing native receipt data.
    """
    def __init__(self, limit=MAX_RECEIPTS):
        require(0 < limit <= MAX_RECEIPTS, "invalid generated receipt ledger bound")
        self.limit = limit
        self.records = []
        self.last_fence = 0

    def append(self, record):
        require(len(self.records) < self.limit, "native receipt stream capacity exceeded")
        require(record.sequence == len(self.records) + 1, "missing/duplicate/out-of-order native receipt sequence")
        self.records.append(record)

    def fence(self, suffix):
        tail = suffix[-1].sequence if suffix else 0
        require(tail >= self.last_fence, "native receipt fence regressed or became empty")
        if tail > len(self.records):
            return None  # stream has not delivered the actual observed tail yet
        if suffix:
            first = suffix[0].sequence
            require(first > 0 and self.records[first - 1:tail] == suffix, "native receipt snapshot suffix disagrees with stream")
        elif self.records:
            # A first empty dump may race the first native receipt. Do not
            # promote a stream receipt which the actual fence did not observe.
            require(self.last_fence == 0, "native receipt fence became empty")
        self.last_fence = tail
        return [record.event for record in self.records[:tail]]


class ReceiptCollector:
    """One owned continuous logcat process, no restart/backfill."""
    def __init__(self, adb, pid):
        self.pid = pid
        self.ledger = ReceiptLedger()
        self.condition = threading.Condition()
        self.error = None
        self.closing = False
        self.final_sequence = None
        self.process = subprocess.Popen(
            adb.prefix + ["logcat", "-b", "main", "--pid", str(pid), "-v", "brief", "-s", TAG],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        self.reader = threading.Thread(target=self._read, name="generated-receipt-reader", daemon=True)
        self.reader.start()

    def _read(self):
        try:
            while True:
                raw = self.process.stdout.readline(MAX_LINE_BYTES + 1)
                if not raw:
                    with self.condition:
                        if self.closing:
                            return
                    raise RuntimeError("native receipt stream EOF")
                require(len(raw) <= MAX_LINE_BYTES and raw.endswith(b"\n"), "truncated/oversized native receipt stream line")
                record = parse_receipt(raw.decode("utf-8", errors="strict").rstrip("\r\n"), self.pid)
                if record is not None:
                    with self.condition:
                        self.ledger.append(record)
                        self.condition.notify_all()
        except (RuntimeError, OSError, UnicodeError) as error:
            with self.condition:
                self.error = str(error)
                self.condition.notify_all()

    def _check(self):
        require(not self.closing, "native receipt stream already closed")
        require(self.error is None, self.error or "native receipt stream failed")
        require(self.process.poll() is None and self.reader.is_alive(), "native receipt stream exited")

    def snapshot(self, raw, timeout=5):
        suffix = parse_records(raw, self.pid)
        end = time.monotonic() + timeout
        with self.condition:
            while True:
                self._check()
                result = self.ledger.fence(suffix)
                if result is not None:
                    return result
                remaining = end - time.monotonic()
                require(remaining > 0, "native receipt stream did not deliver observed fence")
                self.condition.wait(remaining)

    def final(self, raw):
        events = self.snapshot(raw)
        with self.condition:
            self._check()
            require(len(events) == len(self.ledger.records), "unobserved native receipt after final fence")
            self.final_sequence = len(events)
            return events, "\n".join(record.line for record in self.ledger.records) + "\n"

    def failure(self):
        with self.condition:
            return "\n".join(record.line for record in self.ledger.records[-40:])

    def close(self, verified=False):
        # Only this Popen child is stopped. No indefinite waits or reconnects.
        premature = None
        with self.condition:
            if verified:
                try:
                    self._check()
                except RuntimeError as error:
                    premature = error
            self.closing = True
            self.condition.notify_all()
        if self.process.poll() is None:
            self.process.terminate()
            try:
                self.process.wait(timeout=2)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait(timeout=2)
        self.reader.join(timeout=2)
        require(not self.reader.is_alive(), "native receipt stream reader did not exit")
        self.process.stdout.close()
        if premature is not None:
            raise premature
        if verified:
            require(self.error is None, self.error or "native receipt stream failed during close")
            require(self.final_sequence == len(self.ledger.records), "unexpected native receipt after final fence")


def trace_state(events, engine="demo"):
    active = None
    last = 0
    current = None
    sessions = []
    for index, event in enumerate(events):
        if active is None:
            require(event.kind == "PRESENTED" and event.session > last, "session did not begin with a new actual frame")
            active = event.session
            last = active
            current = {"presented": set(), "invalid": set(), "retired": set(), "extents": {}, "latest": None,
                       "ready": 0, "confirm": 0, "stored": 0, "frames": 0,
                       "stage": -1, "stage_receipts": 0, "pending_stage": False}
        require(event.session == active, "overlapping/stale session event")
        if current["pending_stage"]:
            require(event.kind == "ENTIS_STAGE", "Entis actual frame lacks adjacent stage receipt")
        if event.kind == "CLOSED":
            require(event.fields == (1,) and current["ready"] == 1 and current["confirm"] == (2 if engine == "entis" else 1) and current["frames"] >= (5 if engine == "entis" else 4),
                    "unclean close or missing generated frame/input witnesses")
            require(current["stored"] == (1 if engine == "ethornell" else 0), "missing actual direct store or unexpected Demo store")
            if engine == "entis":
                require(current["stage"] == 2 and current["stage_receipts"] == current["frames"],
                        "missing exact generated Entis stage sequence")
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
                prior = current["presented"] | current["invalid"] | current["retired"]
                require(not prior or epoch > max(prior), "target epoch regressed")
                require((current["presented"] | current["invalid"]) <= current["retired"], "new target overlaps old live epoch")
            require(current["extents"].get(epoch, (width, height)) == (width, height), "extent changed within same epoch")
            current["extents"][epoch] = (width, height)
            current["latest"] = (index + 1, event)
            current["presented"].add(epoch)
            current["frames"] += 1
            current["confirm"] += confirm
            if engine == "entis":
                current["pending_stage"] = True
        elif event.kind == "ENTIS_STAGE":
            require(engine == "entis" and current["pending_stage"] and index > 0,
                    "unexpected Entis stage receipt")
            prior = events[index - 1]
            _, stage, revision = event.fields
            require(prior.kind == "PRESENTED" and prior.epoch == epoch
                    and epoch not in current["invalid"], "Entis stage without matching live frame")
            confirm = prior.fields[1]
            expected = 0 if current["stage"] < 0 else current["stage"] + confirm
            require((current["stage"] >= 0 or confirm == 0)
                    and stage == expected and revision == stage + 1 and stage <= 2,
                    "Entis stage is stale, skipped or unanchored")
            current["stage"] = stage
            current["stage_receipts"] += 1
            current["pending_stage"] = False
        elif event.kind == "READY":
            require(epoch in current["presented"] and epoch not in current["invalid"], "READY without live actual frame")
            current["ready"] += 1
        elif event.kind == "STORED":
            require(engine == "ethornell" and index > 0 and
                    events[index - 1].kind == "PRESENTED" and
                    events[index - 1].session == active and events[index - 1].epoch == epoch and
                    events[index - 1].fields[1] == 1 and current["ready"] == 1 and
                    current["confirm"] == 1 and current["stored"] == 0 and epoch not in current["invalid"],
                    "direct store without exact actual accepted input/present")
            current["stored"] = 1
        elif event.kind == "INVALIDATED":
            require(epoch not in current["invalid"], "duplicate invalidation receipt")
            if epoch not in current["presented"]:
                prior = current["presented"] | current["invalid"] | current["retired"]
                require(not prior or epoch > max(prior), "unpresented target epoch regressed")
                require((current["presented"] | current["invalid"]) <= current["retired"], "unpresented target overlaps old live epoch")
            current["invalid"].add(epoch)
        elif event.kind == "RETIRED":
            require(epoch in current["invalid"] and epoch not in current["retired"], "retire without fresh invalidation")
            current["retired"].add(epoch)
    return active, current, sessions


def validate_trace(events, count, engine="demo"):
    active, _, sessions = trace_state(events, engine)
    require(active is None and len(sessions) == count, "incomplete lifecycle trace")
    return len(events)


MIN_TEXTURE_EXTENT = (128, 72)


def latest_live_present(events, session, after_epoch, previous_extent=None, engine="demo", confirmed=True, unconfirmed_frame=True):
    """Return only the newest live same-session actual target, not an old receipt."""
    active, current, _ = trace_state(events, engine)
    if active != session:
        return None
    if engine == "ethornell":
        expected = int(confirmed)
        if (current["ready"], current["confirm"], current["stored"]) != (1, expected, expected):
            return None
    elif engine == "entis":
        if (current["ready"] != 1 or current["pending_stage"] or
                current["confirm"] != confirmed or current["stage"] != confirmed or
                current["frames"] != current["stage_receipts"]):
            return None
    else:
        require(current["ready"] == 1 and current["confirm"] == 1, "missing/duplicate initial ready/input receipt")
    if current["latest"] is None:
        return None
    cursor, event = current["latest"]
    if event.epoch <= after_epoch or event.epoch in current["invalid"] or event.epoch in current["retired"]:
        return None
    extent = event.fields[2:]
    minimum = (128, 96) if engine in {"ethornell", "entis"} else MIN_TEXTURE_EXTENT
    if (unconfirmed_frame and event.fields[1] != 0) or extent == previous_extent or any(v < low for v, low in zip(extent, minimum)):
        return None
    if engine in {"ethornell", "entis"} and abs(3 * extent[0] - 4 * extent[1]) > 7:
        return None
    return cursor, event


def matching_successor(before, after, image, session, after_epoch, previous_extent, landscape, right,
                       engine="demo", confirmed=True, unconfirmed_frame=True):
    """Color match must be bracketed by the same live native epoch and extent."""
    first = latest_live_present(before, session, after_epoch, previous_extent, engine, confirmed, unconfirmed_frame)
    last = latest_live_present(after, session, after_epoch, previous_extent, engine, confirmed, unconfirmed_frame)
    if first is None or last is None:
        return None
    _, a = first
    _, b = last
    if a.epoch != b.epoch or a.fields[2:] != b.fields[2:] or image.width == image.height:
        return None
    if landscape is not None and (image.width > image.height) != landscape:
        return None
    box = texture_box(image, right, b.fields[2:], engine)
    return (*last, box) if box else None


def count_on(mask, box=None):
    return (mask.crop(box) if box else mask).histogram()[255]


def generated_color_diagnostic(image, extent, anchor=None):
    """Failure-only finite numeric evidence from the owned generated screen."""
    r, g, b = image.convert("RGB").split()
    high = [255 if i >= 240 else 0 for i in range(256)]
    low = [255 if i <= 15 else 0 for i in range(256)]
    blue = ImageChops.multiply(ImageChops.multiply(r.point(low), g.point(low)), b.point(high))
    yellow = ImageChops.multiply(ImageChops.multiply(r.point(high), g.point(high)), b.point(low))
    result = (f"screen={image.width}x{image.height} expected={extent} "
              f"blue_box={blue.getbbox()} blue_pixels={count_on(blue)} "
              f"yellow_box={yellow.getbbox()} yellow_pixels={count_on(yellow)}")
    if anchor is not None:
        x0, y0, x1, y1 = anchor
        if 0 <= x0 < x1 <= image.width and 0 <= y0 < y1 <= image.height:
            result += (f" prior_blue_box={anchor} prior_blue_pixels={count_on(blue, anchor)} "
                       f"prior_yellow_pixels={count_on(yellow, anchor)}")
    return result


def entis_texture_box(image, stage, extent):
    """Observe all independently authored logical cells in actual AVD pixels.
    The two-pixel border of each scaled cell is excluded; sampled pixels are
    exact RGB. This is a software-AVD display witness, not physical parity.
    """
    require(type(stage) is int and 0 <= stage <= 2, "unknown generated Entis stage")
    fixture = Path(__file__).resolve().parent.parent / "entis-adapter/tests/fixtures/native_owner_scene.rgba.hex"
    frames = fixture.read_text().splitlines()
    require(len(frames) == 3 and all(len(bytes.fromhex(line)) == 192 for line in frames),
            "invalid independent Entis oracle")
    expected = Image.frombytes("RGBA", (8, 6), bytes.fromhex(frames[stage])).convert("RGB")
    color = expected.getpixel((1, 1))
    r, g, b = image.convert("RGB").split()
    masks = [channel.point([255 if i == value else 0 for i in range(256)])
             for channel, value in zip((r, g, b), color)]
    anchor = ImageChops.multiply(ImageChops.multiply(masks[0], masks[1]), masks[2]).getbbox()
    if not anchor:
        return None
    w, h = extent
    aw, ah = anchor[2] - anchor[0], anchor[3] - anchor[1]
    if (w < 128 or h < 96 or abs(3 * w - 4 * h) > 7 or
            abs(aw - w * 6 / 8) > 4 or abs(ah - h * 4 / 6) > 4):
        return None
    # The oracle interior color encloses the central 6x4 cells. Infer the
    # enclosing native surface bounds; then verify every cell incl black rim.
    left = (anchor[0] + anchor[2] - w) // 2
    top = (anchor[1] + anchor[3] - h) // 2
    if left < 0 or top < 0 or left + w > image.width or top + h > image.height:
        return None
    rgb = image.convert("RGB")
    for y in range(6):
        for x in range(8):
            x0, x1 = left + x * w // 8 + 2, left + (x + 1) * w // 8 - 2
            y0, y1 = top + y * h // 6 + 2, top + (y + 1) * h // 6 - 2
            if x1 <= x0 or y1 <= y0:
                return None
            want = expected.getpixel((x, y))
            cell = rgb.crop((x0, y0, x1, y1))
            # Exact byte comparison; no hardcoded success colors or mock image.
            if ImageChops.difference(cell, Image.new("RGB", cell.size, want)).getbbox() is not None:
                return None
    return (left, top, left + w, top + h)


def texture_box(image, right, extent, engine="demo"):
    """Independent generated-color witness, not a physical-GPU pixel oracle."""
    if engine == "entis":
        return entis_texture_box(image, right, extent)
    r, g, b = image.convert("RGB").split()
    high = [255 if i >= 240 else 0 for i in range(256)]
    low = [255 if i <= 15 else 0 for i in range(256)]
    if engine == "ethornell":
        # Actual authored native blue -> yellow full target, not Demo halves
        # and not a shell overlay. Retain the same strict pixel thresholds.
        if right:
            mask = ImageChops.multiply(ImageChops.multiply(r.point(high), g.point(high)), b.point(low))
        else:
            mask = ImageChops.multiply(ImageChops.multiply(r.point(low), g.point(low)), b.point(high))
        box = mask.getbbox()
        if box is None:
            return None
        width, height = box[2] - box[0], box[3] - box[1]
        expected_w, expected_h = extent
        if (width < 128 or height < 96 or abs(3 * width - 4 * height) > 7
                or abs(3 * expected_w - 4 * expected_h) > 7 or abs(width - expected_w) > max(4, expected_w * .03)
                or abs(height - expected_h) > max(4, expected_h * .03)):
            return None
        return box if count_on(mask, box) >= .95 * width * height else None
    require(engine == "demo", "unknown generated pixel profile")
    red = ImageChops.multiply(ImageChops.multiply(r.point(high), g.point(low)), b.point(low))
    green = ImageChops.multiply(ImageChops.multiply(g.point(high), r.point(low)), b.point(low))
    box = ImageChops.lighter(red, green).getbbox()
    if box is None:
        return None
    x0, y0, x1, y1 = box
    width, height = x1 - x0, y1 - y0
    expected_w, expected_h = extent
    if width < MIN_TEXTURE_EXTENT[0] or height < MIN_TEXTURE_EXTENT[1] or abs(width - expected_w) > max(4, expected_w * .03) or abs(height - expected_h) > max(4, expected_h * .03):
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


def actual_events(adb, pid):
    require(adb.receipts.pid == pid, "native receipt collector PID mismatch")
    raw = adb.text("logcat", "-d", "-b", "main", "--pid", pid, "-v", "brief", "-s", TAG)
    return adb.receipts.snapshot(raw)


def failure_receipts(events):
    # Only parsed, bounded generated lifecycle receipts. No arbitrary logcat.
    return "\n".join(f"{e.kind} session={e.session} fields={e.fields}" for e in events[-40:])


def failure_receipts_from_raw(text, pid):
    # Failure-only: keep the last valid generated lifecycle events even when
    # strict parse_log rejects an error. Never print arbitrary logcat.
    events = []
    for line in text.splitlines():
        if len(line.encode("utf-8")) > MAX_LINE_BYTES:
            continue
        match = LOG.fullmatch(line)
        if not match or int(match.group(2)) != pid:
            continue
        level, _, payload = match.groups()
        sequence = SEQUENCE.fullmatch(payload)
        if not sequence:
            continue
        serial, event = sequence.groups()
        if level == "I" and any(pattern.fullmatch(event) for pattern in PATTERNS.values()):
            events.append(f"seq={serial} {event}")
        elif failure_payload(level, event) is not None:
            events.append(f"seq={serial} {event}")
    return "\n".join(events[-40:])


def wait_pixels_successor(adb, pid, cursor, session, after_epoch, previous_extent, landscape, right, path, timeout=45,
                          engine="demo", confirmed=True, unconfirmed_frame=True, diagnostic_anchor=None):
    """Follow real native events and actual screencaps until a live target matches.

    Rotation can retire several transient layouts. Never freeze on the first
    changed extent, nor accept pixels from an invalidated/superseded epoch.
    """
    end = time.monotonic() + timeout
    latest = []
    pixel_diagnostic = "no eligible live successor screenshot"
    while time.monotonic() < end:
        before = actual_events(adb, pid)
        require(len(before) >= cursor, "native receipt log regressed")
        latest = before
        candidate = latest_live_present(before, session, after_epoch, previous_extent, engine, confirmed, unconfirmed_frame)
        if candidate is not None and candidate[0] > cursor:
            raw = adb.run("exec-out", "screencap", "-p", timeout=10)
            image = Image.open(BytesIO(raw))
            if engine == "ethornell":
                pixel_diagnostic = generated_color_diagnostic(image, candidate[1].fields[2:], diagnostic_anchor)
            after = actual_events(adb, pid)
            require(len(after) >= len(before) and after[:len(before)] == before, "native receipt log changed during screenshot")
            latest = after
            found = matching_successor(before, after, image, session, after_epoch, previous_extent, landscape, right,
                                       engine, confirmed, unconfirmed_frame)
            if found:
                index, event, box = found
                path.write_bytes(raw)
                return (len(after) if engine in {"ethornell", "entis"} else index), event, box
        time.sleep(.2)
    print(f"generated successor failure: session={session} after_epoch={after_epoch} previous_extent={previous_extent} landscape={landscape} right={right}\n{failure_receipts(latest)}", flush=True)
    if engine == "ethornell":
        print(f"generated direct pixel failure: {pixel_diagnostic}", flush=True)
    raise RuntimeError("no matching actual live successor texture after lifecycle change")


def wait_event(adb, pid, start, predicate, timeout=45):
    end = time.monotonic() + timeout
    events = []
    while time.monotonic() < end:
        events = actual_events(adb, pid)
        for i, event in enumerate(events[start:], start):
            if predicate(event):
                return i + 1, event
        time.sleep(.2)
    print(f"generated event timeout: cursor={start}\n{failure_receipts(events)}", flush=True)
    raise RuntimeError("actual native event not observed")


def wait_home_retired(adb, pid, cursor, session, after_epoch, timeout=45, engine="demo"):
    """The confirmed visible epoch and any intermediate target must be retired
    after the actual HOME action, before the test relaunches the Activity."""
    end = time.monotonic() + timeout
    latest = []
    while time.monotonic() < end:
        latest = actual_events(adb, pid)
        require(len(latest) >= cursor, "native receipt log regressed")
        active, state, _ = trace_state(latest, engine)
        require(active == session, "session closed or changed on HOME")
        if (after_epoch in state["retired"] and
                (state["presented"] | state["invalid"]) <= state["retired"] and
                any(e.kind == "RETIRED" and e.session == session and e.epoch >= after_epoch for e in latest[cursor:])):
            return len(latest), max(state["retired"])
        time.sleep(.2)
    print(f"generated HOME retirement failure: session={session} after_epoch={after_epoch}\n{failure_receipts(latest)}", flush=True)
    raise RuntimeError("actual HOME retirement not observed")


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
    adb.receipts = ReceiptCollector(adb, pid)
    verified = False
    try:
        adb.run("shell", "settings", "put", "system", "accelerometer_rotation", "0")
        if args.engine in {"ethornell", "entis"}:
            adb.label("Demo generated")
            adb.label("Ethornell generated" if args.engine == "ethornell" else "Entis generated")
        for cycle in range(args.cycles):
            if args.engine == "entis":
                initial_cursor = cursor
                adb.label("Start generated Entis")
                cursor, ready = wait_event(adb, pid, cursor, lambda e: e.kind == "READY" and e.session > old_session)
                cursor, first, box = wait_pixels_successor(
                    adb, pid, initial_cursor, ready.session, 0, None, None, 0,
                    args.output / f"cycle-{cycle:02d}-stage0.png", engine="entis", confirmed=0,
                )
                session, epoch, extent = first.session, first.epoch, first.fields[2:]
                tap_cursor = cursor
                adb.tap((box[0] + box[2]) // 2, (box[1] + box[3]) // 2)
                cursor, stage1, _ = wait_pixels_successor(
                    adb, pid, tap_cursor, session, epoch - 1, None, None, 1,
                    args.output / f"cycle-{cycle:02d}-stage1.png", engine="entis",
                    confirmed=1, unconfirmed_frame=False,
                )
                require(stage1.epoch == epoch and stage1.fields[2:] == extent, "Entis tap changed target")
                with Image.open(args.output / f"cycle-{cycle:02d}-stage1.png") as initial:
                    require(initial.width != initial.height, "rotation requires real display")
                    initial_landscape = initial.width > initial.height
                rotation ^= 1
                adb.run("shell", "settings", "put", "system", "user_rotation", rotation)
                cursor, _ = wait_event(adb, pid, cursor, lambda e: e.kind == "INVALIDATED" and e.session == session and e.epoch == epoch)
                cursor, _ = wait_event(adb, pid, cursor, lambda e: e.kind == "RETIRED" and e.session == session and e.epoch == epoch)
                cursor, rotated, box = wait_pixels_successor(
                    adb, pid, cursor, session, epoch, extent, not initial_landscape, 1,
                    args.output / f"cycle-{cycle:02d}-rotated.png", engine="entis", confirmed=1,
                )
                epoch, extent = rotated.epoch, rotated.fields[2:]
                key_cursor = cursor
                adb.run("shell", "input", "keyevent", "KEYCODE_ENTER")
                cursor, stage2, box = wait_pixels_successor(
                    adb, pid, key_cursor, session, epoch - 1, None, not initial_landscape, 2,
                    args.output / f"cycle-{cycle:02d}-stage2.png", engine="entis",
                    confirmed=2, unconfirmed_frame=False,
                )
                require(stage2.epoch == epoch and stage2.fields[2:] == extent, "Entis Return changed target")
                # A third edge must never advance or replay the neutral fixture.
                adb.tap((box[0] + box[2]) // 2, (box[1] + box[3]) // 2)
                adb.run("shell", "input", "keyevent", "KEYCODE_ENTER")
                time.sleep(.5)
                active, state, _ = trace_state(actual_events(adb, pid), "entis")
                require(active == session and state["stage"] == 2 and state["confirm"] == 2,
                        "unexpected third Entis advance")
                adb.run("shell", "input", "keyevent", "KEYCODE_HOME")
                cursor, epoch = wait_home_retired(adb, pid, cursor, session, epoch, engine="entis")
                adb.run("shell", "am", "start", "-W", "-n", ACTIVITY, timeout=40)
                require(adb.text("shell", "pidof", PACKAGE).strip() == str(pid), "Entis process restarted")
                cursor, resumed, _ = wait_pixels_successor(
                    adb, pid, cursor, session, epoch, None, not initial_landscape, 2,
                    args.output / f"cycle-{cycle:02d}-resumed.png", engine="entis", confirmed=2,
                )
                adb.label("Close native owner")
                cursor, _ = wait_event(adb, pid, cursor, lambda e: e.kind == "CLOSED" and e.session == session and e.fields == (1,))
                old_session = session
                print(f"ANDROID_AVD_ENTIS_CYCLE=PASS cycle={cycle + 1} session={session} stage=2 advances=2", flush=True)
                continue
            if args.engine == "ethornell":
                initial_cursor = cursor
                adb.label("Start generated Ethornell")
                cursor, ready = wait_event(adb, pid, cursor, lambda e: e.kind == "READY" and e.session > old_session)
                cursor, first, box = wait_pixels_successor(
                    adb, pid, initial_cursor, ready.session, 0, None, None, False,
                    args.output / f"cycle-{cycle:02d}-blue.png", engine="ethornell", confirmed=False,
                )
                session, epoch, extent = first.session, first.epoch, first.fields[2:]
            else:
                adb.label("Start generated demo")
                cursor, first = wait_event(adb, pid, cursor, lambda e: e.kind == "PRESENTED" and e.session > old_session and e.fields[1] == 0)
                session, epoch = first.session, first.epoch
                extent = first.fields[2:]
                cursor, _ = wait_event(adb, pid, cursor, lambda e: e.kind == "READY" and e.session == session and e.epoch == epoch)
                box = adb.pixels(False, extent, args.output / f"cycle-{cycle:02d}-left.png")
            tap_cursor = cursor
            adb.tap((box[0] + box[2]) // 2, (box[1] + box[3]) // 2)
            cursor, _ = wait_event(adb, pid, cursor, lambda e: e.kind == "PRESENTED" and e.session == session and e.epoch == epoch and e.fields[1] == 1)
            if args.engine == "ethornell":
                cursor, _ = wait_event(adb, pid, cursor, lambda e: e.kind == "STORED" and e.session == session and e.epoch == epoch)
                right_path = args.output / f"cycle-{cycle:02d}-yellow.png"
                cursor, changed, _ = wait_pixels_successor(
                    adb, pid, tap_cursor, session, epoch - 1, None, None, True, right_path,
                    engine="ethornell", unconfirmed_frame=False, diagnostic_anchor=box,
                )
                require(changed.epoch == epoch and changed.fields[2:] == extent, "actual authored input visual changed target")
            else:
                right_path = args.output / f"cycle-{cycle:02d}-right.png"
                adb.pixels(True, extent, right_path)
            with Image.open(right_path) as initial:
                require(initial.width != initial.height, "rotation requires non-square actual display")
                initial_landscape = initial.width > initial.height
            rotation ^= 1
            adb.run("shell", "settings", "put", "system", "user_rotation", rotation)
            cursor, _ = wait_event(adb, pid, cursor, lambda e: e.kind == "INVALIDATED" and e.session == session and e.epoch == epoch)
            cursor, _ = wait_event(adb, pid, cursor, lambda e: e.kind == "RETIRED" and e.session == session and e.epoch == epoch)
            cursor, rotated, _ = wait_pixels_successor(adb, pid, cursor, session, epoch, extent,
                                                       not initial_landscape, True, args.output / f"cycle-{cycle:02d}-rotated.png", engine=args.engine)
            epoch, extent = rotated.epoch, rotated.fields[2:]
            adb.run("shell", "input", "keyevent", "KEYCODE_HOME")
            cursor, epoch = wait_home_retired(adb, pid, cursor, session, epoch, engine=args.engine)
            adb.run("shell", "am", "start", "-W", "-n", ACTIVITY, timeout=40)
            require(adb.text("shell", "pidof", PACKAGE).strip() == str(pid), "process restarted instead of surviving lifecycle")
            cursor, resumed, _ = wait_pixels_successor(adb, pid, cursor, session, epoch, None,
                                                       not initial_landscape, True, args.output / f"cycle-{cycle:02d}-resumed.png", engine=args.engine)
            epoch, extent = resumed.epoch, resumed.fields[2:]
            adb.label("Close native owner")
            cursor, _ = wait_event(adb, pid, cursor, lambda e: e.kind == "CLOSED" and e.session == session and e.fields == (1,))
            old_session = session
            cycle_marker = "ANDROID_AVD_CYCLE" if args.engine == "demo" else "ANDROID_AVD_ETHORNELL_CYCLE"
            print(f"{cycle_marker}=PASS cycle={cycle + 1} session={session}", flush=True)
        require(adb.text("shell", "pidof", PACKAGE).strip() == str(pid), "native receipt process changed before final fence")
        raw_ring = adb.text("logcat", "-d", "-b", "main", "--pid", pid, "-v", "brief", "-s", TAG)
        events, raw_log = adb.receipts.final(raw_ring)
        count = validate_trace(events, args.cycles, args.engine)
        require(parse_log(raw_log, pid) == events, "final native receipt ledger disagrees")
        (args.output / "generated-native-receipts.txt").write_text(raw_log)
        verified = True
    except Exception:
        # Bounded generated-only receipts on failure, even if the exact
        # successor matcher/trace rejected before its timeout.
        try:
            print("generated stream receipts:\n" + adb.receipts.failure(), flush=True)
            raw = adb.text("logcat", "-d", "-b", "main", "--pid", pid, "-v", "brief", "-s", TAG)
            print("generated ring diagnostics:\n" + failure_receipts_from_raw(raw, pid), flush=True)
        except (RuntimeError, subprocess.SubprocessError):
            pass
        raise
    finally:
        try:
            adb.receipts.close(verified)
        finally:
            for name, value in (("user_rotation", old_rotation), ("accelerometer_rotation", old_auto)):
                if value == "null":
                    adb.run("shell", "settings", "delete", "system", name)
                else:
                    adb.run("shell", "settings", "put", "system", name, value)
            adb.run("shell", "rm", "-f", "/sdcard/urgal-generated-ui.xml")
    final_marker = {
        "demo": "ANDROID_AVD_GENERATED_VULKAN",
        "ethornell": "ANDROID_AVD_ETHORNELL_GENERATED_VULKAN",
        "entis": "ANDROID_AVD_ENTIS_GENERATED_VULKAN",
    }[args.engine]
    coverage = (f" screen_frames={args.cycles * 5} logical_cells={args.cycles * 5 * 48}"
                if args.engine == "entis" else "")
    print(f"{final_marker}=PASS api=36 abi=x86_64 cycles={args.cycles} receipts={count}{coverage}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--adb", type=Path, required=True)
    parser.add_argument("--serial", required=True)
    parser.add_argument("--avd-name", required=True)
    parser.add_argument("--apk", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--engine", choices=("demo", "ethornell", "entis"), default="demo")
    parser.add_argument("--cycles", type=int, default=20)
    args = parser.parse_args()
    require(1 <= args.cycles <= (20 if args.engine == "demo" else 2), "invalid cycle bound")
    require(args.apk.is_file(), "missing actual generated APK")
    run(args)


if __name__ == "__main__":
    main()
