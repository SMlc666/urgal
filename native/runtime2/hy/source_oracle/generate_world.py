"""Generated weather, place and map state/command fixtures only."""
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
r=random.Random(937)
arity={0x69:1,0x6a:0,0x6b:0,0x6c:1,0x76:1,0x77:0,0x7d:0,0x7e:0,0x7f:2,0x80:0,0x83:1,0x91:1,0x92:0,0x93:1,0x94:0,0x95:1,0x96:1,0x97:1,0x98:1,0x62:2,0x63:1,0x64:1,0x65:3}
values=[-1,0,1,2,3,4,5,6,9,10,15,16,49,50,99,100,101,149,150,199,200,255,256,998,999,1000,1998,2000,1<<32,-(1<<32)-1,(1<<63)-1,-(1<<63)]
def work(n):
    body=b""
    for _ in range(n):
        opcode=r.choice(list(arity))
        body+=cmd(opcode,*(r.choice(values) for _ in range(r.randrange(arity[opcode]+1))))
    return body
cases=[]
for i in range(96):
    main=cmd(0x76,2)+cmd(0x62,1000+i,0)+work(18)+push(1)+op(7)+work(10)+op(0x0f)
    f=work(12)+op(0x0e)
    cases.append(image([(b"Main",main),(b"F",f)],[b"F"]))
# Exact deterministic rain bank and special background cases.
b=cmd(0x76,2)+cmd(0x62,1001,0)
for value in [-1,0,49,50,99,100,149,150,199,200,255,256]:
    b+=cmd(0x91,value)
for bg in [998,999,1998,1999,-2,-3,1000,2000,0]:
    b+=cmd(0x62,bg,0)+cmd(0x97,1)+cmd(0x98,1)
b+=cmd(0x76,3)+cmd(0x91,100)+cmd(0x83,50)+cmd(0x83,101)+op(0x0f)
cases.append(image([(b"Main",b)],[]))
# Full map projection including invisible raw slots; nested named full-stack receipt.
b=op(0x7d)+cmd(0x7f,15,1)+op(0x80)+op(0x7e)+op(0x80)+op(0x0f)
cases.append(image([(b"Main",b)],[]))
main=push(1)*255+op(7)+op(0x0f)
f=push(7)+push(8)+op(0x80)+op(0x02)+op(0x0e)
cases.append(image([(b"Main",main),(b"F",f)],[b"F"]))
Path(sys.argv[1]).write_text("\n".join(raw.hex() for raw in cases)+"\n")
print("HY_WORLD_CASES=",len(cases))
