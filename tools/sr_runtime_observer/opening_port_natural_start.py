"""Additive port Start delivery witness for an already-approved owned role.

No launcher, new input sender, CLI, report reducer, or later story authority.
"""
from dataclasses import dataclass
import ctypes as c
import sys
import time

from hosted_port_room_route import _owner_scope
from hosted_story_actor_motion import PassiveActorInput
from opening_a01_actor_tail_bridge import _same_window
from opening_escape_stable import NS_MS, Unobserved
from opening_escape_x11 import RECORD_END, RECORD_START, record_scope, recorder
import opening_first_route as opening
from opening_first_route import PairedPortOpeningWindow
from opening_letter_x11 import BUTTON1_MASK, BUTTON_PRESS, BUTTON_RELEASE
import opening_pair
from opening_pair import START
from xrecord_escape import FROM_SERVER, KEY_PRESS, PACKET

FOCUS_OUT = 10

# The reused title click holds for .35 s. Bounds apply only to corroboration
# of this existing Start gesture, never to the narrative-input clock.
HOLD_MIN_MS, HOLD_MAX_MS = 200, 600
HOST_MAX_MS, DELIVERY_BUDGET_MS = 2000, 85
MASK32 = 0xffffffff


def need(ok, label):
    if not ok:
        raise Unobserved(label)


def _edge(raw, *, category, owned, owner, words, swapped, root, window, number):
    if (category != FROM_SERVER or not owner or owned != owner or words != 8 or len(raw) != 32
            or type(swapped) is not bool or number not in (0,1)):
        return None
    kind, button, _, tick, r, w, child, rx, ry, x, y, mods, screen, _ = (
        PACKET[(sys.byteorder == "big") ^ swapped].unpack(raw))
    if (kind != (BUTTON_PRESS if number == 0 else BUTTON_RELEASE)
            or button != 1 or (r,w,child,screen) != (root,window,0,1)
            or (rx,ry) != START or (x,y) != START
            or mods != (0 if number == 0 else BUTTON1_MASK)):
        return None
    return tick


class StartRecorder(PassiveActorInput):
    # All delivered core key/button/hover/focus events for this client are
    # visible to the recorder. Only the two fixed Start Button1 events pass.
    delivered_types = KEY_PRESS, FOCUS_OUT

    def __init__(self,*args):
        super().__init__(*args)
        self._capturing = False
        self._ticks = []

    def _refuse(self):
        self.pair.invalid = True
        self.refusal = "natural_port_start_delivery"

    def begin(self):
        self.pump(time.monotonic_ns())
        self.check_clear(focus=True)
        need(self.state=="ready" and self.context and not self.pair.invalid
             and not self._capturing and not self._ticks,"natural_port_start_recorder")
        self._capturing=True

    def callback(self, unused, pointer):
        # Reuse exactly the existing RECORD_START/END lifecycle parser.
        if pointer and pointer.contents.category in (RECORD_START,RECORD_END):
            return super().callback(unused,pointer)
        try:
            if not pointer or not self._capturing or self.state!="ready":
                self._refuse()
                return
            item=pointer.contents
            if item.data_len!=8 or not item.data or item.client_swapped not in (0,1):
                self._refuse()
                return
            stamp=_edge(c.string_at(item.data,32),category=item.category,owned=item.id_base,
                        owner=self.owner,words=item.data_len,swapped=bool(item.client_swapped),
                        root=self.root,window=self.window.xid,number=len(self._ticks))
            if stamp is None:
                self._refuse()
                return
            if self._ticks and not HOLD_MIN_MS <= ((stamp-self._ticks[0]) & MASK32) <= HOLD_MAX_MS:
                self._refuse()
                return
            self._ticks.append(stamp)
        except (OSError,ValueError,RuntimeError,TypeError,AttributeError):
            self._refuse()
        finally:
            if pointer:
                self.xtst.XRecordFreeData(pointer)

    def drain_pair(self):
        end=time.monotonic_ns()+DELIVERY_BUDGET_MS*NS_MS
        while len(self._ticks)<2 and time.monotonic_ns()<end:
            self.pump(end)
        need(len(self._ticks)==2 and not self.pair.invalid and not self.error,
             "natural_port_start_delivery")
        self._capturing=False
        self.finish()
        need(self.state=="ended" and self.context and not self.pair.invalid
             and not self.error,"natural_port_start_end")
        self._ticks.clear()
        return self


@dataclass(eq=False,frozen=True)
class _DeliveredStart:
    key: object
    window: object


class _StartWindow(PairedPortOpeningWindow):
    def __init__(self,hook,display,xid,depth,role,pid):
        self._hook=hook
        super().__init__(display,xid,depth,role,pid,exact_focus=True)

    def check(self):
        if self._hook._checkpoint is not None:
            self._hook._checkpoint()
        return super().check()

    def click(self,point):
        self._hook._record_click(self,point)


