"""Generated ordinary signed millisecond and hosted 30-Hz wait fixtures."""
from pathlib import Path
from struct import pack
import random
import sys

def op(n):return pack("<H",n)
def push(n):return op(1)+pack("<i",n)
def wait(n):
    if -(1<<31)<=n<(1<<31):
        body=push(n)
    else:
        body=push(n>>32)+push(65536)+op(0x13)+push(65536)+op(0x13)+push((n>>16)&65535)+push(65536)+op(0x13)+push(n&65535)+op(0x16)+op(0x16)
    return body+op(0x48)
def image(body):
    code=pack("<IHHI",12+len(body),0,0,len(body))+body
    header=bytearray(52);header[:4]=b"SR01";header[8:16]=pack("<II",1000,0xf51a3421)
    header[28:52]=pack("<IIIIII",52,len(code),1,52+len(code),0,0)
    return bytes(header)+code

r=random.Random(933)
cases=[]
small=[-1000,-33,-1,0,1,32,33,34,66,67,321,999,1000,1001,17500]
wide=[-(1<<63),-(1<<32)-1,-(1<<31)-1,(1<<31)-1,1<<32,(1<<63)-1]
for hosted in (0,1):
    for skip in (0,1):
        for cap in (0,1):
            for _ in range(12):
                choices=small+wide if skip or not hosted else small
                body=b"".join(wait(r.choice(choices)) for _ in range(3))+op(0x48)+op(0x0f)
                cases.append((image(body),hosted,skip,cap))
Path(sys.argv[1]).write_text("\n".join(f"{raw.hex()}\t{hosted}\t{skip}\t{cap}" for raw,hosted,skip,cap in cases)+"\n")
print("HY_TIMER_CASES=",len(cases))
