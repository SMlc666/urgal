"""Wire route receipts for the generated Win32 GDI fixture only.

Native/original workers never import this module or subscribe to uploads.
"""
from collections import Counter
import ctypes as c
from dataclasses import dataclass
import struct
import sys

from xrecord_copyarea import COPY_AREA, CopyRecorder, NativeRequests
import xrecord_shm as shmmod


COPY_PLANE = 63
PUT_IMAGE = 72
SHM_PUT_IMAGE = shmmod.SHM_PUT_IMAGE
MAX_GENERATED_WORDS = 9_606  # 160 * 120 * 2 bytes of RGB565 + header
WIRE = {
    COPY_PLANE: "BBHIIIhhhhHHI",
    PUT_IMAGE: "BBHIIHHhhBBH",
    "SHM": "BBHIIHHHHHHhhBBBBII",
}
EXPECTED_WIDTH, EXPECTED_HEIGHT, EXPECTED_DEPTH = 160, 120, 16


@dataclass(frozen=True)
class Route:
    kind: str
    completion_requested: bool | None = None


def route(*, header, words, swapped, client, owners, mask, shm, exact):
    if not client or client not in owners or type(swapped) is not bool or not 1 <= words <= MAX_GENERATED_WORDS:
        raise ValueError("invalid_transport")
    order = ">" if (sys.byteorder == "big") ^ swapped else "<"
    opcode, minor, length = struct.unpack_from(order + "BBH", header)
    if length != words:
        raise ValueError("invalid_transport")
    a, b, ex_sx, ex_sy, ex_dx, ex_dy, ex_w, ex_h = exact
    completion_requested = None
    if opcode == COPY_PLANE:
        if words != 8 or len(header) != 32:
            raise ValueError("invalid_copyplane")
        _, _, _, src, dst, gc, sx, sy, dx, dy, w, h, plane = struct.unpack(order + WIRE[opcode], header)
        if (gc & mask != client or not src or not dst or plane == 0 or plane & (plane - 1)):
            raise ValueError("invalid_copyplane")
        if (src, dst, sx, sy, dx, dy, w, h) == exact:
            return Route("copyplane_exact_direction")
        return None
    if opcode == PUT_IMAGE:
        if words < 7 or len(header) != 24:
            raise ValueError("invalid_core_upload")
        _, fmt, _, dst, gc, w, h, dx, dy, left_pad, depth, _pad = struct.unpack(order + WIRE[opcode], header)
        if gc & mask != client or not dst:
            raise ValueError("invalid_core_upload")
        if (fmt != 2 or depth != EXPECTED_DEPTH or left_pad or not w or not h
                or words * 4 != 24 + ((2 * w + 3) & ~3) * h):
            return None
        kind = "core_upload"
    elif opcode == shm and minor == SHM_PUT_IMAGE:
        upload = shmmod.decode(header, words=words, opcode=shm, swapped=swapped,
                               client=client, clients=owners, mask=mask, depth=EXPECTED_DEPTH)
        if upload is None:
            return None
        dst, dx, dy, w, h = upload.dst, upload.x, upload.y, upload.width, upload.height
        kind = "shm_upload"
        completion_requested = upload.completion_requested
    else:
        raise ValueError("wrong_transport_request")
    if dst != b or not (0 <= dx <= ex_dx and 0 <= dy <= ex_dy
                        and ex_dx + ex_w <= dx + w <= EXPECTED_WIDTH
                        and ex_dy + ex_h <= dy + h <= EXPECTED_HEIGHT):
        return None
    extent = "exact_roi" if (dx, dy, w, h) == (ex_dx, ex_dy, ex_w, ex_h) else "covers_roi"
    # This is destination-bearing only. The source is memory, not XID A.
    return Route(f"{kind}_{extent}", completion_requested)


class FixtureTransport(NativeRequests):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.routes = Counter()
        self.shm = None
        self.roi_shm_flags = Counter()

    def _request_ranges(self):
        self.shm = shmmod.extension_opcode(self.x11, self.ctrl, b"MIT-SHM")
        fixed = (*CopyRecorder._request_ranges(self), (COPY_PLANE, None), (PUT_IMAGE, None))
        return fixed if self.shm is None else (*fixed, (self.shm, SHM_PUT_IMAGE))

    def _request(self, item):
        if not 1 <= item.data_len <= MAX_GENERATED_WORDS:
            raise ValueError("fixture_transport_budget")
        op = c.string_at(item.data, 1)[0]
        if op == COPY_AREA:
            before = self.counts[self.exact[1], "owned_partial_copy_request"]
            super()._request(item)
            after = self.counts[self.exact[1], "owned_partial_copy_request"]
            if after == before + 1:
                self.routes["copyarea_exact_direction"] += 1
            return
        headers = {COPY_PLANE: 32, PUT_IMAGE: 24, self.shm: 40}
        size = headers.get(op)
        if size is None or item.data_len * 4 < size:
            raise ValueError("invalid_transport_size")
        found = route(header=c.string_at(item.data, size), words=item.data_len, swapped=bool(item.client_swapped),
                      client=item.id_base, owners=self.owners, mask=self.mask, shm=self.shm, exact=self.exact)
        if found:
            self.routes[found.kind] += 1
            if found.completion_requested is not None:
                self.roi_shm_flags[found.completion_requested] += 1
            # The generated receipt's positively controlled extent is its
            # known red ROI, not the native game's full-window criterion.
            self._stamp(item, found.kind.startswith("shm_upload_"))
