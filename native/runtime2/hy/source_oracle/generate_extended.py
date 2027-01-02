"""Generated neutral numeric remaining source stage/audio/unlock commands."""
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

r=random.Random(939)
arity={0x84:0,0x85:0,0x86:1,0x87:1,0x88:1,0x89:1,0x8a:1,0x8b:0,0x8c:1,0x8d:0,0x8e:1,0x8f:0,0x90:1,
       0x5c:1,0x5f:2,0x60:1,0x5b:2,0x65:3,0x4e:2,0x4f:1,0x51:2,0x52:1,0x58:2,0x59:1}
values=[-99,-3,-1,0,1,2,3,4,19,20,21,1000,1<<32,-(1<<32)-1,(1<<63)-1,-(1<<63)]
def work(n):
    body=b""
    for _ in range(n):
        k=r.choice(list(arity))
        body+=cmd(k,*(r.choice(values) for _ in range(r.randrange(arity[k]+1))))
    return body
cases=[]
for i in range(96):
    main=cmd(0x5c,1000+i)+cmd(0x5f,10,1)+cmd(0x5f,20,i%2*2)+work(18)+push(1)+op(7)+work(10)+op(0x0f)
    f=work(12)+op(0x0e)
    cases.append(image([(b"Main",main),(b"F",f)],[b"F"]))
b=cmd(0x5c,777)+cmd(0x5f,10,1)+cmd(0x5f,20,0)+op(0x84)+op(0x85)
for k in [0x86,0x87,0x87,0x88,0x89,0x89,0x86,0x88]:b+=cmd(k,k%2)
b+=cmd(0x8a,8)+op(0x8b)+cmd(0x8c,9)+op(0x8d)+cmd(0x5b,-2,4)+cmd(0x8e,10)+op(0x8f)
b+=b"".join(cmd(0x90,i) for i in [-1,0,1,20,20,21])+op(0x0f)
cases.append(image([(b"Main",b)],[]))
cases.append(image([(b"Main",push(1)*256+op(0x8b)+op(0x84)+op(0x90)+op(0x0f))],[]))
Path(sys.argv[1]).write_text("\n".join(raw.hex() for raw in cases)+"\n")
print("HY_EXTENDED_CASES=",len(cases))
