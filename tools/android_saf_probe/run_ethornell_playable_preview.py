#!/usr/bin/env python3
"""Real product APK + real Android picker regression, only on a disposable emulator.

The generated fixture has an authored red wait, a touch-dependent green frame,
private save and a timed, ordinary quit. No in-app diagnostic scene, SAF mock,
permission injection, or commercial game is used. This is not a GPU parity test.
"""
from __future__ import annotations

import argparse
from dataclasses import dataclass
from hashlib import sha256
from io import BytesIO
from pathlib import Path
import re
import subprocess
import time
from urllib.parse import unquote, urlsplit
import xml.etree.ElementTree as ET
from zipfile import ZipFile

from PIL import Image, UnidentifiedImageError

PACKAGE = "org.urgal.player.preview.ethornell"
FOLDER = "UrgalAndroidWitness"
REMOTE = "/sdcard/Documents/" + FOLDER
AUTHORED_TOUCH_HELD_SHA256 = "8b775a79f67207e9d675449ecce558331b46d4713453154871d63565e23de589"
# Actual mobile/theme_palette.gd primary normal/hover and paper background.
PALETTES = (
    ((247, 245, 237), ((19, 61, 57), (40, 90, 83))),
    ((15, 29, 27), ((46, 111, 99), (59, 135, 121))),
)
RED = (200, 0, 0)
GREEN = (0, 200, 0)
BOUNDS = re.compile(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]")
TIMEOUT = 75


class WitnessError(RuntimeError):
    pass


class NotRun(WitnessError):
    """No capable emulator; a failed qualification never counts as success."""


def check(condition: bool, message: str) -> None:
    if not condition:
        raise WitnessError(message)


def near(actual: tuple[int, ...], expected: tuple[int, ...], tolerance: int = 6) -> bool:
    return all(abs(a - b) <= tolerance for a, b in zip(actual[:3], expected))