class PortNaturalStart:
    """One worker-owned port instance, factory seam for opening_first_route.capture.

    The still-unwired hosted caller must return the same opaque role epoch
    from verify_role only for the spawned process and approved disposable
    game/display. Literal booleans, new epochs and summaries cannot qualify.
    This receives a Start edge only. It proves no letter VM state/timing,
    grants no further input and is not reconstructible from replay output.
    """
    def __init__(self,role_epoch,verify_role,*,checkpoint=None):
        need(type(role_epoch) is object and callable(verify_role)
             and (checkpoint is None or callable(checkpoint)),"natural_port_start_scope")
        self._checkpoint=checkpoint
        self._epoch,self._verify_role=role_epoch,verify_role
        self._window=None
        self._key=object()
        self._attempted=False
        self._proof=None
        self._prefix_bound=None
        self._prefix_ready=None

    def _bind_prefix(self,key,root):
        need(self._prefix_bound is None and self._window is None and not self._attempted,
             "natural_pc134_scope")
        self._prefix_bound=key,root

    def _claim_prefix(self,key,proof):
        accepted=self._prefix_ready
        self._prefix_ready=None # A failed claim consumes this one opportunity.
        need(accepted is not None and accepted[0] is key and accepted[1] is proof
             and type(proof) is _DeliveredStart and proof.key is self._key,
             "natural_pc134_start")
        self._verify_prefix_receiver(proof.window,accepted[2])
        return proof.window,accepted[2]

    def _verify_prefix_receiver(self,window,binding):
        need(type(window) is _StartWindow and window is self._window
             and self._identity(window)==binding and self._verify_role(window) is self._epoch,
             "natural_pc134_scope")

    def _factory(self,display,xid,depth,role,pid):
        need(self._window is None and not self._attempted and (depth,role)==(24,"port"),
             "natural_port_start_scope")
        self._window=_StartWindow(self,display,xid,depth,role,pid)
        return self._window

    @staticmethod
    def _identity(window):
        return (window.display,window.xid,window.expected_pid,window.env.get("XAUTHORITY"))

    def _record_click(self,window,point):
        allowed=not self._attempted and window is self._window and point==START
        self._attempted=True
        need(allowed and type(window) is _StartWindow and window.exact_focus
             and getattr(window,'_armed',None) is True,"natural_port_start_scope")
        binding=self._identity(window)

        def verify():
            need(binding==self._identity(window) and self._verify_role(window) is self._epoch,
                 "natural_port_start_scope")
            record_scope(window)

        verify()
        with _owner_scope(window) as owned:
            _same_window(owned.view,owned.root,None,window)
            with recorder(window,factory=StartRecorder) as listen:
                verify()
                owned.check()
                listen.begin()
                began=time.monotonic_ns()
                # Use the existing guarded, already approved Start actuator
                # exactly once. This class has no independent sender/retry.
                PairedPortOpeningWindow.click(window,point)
                need(0 < time.monotonic_ns()-began <= HOST_MAX_MS*NS_MS,
                     "natural_port_start_clock")
                ended=listen.drain_pair()
            need(ended is listen and listen.state=="closing" and not listen.context
                 and not listen.error and not listen.pair.invalid,"natural_port_start_end")
            verify()
            owned.check()
            _same_window(owned.view,owned.root,None,window)
        self._proof=(_DeliveredStart(self._key,window),binding)

    def capture_opening(self,root,env):
        """Same-process entry for the reviewed private role; no new workflow."""
        need(self._window is None and not self._attempted
             and env.get("SR_OPENING_VIRTUAL_PAIR")=="1"
             and (self._prefix_bound is None or root==self._prefix_bound[1]),
             "natural_port_start_scope")
        try:
            result=opening.capture(root,"port",env,paired_port_factory=self._factory)
            need(result=={"status":"RECORDED_PRIVATE_VISUAL","side":"port"} and self._proof is not None,
                 "natural_port_start_visual")
            # Authenticates the unmodified same-attempt rain, bright letter
            # and first visible settled-pause checks. This is still not PC134.
            refs=opening.opening_refs(root)
            opening_pair.inspect(root/"opening"/"port","port",refs,manifest_version=2,
                                 analyze=lambda samples,r:opening_pair.measure(samples,r,first_wait_only=True))
            binding=self._proof[1]
            proof=self._take(self._window)
            need(proof is not None,"natural_port_start_scope")
            if self._prefix_bound is not None:
                self._prefix_ready=self._prefix_bound[0],proof,binding
            return proof
        finally:
            self._proof=None
            self._attempted=True

    def _take(self,window):
        """Consume once, for same-window continuity only (never a wait or arm)."""
        saved=self._proof
        self._proof=None
        if saved is None:
            return None
        proof,binding=saved
        if (window is not self._window or proof.window is not window or proof.key is not self._key
                or self._identity(window)!=binding or self._verify_role(window) is not self._epoch):
            return None
        record_scope(window)
        return proof
