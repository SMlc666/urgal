"""Generated DirectDraw request and independent X11 visibility, never original assets."""
import ctypes as ct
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
from opening_x11_diagnostic import Display, ERROR_HANDLER, _bind, checked_hierarchy, trace_sampler
from wine_present_trace import FLIP, FRONT, HEADER, PRESENT, LiveTrace, Trace
from xrecord_copyarea import verify_package
from ddraw_execution_trace import event as execution_event, self_test as execution_test, stage4 as execution_stage4
from ddraw_gdi_route import Bridge, configure as gdi_configure, verify_wined3d
from ddraw_cooperative_receipt import SourceReceipt

TITLE = "Urgal Synthetic DirectDraw"
MODES = ("positive", "nosync")
SEQUENCES = ("baseline", "no-withhold")
STAGES = ("color", "black", "withheld", "color_next")
BLOCKS = frozenset((
    "lock", "rgb565_layout", "locked_pixels", "unlock", "command_read", "command_order", "flip",
    "status", "status_timeout", "command_open", "profile", "sequence", "window_class", "window", "directdraw",
    "cooperative", "display_mode", "primary", "backbuffer", "client_extent", "timer", "source_probe_arm",
    "custom_module_identity",
))
QUEUE_INTERVAL = re.compile(PRESENT.pattern.replace(rb"swap_interval [0-9]{1,3}", rb"swap_interval ([0-9]{1,3})"))


def rows_for(phase, sequence="baseline"):
    if phase == 3 and sequence == "no-withhold":
        return (b"no-source:3",)
    number = str(phase).encode()
    kind = b"black" if phase == 2 else b"color"
    return (b"source:" + number + b":" + kind,) + ((b"withheld:3",) if phase == 3 else
            (b"return:" + number, b"status:" + number))


def fixture_receipt(record, phase, sequence="baseline", *, module=False):
    record.assert_owned()
    data = os.pread(record.fd, 257, 0)
    require(0 <= phase <= 4 and sequence in SEQUENCES and len(data) <= 256, "receipt_bounds")
    lines = data.split(b"\n")[:-1]
    for line in lines:
        if line.startswith(b"blocked:"):
            tag = line[8:].decode("ascii", errors="replace")
            raise StageError(tag if tag in BLOCKS else "unknown_refusal")
    if not lines:
        return None, False
    header = rb"ready:([0-9a-f]{8})" + (rb":[0-9a-f]{8}" if module else b"")
    head = re.fullmatch(header, lines[0])
    require(head is not None and int(head[1], 16) != 0, "fixture_hwnd")
    expected = tuple(row for i in range(1, phase+1) for row in rows_for(i,sequence))
    require(tuple(lines[1:]) == expected[:len(lines)-1], "fixture_receipt_order")
    return int(head[1], 16), tuple(lines[1:]) == expected and data.endswith(b"\n")


def module_base(record):
    record.assert_owned()
    data = os.pread(record.fd,257,0)
    first,sep,_ = data.partition(b"\n")
    match = re.fullmatch(rb"ready:[0-9a-f]{8}:([0-9a-f]{8})",first)
    return int(match[1],16) if len(data)<=256 and sep and match else 0


def receipt_pending(record, phase, otherwise, sequence="baseline", *, module=False):
    # Fetch a complete allowlisted failure even if Wine has already returned.
    fixture_receipt(record,phase,sequence,module=module)
    return otherwise


