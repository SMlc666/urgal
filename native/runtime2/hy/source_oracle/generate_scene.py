"""Generated neutral scene index/script records only."""
from pathlib import Path
from struct import pack
import random
import sys

def op(n): return pack("<H", n)
def push(n): return op(1)+pack("<i", n)
def image(sid, body, strings):
    name=b"Main"
    code=pack("<IHHI",12+len(name)+len(body),len(name),0,len(body))+name+body
    data=b"".join(pack("<H",2+len(s))+s for s in strings)
    h=bytearray(52);h[:4]=b"SR01";h[8:16]=pack("<II",sid,0xf51a3421)
    h[28:52]=pack("<IIIIII",52,len(code),1,52+len(code),len(data),len(strings))
    return bytes(h)+code+data
def row(name,sid,pc,md,hm,lmd,lhm):
    return pack("<HHIIHHHH",32,len(name),sid,pc,md,hm,lmd,lhm)+name.ljust(12,b"\0")
r=random.Random(927)
out=[]
for i in range(96):
    request=[b" next ",b"nExT",b"Direct",b"missing"][i%4]
    value=r.randrange(-2**31,2**31)
    body=push(3)+push(value)+op(0x24)+push(122)+op(0x2a)+push(1)+op(0x30)+op(0x0f)
    target=push(999)+push(3)+op(0x27)+op(0x0f)
    pc=[0,22,999][i%3]
    md=[0,1128,1129,229][i%4]
    hm=[0,900,2499,1259,1790][i%5]
    lim=[(0,0),(1201,1100),(230,1200),(1101,0)][i%4]
    rec=row(b"Next",1001,0,1128,900,0,0)+row(b"NEXT",1002,pc,md,hm,*lim)+row(b"Other",1003,0,0,0,0,0)
    table=pack("<II",len(rec),3 if i%2 else 999)+rec
    out.append("\t".join(x.hex() for x in [image(1000,body,[request]),image(1002,target,[]),table]))
Path(sys.argv[1]).write_text("\n".join(out)+"\n")
print("HY_SCENE_CASES=",len(out))
