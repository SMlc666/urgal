"""Strict, fixed-label receipt for the generated phase-four API boundary."""
import re

from ddraw_execution_trace import stage4
from wine_present_trace import HEADER

SOURCE = re.compile(rb"generation 4 source (unverified|color_next|matches_prior_black|other) sysmem_valid ([01])\.")
DESTINATION = re.compile(rb"generation 4 destination (owned|unverified) copy (true|false)\.")
EXECUTION = "queued:backend=gdi_copy_entry:worker_return=yes:gl_tail=unobserved"


class SourceReceipt:
    def __init__(self):
        self.started = None
        self.markers = []
        self.tainted = False

    def begin(self, owner, boundary, *, partial=False):
        if self.started is not None or not owner or partial:
            self.tainted = True
        else:
            self.started = owner, boundary

    def feed(self, row, position):
        if b":urgalddraw:" not in row:
            return
        hit = HEADER.fullmatch(row)
        if not hit or self.started is None or len(self.markers) >= 2:
            self.tainted = True
            return
        _, _, pid, level, channel, function, body = hit.groups()
        grammar = (SOURCE, DESTINATION)[len(self.markers)]
        match = grammar.fullmatch(body)
        tid = int(row.split(b":",3)[2],16)
        if level != b"trace" or channel != b"urgalddraw" or function != b"swapchain_gdi_frontbuffer_updated" or not tid or not match:
            self.tainted = True
            return
        self.markers.append((int(pid,16),tid,position,match.groups()))

    def receipt(self, backend, *, positive):
        if self.tainted:
            return "source_unverified"
        if not positive:
            return "channel_quiet" if not self.markers and self.started is None else "source_unverified"
        if self.started is None or len(self.markers) != 2:
            return "source_unverified"
        owner, boundary = self.started
        if stage4(backend,owner,positive=True) != EXECUTION:
            return "source_unverified"
        final = [(i,event) for i,event in enumerate(backend) if i >= boundary and event.pid == owner]
        if [event.kind for _,event in final] != ["queue","copy","worker_return"]:
            return "source_unverified"
        (copy_at,copy), (return_at,_) = final[1:]
        if not all(pid == owner and tid == copy.tid and copy_at < index <= return_at
                   for pid,tid,index,_ in self.markers):
            return "source_unverified"
        source, valid = self.markers[0][3]
        target, copied = self.markers[1][3]
        if target != b"owned" or copied != b"true" or valid != b"1":
            return "source_unverified"
        return {b"color_next":"source_next_color",b"matches_prior_black":"source_prior_black",
                b"other":"source_other"}.get(source,"source_unverified")
