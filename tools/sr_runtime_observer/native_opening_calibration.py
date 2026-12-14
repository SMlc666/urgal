"""First-run native-only calibration; never accepts port images as controls."""
from contextlib import contextmanager
from enum import IntEnum, IntFlag
from pathlib import Path
import hashlib
import os
import subprocess
import time

from PIL import Image, ImageStat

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
# Pinned PE32 (SizeOfImage 0x251000; not large-address aware). In the original,
# 420F06 stores the 421074/433FD8 constructor result via AVG_SLOT_REF;
# 4210A1 supplies the class, 434324 marks it ready, 435421 reads that flag.
PE_END = PE_BASE + 0x251000
AVG_SLOT_REF, AVG_SLOT = 0x5DC74C, 0x587AB8
AVG_CLASS_REF, AVG_VTABLE = 0x5881B8, 0x588204
AVG_READY = 0x54
AVG_ABSENT = "native_a01_avg_absent"
AVG_NOT_READY = "native_a01_avg_not_ready"
AVG_READY_NO_ALIAS = "native_a01_avg_ready"
AVG_UNCERTAIN = "native_a01_avg_uncertain"


class WaitSample(IntEnum):
    # Ordered by specificity, not by time. A later PC observation is not
    # proof that the game skipped the first wait.
    ALIAS_NOT_OBSERVED = 0
    IDENTITY_NOT_CONFIRMED = 1
    EARLIER_PC = 2
    LATER_PC = 3
    WAIT_STATE_MISMATCH = 4
    EXACT_WAIT = 5


class PauseInterruption(IntEnum):
    # Bounded post-joint observations, ordered by specificity, not causality.
    NONE = 0
    ART_CHANGED = 1
    VISUAL_GAP = 2
    BRACKET_LOST = 3
    LATER_PC = 4


class PauseVisualGap(IntFlag):
    NONE = 0
    LEFT_TEXT = 1
    RIGHT_TEXT = 2
    BOOK = 4
    HUD = 8
    ART_GATE = 16
    UNCLASSIFIED = 32


VISUAL_PAUSE_TERMINALS = {
    PauseVisualGap.LEFT_TEXT: "native_pause_left_text_gap",
    PauseVisualGap.RIGHT_TEXT: "native_pause_right_text_gap",
    PauseVisualGap.LEFT_TEXT | PauseVisualGap.RIGHT_TEXT: "native_pause_body_text_gap",
    PauseVisualGap.BOOK: "native_pause_book_gap",
    PauseVisualGap.HUD: "native_pause_calendar_gap",
    PauseVisualGap.ART_GATE: "native_pause_art_gate_gap",
}
MIXED_VISUAL_GAP = "native_pause_mixed_visual_gap"


UNSTABLE_PAUSE = {
    PauseInterruption.NONE: "native_pause_unstable",
    PauseInterruption.ART_CHANGED: "native_pause_art_changed",
    PauseInterruption.VISUAL_GAP: "native_pause_visual_gap",
    PauseInterruption.BRACKET_LOST: "native_pause_bracket_lost",
    PauseInterruption.LATER_PC: "native_pause_later_pc_observed",
}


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
             AVG_ABSENT, AVG_NOT_READY, AVG_READY_NO_ALIAS,
             AVG_UNCERTAIN, MIXED_VISUAL_GAP} | set(NOT_OBSERVED.values()) | set(UNSTABLE_PAUSE.values()) \
    | set(VISUAL_PAUSE_TERMINALS.values())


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


class OwnedVmReader:
    def __init__(self, read):
        self._read = read

    def __call__(self):
        return sample_cursor(self._read)

    def avg_lifecycle(self):
        """Read only this exact class's lifecycle at a missing-alias deadline."""
        def exact(address, size):
            data = self._read(address, size)
            if len(data) != size:
                raise OSError("short native field")
            return data

        def word(address):
            return int.from_bytes(exact(address, 4), "little")

        try:
            if (exact(SNAP + 0x95C, 4) == b"a01\0" or
                    word(AVG_SLOT_REF) != AVG_SLOT or word(AVG_CLASS_REF) != AVG_VTABLE):
                return AVG_UNCERTAIN
            obj = word(AVG_SLOT)
            result = AVG_ABSENT
            if obj:
                if (obj & 3 or not 0x10000 <= obj <= 0x7FFFFFFF - AVG_READY or
                        not (obj + AVG_READY < PE_BASE or obj >= PE_END)):
                    return AVG_UNCERTAIN
                prior = None
                for _ in range(2):
                    if word(AVG_SLOT) != obj or word(obj) != AVG_VTABLE:
                        return AVG_UNCERTAIN
                    flag = exact(obj + AVG_READY, 1)[0]
                    if flag not in (0, 1) or (prior is not None and flag != prior):
                        return AVG_UNCERTAIN
                    prior = flag
                result = AVG_READY_NO_ALIAS if prior else AVG_NOT_READY
            if (word(AVG_SLOT) != obj or (obj and word(obj) != AVG_VTABLE) or
                    exact(SNAP + 0x95C, 4) == b"a01\0"):
                return AVG_UNCERTAIN
            return result
        except OSError:
            return AVG_UNCERTAIN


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
        yield OwnedVmReader(read)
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


