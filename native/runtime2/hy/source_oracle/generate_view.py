"""Source-qualified generated stage and logical reveal plans, no artwork/audio."""
from pathlib import Path
from struct import pack
from hashlib import sha256
import random
import sys
def op(n):return pack("<H",n)
def push(n):return op(1)+pack("<i",n)
def cmd(n,*args):return b"".join(push(v) for v in args)+op(n)
def image(body,strings):
    name=b"Main"
    code=pack("<IHHI",12+len(name)+len(body),len(name),0,len(body))+name+body
    text=b"".join(pack("<H",2+len(s))+s for s in strings)
    h=bytearray(52);h[:4]=b"SR01";h[8:16]=pack("<II",1000,0x12345678)
    h[28:52]=pack("<IIIIII",52,len(code),1,52+len(code),len(text),len(strings))
    return bytes(h)+code+text
r=random.Random(927)
cases=[]
for i in range(120):
    bg=[-2,-3,0,1260,2360,3260,500,699,998,999,4000,1000][i%12]
    hour=[0,5,6,9,10,16,17,18,19,23][i//12]
    place=i%6
    speed=[0,10,50,100,150,3000][i%6]
    delay=[0,1,33,50,100][i%5]
    text1=b"ABCD" if i%3 else "【A】".encode("cp932")
    body=cmd(0x76,place)+cmd(0x62,bg,0)+cmd(0x45,speed)+cmd(0x40,1)+op(0x49)
    body+=cmd(0x72,1900)+cmd(0x65,r.randrange(1,99),1,2)+cmd(0x61,0)
    body+=cmd(0x40,2)+op(0x49)+op(0x0f)
    raw=image(body,[text1,b"XYZ"])
    cases.append("\t".join(map(str,[raw.hex(),sha256(raw).hexdigest(),hour,delay,i%2])))
Path(sys.argv[1]).write_text("\n".join(cases)+"\n")
print("HY_VIEW_CASES=",len(cases))
