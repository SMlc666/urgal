"""Unwired, no-injector XRecord trace for a separately attested disposable Xvfb."""
from contextlib import contextmanager
import ctypes as c
import struct
import time

from opening_a01_actor_tail import ROLES
from opening_a01_ordinary_batch_ledger import Delivery, Lease, MAX_EDGES, Trace
from opening_escape_stable import Interval, NS_MS, Unobserved
from opening_escape_x11 import (
    I, RECORD_END, RECORD_START, XL, Range8, Recorder, record_connection, record_scope,
)
from opening_first_route import OwnedOpeningWindow, VirtualOpeningWindow
from opening_letter_route import TARGET
from opening_letter_x11 import Mouse, decode_button
from xrecord_escape import FROM_SERVER, KEY_PRESS, KEY_RELEASE, MAX_ACK_MS, MAX_HELD_MS

ALL_CLIENTS, FROM_CLIENT = 3, 1
FROM_CLIENT_TIME_AND_SEQUENCE = 2 | 4
GET_GEOMETRY, FOCUS_OUT, FOCUS_CHANGE_MASK = 14, 10, 1 << 21
MASK32 = 0xffffffff
TICK_BARRIER_MS = 8
SEAL_MS = 120
MAX_TAPE_MS = 12_000 * MAX_EDGES


