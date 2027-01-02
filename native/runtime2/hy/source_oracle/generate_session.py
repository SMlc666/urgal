"""Neutral authored text and timing batches; no game/media data."""
from pathlib import Path
from struct import pack
from hashlib import sha256
import random
import sys
def op(n):return pack("<H",n)
def push(n):return op(1)+pack("<i",n)
def image(body):
    name=b"Main"
    code=pack("<IHHI",12+len(name)+len(body),len(name),0,len(body))+name+body
    text=pack("<H",4)+b"AB"
    h=bytearray(52);h[:4]=b"SR01";h[8:16]=pack("<II",1000,0x12345678)
    h[28:52]=pack("<IIIIII",52,len(code),1,52+len(code),len(text),1)
    return bytes(h)+code+text
r=random.Random(927)
cases=[]
for i in range(96):
    b=op(0x43)
    for j in range(3):
        b+=push(1)+op(0x40)+op(0x49)
        b+=push(r.choice([0,1,33,66,100,333,1000,-100]))+op(0x48)
        b+=op(0x44)+op(0x43)
        b+=op(0x42)+push(i+j)+op(0x2a)
    b+=op(0x0f)
    raw=image(b)
    cases.append("\t".join(map(str,[raw.hex(),sha256(raw).hexdigest(),[1,2,3,4,64][i%5],i%2])))
Path(sys.argv[1]).write_text("\n".join(cases)+"\n")
print("HY_SESSION_CASES=",len(cases))
