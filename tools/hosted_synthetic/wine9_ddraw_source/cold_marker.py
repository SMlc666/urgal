"""Find the exact cooperative probe's read-only data RVA in a private i386 PE."""
import struct
import sys
from pathlib import Path

MARKER = b"generation 4 source %s sysmem_valid %u layout %s.\n\0"
CAP = 64 * 1024 * 1024


def marker_rva(data):
    def unpack(fmt, offset):
        try:
            return struct.unpack_from("<" + fmt, data, offset)
        except struct.error as exc:
            raise ValueError("truncated_pe") from exc

    if type(data) is not bytes or not 128 <= len(data) <= CAP or data[:2] != b"MZ":
        raise ValueError("pe_bounds")
    pe, = unpack("I", 60)
    if not 64 <= pe <= len(data) - 24 or data[pe:pe+4] != b"PE\0\0":
        raise ValueError("pe_header")
    machine, count, _, _, _, opt_len, attrs = unpack("HHIIIHH", pe+4)
    opt = pe+24
    table = opt+opt_len
    if (machine != 0x14c or not attrs & 0x2000 or not 1 <= count <= 96
            or opt_len < 96 or table+40*count > len(data) or unpack("H",opt) != (0x10b,)):
        raise ValueError("not_i386_pe_dll")
    image_size, = unpack("I",opt+56)
    if not 0 < image_size <= CAP or data.count(MARKER) != 1:
        raise ValueError("marker_not_unique")
    hit = data.index(MARKER)
    matched = []
    for i in range(count):
        s = table+40*i
        virt, va, raw_size, raw = unpack("IIII",s+8)
        flags, = unpack("I",s+36)
        if raw <= hit and hit+len(MARKER) <= raw+raw_size <= len(data):
            shift = hit-raw
            if (data[s:s+8] != b".rdata\0\0" or flags & 0xe0000000 != 0x40000000
                    or shift+len(MARKER) > virt or not 0 < va+virt <= image_size):
                raise ValueError("marker_not_readonly")
            matched.append(va+shift)
    if len(matched) != 1:
        raise ValueError("marker_not_bound")
    return matched[0]


if __name__ == "__main__":
    try:
        if len(sys.argv) != 2:
            raise ValueError("arguments")
        with Path(sys.argv[1]).open("rb") as f:
            print(marker_rva(f.read(CAP+1)))
    except (OSError, ValueError) as exc:
        print(f"marker_refused:{exc if type(exc) is ValueError else 'file'}",file=sys.stderr)
        sys.exit(1)