class PointerTrace(Recorder):
    """One context only. Methods arm verification windows, never send events."""
    delivered_types = KEY_PRESS, FOCUS_OUT
    target = TARGET
    _pointer = Mouse._pointer
    check_button = Mouse.check_button
    check_held_focus = Mouse.check_held_focus

    def __init__(self,x11,xtst,ctrl,data,window,lease,max_pairs,verify_binding,*,clock=time.monotonic_ns,
                 original_five_scope=None, port_five_barrier=False):
        super().__init__(x11,xtst,ctrl,data,window)
        self._epoch,self._max,self._binding,self._clock = lease,max_pairs,verify_binding,clock
        self._context_id,self._control_base = None,None
        self._ready_from,self._last_server_tick,self._last_marker_tick = None,None,None
        self._marker,self._watermark,self._expected = None,None,None
        self._events,self._issued = [],None
        self._same_marker_tick = False
        self._original_five_scope = original_five_scope
        self._tick_barrier = original_five_scope is not None or port_five_barrier
        self._dispatch_floor,self._dispatch_open = None,False

    def send(self,*_):
        raise Unobserved("batch_trace_read_only")

    _send_unchecked = send

    def _reject(self, label):
        self.pair.invalid = True
        if self.refusal is None:
            self.refusal = label
        self._issued = None

    def _stop(self, label):
        self._reject(label)
        raise Unobserved(self.refusal)

    def _expect_live(self):
        if self.pair.invalid or self.error or self.state != "ready" or self.context != self._context_id:
            self._stop("batch_trace_not_live")
        try:
            if self._binding() is not True:
                self._stop("batch_trace_receiver")
            if self._original_five_scope is None:
                record_scope(self.window)
            else:
                self._original_five_scope()
        except (OSError,ValueError,RuntimeError,TypeError,AttributeError):
            self._stop("batch_trace_receiver")

    def _bind_symbols(self):
        self.x11.XSelectInput.restype,self.x11.XSelectInput.argtypes = I,[c.c_void_p,XL,c.c_long]
        self.x11.XNextRequest.restype,self.x11.XNextRequest.argtypes = XL,[c.c_void_p]
        self.x11.XGetGeometry.restype,self.x11.XGetGeometry.argtypes = I,[
            c.c_void_p,XL,c.POINTER(XL),c.POINTER(I),c.POINTER(I),
            *([c.POINTER(c.c_uint)]*4),
        ]

    def start(self):
        # The factory is reached only after the disposable-fixture decision
        # and exact role checks. No XTest query or event injection is needed.
        if self.state != "off" or self.context or self._ready_from is not None or self.pair.invalid:
            self._stop("batch_trace_start")
        self._bind_symbols()
        major,minor=I(),I()
        if (not self.root or not self.owner or self.x11.XDefaultRootWindow(self.data) != self.root
                or not self.xtst.XRecordQueryVersion(self.ctrl,c.byref(major),c.byref(minor))
                or (major.value,minor.value) < (1,13)):
            self._stop("batch_trace_start")
        # Subscribe on this observer connection, not on the game's
        # connection. This makes actual focus transitions observable even
        # if the application had not subscribed to them.
        if not self.x11.XSelectInput(self.ctrl,self.window.xid,FOCUS_CHANGE_MASK):
            self._stop("batch_trace_start")
        allowed=self.xtst.XRecordAllocRange()
        if not allowed:
            self._stop("batch_trace_start")
        try:
            allowed.contents.delivered=Range8(*self.delivered_types)
            allowed.contents.requests=Range8(GET_GEOMETRY,GET_GEOMETRY)
            self.context=self.xtst.XRecordCreateContext(self.ctrl,FROM_CLIENT_TIME_AND_SEQUENCE,
                c.byref(XL(ALL_CLIENTS)),1,c.byref(allowed),1)
            self.x11.XSync(self.ctrl,0)
        finally:
            self.x11.XFree(allowed)
        self._context_id=self.context
        self._control_base=self.context & self.mask
        if not self.context or self.error or not self._control_base or self._control_base == self.owner:
            self._stop("batch_trace_start")
        self.state="starting"
        if (not self.xtst.XRecordEnableContextAsync(self.data,self.context,self._callback,None)
                or self.state != "ready" or self.error or self.pair.invalid):
            self._stop("batch_trace_start")

    def _marker_packet(self,item,now):
        # Ignore other clients' geometry requests without reading their data.
        if item.id_base != self._control_base:
            return
        if (self.state != "ready" or self._marker is None or item.client_swapped != 0
                or item.data_len != 2 or not item.data):
            self._reject("batch_trace_marker_packet")
            return
        kind,_pad,length,drawable=struct.unpack("=BBHI",c.string_at(item.data,8))
        seq,began=self._marker
        if kind != GET_GEOMETRY or length != 2 or drawable != self.window.xid:
            self._reject("batch_trace_marker_target")
            return
        if item.client_seq != seq:
            self._reject("batch_trace_marker_preceding_sequence"
                         if item.client_seq == ((seq-1)&MASK32)
                         else "batch_trace_marker_sequence")
            return
        if (not 0 < now-began <= MAX_ACK_MS*NS_MS or not 0 <= item.server_time <= MASK32
                or any(old is not None and ((item.server_time-old)&MASK32) >= (1<<31)
                       for old in (self._last_marker_tick,self._last_server_tick))):
            self._reject("batch_trace_marker_clock")
            return
        self._last_marker_tick=item.server_time
        self._watermark=(began,item.server_time)
        self._marker=None

    def _delivered(self,item,now):
        # No persisted foreign-client packet or raw event data. A global
        # capture here is for refusing interference, not profiling clients.
        if item.id_base != self.owner:
            self._reject("batch_trace_foreign")
            return
        if (self.state != "ready" or self._expected is None or self._marker is not None
                or item.data_len != 8 or not item.data or item.client_swapped not in (0,1)):
            self._reject("batch_trace_unexpected")
            return
        if self._dispatch_floor is not None and not self._dispatch_open:
            self._reject("batch_trace_tick_barrier_early_delivery")
            return
        record,_=decode_button(category=item.category,client_base=item.id_base,
                               swapped=bool(item.client_swapped),words=8,raw=c.string_at(item.data,32),
                               owner=self.owner,window=self.window.xid,root=self.root)
        if record is None:
            self._reject("batch_trace_receiver")
            return
        kind,began,watermark=self._expected
        tick=record.server_tick
        if (kind != record.kind or not 0 < now-began <= MAX_ACK_MS*NS_MS
                or not 1 <= ((tick-watermark) & MASK32) <= MAX_ACK_MS
                or (self._last_server_tick is not None and not 0 < ((tick-self._last_server_tick) & MASK32) < (1<<31))):
            # Diagnostic only, for one otherwise well-formed delivered edge.
            # The same-tick rejection and all existing ordering gates stand.
            self._same_marker_tick = (kind == record.kind and 0 < now-began <= MAX_ACK_MS*NS_MS
                                      and tick == watermark and (self._last_server_tick is None
                                      or 0 < ((tick-self._last_server_tick) & MASK32) < (1<<31)))
            self._reject("batch_trace_order")
            return
        if self._dispatch_floor is not None and ((tick-self._dispatch_floor)&MASK32) >= (1<<31):
            self._reject("batch_trace_tick_barrier_stale_delivery")
            return
        if kind == KEY_RELEASE:
            down=self._events[-1].interval
            if (not 1 <= ((tick-self._last_server_tick) & MASK32) <= MAX_HELD_MS
                    or not down.end < began or now-down.begin > MAX_HELD_MS*NS_MS):
                self._reject("batch_trace_hold")
                return
        self._events.append(Delivery(self._epoch,len(self._events)+1,
            "button1_down" if kind==KEY_PRESS else "button1_up",Interval(began,now)))
        self._last_server_tick=tick
        self._expected=None
        self._dispatch_floor,self._dispatch_open = None,False

    def callback(self,_unused,pointer):
        try:
            if not pointer:
                self._reject("batch_trace_packet")
                return
            if self.pair.invalid or self.error:
                return
            item=pointer.contents
            now=self._clock()
            if item.category == RECORD_START and self.state == "starting" and item.data_len == 0:
                self.state,self._ready_from="ready",now
            elif item.category == RECORD_END and self.state == "sealing" and item.data_len == 0:
                self.state="sealed"
            elif item.category == FROM_CLIENT:
                self._marker_packet(item,now)
            elif item.category == FROM_SERVER:
                self._delivered(item,now)
            else:
                self._reject("batch_trace_packet")
        except Exception:
            self._reject("batch_trace_packet")
        finally:
            if pointer:
                self.xtst.XRecordFreeData(pointer)

    def _geometry_marker(self, *, barrier_deadline=None):
        # Before these operations the fixture is already checked. The
        # wire marker is the exact read-only GetGeometry request issued by
        # our own control client and independently seen on the data stream.
        seq=self.x11.XNextRequest(self.ctrl)
        began=self._clock()
        if barrier_deadline is not None and began >= barrier_deadline:
            self._stop("batch_trace_tick_barrier_unobserved")
        # The generated Noble Xvfb/libXtst transport reports this request's
        # sequence (job 153762844267), not the spec's preceding sequence.
        # Accept exactly one relationship, never either value.
        self._marker=(seq&MASK32,began)
        self._watermark=None
        root,x,y=XL(),I(),I()
        w,h,b,d=(c.c_uint() for _ in range(4))
        if not self.x11.XGetGeometry(self.ctrl,self.window.xid,c.byref(root),c.byref(x),c.byref(y),
                                     c.byref(w),c.byref(h),c.byref(b),c.byref(d)):
            self._stop("batch_trace_marker_geometry")
        if ((root.value,x.value,y.value,w.value,h.value,b.value,d.value)
                != (self.root,0,0,640,480,0,self.window.depth)):
            self._stop("batch_trace_marker_shape")
        if self.x11.XNextRequest(self.ctrl) != seq+1:
            self._stop("batch_trace_marker_request_count")
        stop=began+MAX_ACK_MS*NS_MS
        if barrier_deadline is not None:
            stop=min(stop,barrier_deadline)
        while self._marker is not None and self._clock() < stop:
            self.pump(stop)
        self.pump(self._clock())
        if self._marker is not None or self._watermark is None or self._clock() > stop:
            self._stop("batch_trace_marker_missing" if barrier_deadline is None
                       else "batch_trace_tick_barrier_unobserved")
        return self._watermark

    def _later_tick(self,began,watermark):
        # Independently witness a later server tick without replacing the
        # strict first marker or extending its host acknowledgement window.
        deadline=min(began+MAX_ACK_MS*NS_MS,self._clock()+TICK_BARRIER_MS*NS_MS)
        while self._clock() < deadline:
            _,observed=self._geometry_marker(barrier_deadline=deadline)
            delta=(observed-watermark)&MASK32
            if 0 < delta <= MAX_ACK_MS:
                return observed
            if delta != 0:
                self._stop("batch_trace_tick_barrier_unobserved")
            # A same-tick transport response alone proves no progress.
            # Poll the existing tap only until a new read-only probe is due.
            self.pump(min(deadline,self._clock()+NS_MS))
        self._stop("batch_trace_tick_barrier_unobserved")

    def _button_ready(self,held):
        try:
            self.check_clear(focus=not held)
            if held:
                self.check_held_focus()
            else:
                self.check_button(False)
        except (OSError,ValueError,RuntimeError,TypeError,AttributeError):
            self._stop("batch_trace_not_ready")

    def arm(self,kind):
        """Start one bounded receipt window. This is NOT permission to send."""
        try:
            self._expect_live()
            self._issued=None
            count=len(self._events)
            if (kind not in (KEY_PRESS,KEY_RELEASE) or self._expected is not None
                    or count >= 2*self._max or kind != (KEY_RELEASE if count%2 else KEY_PRESS)):
                self._stop("batch_trace_order")
            self._button_ready(kind==KEY_RELEASE)
            began,watermark=self._geometry_marker()
            if self._tick_barrier:
                self._dispatch_floor=self._later_tick(began,watermark)
            self._expected=kind,began,watermark
        except (OSError,ValueError,RuntimeError,TypeError,AttributeError):
            self._stop("batch_trace_not_ready")

    def prepare_dispatch(self,kind):
        """Scoped five-edge runs verify owner/input immediately before the actuator."""
        if not self._tick_barrier:
            return
        self._expect_live()
        if (self._expected is None or self._expected[0] != kind or self._dispatch_floor is None
                or self._dispatch_open):
            self._stop("batch_trace_tick_barrier_dispatch")
        self._button_ready(kind==KEY_RELEASE)
        # Any delivery queued before this point is not our requested input.
        self.pump(self._clock())
        if not 0 <= self._clock()-self._expected[1] < MAX_ACK_MS*NS_MS:
            self._stop("batch_trace_tick_barrier_dispatch")
        self._dispatch_open=True

    def receive(self):
        """Await observation of the one already armed delivery, not issuance."""
        try:
            if self._expected is None or self.state != "ready":
                self._stop("batch_trace_order")
            kind,began,_=self._expected
            stop=began+MAX_ACK_MS*NS_MS
            while self._expected is not None and self._clock() < stop:
                self.pump(stop)
            if self._expected is not None or self._clock() > stop:
                self._stop("batch_trace_late")
            self._expect_live()
            self._button_ready(kind==KEY_PRESS)
        except (OSError,ValueError,RuntimeError,TypeError,AttributeError):
            self._stop("batch_trace_not_ready")

    def _checkpoint(self):
        self._expect_live()
        if self._expected is not None or len(self._events)%2:
            self._stop("batch_trace_partial")
        self._button_ready(False)
        end,_=self._geometry_marker()
        if (self._ready_from is None or not 0 < end-self._ready_from <= MAX_TAPE_MS*NS_MS
                or (self._events and self._events[-1].interval.end > end)):
            self._stop("batch_trace_clock")
        return end

    def prefix(self):
        try:
            end=self._checkpoint()
            self._issued=Trace(self._epoch,Interval(self._ready_from,end),tuple(self._events),True,False)
            return self._issued
        except (OSError,ValueError,RuntimeError,TypeError,AttributeError):
            self._stop("batch_trace_not_ready")

    def seal(self):
        try:
            end=self._checkpoint()
            if len(self._events) != 2*self._max:
                self._stop("batch_trace_partial")
            self.state="sealing"
            if not self.xtst.XRecordDisableContext(self.ctrl,self.context):
                self._stop("batch_trace_end")
            self.x11.XSync(self.ctrl,0)
            stop=self._clock()+SEAL_MS*NS_MS
            while self.state != "sealed" and self._clock() < stop:
                self.pump(stop)
            self.pump(self._clock())
            if self.state != "sealed" or self._clock() > stop:
                self._stop("batch_trace_end")
            # END forbids any extra delivery before disable; the previous
            # same-stream marker is the conservative covered time bound.
            self._issued=Trace(self._epoch,Interval(self._ready_from,end),tuple(self._events),True,True)
            return self._issued
        except (OSError,ValueError,RuntimeError,TypeError,AttributeError):
            self._stop("batch_trace_end")

    def verifies(self,row):
        return (row is not None and row is self._issued and not self.pair.invalid and not self.error
                and self.context == self._context_id and self.state == ("sealed" if row.sealed else "ready"))

    def close(self):
        self._issued=None
        if self.state == "sealed" and self.context:
            self.xtst.XRecordFreeContext(self.ctrl,self.context)
            self.x11.XSync(self.ctrl,0)
            self.context=0
        super().close()


