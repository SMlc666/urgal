"""Generated neutral numeric audio commands only; no PCM, music or assets."""
from pathlib import Path
from struct import pack
import random
import sys

def op(n):return pack("<H",n)
def push(n):
    if -(1<<31)<=n<(1<<31):return op(1)+pack("<i",n)
    return push(n>>32)+push(65536)+op(0x13)+push(65536)+op(0x13)+push((n>>16)&65535)+push(65536)+op(0x13)+push(n&65535)+op(0x16)+op(0x16)
def function(name,body):return pack("<IHHI",12+len(name)+len(body),len(name),0,len(body))+name+body
def image(functions,strings):
    code=b"".join(function(*r) for r in functions)
    data=b"".join(pack("<H",len(s)+2)+s for s in strings)
    h=bytearray(52);h[:4]=b"SR01";h[8:16]=pack("<II",1000,0xf51a3421)
    h[28:52]=pack("<IIIIII",52,len(code),len(functions),52+len(code),len(data),len(strings))
    return bytes(h)+code+data

r=random.Random(935)
arity={0x4b:1,0x4c:1,0x4d:2,0x4e:2,0x4f:1,0x50:1,0x51:2,0x52:1,0x53:1,0x54:1,0x55:0,0x56:1,0x57:2,0x58:2,0x59:1,0x5a:1,0x5b:2}
values=[-2147483648,-101,-1,0,1,17,100,101,2147483647,1<<32,-(1<<32)-8,(1<<63)-1,-(1<<63)]
def work(n):
    body=b""
    for _ in range(n):
        opcode=r.choice(list(arity))
        count=r.randrange(arity[opcode]+1)
        body+=b"".join(push(r.choice(values)) for _ in range(count))+op(opcode)
    return body
cases=[]
for i in range(96):
    main=work(20)+push(1)+op(7)+work(12)+op(0x0f)
    f=work(12)+op(0x0e)
    cases.append(image([(b"Main",main),(b"F",f)],[b"F"]))
# Every selector with full operands and no operands; alias volume boundaries.
body=b"".join(b"".join(push(i+1) for i in range(count))+op(opcode) for opcode,count in arity.items())
body+=b"".join(op(opcode) for opcode in arity)+op(0x0f)
cases.append(image([(b"Main",body)],[]))
cases.append(image([(b"Main",b"".join(push(i) for i in range(256))+op(0x4b)+op(0x4d)+op(0x4b)+op(0x0f))],[]))
Path(sys.argv[1]).write_text("\n".join(raw.hex() for raw in cases)+"\n")
print("HY_AUDIO_CASES=",len(cases))
