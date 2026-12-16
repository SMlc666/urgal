"""Qualified X11 delivered Escape pair, not an application-handler ACK."""
from dataclasses import dataclass
import struct
import sys

from opening_escape_stable import Interval, NS_MS


FROM_SERVER = 0
KEY_PRESS = 2
KEY_RELEASE = 3
MAX_ACK_MS = 45
MAX_HELD_MS = 130
PACKET = {False:struct.Struct("<BBHIIIIhhhhHBB"), True:struct.Struct(">BBHIIIIhhhhHBB")}


@dataclass(frozen=True)
class KeyReceipt:
    client_base: int
    receiver: int
    root: int
    code: int
    kind: int
    server_tick: int


def checked_decode(*, category, client_base, swapped, words, raw,
                   expected_base, expected_window, expected_root, expected_code):
    if category != FROM_SERVER:
        return None, "record_not_server_event"
    if client_base != expected_base or not client_base:
        return None, "record_wrong_client"
    if type(swapped) is not bool or words != 8 or len(raw) != 32:
        return None, "record_bad_packet"
    big = (sys.byteorder == "big") ^ swapped
    (kind, code, _seq, tick, root, window, _child,
     _rx, _ry, _x, _y, state, same_screen, _pad) = PACKET[big].unpack(raw)
    # Literal core event type rejects XSendEvent's high bit. No XI/device
    # event, cross-screen routing, extra buttons or modifier traffic qualify.
    if kind not in (KEY_PRESS, KEY_RELEASE) or code != expected_code:
        return None, "record_wrong_key"
    if root != expected_root or window != expected_window or same_screen != 1:
        return None, "record_wrong_receiver"
    if state != 0:
        return None, "record_key_modifier"
    return KeyReceipt(client_base, window, root, code, kind, tick), None


def decode(**fields):
    return checked_decode(**fields)[0]


class EdgePair:
    """Latches ambiguity; receipt clocks bracket the driver, not display timing."""
    min_hold_ms = 1
    max_hold_ms = MAX_HELD_MS

    def __init__(self):
        self.expected = None
        self.edges = []
        self.invalid = False

    def arm(self, kind, begin):
        if (self.invalid or self.expected is not None or len(self.edges) >= 2
                or type(begin) is not int or begin < 0
                or kind != (KEY_PRESS if not self.edges else KEY_RELEASE)
                or (self.edges and begin <= self.edges[-1][1].end)):
            self.invalid = True
            return False
        self.expected = kind, begin
        return True

    def event(self, record, received):
        if self.invalid or self.expected is None or not isinstance(record, KeyReceipt):
            self.invalid = True
            return
        kind, start = self.expected
        if (record.kind != kind or type(received) is not int
                or not 0 < received - start <= MAX_ACK_MS * NS_MS):
            self.invalid = True
            return
        if self.edges:
            press, first = self.edges[0]
            server_held = (record.server_tick - press.server_tick) & 0xffffffff
            if (not self.min_hold_ms <= server_held <= self.max_hold_ms or received - first.begin > self.max_hold_ms * NS_MS
                    or (record.client_base, record.receiver, record.root, record.code) !=
                    (press.client_base, press.receiver, press.root, press.code)):
                self.invalid = True
                return
        self.edges.append((record, Interval(start, received)))
        self.expected = None

    def result(self):
        if self.invalid or self.expected is not None or len(self.edges) != 2:
            return None
        return self.edges[0][1], self.edges[1][1]
