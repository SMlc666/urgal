"""First-run native-only calibration; never accepts port images as controls."""
from contextlib import contextmanager
from enum import IntEnum
from pathlib import Path
import hashlib
import os
import time

from PIL import Image

import opening_pair
import sr_accept
from option_pair import distance, grid


class CalibrationError(ValueError):
    pass


# The existing #51 vm/sr_vm.py originally obtained these via its verified
# opening breakpoint. This variant only reads the owned child's snapshot.
SNAP = 0x5DFFF4
PE_BASE = 0x400000
RANGE = 0x17B400
CODE = 0x401000
CODE_FILE = 0x600
ATLAS_SIZE = (240, 352)
SIZE = (640, 480)


class WaitSample(IntEnum):
    # Ordered by specificity, not by time. A later PC observation is not
    # proof that the game skipped the first wait.
    ALIAS_NOT_OBSERVED = 0
    IDENTITY_NOT_CONFIRMED = 1
    EARLIER_PC = 2
    LATER_PC = 3
    WAIT_STATE_MISMATCH = 4
    EXACT_WAIT = 5


NOT_OBSERVED = {
    WaitSample.ALIAS_NOT_OBSERVED: "native_a01_alias_not_observed",
    WaitSample.IDENTITY_NOT_CONFIRMED: "native_a01_identity_not_confirmed",
    WaitSample.EARLIER_PC: "native_a01_earlier_pc_observed",
    WaitSample.LATER_PC: "native_a01_later_pc_observed",
    WaitSample.WAIT_STATE_MISMATCH: "native_wait_state_mismatch",
}
TERMINALS = {"native_title_unverified", "native_start_hover_unverified",
             "native_vm_unverified", "native_wait_invalid",
             "native_endpoint_unclassified", "native_pause_unobserved",
             "native_vm_reader_unavailable", "native_wait_not_observed",
             "native_wait_unbracketed", "native_pause_visual_mismatch",
             "native_pause_unstable"} | set(NOT_OBSERVED.values())


def sample_cursor(read):
    """Reduce this sample to a pinned category, never retaining native field values."""
    def exact(offset, size):
        part = read(SNAP + offset, size)
        if len(part) != size:
            raise OSError("short native field")
        return part

    def value(offset, size):
        return int.from_bytes(exact(offset, size), "little")

    if exact(0x95C, 4) != b"a01\0":
        return WaitSample.ALIAS_NOT_OBSERVED
    if value(0xDA4, 4) != 1 or value(0xDA8, 4) != 0x306B85E3:
        return WaitSample.IDENTITY_NOT_CONFIRMED
    # Match the pinned breakpoint witness's signed program counter.
    pc = int.from_bytes(exact(0xDAC, 4), "little", signed=True)
    if pc < 134:
        return WaitSample.EARLIER_PC
    if pc > 134:
        return WaitSample.LATER_PC
    if value(0, 1) != 1 or value(0xDB0, 1) != 0 or value(0xDB1, 1) != 0:
        return WaitSample.WAIT_STATE_MISMATCH
    return WaitSample.EXACT_WAIT


@contextmanager
def owned_wait(pid, executable):
    # The trusted caller spawned and still owns this original Wine child and
    # already checked the actual client on an authenticated per-role display.
    # Read-only, no ptrace attachment, breakpoint, register/pointer injection
    # or writing process memory. Not a generic PID/offset CLI.
    with executable.open("rb") as stream:
        image = stream.read(3_000_001)
    if (len(image) > 3_000_000 or
            hashlib.sha256(image).hexdigest() != sr_accept.EXE_SHA):
        raise CalibrationError("native_vm_unverified")
    try:
        fd = os.open(f"/proc/{pid}/mem", os.O_RDONLY | os.O_CLOEXEC)
    except PermissionError:
        yield None
        return

    def read(addr, size):
        return os.pread(fd, size, addr)

    try:
        try:
            same = (read(PE_BASE, 0x200) == image[:0x200] and
                    read(CODE, RANGE) == image[CODE_FILE:CODE_FILE + RANGE])
        except OSError:
            # This fails closed for calibration, never grants a pause label.
            same = False
        if not same:
            raise CalibrationError("native_vm_unverified")
        yield lambda: sample_cursor(read)
    finally:
        os.close(fd)


def wait_atlas(path):
    if path.is_symlink() or path.stat().st_size > 2_000_000:
        raise CalibrationError("native_wait_invalid")
    with Image.open(path) as source:
        if (source.format != "PNG" or source.size != ATLAS_SIZE or
                source.mode not in ("RGB", "RGBA") or getattr(source, "is_animated", False)):
            raise CalibrationError("native_wait_invalid")
        return source.copy()


