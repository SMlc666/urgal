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
# Actual named function table, enter defaults/duplicate arguments, local refs
# and nested scope/return control. Explicitly no host or compound constructors.
from generate import file,table
def enter(n,*args):
    return b"\x04"+name(n)+dw(len(args))+b"".join(bytes([ty])+(name("Pure") if ty==0 else b"")+name(key) for ty,key in args)
def call(n,argc,mode=3): return bytes([8,mode])+dw(argc)+name(n)
def fnprog(main,*funcs,storages=()):
    image=main
    entries=[]
    for n,body in funcs:
        entries.append((len(image),name(n)))
        image+=body
    return file(sec(b"image",image)+sec(b"function",table([],[],entries))+b"".join(storages))
for mode in [3,5]:
    for actual in [null,i(7),r(-2.75),s("桜光"),ref(3,0)]:
        for ty in [0,1,4,5,6]:
            for read in [ref(1,0),named(1,"arg")]:
                cases.append(fnprog(actual+call("F",1,mode)+ret,("F",enter("F",(ty,"arg"))+read+ret),storages=(g,)))
    for ty in [0,1,4,5,6]:
        cases.append(fnprog(call("F",0,mode)+ret,("F",enter("F",(ty,"arg"))+ref(1,0)+ret)))
    cases.append(fnprog(i(3)+i(7)+call("F",2,mode)+ret,("F",enter("F",(4,"arg"),(4,"arg"))+ref(1,0)+ret)))
    cases.append(fnprog(i(3)+i(7)+call("F",2,mode)+ret,("F",enter("F",(4,"arg"))+ref(1,0)+ret)))
    cases.append(fnprog(i(3)+call("F",1,mode)+ret,("F",enter("F",(4,"arg"),(4,"missing"))+ref(1,1)+ret)))
    cases.append(fnprog(call("F",1,mode)+ret,("F",enter("F")+ret)))
    cases.append(fnprog(call("F",0,mode)+ret,("F",enter("F")+ref(1,-1)+ret)))
    cases.append(fnprog(call("F",0,mode)+ret,("F",enter("F")+named(1,"missing")+ret)))
    cases.append(fnprog(i(11)+call("F",0,mode)+ret,("F",enter("F")+i(5)+b"\x09\x01")))
    # Exact duplicate names overwrite; exact spelling still takes priority
    # over a later lowercase collision.
    cases.append(fnprog(call("F",0,mode)+ret,("F",enter("F")+i(1)+ret),("F",enter("F")+i(2)+ret),("f",enter("f")+i(3)+ret)))
    # Exact spelling wins; ASCII fallback chooses last case collision.
    for query in ["f","F","FoO"]:
        cases.append(fnprog(call(query if query!="FoO" else "foO",0,mode)+ret,
            ("F",enter("F")+i(1)+ret),("f",enter("f")+i(2)+ret),
            ("FOO",enter("FOO")+i(3)+ret),("foo",enter("foo")+i(4)+ret)))
# Nested local ref formal retains caller owner; scope exit erases names even
# when duplicate names shadow an outer local. Returned scalar is resolved.
cases.append(fnprog(i(7)+call("F",1)+ret,
    ("F",enter("F",(4,"arg"))+ref(1,0)+call("G",1)+ret),
    ("G",enter("G",(1,"alias"))+ref(1,0)+ret)))
cases.append(fnprog(i(7)+call("F",1)+ret,
    ("F",enter("F",(4,"arg"))+ref(1,0)+enter("",(4,"arg"))+b"\x05"+ret)))
cases.append(fnprog(i(7)+call("F",1)+ret,
    ("F",enter("F",(4,"arg"))+ref(1,0)+b"\x09\x01")))
cases.append(fnprog(i(7)+call("F",1)+ret,
    ("F",enter("F",(4,"arg"))+ref(1,0)+b"\x05"+ret)))
# A by-reference global formal forwards its existing global reference;
# assignment mutates the caller's name dictionary. By-value breaks alias.
for ty in [1,4]:
    body=enter("F",(ty,"arg"))+ref(1,0)
    if ty==1: body+=i(8)+b"\x03\xff\x01"+ref(1,0)
    body+=ret
    cases.append(fnprog(ref(3,0)+call("F",1)+b"\x01"+ref(3,0)+ret,("F",body),storages=(g,)))
# Direct root frame, missing local frame, source leave with no frame.
add(enter("Top",(4,"n"))+ref(1,0)+ret)
add(ref(1,0)+ret)
add(b"\x05"+ret)
Path("execution.tsv").write_text("".join(b.hex()+"\n" for b in cases))
print("execution",len(cases))
