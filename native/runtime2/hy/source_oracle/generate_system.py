"""Generated explicit system boolean bank fixtures; no game assets."""
from pathlib import Path
from struct import pack
import random
import sys


def op(n): return pack("<H", n)
def push(n): return op(1)+pack("<i",n)
def function(name, body): return pack("<IHHI",12+len(name)+len(body),len(name),0,len(body))+name+body


def image(functions, strings):
    code=b"".join(function(*record) for record in functions)
    data=b"".join(pack("<H",len(s)+2)+s for s in strings)
    header=bytearray(52)
    header[:4]=b"SR01"
    header[8:16]=pack("<II",1000,0xf51a3421)
    header[28:52]=pack("<IIIIII",52,len(code),len(functions),52+len(code),len(data),len(strings))
    return bytes(header)+code+data


def wide(low):
    return push(65536)+push(65536)+op(0x13)+push(low)+op(0x16)


def operations(r,count):
    body=b""
    for _ in range(count):
        selector=r.choice([0x20,0x21,0x22,0x23,0x24,0x25,0x26,0x27])
        index=r.choice([-2147483648,-1,0,1,2,62,63,64,510,511,512,2147483647])
        body+=(wide(index) if r.randrange(5)==0 else push(index))
        if selector in (0x20,0x22,0x24):
            value=r.choice([-2147483648,2147483647,-1,0,1,r.randrange(-500,501)])
            body+=(wide(value) if r.randrange(4)==0 else push(value))
        body+=op(selector)
    return body


r=random.Random(929)
cases=[]
for i in range(96):
    main=operations(r,16)+push(1)+op(7)+operations(r,12)+op(0x0f)
    callee=operations(r,16)+op(0x0e)
    cases.append(image([(b"Main",main),(b"F",callee)],[b"F"]))
# Exact signed packed boundary, full stack pop-before-push and underflow.
cases.append(image([(b"Main",push(0)+push(2147483647)+op(0x24)+push(0)+op(0x25)+push(511)+push(-2147483648)+op(0x24)+push(511)+op(0x26)+op(0x22)+op(0x23)+op(0x25)+op(0x27)+op(0x0f))],[]))
cases.append(image([(b"Main",push(0)*256+op(0x21)+op(0x23)+op(0x27)+op(0x0f))],[]))
Path(sys.argv[1]).write_text("\n".join(case.hex() for case in cases)+"\n")
print("HY_SYSTEM_CASES=",len(cases))
