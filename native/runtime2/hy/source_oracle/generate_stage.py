"""Generated neutral numeric stage/actor commands, no game resources."""
from pathlib import Path
from struct import pack
import random
import sys

def op(n):return pack("<H",n)
def push(n):
    if -(1<<31)<=n<(1<<31):return op(1)+pack("<i",n)
    return push(n>>32)+push(65536)+op(0x13)+push(65536)+op(0x13)+push((n>>16)&65535)+push(65536)+op(0x13)+push(n&65535)+op(0x16)+op(0x16)
def cmd(n,*args):return b"".join(push(v) for v in args)+op(n)
def function(name,body):return pack("<IHHI",12+len(name)+len(body),len(name),0,len(body))+name+body
def image(functions,strings):
    code=b"".join(function(*r) for r in functions)
    data=b"".join(pack("<H",len(s)+2)+s for s in strings)
    h=bytearray(52);h[:4]=b"SR01";h[8:16]=pack("<II",1000,0xf51a3421)
    h[28:52]=pack("<IIIIII",52,len(code),len(functions),52+len(code),len(data),len(strings))
    return bytes(h)+code+data

r=random.Random(936)
arity={0x5c:1,0x5d:0,0x5e:0,0x5f:2,0x60:1,0x61:1,0x62:2,0x63:1,0x64:1,0x65:3,0x66:2,0x67:0,0x68:0}
values=[-3,-2,-1,0,1,2,3,4,5,18,100,1<<32,-(1<<32)-1]
def work(n):
    body=b""
    for _ in range(n):
        opcode=r.choice(list(arity))
        count=r.randrange(arity[opcode]+1)
        body+=cmd(opcode,*(r.choice(values) for _ in range(count)))
    return body
cases=[]
for i in range(96):
    main=work(24)+push(1)+op(7)+work(12)+op(0x0f)
    f=work(16)+op(0x0e)
    cases.append(image([(b"Main",main),(b"F",f)],[b"F"]))
# Deterministic actor shift/cancel geometry in both directions plus all selectors.
for side in (0,2):
    other=2-side
    body=cmd(0x5c,123)+cmd(0x5f,10,1)+cmd(0x5f,20,side)+cmd(0x60,side)
    body+=cmd(0x5f,30,other)+cmd(0x5f,40,side)+cmd(0x60,other)
    for trans in [-1,0,1,2,3,99]:
        body+=cmd(0x5f,50,1)+cmd(0x65,60,side,trans)+cmd(0x66,side,trans)
    body+=cmd(0x5d)+cmd(0x5e)+cmd(0x61,2)+cmd(0x62,321,1)+cmd(0x63,2)+cmd(0x64,3)+op(0x67)+op(0x68)+op(0x0f)
    cases.append(image([(b"Main",body)],[]))
cases.append(image([(b"Main",b"".join(push(i) for i in range(256))+op(0x65)+op(0x0f))],[]))
Path(sys.argv[1]).write_text("\n".join(raw.hex() for raw in cases)+"\n")
print("HY_STAGE_CASES=",len(cases))