class DirectDrawTrace(Trace):
    """Reuse bounded Wine grammar; retain exact intervals privately for this fixture."""
    def __init__(self, *, detail=False, bridge=False, cooperative=False):
        super().__init__(armed=False)
        self.routes = []
        self.detail = detail
        self.backend = []
        self.backend_overflow = False
        self.bridge = Bridge() if bridge else None
        self.source = SourceReceipt() if cooperative else None

    def _line(self, row):
        super()._line(row)
        if self.source:
            self.source.feed(row, len(self.backend))
        if self.incomplete or not self.armed:
            return
        observed = execution_event(row) if self.detail else None
        if self.bridge:
            self.bridge.feed(row,observed)
        if not self.backend_overflow and observed is not None:
            if len(self.backend) == 96:
                self.backend_overflow = True
            else:
                self.backend.append(observed)
        # Relay lines intentionally have no trace/channel/function header.
        hit = HEADER.fullmatch(row)
        if hit is None:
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
    def __init__(self, *, detail=False, bridge=False, cooperative=False):
        super().__init__()
        self._trace = DirectDrawTrace(detail=detail,bridge=bridge,cooperative=cooperative)
        if cooperative:
            self.debug += ",wine-ddraw.exe:+urgalddraw"
        if detail:
            self.debug += ",+wgl"
        if bridge:
            self.debug += ",wine-ddraw.exe:+relay,wine-ddraw.exe:+win"

    def proof(self, xid, hwnd):
        with self._lock:
            return route_proof(self._trace, xid, hwnd)

    def execution(self, xid, hwnd, profile):
        with self._lock:
            if self._trace.incomplete or self._trace.backend_overflow:
                return "not_joined"
            try:
                route = route_proof(self._trace,xid,hwnd)
                if not check_route(route,profile,4):
                    return "not_joined"
            except StageError:
                return "not_joined"
            pid, _ = next((p,h) for p,h,x in self._trace.maps if x == xid)
            return execution_stage4(self._trace.backend,pid,positive=profile=="positive")


    def begin_source(self, xid, hwnd, profile):
        with self._lock:
            trace = self._trace
            if trace.source is None or profile != "positive":
                return
            if check_route(route_proof(trace,xid,hwnd),profile,3):
                pid, _ = next((p,h) for p,h,x in trace.maps if x == xid)
                trace.source.begin(pid,len(trace.backend),partial=bool(trace.tail))

    def source_receipt(self, profile):
        with self._lock:
            trace = self._trace
            if trace.source is None:
                return "source_unverified", "channel_unconfigured"
            if trace.incomplete:
                return "source_unverified", "trace_incomplete"
            if trace.backend_overflow:
                return "source_unverified", "backend_overflow"
            if trace.tail:
                return "source_unverified", "trace_partial"
            result = trace.source.assess(trace.backend,positive=profile=="positive")
            lifetime = trace.source.qualified_lifetime(result)
            return (*result,lifetime) if lifetime is not None else result

    def begin_bridge(self, xid, hwnd, profile, image_base):
        with self._lock:
            trace = self._trace
            if not trace.bridge or profile != "positive":
                return
            try:
                if check_route(route_proof(trace,xid,hwnd),profile,3):
                    pid, _ = next((p,h) for p,h,x in trace.maps if x == xid)
                    trace.bridge.begin(pid,hwnd,xid,image_base,partial=bool(trace.tail))
            except StageError:
                pass  # An optional bridge cannot invalidate the optical check.

    def gdi(self, xid, hwnd, profile):
        if not self._trace.bridge:
            return "relay_configuration_unverified"
        if self.execution(xid,hwnd,profile) != (
                "queued:backend=gdi_copy_entry:worker_return=yes:gl_tail=unobserved"):
            return "not_joined"
        with self._lock:
            return self._trace.bridge.receipt()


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


def color_kind(data):
    if data is None:
        return "unavailable"
    if data == VISIBLE[1]:
        return "black"
    if data == VISIBLE[0]:
        return "first_color"
    if data == VISIBLE[3]:
        return "next_color"
    return "other"


def failure_pixels(root_before, desktop_image, client, root_after):
    if root_before != root_after:
        return "root_unstable"
    status = "agree" if root_before == desktop_image == client else "drawable_divergence"
    return f"{status}:root={color_kind(root_before)}:desktop={color_kind(desktop_image)}:client={color_kind(client)}"


def deferred_snapshot(window):
    """Failure only: recheck ownership; never substitute for the normal oracle."""
    try:
        window.verify_input_boundary()
        root, desktop_xid = window.desktop_binding
        api = _bind()
        api.XGetInputFocus.argtypes = [ct.c_void_p, ct.POINTER(ct.c_ulong), ct.POINTER(ct.c_int)]
        api.XGetInputFocus.restype = ct.c_int
        connection = api.XOpenDisplay(window.display.encode("ascii"))
        if not connection:
            return "display_unavailable"
        bad = False

        @ERROR_HANDLER
        def on_error(_display, _event):
            nonlocal bad
            bad = True
            return 0

        saved = api.XSetErrorHandler(ct.cast(on_error, ct.c_void_p))
        try:
            if api.XDefaultRootWindow(connection) != root:
                return "scope_unverified"
            view = Display(api,connection)
            api.XGrabServer(connection)
            try:
                focus, revert = ct.c_ulong(), ct.c_int()
                if not api.XGetInputFocus(connection,ct.byref(focus),ct.byref(revert)) or focus.value != window.xid:
                    result = "focus_unverified"
                elif checked_hierarchy(view,root,desktop_xid,window.xid):
                    result = "cover_possible"
                else:
                    result = failure_pixels(view.grab(root),view.grab(desktop_xid),
                                            view.grab(window.xid),view.grab(root))
            finally:
                api.XUngrabServer(connection)
                api.XSync(connection,False)
        finally:
            try:
                api.XCloseDisplay(connection)
            finally:
                api.XSetErrorHandler(saved)
        window.verify_input_boundary()
        return "read_unavailable" if bad else result
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
        return "scope_or_read_unavailable"


