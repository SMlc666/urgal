"""Generated DirectDraw request and independent X11 visibility, never original assets."""
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import time

import observe
from check_wine_gdi import StageError, require, wait_until

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "sr_runtime_observer"))
import wine_virtual_desktop as desktop
from opening_first_route import VirtualOpeningWindow
from opening_x11_diagnostic import trace_sampler
from wine_present_trace import FLIP, FRONT, HEADER, PRESENT, LiveTrace, Trace
from xrecord_copyarea import verify_package

TITLE = "Urgal Synthetic DirectDraw"
MODES = ("positive", "nosync")
STAGES = ("color", "black", "withheld", "color_next")
BLOCKS = frozenset((
    "lock", "rgb565_layout", "locked_pixels", "unlock", "command_read", "command_order", "flip",
    "status", "status_timeout", "command_open", "profile", "window_class", "window", "directdraw",
    "cooperative", "display_mode", "primary", "backbuffer", "client_extent", "timer",
))
QUEUE_INTERVAL = re.compile(PRESENT.pattern.replace(rb"swap_interval [0-9]{1,3}", rb"swap_interval ([0-9]{1,3})"))


def rows_for(phase):
    number = str(phase).encode()
    kind = b"black" if phase == 2 else b"color"
    return (b"source:" + number + b":" + kind,) + ((b"withheld:3",) if phase == 3 else
            (b"return:" + number, b"status:" + number))


def fixture_receipt(record, phase):
    record.assert_owned()
    data = os.pread(record.fd, 257, 0)
    require(0 <= phase <= 4 and len(data) <= 256, "receipt_bounds")
    lines = data.split(b"\n")[:-1]
    for line in lines:
        if line.startswith(b"blocked:"):
            tag = line[8:].decode("ascii", errors="replace")
            raise StageError(tag if tag in BLOCKS else "unknown_refusal")
    if not lines:
        return None, False
    head = re.fullmatch(rb"ready:([0-9a-f]{8})", lines[0])
    require(head is not None and int(head[1], 16) != 0, "fixture_hwnd")
    expected = tuple(row for i in range(1, phase+1) for row in rows_for(i))
    require(tuple(lines[1:]) == expected[:len(lines)-1], "fixture_receipt_order")
    return int(head[1], 16), tuple(lines[1:]) == expected and data.endswith(b"\n")


def receipt_pending(record, phase, otherwise):
    # Fetch a complete allowlisted failure even if Wine has already returned.
    fixture_receipt(record,phase)
    return otherwise


class DirectDrawTrace(Trace):
    """Reuse bounded Wine grammar; retain exact intervals privately for this fixture."""
    def __init__(self):
        super().__init__(armed=False)
        self.routes = []

    def _line(self, row):
        super()._line(row)
        if self.incomplete or not self.armed or (hit := HEADER.fullmatch(row)) is None:
            return
        _, _, pid, kind, channel, fn, body = hit.groups()
        if kind != b"trace":
            return
        event = None
        if channel == b"ddraw" and fn == b"ddraw_surface1_Flip" and (m := FLIP.fullmatch(body)):
            event = "flip", int(m[1], 16)
        elif channel == b"ddraw" and fn == b"ddraw_surface_update_frontbuffer" and (m := FRONT.fullmatch(body)):
            if int(m[1], 16) == 0:
                event = "front_write", int(m[2])
        elif channel == b"d3d" and fn == b"wined3d_swapchain_present" and (m := QUEUE_INTERVAL.fullmatch(body)):
            event = "present_queue", int(m[1])
        if event is not None:
            if len(self.routes) == 64:
                self.invalidate("trace_event_limit")
            else:
                self.routes.append((int(pid,16),event))


class Live(LiveTrace):
    def __init__(self):
        super().__init__()
        self._trace = DirectDrawTrace()

    def proof(self, xid, hwnd):
        with self._lock:
            return route_proof(self._trace, xid, hwnd)


def route_proof(trace, xid, hwnd):
    require(trace.incomplete is None, "trace_incomplete")
    owners = {(pid, h) for pid, h, x in trace.maps if x == xid}
    if not owners:
        return None
    require(len(owners) == 1, "trace_ambiguous_window")
    pid, actual = next(iter(owners))
    require(pid and actual == hwnd, "trace_wrong_window")
    if (pid, hwnd, 0x11) not in trace.coop:
        return None
    return tuple(event for owner, event in trace.routes if owner == pid)


