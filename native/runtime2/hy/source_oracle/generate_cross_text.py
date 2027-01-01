"""Generated multi-image hosted TEXT/ledger identity fixtures."""
from pathlib import Path
from struct import pack
import hashlib
import sys

def op(n): return pack("<H",n)
def push(n): return op(1)+pack("<i",n)
def text(n): return push(n)+op(0x40)
def call(n): return push(n)+op(7)
def function(name, body): return pack("<IHHI",12+len(name)+len(body),len(name),0,len(body))+name+body
def image(id, checksum, name, body, strings):
    code=function(name,body)
    data=b"".join(pack("<H",len(s)+2)+s for s in strings)
    header=bytearray(52)
    header[:4]=b"SR01"
    header[8:16]=pack("<II",id,checksum)
    header[28:52]=pack("<IIIIII",52,len(code),1,52+len(code),len(data),len(strings))
    return bytes(header)+code+data

def digest(raw): return hashlib.sha256(raw).hexdigest()
lines=[]
for hosted in (0,1):
    for novel in (0,1):
        for visible in (0,1):
            for seed in (0,1,4,16,21):
                for terminal in (0,1):
                    root=image(1000,0xf51a3421,b"Main",text(1)+call(3)+text(2)+text(1)+op(0x49)+op(0x0f),[b"ROOT",b"root-two",b"scr1001::F"])
                    a=image(1001,0xa0010031,b"F",text(1)+call(3)+text(2)+op(0x0e),[b"FOREIGN",b"foreign-two",b"scr1000::H"])
                    b=image(1000,0xb0040032,b"H",text(1)+op(0x49)+text(2)+op(0x0f if terminal else 0x0e),[b"SAMEID-NEW-BYTES",b"alt-two"])
                    v=[root.hex(),digest(root),hosted,novel,visible,seed,f"1001:{digest(a)}:{a.hex()}",f"1000:{digest(b)}:{b.hex()}"]
                    lines.append("\t".join(map(str,v)))
Path(sys.argv[1]).write_text("\n".join(lines)+"\n")
print("HY_CROSS_TEXT_CASES=",len(lines))
