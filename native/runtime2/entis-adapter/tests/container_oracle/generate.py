import struct
from pathlib import Path

def dw(n): return struct.pack("<I", n)
def name(s): b=s.encode("utf-16le"); return dw(len(b)//2)+b
def raw(b): return dw(len(b)//2)+b
def sec(n,b, reserved=0): return n.ljust(8,b"\0")+dw(len(b))+dw(reserved)+b
def file(body): return (b"Entis\x1a\0\0"+dw(0xffffffff)+dw(0)+b"Cotopha Image file").ljust(56,b"\0")+dw(len(body))+dw(0)+body
def table(pr,ep,fn): return b"".join([
    dw(len(pr)),*(dw(x) for x in pr),dw(len(ep)),*(dw(x) for x in ep),dw(len(fn)),
    *(dw(a)+n for a,n in fn)])
def strings(entries): return dw(len(entries))+b"".join(n+dw(len(d))+b"".join(dw(x) for x in d) for n,d in entries)
def program(image, ft, *extra): return file(sec(b"image",image)+sec(b"function",ft)+b"".join(extra))
base=table([0],[0xffffffff],[(0,name("main"))])
valid=program(b"\x05",base)
cases=[valid]
cases.extend(valid[:n] for n in range(len(valid)))
for at in [0,8,12,16,60,76]:
    b=bytearray(valid); b[at]^=1; cases.append(bytes(b))
for at in [56,72]:
    b=bytearray(valid); b[at:at+4]=dw(0xffffffff); cases.append(bytes(b))
cases.extend([file(b"\0"*n) for n in range(1,16)])
cases.extend([file(sec(b"image",b"\x05")),file(sec(b"function",base)),
              program(b"",base),program(b"\x05",base,sec(b"function",base))])
for ft in [b"",dw(1),dw(100001),dw(0)+dw(0),dw(0)+dw(0)+dw(100001),
           dw(0)+dw(0)+dw(1),dw(0)+dw(0)+dw(1)+dw(0)+dw(0xffffffff),
           dw(0)+dw(0)+dw(1)+dw(0)+dw(65537)]:
    cases.append(program(b"\x05",ft))
for n in [name(""),name("桜光"),name("😀"),raw(b"\xff\xfeA\0"),
          raw(b"\xfe\xff\0A"),raw(b"A\0\0\0B\0"),raw(b"\0\0"),
          dw(0x80000000)+dw(0),dw(0x80000001)+dw(345)]:
    for a in [0,1,0xffffffff]:
        cases.append(program(b"\x05",table([],[],[(a,n)])))
for n in [b"image\0x",b" image ",b"image\x1f",b"IMAGE",b"\x80image"]:
    cases.append(file(sec(n,b"\x05")+sec(b"function",base)))
for pr in [[],[0],[1],[0xffffffff]]:
    for ep in [[],[0],[1],[0xffffffff]]:
        cases.append(program(b"\x05",table(pr,ep,[(0,name("main"))])))
for constant in [b"",dw(0),dw(1),dw(1)+dw(65537)+dw(0),dw(1)+dw(1)+dw(0),
                 dw(1)+dw(0)+dw(1),dw(0)+b"x",
                 strings([(name("Sora"),[0x10203040,0x50607080])]),
                 strings([(raw(b"\xfe\xff\0A"),[]),(raw(b"B\0\0\0C\0"),[]),(name("😀"),[])])]:
    for image in [b"\x05",b"\x02\0\x06"+dw(0x80000000)+dw(0)]:
        cases.append(program(image,table([],[],[(0,name("main"))]),sec(b"conststr",constant)))
cases.extend([valid+b"x",file(sec(b"image",b"\x05")+sec(b"image",b"\xff")+sec(b"function",base)),
              program(b"\x05",base+b"tail",sec(b"conststr",dw(0)),sec(b"conststr",b"")),
              program(b"\x05",base,sec(b"unknown",b"\xff"))])
# Whole authored hosted main/prologue, from test_entis_hosted_player.gd.
code=b"\x04"+name("main")+dw(0)+b"\x02\0\x04"+dw(73)+b"\x09\x01"
cases.append(program(code+b"\x02\0\x04"+dw(7)+b"\x09\0",table([len(code)],[],[(0,name("main"))])))
Path("container.tsv").write_text("".join(b.hex()+"\n" for b in cases))
print(len(cases))
