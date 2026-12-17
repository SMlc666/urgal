"""Generated-only X11 key/ordinary callback join. No game or production sender."""
from dataclasses import dataclass
import ctypes as c
import time

from opening_a01_batch_pointer_trace import PointerTrace, SEAL_MS
from opening_escape_stable import NS_MS, Unobserved
from opening_escape_x11 import record_connection, record_scope
from xrecord_escape import (
    KEY_PRESS, KEY_RELEASE, EdgePair, KeyReceipt, checked_decode,
)


@dataclass(frozen=True)
class AppEdge:
    key: KeyReceipt
    invocation: int
    pick: int
    commit: int
    row: int
    next_before: int
    next_after: int
    score_before: int
    score_after: int


def joined(sealed, records, app):
    """Exact wire identity plus app observations from the parent's owned child pipe."""
    if (sealed is not True or type(records) is not tuple or len(records) != 2
            or type(app) is not tuple or len(app) != 2
            or any(type(x) is not KeyReceipt for x in records)
            or any(type(x) is not AppEdge for x in app)):
        return False
    down, up = records
    return (
        (down.kind, up.kind) == (KEY_PRESS, KEY_RELEASE)
        and (down.client_base, down.receiver, down.root, down.code)
        == (up.client_base, up.receiver, up.root, up.code)
        and 1 <= ((up.server_tick - down.server_tick) & 0xffffffff) <= 130
        and (app[0].key, app[1].key) == records
        and app[0] == AppEdge(down, 1, 1, 1, 0, 9, 9, 0, 35)
        and app[1] == AppEdge(up, 0, 0, 0, -1, 9, 9, 35, 35)
    )


class GeneratedKeyTape(PointerTrace):
    """Existing marker/END protocol, with this fixture's own one-pair decoder."""
    delivered_types = (KEY_PRESS, KEY_RELEASE)
    _send_unchecked = PointerTrace.send

    def __init__(self, x11, xtst, ctrl, data, window, lease, verify):
        super().__init__(x11, xtst, ctrl, data, window, lease, 1, verify)
        self._keys = EdgePair()
        self._send_floor = None
        self.code = x11.XKeysymToKeycode(ctrl, ord("l"))
        if not self.valid_code() or self.code == x11.XKeysymToKeycode(ctrl, ord("k")):
            raise Unobserved("fixture_keymap")

    def _delivered(self, item, now):
        if (item.id_base != self.owner or self.state != "ready" or self._marker is not None
                or self._send_floor is None or item.data_len != 8 or not item.data
                or item.client_swapped not in (0, 1)):
            self._reject("fixture_key_packet")
            return
        record, _ = checked_decode(category=item.category, client_base=item.id_base,
            swapped=bool(item.client_swapped), words=8, raw=c.string_at(item.data, 32),
            expected_base=self.owner, expected_window=self.window.xid,
            expected_root=self.root, expected_code=self.code)
        if record is not None and self._watermark is not None:
            tick = (record.server_tick - self._watermark[1]) & 0xffffffff
            if 1 <= tick <= 45 and ((record.server_tick - self._send_floor) & 0xffffffff) < 2**31:
                self._keys.event(record, now)
                if not self._keys.invalid:
                    self._last_server_tick = record.server_tick
                    self._send_floor = None
                    return
        self._reject("fixture_key_delivery")

    def expect(self, kind):
        self._expect_live()
        self.pump(self._clock())
        if kind == KEY_PRESS:
            self.check_clear(focus=True)
        else:
            self.verify_down()
        self._geometry_marker()
        if not self._keys.arm(kind, time.monotonic_ns()):
            self._stop("fixture_key_order")

    def authorize_fixture_send(self):
        # Preserve the first watermark and deadline across the second marker.
        # The send does not occur during the observed server tick boundary.
        if self._keys.expected is None or self._send_floor is not None:
            self._stop("fixture_key_order")
        began, first = self._watermark
        later = self._later_tick(began, first)
        self._watermark = (began, first)
        self.pump(self._clock())
        if self._binding() is not True or self._clock() >= self._keys.expected[1] + 45 * NS_MS:
            self._stop("fixture_key_pre_send")
        self._send_floor = later

    def take(self):
        # A driver may already have pumped incidental replies; in this
        # closed fixture the only supported caller consumes once per arm.
        if self._keys.expected is None or self._send_floor is None:
            self._stop("fixture_key_order")
        deadline = self._keys.expected[1] + 45 * NS_MS
        while self._keys.expected is not None and self._clock() < deadline:
            self.pump(deadline)
        if self._keys.expected is not None:
            self._stop("fixture_key_missing")
        return self._keys.edges[-1][0]

    def finish(self):
        self._expect_live()
        self.pump(self._clock())
        self.check_clear(focus=True)
        if self._keys.result() is None:
            self._stop("fixture_key_partial")
        self._geometry_marker()
        self.state = "sealing"
        if not self.xtst.XRecordDisableContext(self.ctrl, self.context):
            self._stop("fixture_key_end")
        self.x11.XSync(self.ctrl, 0)
        stop = self._clock() + SEAL_MS * NS_MS
        while self.state != "sealed" and self._clock() < stop:
            self.pump(stop)
        self.pump(self._clock())
        if self.state != "sealed" or self._clock() > stop or self._binding() is not True:
            self._stop("fixture_key_end")
        record_scope(self.window)
        return tuple(record for record, _ in self._keys.edges)


def key_trace(window, lease, verify):
    if lease.receiver is not window or verify() is not True:
        raise Unobserved("fixture_key_lease")
    record_scope(window)
    return record_connection(window.display, lambda *h: GeneratedKeyTape(*h, window, lease, verify))