def check_route(current, profile, phase):
    arm = (("flip",0),("front_write",1),("present_queue",1)) if profile == "positive" else (
           ("flip",8),("front_write",0))
    expected = arm * (phase - int(phase >= 3))
    require(current is not None and tuple(current) == expected[:len(current)], "unexpected_exact_route")
    return tuple(current) == expected


def raster(colors):
    # Independent decode expectation. Saturated RGB565 colors avoid ambiguous
    # quantization; every pixel (including the final row/column) is checked.
    top = bytes(colors[0]) * 320 + bytes(colors[1]) * 320
    bottom = bytes(colors[2]) * 320 + bytes(colors[3]) * 320
    return top * 240 + bottom * 240


VISIBLE = (
    raster(((255,0,0),(0,255,0),(0,0,255),(255,255,255))),
    bytes(640*480*3), bytes(640*480*3),
    raster(((0,255,255),(255,255,0),(255,0,255),(0,0,255))),
)


def enqueue(control, phase):
    control.assert_owned()
    prefix = b"1234"
    require(1 <= phase <= 4 and os.pread(control.fd,5,0) == prefix[:phase-1], "command_prefix")
    require(os.pwrite(control.fd,prefix[phase-1:phase],phase-1) == 1, "command_write")
    control.assert_owned()
    require(os.pread(control.fd,5,0) == prefix[:phase], "command_commit")


def collect(run, fixture, profile):
    with (observe.isolated_display(run, 16),
          observe.input_trace(run, "ddraw") as record,
          observe.input_trace(run, "ddraw-control") as control):
        env = record.environment()
        require(verify_package(env), "wine_package")
        desktop.configure(run, observe, env)
        trace = Live()
        env.update(WINEDEBUG=trace.debug,
                   URGAL_SYNTH_DDRAW_CONTROL_WIN=control.environment()["URGAL_SYNTH_TRACE_WIN"])
        process = subprocess.Popen(["/usr/bin/wine", str(fixture), profile], env=env,
                                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                   stderr=subprocess.PIPE, start_new_session=True)
        with trace.reading(process.stderr):
            try:
                hwnd = wait_until(process, lambda: fixture_receipt(record, 0)[0],
                                  lambda: receipt_pending(record,0,"fixture_ready_missing"))
                xid = observe.window(process, TITLE)
                owner = observe.receiver(process, xid)
                # Use the existing exact virtual-child verifier and root/client
                # pixel bracket on the generated PE, not an authored game run.
                target = VirtualOpeningWindow(env["DISPLAY"], int(xid), 16, "original", owner)
                wait_until(process, lambda: trace.proof(int(xid), hwnd) is not None, "exclusive_binding_unverified")
                tick = lambda: time.monotonic_ns() // 1_000_000
                trace.arm()
                with trace_sampler(target) as sample:
                    def image_matches(expected):
                        found = sample(tick)
                        return found is not None and found[2] == expected

                    for phase, (stage, expected) in enumerate(zip(STAGES, VISIBLE), 1):
                        require(observe.receiver(process, xid) == owner, "owned_receiver_changed")
                        enqueue(control, phase)
                        wait_until(process, lambda: fixture_receipt(record, phase) == (hwnd, True),
                                   lambda: receipt_pending(record,phase,"public_api_receipt_unverified"))
                        wait_until(process, lambda: check_route(trace.proof(int(xid), hwnd),profile,phase),
                                   "expected_exact_route_unobserved")
                        wait_until(process, lambda: image_matches(expected), "destination_pixels_unobserved")
                        time.sleep(.12 if stage == "withheld" else .018)
                        require(image_matches(expected) and
                                check_route(trace.proof(int(xid), hwnd),profile,phase) and
                                observe.receiver(process, xid) == owner, "destination_or_route_unstable")
                        print(f"SYNTH_DDRAW={profile}:{stage}:X11_VERIFIED", flush=True)
            finally:
                observe.terminate(process)