def save_refs(destination, title, pause, atlas):
    compose = Image.new("RGB", SIZE)
    compose.paste(atlas.convert("RGB").crop((0, 0, 240, 72)), (384, 392))
    destination.mkdir(mode=0o700)
    for name, image in (("title", title), ("pause", pause), ("wait", compose),
                        ("wait_atlas", atlas)):
        with (destination / (name + ".png")).open("xb") as file:
            image.save(file, format="PNG", compress_level=1)


def calibrated_pause(title, candidate):
    try:
        return opening_pair.References(title, candidate).observe(candidate)[0] == "pause"
    except ValueError:
        return False


def scene_close(a, b):
    return (sum(distance(a[i], b[i]) > 24 for i in opening_pair.ART)
            <= .05 * len(opening_pair.ART))


def observe_pause(window, title, vm_wait, checkpoint, *,
                  now=time.monotonic, sleep=time.sleep):
    deadline = now() + 24
    original = grid(title)
    changed = False
    strongest = WaitSample.ALIAS_NOT_OBSERVED
    saw_bracketed_wait = saw_joint_match = False
    stable = None
    counter = 0

    def sample_wait():
        if vm_wait is None:
            return WaitSample.ALIAS_NOT_OBSERVED
        try:
            return vm_wait()
        except OSError:
            raise CalibrationError("native_vm_reader_unavailable") from None

    while now() < deadline:
        checkpoint()
        before_sample = sample_wait()
        window.check()
        frame = window.grab().convert("RGB")
        after_sample = sample_wait()
        strongest = max(strongest, before_sample, after_sample)
        before = before_sample is WaitSample.EXACT_WAIT
        after = after_sample is WaitSample.EXACT_WAIT
        if frame.size != SIZE:
            raise CalibrationError("native_pause_unobserved")
        pixels = grid(frame)
        changed |= not scene_close(original, pixels)
        saw_bracketed_wait |= before and after
        if before and after and calibrated_pause(title, frame):
            saw_joint_match = True
            if stable is None or not scene_close(stable[0], pixels):
                stable = (pixels, now(), frame)
                counter = 1
            else:
                counter += 1
                if counter >= 4 and now() - stable[1] >= .50:
                    return stable[2]
        else:
            stable, counter = None, 0
        sleep(.10)
    if not changed:
        raise CalibrationError("native_pause_unobserved")
    if vm_wait is None:
        raise CalibrationError("native_vm_reader_unavailable")
    if strongest is not WaitSample.EXACT_WAIT:
        raise CalibrationError(NOT_OBSERVED[strongest])
    if not saw_bracketed_wait:
        raise CalibrationError("native_wait_unbracketed")
    if not saw_joint_match:
        raise CalibrationError("native_pause_visual_mismatch")
    raise CalibrationError("native_pause_unstable")


def observe_title(window, checkpoint, *, now=time.monotonic, sleep=time.sleep):
    # A newly visible owned window may still be painting its startup frames.
    # A reference requires consecutive matches to the existing strict witness.
    deadline = now() + 8
    consecutive = 0
    while now() < deadline:
        checkpoint()
        window.check()
        frame = window.grab().convert("RGB")
        if sr_accept.classify(frame)[0] == "neutral":
            consecutive += 1
            if consecutive >= 2:
                return frame
        else:
            consecutive = 0
        sleep(.10)
    raise CalibrationError("native_title_unverified")


def start_verified(window, checkpoint, *, now=time.monotonic, sleep=time.sleep):
    # OwnedOpeningWindow.check requires the 640x480 client at root (0,0).
    # Match sr_accept's existing exact Start hover before sending any button.
    window.check()
    window.command("mousemove", *map(str, opening_pair.START))
    deadline = now() + 4
    while now() < deadline:
        checkpoint()
        window.check()
        if sr_accept.classify(window.grab().convert("RGB"))[0] == "hover":
            window.check()
            try:
                window.command("mousedown", "1")
                sleep(.35)  # The prior native opening witness's hold.
            finally:
                window.command("mouseup", "1")
            return
        sleep(.10)
    raise CalibrationError("native_start_hover_unverified")


def calibrate(window, process, executable, atlas_file, destination, checkpoint):
    if (getattr(window, "role", None) != "original" or
            getattr(window, "expected_pid", None) != process.pid):
        raise CalibrationError("native_title_unverified")
    atlas = wait_atlas(atlas_file)
    window.check()
    # Move outside the calibrated title anchor crops, before any input.
    window.command("mousemove", "639", "479")
    with owned_wait(process.pid, executable) as vm_wait:
        title = observe_title(window, checkpoint)
        # A failed snapshot does not claim first pause; sampling may still
        # establish native endpoint progress, not an acceptance comparison.
        start_verified(window, checkpoint)
        pause = observe_pause(window, title, vm_wait, checkpoint)
    save_refs(destination, title, pause, atlas)