class DestinationWitness:
    """Classify already captured inputs only after refusal."""
    def __init__(self):
        self.attempted = False
        self.missing = False
        self.last = None

    def observe(self, frame, expected):
        self.attempted = True
        if frame is None:
            self.missing = True
            return False
        self.last = frame[2]
        return self.last == expected

    def state(self):
        mode = ("not_sampled" if not self.attempted else "unavailable_only" if self.last is None
                else "mixed_availability" if self.missing else "valid_bracket_only")
        return f"{mode}:last={color_kind(self.last)}"


def enqueue(control, phase):
    control.assert_owned()
    prefix = b"1234"
    require(1 <= phase <= 4 and os.pread(control.fd,5,0) == prefix[:phase-1], "command_prefix")
    require(os.pwrite(control.fd,prefix[phase-1:phase],phase-1) == 1, "command_write")
    control.assert_owned()
    require(os.pread(control.fd,5,0) == prefix[:phase], "command_commit")


def collect(run, fixture, profile, sequence, *, detail=False, bridge=False, private_runtime=None, cooperative=False):
    require(not cooperative or private_runtime is not None, "custom_source_runtime_required")
    if private_runtime is not None:
        require(detail and not bridge, "custom_disabled_detail")
        private_runtime.verify_fixture(fixture)
    scope = (observe.isolated_display(run, 16) if private_runtime is None else
             observe.isolated_display(run, 16, private_runtime=private_runtime))
    with (scope,
          observe.input_trace(run, "ddraw") as record,
          observe.input_trace(run, "ddraw-control") as control):
        env = record.environment()
        if private_runtime is None:
            require(verify_package(env), "wine_package")
            desktop.configure(run, observe, env)
            loader = "/usr/bin/wine"
        else:
            private_runtime.verify_fixture(fixture)
            desktop.configure(run, observe, env, private_runtime=private_runtime)
            loader = private_runtime.loader
        relay = bridge and profile == "positive"
        configured = relay and verify_wined3d() and gdi_configure(run,env) and not observe.wine_cleanup(run/"wine16")
        trace = Live(detail=detail,bridge=configured,cooperative=cooperative)
        env.update(WINEDEBUG=trace.debug,URGAL_SYNTH_DDRAW_SEQUENCE=sequence,
                   URGAL_SYNTH_DDRAW_CONTROL_WIN=control.environment()["URGAL_SYNTH_TRACE_WIN"],
                   URGAL_SYNTH_DDRAW_GDI_SITE="1" if configured else "0")
        if private_runtime is not None:
            require(not any(key in env for key in ("URGAL_DDRAW_SOURCE_GENERATION","URGAL_DDRAW_SOURCE_OWNER",
                                                   "URGAL_SYNTH_DDRAW_COOPERATIVE")),
                    "custom_channel_inherited")
            if cooperative and profile == "positive":
                env["URGAL_SYNTH_DDRAW_COOPERATIVE"] = "1"
            if not cooperative:
                require("urgalddraw" not in env["WINEDEBUG"], "custom_channel_not_disabled")
        process = subprocess.Popen([loader, str(fixture), profile], env=env,
                                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                   stderr=subprocess.PIPE, start_new_session=True)
        with trace.reading(process.stderr):
            try:
                hwnd = wait_until(process, lambda: fixture_receipt(record, 0, sequence, module=configured)[0],
                                  lambda: receipt_pending(record,0,"fixture_ready_missing",sequence,module=configured))
                xid = observe.window(process, TITLE)
                owner = observe.receiver(process, xid)
                # Use the existing exact virtual-child verifier and root/client
                # pixel bracket on the generated PE, not an authored game run.
                target = VirtualOpeningWindow(env["DISPLAY"], int(xid), 16, "original", owner)
                wait_until(process, lambda: trace.proof(int(xid), hwnd) is not None, "exclusive_binding_unverified")
                tick = lambda: time.monotonic_ns() // 1_000_000
                trace.arm()
                with trace_sampler(target) as sample:
                    label = profile if sequence == "baseline" else f"{profile}:{sequence}"
                    for phase, (stage, expected) in enumerate(zip(STAGES, VISIBLE), 1):
                        witness = DestinationWitness()
                        def image_matches():
                            return witness.observe(sample(tick),expected)
                        require(observe.receiver(process, xid) == owner, "owned_receiver_changed")
                        if configured and phase == 4:
                            trace.begin_bridge(int(xid),hwnd,profile,module_base(record))
                        if cooperative and phase == 4:
                            trace.begin_source(int(xid),hwnd,profile)
                        enqueue(control, phase)
                        wait_until(process, lambda: fixture_receipt(record, phase, sequence, module=configured) == (hwnd, True),
                                   lambda: receipt_pending(record,phase,"public_api_receipt_unverified",sequence,module=configured))
                        wait_until(process, lambda: check_route(trace.proof(int(xid), hwnd),profile,phase),
                                   "expected_exact_route_unobserved")
                        try:
                            wait_until(process, image_matches, "destination_pixels_unobserved")
                        except StageError as exc:
                            if str(exc) != "destination_pixels_unobserved":
                                raise
                            print(f"SYNTH_DDRAW_DESTINATION_REFUSAL={label}:{stage}:{witness.state()}", flush=True)
                            snapshots = []
                            for i in (1,2):
                                observe.STOP.checkpoint()
                                if not observe.leader_running(process):
                                    break
                                evidence = deferred_snapshot(target)
                                snapshots.append(evidence)
                                print(f"SYNTH_DDRAW_POST_REFUSAL={label}:{stage}:{i}:{evidence}", flush=True)
                                if i == 1:
                                    time.sleep(.025)
                            if detail and phase == 4:
                                print(f"SYNTH_DDRAW_STAGE4_EXECUTION={label}:"
                                      f"{trace.execution(int(xid),hwnd,profile)}", flush=True)
                                if relay:
                                    print(f"SYNTH_DDRAW_STAGE4_GDI={label}:"
                                          f"{trace.gdi(int(xid),hwnd,profile)}", flush=True)
                            if private_runtime is not None and phase == 4 and profile == "positive":
                                require(observe.receiver(process,xid) == owner
                                        and check_route(trace.proof(int(xid),hwnd),profile,phase),
                                        "custom_receiver_unverified")
                                optical = classify_disabled_positive(witness.state(),snapshots,
                                    trace.execution(int(xid),hwnd,profile))
                                return (optical,*trace.source_receipt(profile)) if cooperative else optical
                            raise
                        if private_runtime is not None:
                            # The unchanged timed bracket checks root+client.
                            # Verify the named desktop as a distinct drawable too.
                            expected_kind = color_kind(expected)
                            require(deferred_snapshot(target) ==
                                    f"agree:root={expected_kind}:desktop={expected_kind}:client={expected_kind}",
                                    "custom_owned_drawables_disagree")
                        time.sleep(.12 if stage == "withheld" else .018)
                        require(image_matches() and
                                check_route(trace.proof(int(xid), hwnd),profile,phase) and
                                observe.receiver(process, xid) == owner, "destination_or_route_unstable")
                        print(f"SYNTH_DDRAW={label}:{stage}:X11_VERIFIED", flush=True)
                        if detail and phase == 4:
                            print(f"SYNTH_DDRAW_STAGE4_EXECUTION={label}:"
                                  f"{trace.execution(int(xid),hwnd,profile)}", flush=True)
                            if relay:
                                print(f"SYNTH_DDRAW_STAGE4_GDI={label}:"
                                      f"{trace.gdi(int(xid),hwnd,profile)}", flush=True)
                if private_runtime is not None:
                    return ("next_color",*trace.source_receipt(profile)) if cooperative else "next_color"
            finally:
                observe.terminate(process)