def primary_button(image: Image.Image) -> tuple[int, int] | None:
    """Find a broad, filled top shelf primary control, not sparse text or a border.

    Geometry is derived from the actual rendered screen. The ordinary library
    always places its primary control above any remembered-game card controls.
    """
    width, height = image.size
    sample = image.convert("RGB")
    sample.thumbnail((480, 640), Image.Resampling.NEAREST)
    w, h = sample.size
    if w < 100 or h < 100:
        return None
    pixels = sample.load()
    for paper, fills in PALETTES:
        paper_count = sum(near(pixels[x, y], paper) for y in range(0, h, 5) for x in range(0, w, 5))
        if paper_count < (w // 5) * (h // 5) * 0.22:
            continue
        runs: list[tuple[int, int, int, int]] = []
        current: tuple[int, int, int, int] | None = None
        for y in range(h):
            xs = [x for x in range(w) if any(near(pixels[x, y], c) for c in fills)]
            row = None
            if xs:
                lo, hi = xs[0], xs[-1] + 1
                if hi - lo >= max(36, int(w * 0.20)) and len(xs) >= (hi - lo) * 0.72:
                    row = (lo, hi)
            if row is not None and current is not None and row[0] <= current[0] + w * 0.10 and row[1] >= current[1] - w * 0.10:
                current = (min(current[0], row[0]), max(current[1], row[1]), current[2], y + 1)
            else:
                if current is not None:
                    runs.append(current)
                current = (row[0], row[1], y, y + 1) if row else None
        if current is not None:
            runs.append(current)
        viable = [r for r in runs if r[3] - r[2] >= max(7, int(h * 0.009)) and (r[1] - r[0]) >= 2 * (r[3] - r[2])]
        if viable:
            left, right, top, bottom = min(viable, key=lambda r: r[2])
            return (int((left + right) * width / (2 * w)), int((top + bottom) * height / (2 * h)))
    return None


def game_color(image: Image.Image, color: tuple[int, int, int]) -> bool:
    """Require the central game surface, not one pixel or an icon."""
    rgb = image.convert("RGB")
    w, h = rgb.size
    if w < 300 or h < 300:
        return False
    # The actual 4:3 image is letterboxed on landscape devices. This inner
    # rectangle remains within its game surface in both supported orientations.
    crop = rgb.crop((int(w * 0.38), int(h * 0.33), int(w * 0.62), int(h * 0.67)))
    crop.thumbnail((80, 80), Image.Resampling.NEAREST)
    matches = sum(near(px, color, 12) for px in crop.getdata())
    return matches >= crop.width * crop.height * 0.98


@dataclass(frozen=True)
class UiTree:
    root: ET.Element

    def text_contains(self, text: str) -> bool:
        return any(text.casefold() in (n.get("text", "") + n.get("content-desc", "")).casefold()
                   for n in self.root.iter("node"))

    @property
    def picker(self) -> bool:
        return any("documentsui" in n.get("package", "").lower() for n in self.root.iter("node"))

    def action(self, *labels: str) -> tuple[int, int] | None:
        """Select a visible, enabled matching node or its clickable row parent."""
        wanted = {x.casefold() for x in labels if x}
        parents = {child: parent for parent in self.root.iter() for child in parent}
        points = set()
        for node in self.root.iter("node"):
            if not any(node.get(k, "").strip().casefold() in wanted for k in ("text", "content-desc")):
                continue
            current = node
            while current.tag == "node":
                if current.get("clickable") == "true" and current.get("enabled") == "true":
                    match = BOUNDS.fullmatch(current.get("bounds", ""))
                    if match:
                        x1, y1, x2, y2 = map(int, match.groups())
                        if x2 > x1 and y2 > y1:
                            points.add(((x1 + x2) // 2, (y1 + y2) // 2))
                    break
                if current not in parents:
                    break
                current = parents[current]
        if len(points) > 1:
            raise WitnessError("Ambiguous system DocumentsUI action: " + ", ".join(labels))
        return next(iter(points)) if points else None


def private_file_paths(output: str) -> list[str]:
    paths = output.splitlines()
    check(all(re.fullmatch(r"files/[A-Za-z0-9_.\-/]+", path)
              and ".." not in path.split("/") for path in paths),
          "Unexpected generated private file path")
    return paths


def selected_tree(config: str) -> str:
    matches = re.findall(r'^tree="([^"]+)"$', config, re.MULTILINE)
    check(len(matches) == 1, "Private selected-tree metadata missing or ambiguous")
    uri = urlsplit(matches[0])
    parts = uri.path.split("/")
    check(uri.scheme == "content" and uri.netloc == "com.android.externalstorage.documents"
          and not uri.query and not uri.fragment and len(parts) == 3 and parts[:2] == ["", "tree"]
          and unquote(parts[2]) == "primary:Documents/" + FOLDER,
          "Stored metadata is not the exact real selected generated Documents folder")
    return matches[0]


class Device:
    def __init__(self, adb: str, serial: str, evidence: Path):
        self.adb = adb
        self.serial = serial
        self.evidence = evidence

    def command(self, *args: str, timeout: int = 30, ok: bool = True) -> bytes:
        result = subprocess.run([self.adb, "-s", self.serial, *args], check=False,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)
        if ok and result.returncode:
            raise WitnessError(f"adb {args[0]} failed ({result.returncode}): {result.stderr.decode(errors='replace')[:400]}")
        return result.stdout

    def shell(self, *args: str, timeout: int = 30, ok: bool = True) -> str:
        return self.command("shell", *args, timeout=timeout, ok=ok).decode(errors="replace").strip()

    def qualify(self, apk: Path) -> None:
        # Never connect to a user's physical device or clear a preexisting app.
        if not re.fullmatch(r"emulator-\d+", self.serial):
            raise NotRun("This witness requires an explicitly selected disposable emulator")
        if self.shell("getprop", "ro.kernel.qemu") != "1" and self.shell("getprop", "ro.boot.qemu") != "1":
            raise NotRun("Selected target does not attest Android emulator")
        if "arm64-v8a" not in self.shell("getprop", "ro.product.cpu.abilist").split(","):
            raise NotRun("Emulator does not support the exact ARM64 APK (including translation)")
        check(self.shell("getprop", "sys.boot_completed") == "1", "Emulator not fully booted")
        check(not self.shell("pm", "path", PACKAGE, ok=False), "Preview already exists; need a fresh emulator rather than erase user data")
        self.command("install", str(apk), timeout=120)
        check(self.shell("pm", "path", PACKAGE).startswith("package:"), "Exact preview APK is not installed")
        print("ANDROID_ARM64_APK_INSTALLED", flush=True)

    def screen(self) -> Image.Image:
        data = self.command("exec-out", "screencap", "-p", timeout=15)
        image = Image.open(BytesIO(data))
        image.load()
        return image

    def save(self, name: str, image: Image.Image | None = None) -> None:
        (image if image is not None else self.screen()).save(self.evidence / (name + ".png"))

    def ui(self) -> UiTree:
        self.shell("uiautomator", "dump", "--compressed", "/sdcard/urgal-witness-ui.xml", timeout=15)
        xml = self.command("exec-out", "cat", "/sdcard/urgal-witness-ui.xml", timeout=10)
        return UiTree(ET.fromstring(xml))

    def tap(self, point: tuple[int, int]) -> None:
        self.shell("input", "tap", str(point[0]), str(point[1]))

    def wait_primary(self, label: str) -> tuple[int, int]:
        deadline = time.monotonic() + TIMEOUT
        previous = None
        while time.monotonic() < deadline:
            try:
                image = self.screen()
            except (UnidentifiedImageError, subprocess.TimeoutExpired, WitnessError):
                previous = None
                time.sleep(0.4)
                continue
            point = primary_button(image)
            if point is not None and previous is not None and max(abs(a - b) for a, b in zip(point, previous)) <= 12:
                self.save(label, image)
                return point
            previous = point
            time.sleep(0.4)
        raise WitnessError("Ordinary bookshelf primary control never became visible and stable: " + label)

    def wait_color(self, color: tuple[int, int, int], label: str) -> Image.Image:
        deadline = time.monotonic() + TIMEOUT
        count = 0
        while time.monotonic() < deadline:
            try:
                image = self.screen()
            except (UnidentifiedImageError, subprocess.TimeoutExpired, WitnessError):
                count = 0
                time.sleep(0.2)
                continue
            count = count + 1 if game_color(image, color) else 0
            if count >= 2:
                self.save(label, image)
                return image
            time.sleep(0.2)
        raise WitnessError("Expected actual authored game color never appeared twice: " + label)

    def stable_negative(self, color: tuple[int, int, int], label: str) -> None:
        first = self.wait_color(color, label)
        end = time.monotonic() + 0.7
        while time.monotonic() < end:
            check(game_color(self.screen(), color), "Unrelated input changed the actual waiting game frame")
            time.sleep(0.1)
        self.save(label + "-held", first)

    def choose_tree(self) -> None:
        """Use only standard DocumentsUI actions for the real folder and grant."""
        model = self.shell("getprop", "ro.product.model")
        deadline = time.monotonic() + TIMEOUT
        entered = False
        requested = False
        while time.monotonic() < deadline:
            try:
                ui = self.ui()
            except (WitnessError, subprocess.TimeoutExpired, ET.ParseError):
                time.sleep(0.5)
                continue
            if requested:
                allow = ui.action("Allow")
                if allow and ui.text_contains(FOLDER):
                    self.tap(allow)
                    time.sleep(0.5)
                    continue
                # Some Android versions put the confirmation into a
                # separate system dialog. Never confuse its disappearance
                # from the DocumentsUI tree with returning to the app.
                if not ui.picker and primary_button(self.screen()) is not None:
                    return
                time.sleep(0.3)
                continue
            if not ui.picker:
                time.sleep(0.4)
                continue
            if entered and ui.text_contains(FOLDER) and (target := ui.action("Use this folder")):
                self.save("system-picker-selected")
                self.tap(target)
                requested = True
            elif not entered and (target := ui.action(FOLDER)):
                self.tap(target)
                entered = True
            elif not entered and (target := ui.action("Documents")):
                self.tap(target)
            elif not entered and (target := ui.action("Internal storage", model)):
                self.tap(target)
            elif not entered and (target := ui.action("Show roots", "Open navigation drawer")):
                self.tap(target)
            else:
                time.sleep(0.4)
                continue
            time.sleep(0.5)
        raise WitnessError("Real DocumentsUI did not complete generated Documents tree selection and explicit grant")

    def start(self) -> None:
        self.shell("am", "start", "-W", "-a", "android.intent.action.MAIN",
                   "-c", "android.intent.category.LAUNCHER", "-p", PACKAGE, timeout=45)

    def metadata(self) -> str:
        paths = private_file_paths(self.shell("run-as", PACKAGE, "find", "files", "-type", "f", "-name", "urgal-source.cfg"))
        check(len(paths) == 1 and paths[0].startswith("files/"), "Expected selected-root metadata in preview private files")
        return selected_tree(self.shell("run-as", PACKAGE, "cat", paths[0]))

    def save_file(self) -> list[str]:
        return private_file_paths(self.shell("run-as", PACKAGE, "find", "files", "-type", "f", "-name", "BGI.gdb"))

    def unchanged_source(self, digest: str) -> None:
        entries = self.shell("ls", "-1", REMOTE).splitlines()
        check(entries == ["system.arc"], "Generated SAF source directory was written or changed")
        check(self.shell("sha256sum", REMOTE + "/system.arc").split()[0] == digest, "Actual SAF archive bytes changed")

    def play(self, label: str, source_sha: str, expect_first_save: bool) -> None:
        self.tap(self.wait_primary(label + "-open"))
        red = self.wait_color(RED, label + "-red")
        tree = self.metadata()
        check(self.shell("pidof", PACKAGE), "Ordinary preview owner is not live")
        if expect_first_save:
            check(not any(self.save_file()), "A fresh idle VM must not have saved")
        self.shell("input", "keyevent", "KEYCODE_ENTER")
        self.stable_negative(RED, label + "-wrong-enter")
        if expect_first_save:
            check(not any(self.save_file()), "Unrelated key advanced generated native wait")
        # Real Android touch on the center of the currently witnessed game
        # image; not a private engine event or a stored stock-game coordinate.
        self.tap((red.width // 2, red.height // 2))
        self.wait_color(GREEN, label + "-green")
        saves = self.save_file()
        check(len(saves) == 1 and saves[0].startswith("files/"), "Native save not present only inside preview's private profile")
        check(int(self.shell("run-as", PACKAGE, "stat", "-c", "%s", saves[0])) > 0, "Native save is empty")
        self.wait_primary(label + "-normal-exit")
        check(self.metadata() == tree, "Normal exit changed the exact persisted selected tree")
        self.unchanged_source(source_sha)
        print("ANDROID_" + label.upper() + "_REAL_TOUCH_SAVE_QUIT=PASS", flush=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--adb", default="adb")
    parser.add_argument("--serial", required=True)
    parser.add_argument("--apk", type=Path, required=True)
    parser.add_argument("--apk-sha256", required=True)
    parser.add_argument("--fixture", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    args = parser.parse_args()
    check(args.apk.is_file() and sha256(args.apk.read_bytes()).hexdigest() == args.apk_sha256,
          "Exact audited preview APK SHA mismatch")
    with ZipFile(args.apk) as z:
        check("lib/arm64-v8a/liburgal_ethornell_core.so" in z.namelist()
              and "assets/addons/urgal_core/platform/android_java_value.gdc" in z.namelist(),
              "Expected ordinary corrected ARM64 preview package")
    archive = args.fixture / "system.arc"
    check(args.fixture.is_dir() and sorted(p.name for p in args.fixture.iterdir()) == ["system.arc"]
          and archive.is_file() and not archive.is_symlink() and 4000 < archive.stat().st_size < 10000,
          "Expected only tiny source-generated Ethornell fixture")
    source_sha = sha256(archive.read_bytes()).hexdigest()
    check(source_sha == AUTHORED_TOUCH_HELD_SHA256, "Fixture hash is not the source-authored device witness")
    args.evidence.mkdir(exist_ok=False)
    device = Device(args.adb, args.serial, args.evidence)
    try:
        device.qualify(args.apk)
    except NotRun as exc:
        print("ANDROID_DEVICE_WITNESS=NOT_RUN", str(exc), flush=True)
        return 2
    try:
        device.shell("cmd", "uimode", "night", "no")
        device.shell("mkdir", "-p", REMOTE)
        device.command("push", str(archive), REMOTE + "/system.arc")
        device.unchanged_source(source_sha)
        device.start()
        device.tap(device.wait_primary("fresh-choose"))
        device.choose_tree()
        device.play("fresh", source_sha, True)
        initial_tree = device.metadata()
        # Force-stop only our package on this fresh generated emulator. Reopen
        # through the normal bookshelf, without invoking a second chooser.
        device.shell("am", "force-stop", PACKAGE)
        check(not device.shell("pidof", PACKAGE, ok=False), "Preview process did not retire")
        device.start()
        device.play("remembered", source_sha, False)
        check(device.metadata() == initial_tree, "Remembered launch used a different tree")
        logs = device.command("logcat", "-d", "-s", "godot", timeout=20).decode(errors="replace")
        check(logs.count("[Urgal] Running [ethornell]") >= 2, "Two genuine ordinary native owner starts not witnessed")
        (args.evidence / "godot-generated.log").write_text(logs, encoding="utf-8")
        print("ANDROID_DEVICE_WITNESS=PASS APK_SHA256=" + args.apk_sha256 + " SOURCE_SHA256=" + source_sha,
              flush=True)
        return 0
    except Exception:
        try:
            device.save("failure")
            logs = device.command("logcat", "-d", "-s", "godot", timeout=20).decode(errors="replace")
            (args.evidence / "godot-generated.log").write_text(logs, encoding="utf-8")
        except Exception:
            pass
        raise


if __name__ == "__main__":
    raise SystemExit(main())