@contextmanager
def continuous_pointer_trace(window, lease, *, pairs, verify_fixture, verify_receiver,
                             original_five_scope=None, port_five_barrier=False):
    """Private, unwired fixture-only tap. No authority follows from the window's name."""
    if (not isinstance(window,OwnedOpeningWindow) or type(lease) is not Lease or lease.receiver is not window
            or lease.scope is None or lease.recorder is None or lease.role not in ROLES or lease.role != window.role
            or not window.exact_focus or (window.role,window.depth) not in (("original",16),("port",24))
            or (window.role == "original") != isinstance(window,VirtualOpeningWindow)
            or type(pairs) is not int or not 1 <= pairs <= MAX_EDGES
            or not callable(verify_fixture) or not callable(verify_receiver)
            or type(port_five_barrier) is not bool
            or (port_five_barrier and
                (window.role != "port" or pairs != 5 or original_five_scope is not None))
            or (original_five_scope is not None and
                (window.role != "original" or pairs != 5 or not callable(original_five_scope)))):
        raise Unobserved("batch_trace_fixture")

    def receiver_key():
        return (window.display,window.xid,window.expected_pid,window.role,window.depth,
                window.env.get("XAUTHORITY"),getattr(window,"desktop_binding",None))

    try:
        pinned_receiver = receiver_key()

        def binding():
            return (receiver_key() == pinned_receiver and verify_fixture(lease) is True
                    and verify_receiver(lease) is True)

        admitted = binding()
    except (OSError,ValueError,RuntimeError,TypeError,AttributeError):
        admitted = False
    if not admitted:
        raise Unobserved("batch_trace_fixture")
    if original_five_scope is None:
        record_scope(window)
    else:
        original_five_scope()
    options = {"original_five_scope":original_five_scope} if original_five_scope is not None else {}
    if port_five_barrier:
        options["port_five_barrier"] = True
    with record_connection(window.display,lambda *a:PointerTrace(*a,window,lease,pairs,binding,**options)) as tap:
        yield tap
