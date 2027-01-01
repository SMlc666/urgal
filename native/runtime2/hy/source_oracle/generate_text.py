"""Generated full SR01 image, host modes and read seeds; no game material."""
import hashlib
from pathlib import Path
from struct import pack
import sys


def op(n): return pack("<H", n)
def push(n): return op(1) + pack("<i", n)


def image(body):
    strings = b"".join(pack("<H", len(v) + 2) + v for v in (b"AB\0discard", b"CDEF"))
    code = pack("<IHHI", len(body) + 12, 0, 0, len(body)) + body
    h = bytearray(52)
    h[:4] = b"SR01"
    h[8:16] = pack("<II", 1000, 0xf51a3421)
    h[28:52] = pack("<IIIIII", 52, len(code), 1, 52 + len(code), len(strings), 2)
    return bytes(h) + code + strings


lines = []
for hosted in [0, 1]:
    for novel in [0, 1]:
        for visible in [0, 1]:
            for seed in [0, 1]:
                for speed in [0, 100, 3000, 3001, -1]:
                    body = push(speed) + op(0x45) + push(1) + op(0x40) + op(0x41)
                    body += push(1) + op(0x4a) + op(0x49) + push(2) + op(0x40)
                    body += op(0x42) + push(-1) + op(0x40) + op(0x40) + op(0x0f)
                    raw = image(body)
                    lines.append("\t".join(map(str,[raw.hex(),hashlib.sha256(raw).hexdigest(),hosted,novel,visible,seed])))
Path(sys.argv[1]).write_text("\n".join(lines)+"\n")
print("HY_TEXT_CASES=",len(lines))
