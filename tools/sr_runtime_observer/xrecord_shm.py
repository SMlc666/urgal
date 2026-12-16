"""Decode the fixed MIT-SHM PutImage request header, never the segment."""

import ctypes as c
from dataclasses import dataclass
import struct
import sys

from opening_escape_x11 import D, I, P


SHM_PUT_IMAGE = 3
WORDS = 10
HEADER = {False: struct.Struct("<BBHIIHHHHHHhhBBBBII"),
          True: struct.Struct(">BBHIIHHHHHHhhBBBBII")}
TYPES = frozenset({"owned_full_upload_request", "owned_partial_upload_request"})
MAX_IMAGE = 4096  # Ceiling on the header's declared image geometry, not an allocation.


@dataclass(frozen=True)
class Upload:
    dst: int
    x: int
    y: int
    width: int
    height: int
    completion_requested: bool = False


def extension_opcode(x11, display, name):
    query = x11.XQueryExtension
    query.argtypes, query.restype = [D, c.c_char_p, P(I), P(I), P(I)], I
    major, event, error = I(), I(), I()
    if not query(display, name, c.byref(major), c.byref(event), c.byref(error)):
        return None
    if not 128 <= major.value <= 255:
        raise ValueError("invalid_x11_extension")
    return major.value


def decode(header, *, words, opcode, swapped, client, clients, mask, depth):
    if (type(swapped) is not bool or type(opcode) is not int or not 128 <= opcode <= 255
            or words != WORDS or len(header) != WORDS * 4 or not client or client not in clients):
        raise ValueError("invalid_shm_packet")
    wire = HEADER[(sys.byteorder == "big") ^ swapped]
    (op, minor, length, dst, gc, image_w, image_h, sx, sy, w, h, dx, dy, bpp, fmt,
     event, _padding, segment, offset) = wire.unpack(header)
    if (op != opcode or minor != SHM_PUT_IMAGE or length != WORDS or not dst
            or not gc or not segment or gc & mask != client or segment & mask != client
            or event not in (0, 1)):
        raise ValueError("invalid_shm_packet")
    if (bpp != depth or fmt != 2 or not w or not h or not 0 < image_w <= MAX_IMAGE
            or not 0 < image_h <= MAX_IMAGE or sx + w > image_w or sy + h > image_h
            or offset & 3):
        return None
    return Upload(dst, dx, dy, w, h, bool(event))


def owned_extent(upload, dimensions):
    """Strict requested rectangle within the exact qualified destination XID."""
    if upload is None or upload.dst not in dimensions:
        return None
    w, h = dimensions[upload.dst]
    if not (0 <= upload.x < upload.x + upload.width <= w
            and 0 <= upload.y < upload.y + upload.height <= h):
        return None
    exact = (upload.x, upload.y, upload.width, upload.height) == (0, 0, w, h)
    return "owned_full_upload_request" if exact else "owned_partial_upload_request"
