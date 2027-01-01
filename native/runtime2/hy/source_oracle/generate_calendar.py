"""Generated valid-date SR01 programs for the direct legacy/native oracle."""
from pathlib import Path
from struct import pack
import random
import sys


def fixture(body):
    header = bytearray(52)
    header[:4] = b"SR01"
    header[8:16] = pack("<II", 1000, 0xf51a3421)
    header[28:52] = pack("<IIIIII", 52, 12 + len(body), 1, 64 + len(body), 0, 0)
    return bytes(header) + pack("<IHHI", 12 + len(body), 0, 0, len(body)) + body


r = random.Random(927)
days = [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]


def date():
    month = r.randrange(1, 13)
    return [month, r.randrange(1, days[month - 1] + 1), r.randrange(24), r.randrange(60)]


lines = []
for i in range(128):
    start = date()
    cap = [0] * 4 if i % 3 == 0 else date()
    remainder = r.randrange(60000)
    body = bytearray()
    for n in range(32):
        selector = [0x6d, 0x72, 0x81, 0x82][n % 4]
        if selector == 0x6d:
            m, d, _, _ = date()
            value = m * 100 + d
        elif selector == 0x72:
            value = r.choice([-100, -1, 0, 59, 9030, 1790, 2359, 2400, r.randrange(-10000, 10000)])
        else:
            value = r.choice([0, 1, -1, 366, -366, 1440, -1440, -2147483648, 2147483647, r.randrange(-10000000, 10000000)])
        body += pack("<HiH", 1, value, selector)
        # All getters, including weekday, are observed in exact stack order.
        for op in [0x6e, 0x6f, 0x70, 0x71, 0x73, 0x74, 0x75]:
            body += pack("<H", op)
            body += pack("<H", 0x02)  # keep intermediate stack small
    body += pack("<H", 0x0f)
    lines.append("\t".join(map(str, [fixture(body).hex(), *start, remainder, *cap])))
Path(sys.argv[1]).write_text("\n".join(lines) + "\n")
print("HY_CALENDAR_CASES=", len(lines))
