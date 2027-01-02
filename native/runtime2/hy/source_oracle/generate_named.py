"""Generated same-image named and relative SR01 control-flow fixtures."""
from pathlib import Path
from struct import pack
import random
import sys


def op(n): return pack("<H", n)
def push(n): return op(1)+pack("<i",n)
def rel(n): return op(6)+pack("<i",n)
def function(name, body, padding=b""): return pack("<IHHI",12+len(name)+len(body)+len(padding),len(name),0,len(body))+name+body+padding


def image(functions, strings):
    code=b"".join(function(*record) for record in functions)
    data=b"".join(pack("<H",len(s)+2)+s for s in strings)
    header=bytearray(52)
    header[:4]=b"SR01"
    header[8:16]=pack("<II",1000,0xf51a3421)
    header[28:52]=pack("<IIIIII",52,len(code),len(functions),52+len(code),len(data),len(strings))
    return bytes(header)+code+data


cases=[]
r=random.Random(927)
for i in range(128):
    def body(count):
        out=b""
        for _ in range(count):
            n=r.choice([1,1,1,2,8,9,10,11,0x13,0x16,0x17,0x29,0x2a,0x2b])
            out+=push(r.randrange(-200,201)) if n==1 else op(n)
        return out
    main=push(65536)+push(65536)+op(0x13)+push(i)+op(0x16)+op(0x2a)+body(12)+push(1)+op(7)+op(0x2b)+op(0x0f)
    lead=body(16)+push(2)+op(7)
    tail=body(12)+op(0x0e)
    f=lead+rel(6+len(tail))+tail+body(12)+op(0x0e)
    g=body(18)+op(0x0e)
    target=[b"F",b"::F",b"SCR1000::F",b"scr1000::F"][i%4]
    cases.append(image([(b"Main",main),(b"F\0ignored",f),(b"G",g),(b"F",op(0x0f))],[target,b"G"]))
# Exact source unresolved terminal controls (rather than port refusal).
for n in [0,1,99]:
    for target in [b"missing",b"bad::F",b"f"]:
        cases.append(image([(b"Main",push(n)+op(7)+op(0x0f)),(b"F",op(0x0e))],[target]))
cases.append(image([(b"Main",op(7)+op(0x0f))],[]))
cases.append(image([(b"F",push(1)*256+op(7))],[b"F"]))
cases.append(image([(b"F",push(1)+op(7))],[b"F"]))
# First name match uses the declared record end, not executable code_len.
main=push(1)+op(7)+op(0x0f)
for short in [b"",b"x"]:
    cases.append(image([(b"Main",main),(b"F",short),(b"F",push(42)+op(0x0e))],[b"F"]))
    cases.append(image([(b"Main",main),(b"F",short)],[b"F"]))
    cases.append(image([(b"Main",main),(b"F",short,b"xx"),(b"F",push(42)+op(0x0e))],[b"F"]))
Path(sys.argv[1]).write_text("\n".join(case.hex() for case in cases)+"\n")
print("HY_NAMED_CASES=",len(cases))
