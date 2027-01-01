"""Generated independent SR01 image resolver fixtures; no game assets."""
from pathlib import Path
from struct import pack
import random
import sys

def op(n): return pack("<H", n)
def push(n): return op(1)+pack("<i",n)
def call(i): return push(i)+op(7)
def store(i,s): return push(i)+push(s)+op(0x28)
def function(name, body, padding=b""): return pack("<IHHI",12+len(name)+len(body)+len(padding),len(name),0,len(body))+name+body+padding

def image(id,checksum,functions, strings):
    code=b"".join(function(*record) for record in functions)
    data=b"".join(pack("<H",len(s)+2)+s for s in strings)
    header=bytearray(52)
    header[:4]=b"SR01"
    header[8:16]=pack("<II",id,checksum)
    header[28:52]=pack("<IIIIII",52,len(code),len(functions),52+len(code),len(data),len(strings))
    return bytes(header)+code+data

r=random.Random(931)
cases=[]
for i in range(96):
    def work(count):
        out=b""
        for _ in range(count):
            n=r.choice([1,1,1,2,8,9,10,11,0x13,0x16,0x17,0x29,0x2a,0x2b])
            out+=push(r.randrange(-120,121)) if n==1 else op(n)
        return out
    main=work(8)+store(1,1)+call(-2147483647 if i%2 else 1)+work(8)+op(0x0f)
    f=work(10)+call(1)+work(8)+op(0x0e)
    g=store(2,3)+call(2)+work(8)+op(0x0e)
    h=work(10)+call(1)+work(10)+op(0x0e)
    k=work(8)+op(0x0e)
    root=image(1000,0xf51a3421,[(b"Main",main)], [b"SCR1001::F"])
    # Resolver's image 1000 is a distinct authored image from the retained
    # original caller. Final return must restore the actual caller, not lookup.
    a=image(1001,0xa0010031,[(b"F",f),(b"G",g)], [b"::G",b"scr1000::H",b"next"])
    b=image(1000,0xb0040032,[(b"H",h)], [b"scr1002::K"])
    c=image(1002,0xc0030033,[(b"K",k)], [b"leaf"])
    cases.append((root,{1000:b,1001:a,1002:c}))
root=image(1000,0x12345,[(b"Main",call(1)+op(0x0f))],[b"scr1001::F"])
cases.extend([(root,{}),(root,{1001:b"broken"}),(root,{1001:image(999,5,[(b"F",op(0x0f))],[])})])
cases.append((root,{1001:image(1001,3,[(b"Wrong",op(0x0f))],[])}))
cases.append((root,{1001:image(1001,3,[(b"Entry",op(0x0f)),(b"F",b"x"),(b"F",push(5)+op(0x0e))],[])}))
cases.append((root,{1001:image(1001,3,[(b"Entry",op(0x0f)),(b"F",b"x",b"xx"),(b"F",push(5)+op(0x0e))],[])}))
cases.append((root,{1001:image(1001,3,[(b"F",op(0x0f))],[b"stay-current-after-reset"])}))
# Resolver must never be entered on already-full stack; alternating
# external calls reach exactly the source 64 frame capacity.
cases.append((image(1000,1,[(b"Main",push(1)*256+op(7))],[b"scr1001::F"]),{1001:b"broken"}))
x=image(1000,1,[(b"F",call(1))],[b"scr1001::F"])
y=image(1001,2,[(b"F",call(1))],[b"scr1000::F"])
cases.append((x,{1000:x,1001:y}))
Path(sys.argv[1]).write_text("\n".join(root.hex()+"".join(f"\t{id}:{raw.hex()}" for id,raw in entries.items()) for root,entries in cases)+"\n")
print("HY_CROSS_CASES=",len(cases))
