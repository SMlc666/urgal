"""Unwired one-edge XRecord adapter for an explicitly authorized private role.

The caller still owns role setup, native/projection acquisition and the
closed PC1162 aperture receipt. No mode/CLI/workflow starts this adapter.
"""
import time

from opening_a01_actor_tail import ClosedActorAperture, OnePair, SealedAudit, observe
from opening_escape_stable import Interval, NS_MS, Unobserved
from opening_escape_x11 import RECORD_END, record_scope, recorder
from opening_first_route import OwnedOpeningWindow, VirtualOpeningWindow
from opening_letter_x11 import Mouse
from xrecord_escape import KEY_PRESS, KEY_RELEASE


class TailMouse(Mouse):
    # Core delivered KeyPress through MotionNotify. Parent Mouse decodes
    # only the exact Button1 pair; keys, other buttons and motion refuse.
    delivered_types = (KEY_PRESS, 6)

    def callback(self, unused, pointer):
        if pointer and pointer.contents.category == RECORD_END and self.state == "tail_sealing":
            if pointer.contents.data_len != 0:
                self.refusal = "tail_input_audit"
                self.pair.invalid = True
            else:
                self.state = "tail_sealed"
            self.xtst.XRecordFreeData(pointer)
            return
        return super().callback(unused,pointer)

    def seal(self):
        self.check_clear(focus=True)
        if self.state != "ready" or not self.context or self.pair.result() is None:
            raise Unobserved("tail_input_audit")
        self.state = "tail_sealing"
        if not self.xtst.XRecordDisableContext(self.ctrl,self.context):
            raise Unobserved("tail_input_audit")
        self.x11.XSync(self.ctrl,0)
        deadline = time.monotonic_ns() + 120*NS_MS
        while self.state != "tail_sealed" and time.monotonic_ns() < deadline:
            self.pump(deadline)
        self.pump(time.monotonic_ns())
        if (self.state != "tail_sealed" or self.pair.result() is None or self.error
                or time.monotonic_ns() > deadline):
            raise Unobserved("tail_input_audit")

    def close(self):
        if self.state == "tail_sealed" and self.context:
            self.xtst.XRecordFreeContext(self.ctrl,self.context)
            self.x11.XSync(self.ctrl,0)
            self.context = 0
        super().close()


def observe_owned(window, seed, capture, verify_process_binding, checkpoint):
    """Use one private delivered-input stream from fresh source to sealed target.

    This is not a launcher or a public approval receiver. The trusted
    caller must continue its same process/renderer ownership, construct
    seed only after passive recorder close, and tear down the private role
    on any error. The private binding callback checks the live process and
    any separate role-local owner, not record_scope again. This adapter
    always checks its own X scope. capture() independently brackets both
    ends of the typed state and frame with ownership checks.
    """
    if (not isinstance(window,OwnedOpeningWindow) or type(seed) is not ClosedActorAperture
            or seed.scope is None or seed.role != window.role or not window.exact_focus
            or (seed.role,window.depth) not in (("original",16),("port",24))
            or (seed.role == "original") != isinstance(window,VirtualOpeningWindow)
            or verify_process_binding(seed.scope) is not True):
        raise Unobserved("tail_scope")
    record_scope(window)
    with recorder(window,factory=TailMouse) as listener:
        clock = time.monotonic_ns
        active_from = clock()

        def owned(scope):
            if scope is not seed.scope or verify_process_binding(scope) is not True:
                return False
            record_scope(window)
            return True

        def idle():
            listener.pump(clock())
            listener.check_clear(focus=True)
            listener.check_button(False)

        def verify_audit(scope, need_since):
            if (not owned(scope) or not seed.passive_done_ns <= active_from <= need_since
                    or listener.state != "ready" or not listener.context
                    or listener.pair.edges or listener.pair.expected is not None):
                return False
            idle()
            return True

        def take():
            idle()
            sample = capture()
            idle()
            return sample

        def act(approve,before_down):
            approval = approve()
            before_down(approval)
            # A failed send, loss of focus or missing X acknowledgement
            # aborts the disposable role. No second button send or cleanup
            # gesture is ever issued onto an unverified receiver.
            start = listener.send(KEY_PRESS)
            listener.check_held_focus()
            deadline = start + 60*NS_MS
            while clock() < deadline:
                checkpoint()
                listener.pump(deadline)
            if not owned(seed.scope):
                raise Unobserved("tail_scope")
            listener.check_clear(focus=False)
            listener.check_held_focus()
            listener.send(KEY_RELEASE)
            idle()
            pair = listener.pair.result()
            if pair is None:
                raise Unobserved("tail_pair_unverified")
            return OnePair(seed.scope,approval,*pair)

        def seal(span):
            if not owned(seed.scope):
                raise Unobserved("tail_scope")
            listener.seal()
            edges = listener.pair.result()
            if edges is None or clock() < span.end:
                raise Unobserved("tail_input_audit")
            return SealedAudit(seed.scope,Interval(active_from,clock()),*edges,True)

        return observe(seed,take,owned,act,verify_audit,seal,checkpoint,
                       clock=clock,sleep=time.sleep)
