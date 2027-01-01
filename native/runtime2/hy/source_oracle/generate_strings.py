"""Generated authored CP932 pairs, canonical substitutions and dynamic names."""
from pathlib import Path
from struct import pack
import random
import sys

def op(n): return pack("<H", n)
def push(n): return op(1)+pack("<i",n)
def function(name, body): return pack("<IHHI",12+len(name)+len(body),len(name),0,len(body))+name+body
def store(index, source): return push(index)+push(source)+op(0x28)
def image(functions, strings):
    code=b"".join(function(*record) for record in functions)
    data=b"".join(pack("<H",len(s)+2)+s for s in strings)
    header=bytearray(52)
    header[:4]=b"SR01"
    header[8:16]=pack("<II",1000,0xf51a3421)
    header[28:52]=pack("<IIIIII",52,len(code),len(functions),52+len(code),len(data),len(strings))
    return bytes(header)+code+data

r=random.Random(930)
fixtures=[]
for i in range(96):
    name=[b"F",b"\x82\xa0",b"\x81\x40",b"\xa1",b"\x81"][i%5]
    strings=[name,b"$s1",b"$s-1/$s1/$s01/$s-0/$s2",b"$s2",b"scr1000::$s1",b"::"+name,b"$s99999999999999999999"]
    for _ in range(12):
        raw=bytes(r.randrange(1,256) for _ in range(r.randrange(1,5)))
        strings.append(raw)
    main=store(1,1)+store(2,2)+store(-1,8)+store(10,3)
    for j in range(8,20):
        main+=store(j,j)
    main+=store(11,4)+store(12,7)
    main+=push(-2147483647 if i%2==0 else 5)+op(7)+op(0x0f)
    fixtures.append(image([(b"Main",main),(name,push(i)+op(0x0e))],strings))
# Every single nonzero byte and a cross section of pair boundaries, grouped
# into small programs to keep the per-step complete variable receipt bounded.
pairs=[bytes([b]) for b in range(1,256)]
pairs += [bytes([a,b]) for a in (*range(0x81,0xa0),*range(0xe0,0xfd)) for b in (1,0x3f,0x40,0x7e,0x7f,0x80,0xfc,0xfd,0xff)]
for start in range(0,len(pairs),32):
    strings=pairs[start:start+32]
    fixtures.append(image([(b"Main",b"".join(store(i,i+1) for i in range(len(strings)))+op(0x0f))],strings))
# No operand, missing source, negative source and NUL before token.
fixtures.append(image([(b"Main",op(0x28)+store(-1,-1)+store(2,999)+store(3,1)+op(0x0f))],[b"before\0$s3"]))
# Unicode scalar scheduled cap, plus uncharged final suffix.
eight=b"$s1"*8
fixtures.append(image([(b"Main",b"".join(store(i,i) for i in range(1,5))+op(0x0f))],[b"\x81\x40"*32000,eight,b"$s1"*9,eight+b"x"*10000]))
Path(sys.argv[1]).write_text("\n".join(case.hex() for case in fixtures)+"\n")
print("HY_STRINGS_CASES=",len(fixtures))