def classify_disabled_positive(witness, snapshots, execution):
    """Reproduction prerequisite only; never pass the strict color oracle."""
    black = "agree:root=black:desktop=black:client=black"
    if witness != "valid_bracket_only:last=black" or tuple(snapshots) != (black,black):
        return "stage4_pixels_unverified"
    if execution != "queued:backend=gdi_copy_entry:worker_return=yes:gl_tail=unobserved":
        return "stage4_worker_unverified"
    return "retained_black"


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
        os.ftruncate(record.fd,0)
        no_withhold = b"ready:00010002\n" + b"".join(
            row+b"\n" for phase in range(1,5) for row in rows_for(phase,"no-withhold"))
        os.pwrite(record.fd,no_withhold,0)
        require(fixture_receipt(record,4,"no-withhold") == (65538,True),"no_withhold_receipt")
        try:
            fixture_receipt(record,4)
        except StageError:
            pass
        else:
            raise StageError("no_withhold_receipt_accepted_in_baseline")
        require(all(rows_for(p)==rows_for(p,"no-withhold") for p in (1,2,4)) and
                rows_for(3) != rows_for(3,"no-withhold"),"only_withheld_preparation_varies")
    witness = DestinationWitness()
    require(witness.state()=="not_sampled:last=unavailable","never_sampled")
    require(not witness.observe(None,VISIBLE[3]) and witness.state()=="unavailable_only:last=unavailable",
            "unavailable_not_black")
    require(not witness.observe((1,2,VISIBLE[1]),VISIBLE[3]) and
            witness.state()=="mixed_availability:last=black","retained_black_valid")
    require(not DestinationWitness().observe((1,2,VISIBLE[0]),VISIBLE[3]),"prior_color_not_next")
    black, first, next_frame = VISIBLE[1],VISIBLE[0],VISIBLE[3]
    require(failure_pixels(black,black,black,black)=="agree:root=black:desktop=black:client=black",
            "same_bracket_black")
    require(failure_pixels(black,first,next_frame,black)==
            "drawable_divergence:root=black:desktop=first_color:client=next_color","drawable_divergence")
    require(failure_pixels(first,first,first,black)=="root_unstable","root_not_atomic")
    require(failure_pixels(b"a",b"b",b"c",b"a")==
            "drawable_divergence:root=other:desktop=other:client=other","different_other_pixels")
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
    execution_test(require)
    print("SYNTH_DDRAW=GENERATED_RECEIPT_CONTROLS_PASS")


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, observe.interrupted)
    try:
        if sys.argv[1:] == ["--self-test"]:
            self_test()
        else:
            argv = sys.argv[1:]
            bridge = argv[:1] == ["--gdi-relay"]
            detail = bridge or argv[:1] == ["--trace-detail"]
            if detail:
                argv = argv[1:]
            sequence = "no-withhold" if argv[:1] == ["--no-withhold"] else "baseline"
            if sequence == "no-withhold":
                argv = argv[1:]
            require(len(argv) == 1, "arguments")
            run = Path(argv[0]).resolve(strict=True)
            fixture = (run / "wine-ddraw.exe").resolve(strict=True)
            require(fixture.parent == run and fixture.is_file(), "fixture_scope")
            observe.enable_subreaper()
            refused = False
            for profile in MODES:
                label = profile if sequence == "baseline" else f"{profile}:{sequence}"
                print(f"SYNTH_DDRAW_PROFILE={label}", flush=True)
                subdir = run / (profile if sequence == "baseline" else f"{profile}-{sequence}")
                subdir.mkdir(mode=0o700)
                try:
                    collect(subdir, fixture, profile, sequence, detail=detail, bridge=bridge)
                except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
                    reason = str(exc) if type(exc) is StageError else type(exc).__name__
                    if type(exc) is RuntimeError and str(exc) == "owned authenticated Xvfb failed to become ready":
                        reason = "owned_xvfb_unavailable"
                    print(f"SYNTH_DDRAW={label}:REFUSED:{reason}",file=sys.stderr)
                    refused = True
                    observe.STOP.checkpoint()
            if refused:
                raise StageError("matched_profile_not_verified")
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
        print("SYNTH_DDRAW=REFUSED " + (str(exc) if type(exc) is StageError else type(exc).__name__),
              file=sys.stderr)
        sys.exit(1)
