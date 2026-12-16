"""Optional Wine 9 i386 relay receipt for the owned two-window fixture only."""

import re

from wine_present_trace import Trace

PREFIX = (rb" *[0-9]{1,7}\.[0-9]{3}:([0-9a-fA-F]{4,8}):"
          rb"([0-9a-fA-F]{4,8}):")
D = rb"[0-9a-fA-F]{8}"
PTR = rb"(?:0x)?([0-9a-fA-F]{1,8})"
BIND = re.compile(PREFIX + rb"trace:x11drv:X11DRV_ExtEscape SET_DRAWABLE hdc " + PTR
                  + rb" drawable " + PTR + rb" dc_rect [ -~]{1,96}")
# Wine's '\1' debug format suppresses the class/channel/function prefix.
GETDC = re.compile(PREFIX + rb"trace:win:NtUserGetDCEx \(" + PTR
                   + rb",(?:\(nil\)|(?:0x)?[0-9a-fA-F]{1,8}),0x[0-9a-fA-F]{1,8}\): returning "
                   + PTR + rb"(?: \(updated\))?")
RELAY = PREFIX
CALL = re.compile(RELAY + rb"Call gdi32\.BitBlt\((" + D + rb"(?:," + D
                  + rb"){8})\) ret=(" + D + rb")", re.IGNORECASE)
RET = re.compile(RELAY + rb"Ret  gdi32\.BitBlt\(\) retval=(" + D
                 + rb") ret=(" + D + rb")", re.IGNORECASE)
STRETCH_CALL = re.compile(RELAY + rb"Call gdi32\.StretchBlt\((" + D + rb"(?:," + D
                          + rb"){10})\) ret=(" + D + rb")", re.IGNORECASE)
STRETCH_RET = re.compile(RELAY + rb"Ret  gdi32\.StretchBlt\(\) retval=(" + D
                         + rb") ret=(" + D + rb")", re.IGNORECASE)
SLOTS = 16
MAX_PHASE_BYTES = 16384


class FixtureRelay(Trace):
    """Capture only current-phase numeric receipts; keep base HWND/XID accounting."""

    def __init__(self, *, stretch=False):
        if type(stretch) is not bool:
            raise ValueError("fixture operation")
        super().__init__(armed=True)
        self.stretch = stretch
        self.call = STRETCH_CALL if stretch else CALL
        self.ret = STRETCH_RET if stretch else RET
        self.marker = b"gdi32.stretchblt" if stretch else b"gdi32.bitblt"
        self.phase = None
        self.installed = {}

    def begin(self, owner, hwnd, xid, want_success):
        self.arm()
        # A pre-phase partial line cannot authorize the fresh HDC binding.
        self.phase = {"owner": owner, "hwnd": hwnd, "xid": xid, "want": want_success,
                      "discard_partial": bool(self.tail), "bytes_at": self.bytes,
                      "bindings": {}, "getdc": {}, "pending": None, "result": None, "invalid": False}

    def status(self):
        p = self.phase
        if self.incomplete or self.bytes - p["bytes_at"] > MAX_PHASE_BYTES:
            return "NOT_RUN_TRACE_LIMIT"
        if p["invalid"]:
            return "GRAMMAR_OR_RECEIPT_MISMATCH"
        return "VERIFIED" if p["result"] is True else "NOT_RUN_RECEIPT_MISSING"

    def _line(self, row):
        super()._line(row)
        p = self.phase
        eligible = p and not p["discard_partial"] and not p["invalid"]
        if p:
            p["discard_partial"] = False
        row = row.rstrip(b"\r")
        if bind := BIND.fullmatch(row):
            owner, thread, dc, drawable = (int(x, 16) for x in bind.groups())
            key = (owner, dc)
            if not owner or not dc or not drawable:
                if eligible and owner == p["owner"]:
                    p["invalid"] = True
                return
            if key not in self.installed and len(self.installed) >= 64:
                self.invalidate("trace_binding_limit")
                self.installed.clear()
                return
            self.installed[key] = drawable
            if eligible and owner == p["owner"]:
                if ((dc not in p["bindings"] and len(p["bindings"]) >= SLOTS) or
                        (p["pending"] and p["pending"][2] == dc and drawable != p["xid"])):
                    p["invalid"] = True
                else:
                    p["bindings"][dc] = (thread, drawable)
            return
        if not eligible or self.bytes - p["bytes_at"] > MAX_PHASE_BYTES:
            return
        if getdc := GETDC.fullmatch(row):
            owner, thread, hwnd, dc = (int(x, 16) for x in getdc.groups())
            if owner != p["owner"]:
                return
            if dc not in p["getdc"] and len(p["getdc"]) >= SLOTS:
                p["invalid"] = True
            else:
                p["getdc"][dc] = (thread, hwnd)
            return
        if call := self.call.fullmatch(row):
            owner, thread, args, site = call.groups()
            if int(owner, 16) != p["owner"]:
                return
            fields = [int(v, 16) for v in args.split(b",")]
            dc, dx, dy, width, height, source, sx, sy = fields[:8]
            source_geometry = tuple(fields[8:-1])
            rop = fields[-1]
            if source_geometry != ((16, 16) if self.stretch else ()):
                p["invalid"] = True
                return
            thread = int(thread, 16)
            fresh = p["bindings"].get(dc) == (thread, p["xid"])
            current_dc = p["getdc"].get(dc)
            cached = (current_dc == (thread, p["hwnd"]) and
                      self.installed.get((p["owner"], dc)) == p["xid"])
            if (not dc or not thread or p["pending"] or p["result"] is not None or
                    (dx, dy, width, height, sx, sy, rop) != (60, 40, 32, 32, 0, 0, 0xcc0020) or
                    bool(source) != p["want"] or not (fresh or cached) or
                    (current_dc is not None and current_dc != (thread, p["hwnd"]))):
                p["invalid"] = True
            else:
                p["pending"] = (thread, int(site, 16), dc)
            return
        if ret := self.ret.fullmatch(row):
            owner, thread, value, site = (int(v, 16) for v in ret.groups())
            if owner != p["owner"]:
                return
            if (not p["pending"] or p["pending"][:2] != (thread, site) or bool(value) != p["want"]):
                p["invalid"] = True
            else:
                p["pending"] = None
                p["result"] = True
            return
        # Wrong syntax on the selected relay from the bound process cannot
        # amount to completion. Other processes/channels never count.
        if (self.marker in row.lower() or
                b":trace:x11drv:X11DRV_ExtEscape SET_DRAWABLE hdc " in row):
            head = re.match(PREFIX, row)
            if head and int(head[1], 16) == p["owner"]:
                p["invalid"] = True
