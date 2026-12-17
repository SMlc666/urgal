"""Strict, fixed-label receipt for the generated phase-four API boundary."""
import re

from ddraw_execution_trace import stage4
from wine_present_trace import HEADER

LAYOUT_FAILURES = frozenset((
    "create_subresource", "create_storage", "create_format", "create_extent", "create_span", "creation_unbound",
    "dc_binding", "source_rect", "destination_offset", "source_mapping",
    "source_allocation_both", "source_allocation_span", "source_format",
    "source_allocation_pointer_metadata_unavailable", "source_allocation_pointer_current_heap",
    "source_allocation_pointer_creation_tag", "source_allocation_pointer_neither",
    "selected_bitmap", "dib_query", "dib_address", "dib_shape", "dib_masks", "scan_span",
))
SOURCE = re.compile(
    rb"generation 4 source (unverified|color_next|matches_prior_black|other) sysmem_valid ([01]) layout ("
    + b"|".join(x.encode() for x in sorted(LAYOUT_FAILURES | {"verified", "not_checked"})) + rb")\.")
CREATION_TAG_REFUSAL = "layout_source_allocation_pointer_creation_tag"
DISCARD_ORDINAL_BIRTH = frozenset(("released_before_guard_present_discard_first",
                                  "released_before_guard_present_discard_second",
                                  "released_first_ingress_active"))
BIRTH = DISCARD_ORDINAL_BIRTH | frozenset(("untracked","ambiguous","live_retained","live_owner_unbound",
                   "released","released_address_reused","release_pending","release_failed",
                   "released_before_guard_present_discard","released_before_guard_unattributed"))
ACTIVE = frozenset(("untracked","ambiguous","front_owner","back_owner"))
DESTINATION = re.compile(
    rb"generation 4 destination (owned|unverified) copy (true|false)"
    + rb"(?: lifetime (" + b"|".join(x.encode() for x in sorted(BIRTH)) + rb") active ("
    + b"|".join(x.encode() for x in sorted(ACTIVE)) + rb"))?\.")


def valid_lifetime(extra):
    return (type(extra) is tuple and len(extra) == 2 and all(type(item) is str for item in extra)
            and extra[0] in BIRTH and extra[1] in ACTIVE
            and ((extra[0] == "ambiguous") == (extra[1] == "ambiguous"))
            and (extra[0] != "released_first_ingress_active" or extra[1] == "back_owner"))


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
        return self.assess(backend, positive=positive)[0]

    def assess(self, backend, *, positive):
        """Return only fixed labels, never trace data or identities."""
        if self.tainted:
            return "source_unverified", "marker_invalid"
        if not positive:
            return (("channel_quiet", "verified") if not self.markers and self.started is None
                    else ("source_unverified", "unexpected_channel"))
        if self.started is None:
            return "source_unverified", "arm_unverified"
        if len(self.markers) != 2:
            return "source_unverified", "markers_absent" if not self.markers else "marker_partial"
        owner, boundary = self.started
        if stage4(backend,owner,positive=True) != EXECUTION:
            return "source_unverified", "worker_unjoined"
        final = [(i,event) for i,event in enumerate(backend) if i >= boundary and event.pid == owner]
        if [event.kind for _,event in final] != ["queue","copy","worker_return"]:
            return "source_unverified", "phase_unjoined"
        (copy_at,copy), (return_at,_) = final[1:]
        if not all(pid == owner and tid == copy.tid and copy_at < index <= return_at
                   for pid,tid,index,_ in self.markers):
            return "source_unverified", "marker_unjoined"
        source, valid, layout = self.markers[0][3]
        target, copied, birth, active = self.markers[1][3]
        layout = layout.decode("ascii")
        if birth is not None and ("layout_"+layout != CREATION_TAG_REFUSAL
                                  or not valid_lifetime((birth.decode(),active.decode()))):
            return "source_unverified", "marker_invalid"
        # Independently require one GDI copy on each of the three authenticated
        # queues. In this fixture those are phases 1, 2, and 4, never phase 3.
        if birth is not None and birth.decode() in DISCARD_ORDINAL_BIRTH:
            earlier = [event.kind for event in backend[:boundary] if event.pid == owner
                       and event.kind != "worker_return"]
            if earlier != ["queue","copy","queue","copy"]:
                return "source_unverified", "phase_unjoined"
        if ((layout == "verified") != (source != b"unverified")
                or (layout == "not_checked") != (target != b"owned" or valid != b"1")):
            return "source_unverified", "marker_invalid"
        if target != b"owned":
            return "source_unverified", "destination_unowned"
        if copied != b"true":
            return "source_unverified", "copy_failed"
        if valid != b"1":
            return "source_unverified", "sysmem_invalid"
        result = {b"color_next":"source_next_color",b"matches_prior_black":"source_prior_black",
                  b"other":"source_other"}.get(source)
        return (result, "verified") if result else ("source_unverified", "layout_" + layout)

    def qualified_lifetime(self, result):
        if result == ("source_unverified", CREATION_TAG_REFUSAL):
            _, _, birth, active = self.markers[1][3]
            if birth is not None:
                return birth.decode(),active.decode()
        return None