def visual_pause_gaps(title, candidate, pixels):
    """Describe a rejected exact-wait frame; never decides acceptance."""
    lum = candidate.convert("L")
    result = PauseVisualGap.NONE
    groups = PauseVisualGap.LEFT_TEXT, PauseVisualGap.RIGHT_TEXT, PauseVisualGap.BOOK
    for group, (rect, minimum) in zip(groups, opening_pair.TEXT_BOOK_RULES):
        if opening_pair.bright(lum, rect) < minimum:
            result |= group
    if max(opening_pair.bright(lum, rect) for rect in opening_pair.HUD_BOXES) >= 35:
        result |= PauseVisualGap.HUD
    # Self-referencing candidate art in calibrated_pause() means scale 1
    # always matches. Its >1/3 warm-cell rule precludes both the 95%-gray
    # rain branch and the 92% scale-2 branch, so no other route applies.
    warm = sum(pixels[i][0] - pixels[i][2] > 30 for i in opening_pair.ART)
    if (warm <= len(opening_pair.ART) // 3 or ImageStat.Stat(lum).stddev[0] <= 10
            or ImageStat.Stat(title.convert("L")).stddev[0] <= 12):
        result |= PauseVisualGap.ART_GATE
    return result or PauseVisualGap.UNCLASSIFIED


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
    interruption = PauseInterruption.NONE
    visual_gaps = PauseVisualGap.NONE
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
                if stable is not None:
                    interruption = max(interruption, PauseInterruption.ART_CHANGED)
                stable = (pixels, now(), frame)
                counter = 1
            else:
                counter += 1
                if counter >= 4 and now() - stable[1] >= .50:
                    return stable[2]
        else:
            if saw_joint_match:
                if before_sample is after_sample is WaitSample.LATER_PC:
                    kind = PauseInterruption.LATER_PC
                elif not (before and after):
                    kind = PauseInterruption.BRACKET_LOST
                else:
                    kind = PauseInterruption.VISUAL_GAP
                    visual_gaps |= visual_pause_gaps(title, frame, pixels)
                interruption = max(interruption, kind)
            stable, counter = None, 0
        sleep(.10)
    if not changed:
        raise CalibrationError("native_pause_unobserved")
    if vm_wait is None:
        raise CalibrationError("native_vm_reader_unavailable")
    if strongest is WaitSample.ALIAS_NOT_OBSERVED and isinstance(vm_wait, OwnedVmReader):
        checkpoint()
        try:
            window.check()
            outcome = vm_wait.avg_lifecycle()
            window.check()
        except (OSError, ValueError, subprocess.SubprocessError):
            outcome = AVG_UNCERTAIN
        raise CalibrationError(outcome)
    if strongest is not WaitSample.EXACT_WAIT:
        raise CalibrationError(NOT_OBSERVED[strongest])
    if not saw_bracketed_wait:
        raise CalibrationError("native_wait_unbracketed")
    if not saw_joint_match:
        raise CalibrationError("native_pause_visual_mismatch")
    if interruption is PauseInterruption.VISUAL_GAP and not visual_gaps & PauseVisualGap.UNCLASSIFIED:
        raise CalibrationError(VISUAL_PAUSE_TERMINALS.get(visual_gaps, MIXED_VISUAL_GAP))
    raise CalibrationError(UNSTABLE_PAUSE[interruption])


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


def observe_start_hover(window, checkpoint, *, now=time.monotonic, sleep=time.sleep,
                        stamp=None):
    # OwnedOpeningWindow.check requires the 640x480 client at root (0,0).
    # Match sr_accept's existing exact Start hover before sending any button.
    window.check()
    window.command("mousemove", *map(str, opening_pair.START))
    deadline = now() + 4
    while now() < deadline:
        checkpoint()
        window.check()
        frame = window.grab()
        captured = stamp() if stamp is not None else None
        frame = frame.convert("RGB")
        if sr_accept.classify(frame)[0] == "hover":
            if stamp is not None:
                return frame, captured
            return
        sleep(.10)
    raise CalibrationError("native_start_hover_unverified")


def press_verified_start(window, *, sleep=time.sleep, witness=None, root_xid=None, xbutton=None):
    # Used only immediately after verifying exact native Start hover.
    if xbutton is not None:
        xbutton.before()
    root_focus = window.check()
    if witness is not None:
        witness.arm(window.xid, opening_pair.START, root_xid=root_xid,
                    root_focus=root_focus is True)
    try:
        window.command("mousedown", "1")
        if xbutton is None:
            sleep(.35)  # The prior native opening witness's hold.
        else:
            xbutton.hold(.35)
    finally:
        try:
            if witness is not None:
                witness.releasing()
        finally:
            window.command("mouseup", "1")
    if xbutton is not None:
        xbutton.after()


def start_verified(window, checkpoint, *, now=time.monotonic, sleep=time.sleep,
                   witness=None, root_xid=None, xbutton=None):
    observe_start_hover(window, checkpoint, now=now, sleep=sleep)
    press_verified_start(window, sleep=sleep, witness=witness, root_xid=root_xid, xbutton=xbutton)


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
