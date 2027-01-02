"""Generated neutral scene/media/rhythm command fixtures; no media/notes/assets."""
from pathlib import Path
from struct import pack
import random
import sys

def op(n):return pack("<H",n)
def push(n):
    if -(1<<31)<=n<(1<<31):return op(1)+pack("<i",n)
    return push(n>>32)+push(65536)+op(0x13)+push(65536)+op(0x13)+push((n>>16)&65535)+push(65536)+op(0x13)+push(n&65535)+op(0x16)+op(0x16)
def cmd(opcode,*args):return b"".join(push(v) for v in args)+op(opcode)
def function(name,body):return pack("<IHHI",12+len(name)+len(body),len(name),0,len(body))+name+body
def image(functions,strings):
    code=b"".join(function(*r) for r in functions)
    data=b"".join(pack("<H",len(s)+2)+s for s in strings)
    h=bytearray(52);h[:4]=b"SR01";h[8:16]=pack("<II",1000,0xf51a3421)
    h[28:52]=pack("<IIIIII",52,len(code),len(functions),52+len(code),len(data),len(strings))
    return bytes(h)+code+data

r=random.Random(938)
cases=[]
strings=[b"neutral",b"scene-$s1",b"F",b"\x82\xa0"]
for i in range(96):
    def work(n):
        body=b""
        for _ in range(n):
            k=r.choice([0x79,0x7a,0x7c])
            if k==0x79:body+=op(k)
            elif k==0x7a:body+=cmd(k,r.randrange(4))
            else:body+=cmd(k,r.choice([-99,0,1,123456,(1<<32)+1,-(1<<63)]))+op(0x2a)
        return body
    terminal=[cmd(0x30,2),cmd(0x30,4),cmd(0x30,-1),op(0x7b),cmd(0x7a,-1),cmd(0x7a,4),op(0x0f)][i%7]
    main=cmd(0x28,1,1)+work(4)+push(3)+op(7)+work(4)+(terminal if i%2==0 else op(0x0f))
    f=work(4)+(terminal if i%2 else op(0x0e))
    cases.append(image([(b"Main",main),(b"F",f)],strings))
for terminal in [op(0x7a),op(0x30),op(0x7c)+op(0x0f),op(0x79)+op(0x7a)]:
    cases.append(image([(b"Main",terminal)],[]))
Path(sys.argv[1]).write_text("\n".join(raw.hex() for raw in cases)+"\n")
print("HY_FLOW_CASES=",len(cases))
