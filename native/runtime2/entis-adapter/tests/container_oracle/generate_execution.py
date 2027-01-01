# Generated frame-free programs; reuse the prior exact CSX file builders.
from generate_storage import program, vars, pairs, integer, single, name, sec, dw
from generate import strings
import struct
from pathlib import Path

def i(n): return b"\x02\0\x04"+struct.pack("<i",n)
def r(n): return b"\x02\0\x05"+struct.pack("<d",n)
def s(n): return b"\x02\0\x06"+name(n)
def ref(mode,index): return bytes([2,mode,4])+struct.pack("<i",index)
def named(mode,n): return bytes([2,mode,6])+name(n)
null=b"\x02\0\x01"
ret=b"\x09\0"
cases=[]
def add(code,*sections): cases.append(program(*sections,image=code))
def binary(a,b,opcode,op): add(a+b+bytes([opcode,op])+ret)
ints=[0,1,-1,7,-7,2147483647,-2147483648]
for a in ints:
    for b in ints:
        for op in [0,1,2,3,4,5,6,7,8,9,255]:
            binary(i(a),i(b),12,op)
        for op in [0,1,2,3,4,5,255]:
            binary(i(a),i(b),14,op)
for a in ints:
    for b in [0,1,31,63]:
        for op in [10,11]: binary(i(a),i(b),12,op)
scalars=[null,i(0),i(3),i(-2),r(1.25),r(-0.0),r(-2.75),r(0.0)]
for a in scalars:
    for b in scalars:
        for op in [0,1,2,3,4,5,6,7,8,9,255]: binary(a,b,12,op)
        for op in [0,1,2,3,4,5,255]: binary(a,b,14,op)
text=[s(""),s("桜光"),s("12"),s("+12"),s("-12")]
for a in text:
    for b in text+[null,i(1),i(-9)]:
        for op in [0,8,9,255]: binary(a,b,12,op)
        for op in [0,1,2,3,4,5,255]: binary(a,b,14,op)
for a in [s("12"),s("+12"),s("-12")]:
    for op in [1,2,3,4,5,6,7]: binary(a,i(3),12,op)
for a in scalars+text+[r(float("inf")),r(float("-inf")),r(float("nan"))]:
    for op in [0,3,255]: add(a+bytes([13,op])+ret)
    if a not in text[:2]:
        add(a+b"\x0d\x01"+ret)
    if a not in text[:2]+[r(float("inf")),r(float("-inf")),r(float("nan"))]:
        add(a+b"\x0d\x02"+ret)
for a in [r(float("inf")),r(float("-inf")),r(float("nan"))]:
    for b in [r(float("inf")),r(float("nan")),i(1),null]:
        for op in [0,1,2,3,4,5,255]: binary(a,b,14,op)
for a in scalars+text:
    for cond in range(8): add(a+bytes([7,cond])+dw(7)+i(9)+ret)
add(b"\x06"+struct.pack("<i",-5)) # bounded non-terminating loop
for code in [b"\x01",b"\x01\x01\x09\x01",b"\x0c\x00\x09\x01",
             b"\x0d\x00\x09\x01",b"\x0e\x00\x09\x01",
             b"\x07\0"+dw(0)+ret,i(5)+b"\x09\x01",i(5)+b"\x09\xff"]:
    add(code)
g=vars(b"global",pairs([("same",integer(7)),("same",integer(12))]))
d=vars(b"data",pairs([("q",single(integer(5)))]))
c=sec(b"conststr",strings([(name("same"),[])]))
for code in [ref(3,0)+ref(3,1)+b"\x0c\0"+ret,
             named(3,"same")+ref(4,0)+b"\x0c\x01"+ret,
             named(4,"missing")+ret,ref(3,-1)+ret,ref(4,1)+ret,
             b"\x02\x03\x06"+dw(0x80000000)+dw(0)+ret,
             b"\x02\0\x06"+dw(0x80000000)+dw(0)+ret]:
    add(code,g,d,c)
for text in ["-0", "-00", "+0", "0"]:
    add(s(text)+b"\x0d\x01"+ret)
    binary(s(text),r(2.0),12,2)
# Source-proven real boundary; long digit strings still qualify for to_int.
for text in ["0000000123", "+2147483647", "-2147483648", "-0000000000", "+0000000000", "999999999"]:
    add(s(text)+b"\x0d\x01"+ret)
    binary(s(text),r(2.0),12,2)
for text in ["000000000000000000123", "00000000001", "-00000000000", "0"*1000+"123"]:
    add(s(text)+b"\x0d\x02"+ret)
binary(s("000000000000000000123"),i(5),12,4)
add(i(1)+i(63)+b"\x0c\x0b\x0d\x01"+ret)
add(i(2147483647)+i(2147483647)+b"\x0c\x02"+i(3)+b"\x0c\x02"+ret)
# Scalar store, both actual dictionaries and non-reference stack coercion.
for a in scalars+[s("old")]:
    for b in scalars+[s("12"),s("-0")]:
        if a==s("old") and b.startswith(b"\x02\0\x05"): continue
        for kind in [0,1,255]:
            binary(a,b,3,kind)
for lane,section in [(3,g),(4,d)]:
    for kind in list(range(12))+[254,255]:
        for key in [ref(lane,0),named(lane,"same" if lane==3 else "q"),named(lane,"new")]:
            add(key+i(3)+bytes([3,kind])+ret,section)
    # Hold a live reference through same-name mutation and read it after
    # discarding the expression result, including duplicate original slots.
    key=ref(lane,0)
    add(key+key+i(5)+b"\x03\xff\x01"+ret,section)
    add(named(lane,"new")+i(7)+b"\x03\xff\x01"+ref(lane,0)+ret,section)
    add(named(lane,"new")+i(7)+b"\x03\xff\x01"+ref(lane,2)+ret,section)
    add(named(lane,"new")+i(7)+b"\x03\xff\x01"+named(lane,"new")+ret,section)
for code in [b"\x03\xff"+ret,i(1)+b"\x03\xff"+ret]:
    add(code)
Path("execution.tsv").write_text("".join(b.hex()+"\n" for b in cases))
print("execution",len(cases))
