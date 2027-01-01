"""Generated SR01 four-slot choice input fixtures."""
from pathlib import Path
from struct import pack
import random
import sys

def op(n): return pack("<H",n)
def push(n): return op(1)+pack("<i",n)
def function(name, body): return pack("<IHHI",12+len(name)+len(body),len(name),0,len(body))+name+body
def image(functions, strings):
    code=b"".join(function(*r) for r in functions)
    data=b"".join(pack("<H",len(s)+2)+s for s in strings)
    header=bytearray(52);header[:4]=b"SR01";header[8:16]=pack("<II",1000,0xf51a3421)
    header[28:52]=pack("<IIIIII",52,len(code),len(functions),52+len(code),len(data),len(strings))
    return bytes(header)+code+data

r=random.Random(932)
cases=[]
strings=[b"",b"A",b"\x82\xa0",b"$s1",b"F",b"\x81\x40",b"$s-1"]
for i in range(96):
    def choice():
        operands=[r.choice([-1,0,1,2,3,4,6,7,99]) for _ in range(r.randrange(5))]
        return b"".join(push(i) for i in operands)+op(0x78)
    main=push(1)+push(2)+op(0x28)+push(-1)+push(3)+op(0x28)+push(i)+op(0x2a)+choice()+op(0x2a)+push(5)+op(7)+choice()+op(0x0f)
    f=choice()+op(0x2a)+choice()+op(0x0e)
    cases.append(image([(b"Main",main),(b"F",f)],strings))
cases.append(image([(b"Main",op(0x78)+op(0x78)+op(0x0f))],[]))
cases.append(image([(b"Main",b"".join(push(i) for i in range(256))+op(0x78)+op(0x0f))],[]))
Path(sys.argv[1]).write_text("\n".join(raw.hex() for raw in cases)+"\n")
print("HY_CHOICE_CASES=",len(cases))
