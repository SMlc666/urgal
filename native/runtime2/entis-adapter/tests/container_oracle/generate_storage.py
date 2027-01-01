# Reuse the exact preceding generated full container helpers.
from generate import dw, name, raw, sec, file, table
from pathlib import Path
import struct

def value(t,b=b""): return dw(t)+b
def integer(n): return value(4,dw(n))
def real(x): return value(5,struct.pack("<d",x))
def string(s): return value(6,name(s))
def obj(s): return value(0,name(s))
def array(*items): return value(2,dw(len(items))+b"".join(items))
def vars(n,items,tail=b""): return sec(n,dw(len(items))+b"".join(key+v for key,v in items)+tail)
def single(v,marker=0x80000001): return dw(marker)+v
def group(items): return dw(len(items))+b"".join(k+v for k,v in items)
def program(*storages,functions=(),image=b"\x05"):
    return file(sec(b"image",image)+sec(b"function",table([],[],[(0,name(f)) for f in functions]))+b"".join(storages))
def pairs(sequence): return [(name(k),v) for k,v in sequence]
cases=[program(),program(vars(b"global",[]),vars(b"data",[]))]
values=[value(1),value(3),integer(0),integer(0x80000000),integer(0xffffffff),
        real(1.25),real(-0.0),real(float("inf")),real(float("nan")),
        string("桜光"),value(6,raw(b"A\0\0\0B\0")),value(6,dw(0x80000001)+dw(71)),
        array(),array(integer(3),array(value(1),string("x"))),
        *(obj(x) for x in ["Point","Size","Rect","Time","SpriteParam","Custom"])]
for val in values:
    fields=group(pairs([("a",val),("b",integer(2)),("a",val)]))
    cases.append(program(vars(b"global",pairs([("v",val)]))))
    cases.append(program(vars(b"data",pairs([("v",single(val))]))))
    cases.append(program(vars(b"data",pairs([("group",fields)]))))
cases.extend([
    program(vars(b"data",pairs([("d",single(integer(1)))])),vars(b"global",pairs([("g",integer(7)),("g",integer(8))])),
            vars(b"global",pairs([("g",string("last"))])),vars(b"data",pairs([("d",single(integer(9)))]))),
    program(vars(b"global",[(dw(0x80000001)+dw(127),value(6,dw(0x80000000)+dw(9)))],b"ignored")),
    program(vars(b"global",pairs([("v",obj("Custom"))])),functions=["CUSTOM::CUSTOM"]),
    program(vars(b"global",pairs([("v",obj("Point"))])),functions=["Point::Point"]),
    program(vars(b"data",pairs([("e",group([]))])),
            vars(b"data",pairs([("d",single(integer(2),0xffffffff))]))),
])
bad=[
 sec(b"global",b""),sec(b"global",dw(100001)),sec(b"data",b""),sec(b"data",dw(100001)),
 sec(b"global",dw(1)),sec(b"global",dw(1)+dw(0xffffffff)),sec(b"global",dw(1)+dw(65537)),
 sec(b"data",dw(1)+name("x")),vars(b"global",pairs([("x",b"")])),
 vars(b"global",pairs([("x",dw(2))])),vars(b"global",pairs([("x",dw(4))])),
 vars(b"global",pairs([("x",dw(5))])),vars(b"global",pairs([("x",dw(7))])),
 vars(b"global",pairs([("x",value(0,dw(65537)))])),
 vars(b"global",pairs([("x",value(2,dw(0xffffffff)))])),
 vars(b"data",pairs([("g",dw(1)+name("x")+dw(7))])),
]
for invalid in bad:
    cases.append(program(invalid))
    cases.append(file(invalid+sec(b"function",b"")+sec(b"image",b"\xff")))
cases.append(file(sec(b"function",b"")+bad[0]))
Path("storage.tsv").write_text("".join(b.hex()+"\n" for b in cases))
print("storage",len(cases))
