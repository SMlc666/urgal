"""Generated native text visibility, novel switch and positioned-row fixtures."""
from pathlib import Path
from struct import pack
import hashlib
import random
import sys

def op(n):return pack("<H",n)
def push(n):return op(1)+pack("<i",n)
def position(x,y):return push(x)+push(y)+op(0x47)
def mode(n):return push(n)+op(0x46)
def text(n):return push(n)+op(0x40)
def image(body,strings):
    code=pack("<IHHI",12+len(body),0,0,len(body))+body
    data=b"".join(pack("<H",len(s)+2)+s for s in strings)
    h=bytearray(52);h[:4]=b"SR01";h[8:16]=pack("<II",1000,0xf51a3421)
    h[28:52]=pack("<IIIIII",52,len(code),1,52+len(code),len(data),len(strings))
    return bytes(h)+code+data

r=random.Random(934)
cases=[]
for hosted in (0,1):
    for novel in (0,1):
        for visible in (0,1):
            for skip in (0,1):
                for confirm in (0,1):
                    for override in (0,1):
                        for _ in range(2):
                            b=op(0x43)+op(0x43)+text(1)+position(2,0)+position(3,2)+position(26,1)+position(1,1)
                            b+=push(override)+op(0x4a)+mode(1-novel)+mode(1-novel)+op(0x44)+op(0x44)+mode(novel)+op(0x43)
                            b+=text(2)+op(0x41)+position(r.randrange(-1,27),r.randrange(-1,17))+mode(1-novel)+op(0x44)+op(0x43)+text(1)+op(0x0f)
                            raw=image(b,[b"A\xa1\x81\x40B",b"\x82\xa0\nZ"])
                            cases.append((raw,hosted,novel,visible,skip,confirm))
Path(sys.argv[1]).write_text("\n".join("\t".join(map(str,[raw.hex(),hashlib.sha256(raw).hexdigest(),hosted,novel,visible,skip,confirm])) for raw,hosted,novel,visible,skip,confirm in cases)+"\n")
print("HY_PRESENT_CASES=",len(cases))
