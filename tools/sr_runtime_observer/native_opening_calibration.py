"""First-run native-only calibration; never accepts port images as controls."""
from contextlib import contextmanager
from enum import IntEnum, IntFlag
from pathlib import Path
import hashlib
import os
import struct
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
# Wine 9 NtGetTickCount reads KUSER_SHARED_DATA.TickCount.LowPart.
_WINE9_TICK_LOW = 0x7FFE0320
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
SUBWIN_VTABLE, PANEL_VTABLE, BUTTON_VTABLE = 0x5875EC, 0x5C9D20, 0x5C9E94
# At most this many post-gap diagnostic capture brackets. The diagnostic does
# not affect the visual, VM, or stability predicates on any capture.
BOOK_GEOMETRY_BUDGET = 8
BOOK_GEOMETRY_CODES = {"native_pause_book_geometry_hidden", "native_pause_book_geometry_aligned",
                       "native_pause_book_geometry_overlap", "native_pause_book_geometry_outside"}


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
    | set(VISUAL_PAUSE_TERMINALS.values()) | BOOK_GEOMETRY_CODES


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

    def album_exit(self):
        # Fixed read-only probe; this is not a generic address reader.
        from native_album_held import sample

        return sample(self._read)

    def a01_letter_continuation(self):
        """Fixed optical-route states on this authenticated native reader only."""
        from opening_letter_route import INTERLUDE, State, WAITS, WITNESSED_REVEAL_PC

        def cursor():
            candidate = self._read(SNAP + 0xDA4, 14)
            kind = self._read(SNAP, 1)
            if (len(candidate) != 14 or len(kind) != 1
                    or self._read(SNAP + 0x95C, 4) != b"a01\0"):
                return None
            script, crc, pc, halted, pending = struct.unpack("<IIiBB", candidate)
            if (script, crc, halted, pending) != (1, 0x306B85E3, 0, 0):
                return None
            return pc, kind[0]

        try:
            first = cursor()
            if first is None:
                return None
            pc, kind = first
            if not WAITS[0] <= pc <= WITNESSED_REVEAL_PC:
                return None
            geometry = self.novel_wait_geometry()
            if first != cursor() or geometry is None:
                return None
            _, _, _, _, _, _, _, x, y, flags, _ = geometry
            if pc == INTERLUDE:
                # A01 clears Novel mode at PC140 before this parked wait.
                # A stale Novel geometry is not a drawable interlude witness.
                if kind == 1 and not all(flags[:2]):
                    return State(pc, "interlude")
                return State(pc, "progress")
            if pc in WAITS and kind == 1 and all(flags):
                return State(pc, "wait", (x, y))
            if pc == WITNESSED_REVEAL_PC and all(flags[:2]) and not all(flags[2:]):
                # PC color observation, not an independent character count.
                return State(pc, "reveal")
            return State(pc, "progress")
        except (OSError, ValueError, struct.error):
            return None

    def story_landmark(self):
        """Fixed A01/A02 predicates, never an arbitrary native-read surface."""
        from native_story_trigger import story_state

        return story_state(self._read)

    def a01_story_prefix_wait(self, *, extend=False, clear=False):
        """Bracket the typed snapshot and live dialogue controls."""
        from native_story_trigger import CLEAR_LABELS, EXTENDED_LABELS, PREFIX_LABELS, story_state
        from opening_letter_route import INTERLUDE, State

        def stamp():
            return (story_state(self._read, extend=extend, clear=clear)
                    if extend or clear else self.story_landmark())

        labels = CLEAR_LABELS if clear else EXTENDED_LABELS if extend else PREFIX_LABELS
        before = stamp()
        pc = next((pc for pc, label in labels.items() if label == before), None)
        if pc is None:
            return None
        geometry = self.novel_wait_geometry()
        if geometry is None or stamp() != before:
            return None
        _, _, _, _, _, _, _, x, y, flags, _ = geometry
        if pc == INTERLUDE:
            return State(pc, "interlude") if not all(flags[:2]) else None
        return State(pc, "wait", (x, y)) if all(flags) else None

    def a01_ordinary_room_stamp(self):
        from opening_a01_room_ordinary import stamp_wait

        return stamp_wait(self._read)

    def a01_room_stamp(self):
        from opening_a01_room_handoff import stamp_state

        return stamp_state(self._read)

    def a01_last_letter_stamp(self):
        from opening_a01_last_letter import stamp_state

        return stamp_state(self._read)

    def a01_story_clear_window(self):
        from native_story_trigger import inspect_444_clear

        return inspect_444_clear(self._read)

    def a01_story_prefix_272_diagnostic(self):
        """Non-crediting diagnostic for an already owned original at PC272."""
        from native_story_trigger import inspect_272

        before = inspect_272(self._read)
        if before != "target_wait":
            return before
        geometry = self.novel_wait_geometry()
        if inspect_272(self._read) != before:
            return "target_unbracketed"
        if geometry is None:
            return "target_geometry_unverified"
        if not all(geometry[-2]):
            return "target_marker_hidden"
        return "target_unbracketed"

    def wine9_tick_ms(self):
        """Clock witness for the separately version-pinned Wine 9 diagnostic."""
        data = self._read(_WINE9_TICK_LOW, 4)
        if len(data) != 4:
            raise OSError("short Wine 9 clock field")
        return int.from_bytes(data, "little")

    def novel_wait_geometry(self):
        """Fixed typed first-wait geometry witness; returns private evidence only."""
        def exact(address, size):
            data = self._read(address, size)
            if len(data) != size:
                raise OSError("short native field")
            return data

        def word(address):
            return int.from_bytes(exact(address, 4), "little")

        def typed(slot, vtable, size):
            obj = word(slot)
            if (obj & 3 or not 0x10000 <= obj <= 0x80000000 - size
                    or not (obj + size <= PE_BASE or obj >= PE_END)
                    or word(obj) != vtable):
                raise ValueError("unknown native object")
            return obj

        try:
            if word(AVG_SLOT_REF) != AVG_SLOT or word(AVG_CLASS_REF) != AVG_VTABLE:
                return None
            avg = typed(AVG_SLOT, AVG_VTABLE, 0x78)
            if exact(avg + AVG_READY, 1) != b"\x01":
                return None
            sub = typed(avg + 0x74, SUBWIN_VTABLE, 0x738)
            parent = typed(sub + 0xA8, PANEL_VTABLE, 0x148)
            text = typed(sub + 0xAC, PANEL_VTABLE, 0x148)
            marker = typed(sub + 0xFC, BUTTON_VTABLE, 0x170)
            if len({avg, sub, parent, text, marker}) != 5 or any(
                    word(child + 0x2C) != parent for child in (text, marker)):
                return None
            if (struct.unpack("<4i", exact(parent + 0x68, 16)) != (0, 0, 640, 480)
                    or struct.unpack("<4i", exact(text + 0x68, 16)) != (60, 48, 520, 380)):
                return None
            row, col = word(sub + 0x590), word(sub + 0x598)
            x, y, width, height = struct.unpack("<4i", exact(marker + 0x68, 16))
            if (not 0 <= row < 16 or not 0 <= col <= 26 or (width, height) != (20, 20)
                    or not 0 <= x <= 620 or not 0 <= y <= 460):
                return None
            flags = exact(parent + 0x24, 2) + exact(marker + 0x24, 2)
            if any(bit not in (0, 1) for bit in flags):
                return None
            # The healthy authored cursor is (520,240). Retain clipped or
            # stale live widget offsets as observations, not as a new ROI.
            left, top, right, bottom = opening_pair.TEXT_BOOK_RULES[-1][0]
            if not all(flags):
                code = "native_pause_book_geometry_hidden"
            elif (x, y) == (520, 240):
                code = "native_pause_book_geometry_aligned"
            elif x < right and x + width > left and y < bottom and y + height > top:
                code = "native_pause_book_geometry_overlap"
            else:
                code = "native_pause_book_geometry_outside"
            # Re-read bindings after the fields; before and after snapshots
            # must also agree across the frame. Values are never published.
            if any(word(slot) != obj or word(obj) != vtable for slot, obj, vtable in (
                    (AVG_SLOT, avg, AVG_VTABLE), (avg + 0x74, sub, SUBWIN_VTABLE),
                    (sub + 0xA8, parent, PANEL_VTABLE), (sub + 0xAC, text, PANEL_VTABLE),
                    (sub + 0xFC, marker, BUTTON_VTABLE))):
                return None
            return avg, sub, parent, text, marker, row, col, x, y, flags, code
        except (OSError, ValueError, struct.error):
            return None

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
                  now=time.monotonic, sleep=time.sleep, frames=None):
    deadline = now() + 24
    original = grid(title)
    changed = False
    strongest = WaitSample.ALIAS_NOT_OBSERVED
    saw_bracketed_wait = saw_joint_match = False
    interruption = PauseInterruption.NONE
    visual_gaps = PauseVisualGap.NONE
    book_geometry = set()
    geometry_budget = BOOK_GEOMETRY_BUDGET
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
        prior_geometry = None
        if (before_sample is WaitSample.EXACT_WAIT and saw_joint_match
                and visual_gaps is PauseVisualGap.BOOK and isinstance(vm_wait, OwnedVmReader)
                and geometry_budget > 0):
            geometry_budget -= 1
            prior_geometry = vm_wait.novel_wait_geometry()
        frame = window.grab().convert("RGB")
        after_sample = sample_wait()
        strongest = max(strongest, before_sample, after_sample)
        before = before_sample is WaitSample.EXACT_WAIT
        after = after_sample is WaitSample.EXACT_WAIT
        if frame.size != SIZE:
            raise CalibrationError("native_pause_unobserved")
        if frames is not None:
            frames.pause(frame, before and after)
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
                    current_gaps = visual_pause_gaps(title, frame, pixels)
                    visual_gaps |= current_gaps
                    if prior_geometry is not None and current_gaps is PauseVisualGap.BOOK:
                        try:
                            if (vm_wait.novel_wait_geometry() == prior_geometry
                                    and vm_wait() is WaitSample.EXACT_WAIT):
                                book_geometry.add(prior_geometry[-1])
                        except OSError:
                            # This extra diagnostic read cannot invalidate
                            # the ordinary acceptance path.
                            pass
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
        if visual_gaps is PauseVisualGap.BOOK and len(book_geometry) == 1:
            raise CalibrationError(next(iter(book_geometry)))
        raise CalibrationError(VISUAL_PAUSE_TERMINALS.get(visual_gaps, MIXED_VISUAL_GAP))
    raise CalibrationError(UNSTABLE_PAUSE[interruption])


TITLE_READY_SECONDS = 8


def observe_title(window, checkpoint, *, now=time.monotonic, sleep=time.sleep, deadline=None):
    # A newly visible owned window may still be painting its startup frames.
    # A reference requires consecutive matches to the existing strict witness.
    if deadline is None:
        deadline = now() + TITLE_READY_SECONDS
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


def calibrate(window, process, executable, atlas_file, destination, checkpoint, *, frames=None):
    if (getattr(window, "role", None) != "original" or
            getattr(window, "expected_pid", None) != process.pid):
        raise CalibrationError("native_title_unverified")
    atlas = wait_atlas(atlas_file)
    window.check()
    # Move outside the calibrated title anchor crops, before any input.
    window.command("mousemove", "639", "479")
    with owned_wait(process.pid, executable) as vm_wait:
        title = observe_title(window, checkpoint)
        if frames is not None:
            frames.title = title
        # A failed snapshot does not claim first pause; sampling may still
        # establish native endpoint progress, not an acceptance comparison.
        start_verified(window, checkpoint)
        options = {"frames": frames} if frames is not None else {}
        pause = observe_pause(window, title, vm_wait, checkpoint, **options)
    save_refs(destination, title, pause, atlas)