def self_test():
    from tempfile import TemporaryDirectory
    with TemporaryDirectory() as scratch, observe.input_trace(Path(scratch), "ddraw-unit") as record:
        valid = b"ready:00010002\n" + b"".join(row+b"\n" for phase in range(1,5) for row in rows_for(phase))
        os.pwrite(record.fd, valid[:-1], 0)
        require(fixture_receipt(record, 4) == (65538,False), "torn_final_status")
        os.pwrite(record.fd, valid, 0)
        require(fixture_receipt(record, 4) == (65538,True), "complete_generated_receipt")
        os.ftruncate(record.fd,0)
        os.pwrite(record.fd,b"blocked:rgb565_layout\n",0)
        try:
            receipt_pending(record,0,"not_ready")
        except StageError as exc:
            require(str(exc) == "rgb565_layout","allowlisted_failed_allocation")
        else:
            raise StageError("failed_allocation_unreported")
    trace = DirectDrawTrace()
    trace.feed(b"1.000:00ab:00cc:trace:x11drv:map_window win 00010002/80002.\n"
               b"1.001:00ab:00cc:trace:ddraw:ddraw7_SetCooperativeLevel iface 1, window 00010002, flags 0x11.\n")
    trace.arm()
    trace.feed(b"1.002:00ab:00cc:trace:ddraw:ddraw_surface1_Flip iface 1, src 0, flags 0.\n"
               b"1.003:00ab:00cc:trace:ddraw:ddraw_surface_update_frontbuffer surface 1, rect (null), read 0, swap_interval 1.\n")
    target = lambda: route_proof(trace,0x80002,0x10002)
    require(not check_route(target(),"positive",1),"worker_return_is_not_present_queue")
    trace.feed(b"1.004:00ba:00cc:trace:d3d:wined3d_swapchain_present swapchain 1, src_rect (null), "
               b"dst_rect (null), dst_window_override 0, swap_interval 1, flags 0.\n")
    require(not check_route(target(),"positive",1),"another_owner_queue_must_not_credit")
    trace.feed(b"1.004:00ab:00cc:trace:d3d:wined3d_swapchain_present swapchain 1, src_rect (null), "
               b"dst_rect (null), dst_window_override 0, swap_interval 1, flags 0.\n")
    require(check_route(target(),"positive",1),"exact_positive_interval")
    try:
        check_route(target(),"nosync",1)
    except StageError:
        pass
    else:
        raise StageError("wrong_interval_was_accepted")
    require(check_route((("flip",8),("front_write",0)),"nosync",1),"exact_nosync")
    require(check_route(target()*2,"positive",3),"omitted_flip_does_not_add_route")
    require(VISIBLE[0] != VISIBLE[-1] and not any(VISIBLE[1]),"independent_generated_colors")
    print("SYNTH_DDRAW=GENERATED_RECEIPT_CONTROLS_PASS")


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, observe.interrupted)
    try:
        if sys.argv[1:] == ["--self-test"]:
            self_test()
        else:
            require(len(sys.argv) == 2, "arguments")
            run = Path(sys.argv[1]).resolve(strict=True)
            fixture = (run / "wine-ddraw.exe").resolve(strict=True)
            require(fixture.parent == run and fixture.is_file(), "fixture_scope")
            observe.enable_subreaper()
            refused = False
            for profile in MODES:
                print(f"SYNTH_DDRAW_PROFILE={profile}", flush=True)
                subdir = run / profile
                subdir.mkdir(mode=0o700)
                try:
                    collect(subdir, fixture, profile)
                except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
                    reason = str(exc) if type(exc) is StageError else type(exc).__name__
                    if type(exc) is RuntimeError and str(exc) == "owned authenticated Xvfb failed to become ready":
                        reason = "owned_xvfb_unavailable"
                    print(f"SYNTH_DDRAW={profile}:REFUSED:{reason}",file=sys.stderr)
                    refused = True
                    observe.STOP.checkpoint()
            if refused:
                raise StageError("matched_profile_not_verified")
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
        print("SYNTH_DDRAW=REFUSED " + (str(exc) if type(exc) is StageError else type(exc).__name__),
              file=sys.stderr)
        sys.exit(1)
