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
# Scalar declarations and local writes, with actual latch persistence.
def new(n,ty): return bytes([0,1,ty])+name(n)
def st(kind): return bytes([3,kind])
for ty in [1,4,5,6]:
    for rhs in [null,i(7),r(-2.75),s("12")]:
        for kind in [255,8,9,254]:
            add(enter("Top")+new("n",ty)+rhs+st(kind)+named(1,"n")+ret)
    add(enter("Top")+new("n",ty)+ref(1,0)+ret)
# Arithmetic declaration init and local ref arithmetic after the latch.
for kind in range(12):
    add(enter("Top")+new("n",4)+i(3)+st(kind)+ref(1,0)+ret)
    add(enter("Top",(4,"n"))+ref(1,0)+i(3)+st(kind)+ret)
# Keep scalar coercion initializer marker until final one-RHS store.
add(enter("Top")+new("n",4)+i(0)+r(1.9)+st(255)+st(255)+ref(1,0)+ret)
# Normal ref writes (including global refs) cancel pending declaration.
add(enter("Top")+new("n",4)+named(1,"other")+i(7)+st(255)+b"\x01"+named(1,"other")+ret)
add(enter("Top")+new("n",4)+ref(3,0)+i(7)+st(255)+b"\x01"+ref(3,0)+ret,g)
# Empty name does not trigger the declaration branch. Missing index after
# named-only addition, duplicate name/order, block leave and retained refs.
add(enter("Top")+new("",4)+i(7)+st(255)+ret)
add(enter("Top")+new("n",4)+st(255)+ret)
add(new("n",4)+ret)
add(enter("Top")+named(1,"missing")+i(7)+st(255)+b"\x01"+ref(1,0)+ret)
add(enter("Top")+new("n",4)+i(7)+st(255)+new("n",4)+i(9)+st(255)+ref(1,0)+ret)
add(enter("Top",(4,"n"))+ref(1,0)+enter("")+new("n",4)+i(7)+st(255)+b"\x05"+ret)
# A pending declaration can survive block leave and its final store uses
# set_local (no second ordered descriptor entry).
add(enter("Top")+enter("")+new("n",4)+b"\x05"+i(7)+st(255)+named(1,"n")+ret)
# By-reference local formal writes caller's dictionary, by-value does not.
for ty in [1,4]:
    cases.append(fnprog(enter("Top")+new("n",4)+i(7)+st(255)+ref(1,0)+call("F",1)+b"\x01"+ref(1,0)+ret,
        ("F",enter("F",(ty,"arg"))+ref(1,0)+i(9)+st(255)+ret)))
# A departed frame remains alive through a retained local reference.
cases.append(fnprog(call("F",0)+i(9)+st(255)+ret,
    ("F",enter("F",(4,"arg"))+ref(1,0)+b"\x09\x01")))
# Mutable array ownership, acyclic scalar/nested array values and integer
# references. The identity receipts distinguish shared owners from copies.
from generate_storage import array
ga=vars(b"global",pairs([("arr",array(integer(3),array(integer(7))))]))
da=vars(b"data",pairs([("arr",single(array(integer(8),array(integer(9)))))]))
empty_array=b"\x02\0\x02"
def element(n): return b"\x0a\x04"+struct.pack("<i",n)
indirect=b"\x0b"
for lane,section in [(3,ga),(4,da)]:
    for idx in [-1,0,1,4,65536]:
        add(ref(lane,0)+element(idx)+ret,section)
        add(ref(lane,0)+i(idx)+indirect+ret,section)
    for idx in [0,3,-1,65536]:
        add(ref(lane,0)+element(idx)+i(5)+st(255)+ret,section)
        add(ref(lane,0)+i(idx)+indirect+i(5)+st(255)+ret,section)
    for kind in range(12):
        add(ref(lane,0)+element(0)+i(3)+st(kind)+ret,section)
    # Nested array element alias and retained element owner after replacing
    # the variable. The old slot remains detached from the new variable.
    add(ref(lane,0)+element(1)+element(0)+i(10)+st(255)+ret,section)
    add(ref(lane,0)+element(0)+ref(lane,0)+empty_array+st(255)+b"\x01"+i(9)+st(255)+ret,section)
    # Local declaration binds the exact same array owner as the source slot.
    add(enter("Top")+new("a",2)+ref(lane,0)+st(255)+ref(1,0)+element(0)+i(7)+st(255)+b"\x01"+ref(lane,0)+element(0)+ret,section)
    # Array argument by value still aliases object identity; a reference
    # formal to an element forwards the actual reference.
    for ty in [1,2]:
        cases.append(fnprog(ref(lane,0)+call("F",1)+b"\x01"+ref(lane,0)+element(0)+ret,
            ("F",enter("F",(ty,"a"))+ref(1,0)+element(0)+i(7)+st(255)+ret),storages=(section,)))
    cases.append(fnprog(ref(lane,0)+element(0)+call("F",1)+b"\x01"+ref(lane,0)+element(0)+ret,
        ("F",enter("F",(1,"a"))+ref(1,0)+i(9)+st(255)+ret),storages=(section,)))
# Immediate/new/default arrays are separate owners; return and local
# assignment preserve the object, and successful growth fills null holes.
add(empty_array+ret)
add(empty_array+element(2)+i(11)+st(255)+ret)
add(enter("Top")+new("a",2)+new("b",2)+ref(1,0)+element(1)+i(7)+st(255)+b"\x01"+ref(1,1)+ret)
add(enter("Top",(2,"a"))+ref(1,0)+element(1)+i(7)+st(255)+b"\x01"+ref(1,0)+ret)
cases.append(fnprog(call("F",0)+element(1)+i(3)+st(255)+ret,
    ("F",enter("F",(2,"a"))+ref(1,0)+ret)))
add(element(0)+ret)
add(indirect+ret)
# Live hash and grouped-data dictionary keys preserve typed identity and order.
from generate_storage import value,group
gh=vars(b"global",pairs([("hash",value(3))]))
dh=vars(b"data",pairs([("hash",group(pairs([("a",integer(3)),("nested",array(integer(7))),("a",integer(8))])))]))
empty_hash=b"\x02\0\x03"
def key_element(key): return element(key) if isinstance(key,int) else b"\x0a\x06"+name(key)
def key_load(key): return i(key) if isinstance(key,int) else s(key)
for lane,section in [(3,gh),(4,dh)]:
    for key in [-1,0,1,"1","a","","桜光"]:
        add(ref(lane,0)+key_element(key)+ret,section)
        add(ref(lane,0)+key_load(key)+indirect+ret,section)
        add(ref(lane,0)+key_element(key)+i(5)+st(255)+ret,section)
        add(ref(lane,0)+key_load(key)+indirect+i(5)+st(255)+ret,section)
    for kind in range(12):
        add(ref(lane,0)+key_element("a")+i(3)+st(kind)+ret,section)
    # Typed 1 versus string "1", repeated overwrite retains insertion order.
    add(ref(lane,0)+key_element(1)+i(7)+st(255)+b"\x01"+ref(lane,0)+key_element("1")+i(8)+st(255)+b"\x01"+ref(lane,0)+key_element(1)+ret,section)
    add(ref(lane,0)+key_element("a")+ref(lane,0)+empty_hash+st(255)+b"\x01"+i(9)+st(255)+ret,section)
    add(enter("Top")+new("h",3)+ref(lane,0)+st(255)+ref(1,0)+key_element("a")+i(7)+st(255)+b"\x01"+ref(lane,0)+key_element("a")+ret,section)
    for ty in [1,3]:
        cases.append(fnprog(ref(lane,0)+call("F",1)+b"\x01"+ref(lane,0)+key_element("a")+ret,
            ("F",enter("F",(ty,"h"))+ref(1,0)+key_element("a")+i(7)+st(255)+ret),storages=(section,)))
    cases.append(fnprog(ref(lane,0)+key_element("a")+call("F",1)+b"\x01"+ref(lane,0)+key_element("a")+ret,
        ("F",enter("F",(1,"h"))+ref(1,0)+i(9)+st(255)+ret),storages=(section,)))
# Nested mixed compound paths: initialized group array and dynamic hash-in-array
# / array-in-hash aliases under the same typed owner graph.
add(ref(4,0)+key_element("nested")+element(0)+i(10)+st(255)+ret,dh)
add(ref(3,0)+key_element("nested")+empty_array+st(255)+element(1)+i(7)+st(255)+ret,gh)
add(ref(3,0)+element(0)+empty_hash+st(255)+key_element("a")+i(7)+st(255)+ret,ga)
add(empty_hash+ret)
add(enter("Top")+new("h",3)+new("g",3)+ref(1,0)+key_element("a")+i(7)+st(255)+b"\x01"+ref(1,1)+ret)
add(enter("Top",(3,"h"))+ref(1,0)+key_element("a")+i(7)+st(255)+b"\x01"+ref(1,0)+ret)
cases.append(fnprog(call("F",0)+key_element("a")+i(3)+st(255)+ret,
    ("F",enter("F",(3,"h"))+ref(1,0)+ret)))
add(key_element("no_owner")+ret)
# Live compound operators: source default numeric coercions, logical
# truthiness and shallow Array Add preserve actual owner identities.
compounds=[empty_array,empty_hash,ref(3,0),ref(4,0)]
others=[null,i(7),i(0),r(1.5),s("12")]
for a in compounds:
    for b in compounds+others:
        for op in [1,2,3,4,5,6,7,8,9,10,11,255]:
            add(a+b+bytes([12,op])+ret,ga,dh)
        if a in [empty_array,ref(3,0)] or b!=s("12"):
            add(a+b+b"\x0c\0"+ret,ga,dh)
        for op in [0,1,255]:
            same_type=(a in [empty_array,ref(3,0)] and b in [empty_array,ref(3,0)]) or (a in [empty_hash,ref(4,0)] and b in [empty_hash,ref(4,0)])
            if op==255 or not same_type: add(a+b+bytes([14,op])+ret,ga,dh)
    for b in others:
        for op in [1,2,3,4,5,6,7,8,9,10,11,255]:
            add(b+a+bytes([12,op])+ret,ga,dh)
        if b!=s("12"): add(b+a+b"\x0c\0"+ret,ga,dh)
        for op in [0,1,255]: add(b+a+bytes([14,op])+ret,ga,dh)
    for op in [0,1,2,3,255]: add(a+bytes([13,op])+ret,ga,dh)
    for cond in range(8): add(a+bytes([7,cond])+dw(7)+i(9)+ret,ga,dh)
    # Scalar non-reference typed stores consume compound via source defaults.
    for lhs in [i(0),r(1.0)]:
        add(lhs+a+st(255)+ret,ga,dh)
# Shallow copy has new outer owner, shared nested owner.
add(ref(3,0)+empty_array+b"\x0c\0"+element(1)+element(0)+i(9)+st(255)+ret,ga)
add(ref(3,0)+ref(3,0)+b"\x0c\0"+ret,ga)
add(ref(3,0)+element(0)+ref(3,0)+i(9)+st(0)+b"\x01"+i(7)+st(255)+ret,ga)
# Actual overflow produces a fresh empty result even upon step error.
# Keep full typed snapshots, not a diagnostic-only length assertion.
large=vars(b"global",pairs([("arr",array(*([value(1)]*65_536)))]))
too_large=vars(b"global",pairs([("arr",array(*([value(1)]*65_537)))]))
add(ref(3,0)+i(1)+b"\x0c\0"+ret,large)
add(ref(3,0)+i(1)+st(0)+ret,large)
add(enter("Top")+new("a",2)+ref(3,0)+st(0)+ret,too_large)
# Godot Variant nested equality is type-strict and same-owner fast-path.
from generate_storage import real as storage_real, string as storage_string
def global_pair(a,b):return vars(b"global",pairs([("a",a),("b",b)]))
def data_pair(a,b):return vars(b"data",pairs([("a",a),("b",b)]))
formats=[value(1),integer(0),integer(1),storage_string("1"),storage_real(1.0),storage_real(0.0),storage_real(-0.0),storage_real(float("nan")),array(integer(1)),array(storage_real(1.0)),array(storage_real(float("nan"))),value(3)]
for a in formats:
    for b in formats:
        ga2=global_pair(array(a),array(b))
        dh2=data_pair(group(pairs([("x",a)])),group(pairs([("x",b)])))
        for lane,sect in [(3,ga2),(4,dh2)]:
            for op in [0,1]:
                add(ref(lane,0)+ref(lane,1)+bytes([14,op])+ret,sect)
for a in formats:
    for lane,sect in [(3,global_pair(array(a),array(a))),(4,data_pair(group(pairs([("x",a)])),group(pairs([("x",a)]))))]:
        for op in [0,1]:
            add(ref(lane,0)+ref(lane,0)+bytes([14,op])+ret,sect)
# Hash equality disregards insertion order (ordering compares string form).
h1=group(pairs([("a",integer(1)),("b",array(integer(2)))]))
h2=group(pairs([("b",array(integer(2))),("a",integer(1))]))
for op in range(6):
    add(ref(4,0)+ref(4,1)+bytes([14,op])+ret,data_pair(h1,h2))
# Structural equality compares typed hash keys; integer 1 != string "1".
add(enter("Top")+new("a",3)+new("b",3)+ref(1,0)+key_element(1)+i(7)+st(255)+b"\x01"+ref(1,1)+key_element("1")+i(7)+st(255)+ref(1,0)+ref(1,1)+b"\x0e\x01"+ret)
# Bounded compound text representation: exact Godot c_escape, nested
# null/int/string, insertion-ordered keys, and mixed array/hash owners.
texts=[storage_string(""),storage_string("桜😀"),storage_string("\"'\\"),
    storage_string("".join(chr(i) for i in range(1,32))),storage_string(chr(127)+chr(133)+chr(0x2028)+chr(0x2029))]
for entry in [value(1),integer(0),integer(4294967295),*texts,array(storage_string("nested"),value(1)),value(3)]:
    for lane,sect in [(3,global_pair(array(entry),array(integer(0)))),(4,data_pair(group(pairs([("x",entry)])),group(pairs([("z",integer(0))]))))]:
        owner=ref(lane,0)
        add(s("prefix")+owner+b"\x0c\0"+ret,sect)
        add(s("")+owner+st(255)+ret,sect)
        if lane==4:add(owner+s("suffix")+b"\x0c\0"+ret,sect)
        for op in range(2,6):
            add(owner+ref(lane,1)+bytes([14,op])+ret,sect)
# Fresh empty compounds and nested shared array formatting.
for owner in [empty_array,empty_hash]:
    add(s("prefix")+owner+b"\x0c\0"+ret)
# Explicitly bounded deep structural comparators: within supported 32 levels.
a=integer(1)
for _ in range(16):a=array(a)
add(ref(3,0)+ref(3,1)+b"\x0e\x01"+ret,global_pair(a,a))
add(s("")+ref(3,0)+b"\x0c\0"+ret,global_pair(a,a))
# Source-defined script try/catch/throw continuation records, not host errors.
def try_scope(body,catch,n="@TRY",marker=0):
    return b"\x04"+name(n)+struct.pack("<i",-1)+bytes([marker])+dw(len(body))+body+catch
def throw(code=7,argc=0,n="@CATCH"):
    return call(n,argc,0)+struct.pack("<H",code)
def catch(*args):
    return enter("@CATCH",*args)
catch_form=catch((4,"code"),(6,"message"))
# Ordinary no-handler/malformed/underflow failures before any catch.
for code in [0,7,65535]:
    add(throw(code)+ret)
    for arg in [null,i(-7),s("桜"),empty_array,empty_hash]:
        add(arg+throw(code,1)+ret)
add(throw(1,1)+ret)
add(i(3)+throw(1,1,"other")+ret)
add(i(3)+i(4)+throw(1,2)+ret)
add(try_scope(b"",ret))
# Catch binds code/message irrespective of declared formal types. Restore
# local indices and stack watermark; declaration latches remain source-owned.
for arg in [b"",null,i(3),s("message"),empty_array,empty_hash]:
    for read in [ref(1,0),ref(1,1)]:
        body=new("temporary",4)+arg+throw(65535,int(bool(arg)))
        add(enter("Top")+try_scope(body,catch_form+read+ret,n="marker",marker=255))
add(enter("Top",(4,"base"))+i(77)+try_scope(new("temporary",4)+i(8)+s("caught")+throw(12,1),
    catch_form+ref(1,1)+ret))
# Catch lexical leave removes only catch locals; try leave removes handler.
add(enter("Top",(4,"base"))+try_scope(throw(9),catch_form+b"\x05"+ref(1,0)+ret))
add(enter("Top")+try_scope(b"\x05"+throw(9),ret))
# Corrupt evaluation stack is an ordinary error retaining handler/frame.
add(enter("Top")+i(77)+try_scope(b"\x01"+throw(9),catch_form+ret))
# Invalid catch arity keeps pending catch.
for args in [(),((4,"only"),),((4,"a"),(6,"b"),(4,"extra"))]:
    add(enter("Top")+try_scope(throw(9),catch(*args)+ret))
# Nearest nested handler consumes first throw; rethrow reaches outer.
inner=try_scope(throw(5),catch_form+throw(6))
add(enter("Top")+try_scope(inner,catch_form+ref(1,0)+ret))
# Cross-frame unwind to caller, preserve caller prefix and discard callee.
main=enter("Top",(4,"base"))+i(77)+try_scope(call("F",0)+ret,catch_form+ref(1,1)+ret)
body=enter("F",(4,"child"))+i(8)+s("from child")+throw(9,1)+ret
cases.append(fnprog(main,("F",body)))
# Caught message reference uses actual scalar resolution.
add(enter("Top")+new("n",6)+s("from local")+st(255)+try_scope(ref(1,0)+throw(9,1),catch_form+ref(1,2)+ret))
# Constructor-free pure CsxInstance object ownership and field semantics.
from generate_storage import obj
def load_obj(class_):return b"\x02\0\0"+name(class_)
def new_obj(n,class_,mode=1):return bytes([0,mode,0])+name(class_)+name(n)
for class_,field in [("Point","x"),("Size","w"),("Rect","left"),("Time","nYear"),("SpriteParam","nFlags"),("Custom","missing")]:
    gg=vars(b"global",pairs([("object",obj(class_))]))
    for owner in [load_obj(class_),ref(3,0)]:
        add(owner+ret,gg)
        for key in [0,1,-1,65536,field,"missing"]:
            add(owner+key_element(key)+ret,gg)
            add(owner+key_load(key)+indirect+ret,gg)
        for key in [0,3,-1,65536,field,"missing"]:
            add(owner+key_element(key)+i(7)+st(255)+ret,gg)
    add(enter("Top")+new_obj("o",class_)+ref(1,0)+ret)
    add(new_obj("discard",class_,0)+ret)
# Mode0 pure scalar declarations are no-ops.
for ty in [1,2,3,4,5,6]:
    add(bytes([0,0,ty])+name("discard")+ret)
# Placeholder names exist without dictionary entries. Named insertion of
# an absent placeholder appends a duplicate ordered name by source rules.
gg=vars(b"global",pairs([("object",obj("Custom"))]))
add(ref(3,0)+element(3)+i(7)+st(255)+b"\x01"+ref(3,0)+key_element("__f_1")+i(9)+st(255)+b"\x01"+ref(3,0)+element(4)+ret,gg)
# Reference to old field retains owner when variable is replaced.
add(ref(3,0)+key_element("x")+ref(3,0)+load_obj("Custom")+st(255)+b"\x01"+i(9)+st(255)+ret,gg)
# Pure object ref formal resolves RefCounted to its object owner, so
# changing formal binding does not replace the caller's variable.
for ty in [1,4]:
    cases.append(fnprog(ref(3,0)+call("F",1)+b"\x01"+ref(3,0)+ret,
        ("F",enter("F",(ty,"arg"))+ref(1,0)+load_obj("Point")+st(255)+ret),storages=(gg,)))
    cases.append(fnprog(ref(3,0)+call("F",1)+b"\x01"+ref(3,0)+key_element("a")+ret,
        ("F",enter("F",(ty,"arg"))+ref(1,0)+key_element("a")+i(7)+st(255)+ret),storages=(gg,)))
cases.append(fnprog(ref(3,0)+key_element("a")+call("F",1)+b"\x01"+ref(3,0)+key_element("a")+ret,
    ("F",enter("F",(1,"arg"))+ref(1,0)+i(9)+st(255)+ret),storages=(gg,)))
# Exact constructor spelling only: lower-case lookalike is not invoked.
cases.append(fnprog(load_obj("Custom")+ret,("custom::custom",enter("unused")+i(99)+ret)))
# Mixed collection/object nesting and identity comparison.
go=vars(b"global",pairs([("nested",array(obj("Point"),obj("Point")))]))
add(ref(3,0)+element(0)+key_element("x")+i(7)+st(255)+ret,go)
add(load_obj("SpriteParam")+key_element("ptDstPos")+element(0)+i(8)+st(255)+ret)
for op in [0,1,255]:
    add(ref(3,0)+ref(3,0)+bytes([14,op])+ret,gg)
    add(load_obj("Point")+load_obj("Point")+bytes([14,op])+ret)
    add(ref(3,0)+empty_array+bytes([14,op])+ret,gg)
add(load_obj("Point")+b"\x0d\x03"+ret)
add(load_obj("Point")+b"\x0d\x02"+ret)
add(load_obj("Point")+b"\x07\x01"+dw(7)+i(9)+ret)
# Ordinary pure script member/current-this dispatch and source owner frames.
this_value=b"\x02\x02\x01"
def member_new(n,ty=4):return bytes([0,2,ty])+name(n)
def this_enter(n,*args):return enter(n,(0,"this"),*args)
# Explicit member mode2 binds source RefCounted owner, field load/store,
# member declaration and direct this return.
gm=vars(b"global",pairs([("object",obj("Custom"))]))
for receiver in [load_obj("Custom"),ref(3,0)]:
    for key in [ref(2,0),named(2,"x")]:
        cases.append(fnprog(receiver+call("Set",1,2)+ret,
            ("Custom::Set",this_enter("Set")+member_new("x")+key+i(7)+st(255)+ret),storages=(gm,)))
    cases.append(fnprog(receiver+call("Self",1,2)+ret,
        ("Custom::Self",this_enter("Self")+this_value+ret),storages=(gm,)))
    cases.append(fnprog(receiver+call("Rebind",1,2)+ret,
        ("Custom::Rebind",this_enter("Rebind")+ref(1,0)+load_obj("Point")+st(255)+b"\x01"+this_value+ret),storages=(gm,)))
for query in ["M","m","aBc"]:
    cases.append(fnprog(load_obj("Custom")+call(query,1,2)+ret,
        ("Custom::M",this_enter("M")+i(1)+ret),("Custom::M",this_enter("M")+i(2)+ret),
        ("Custom::m",this_enter("m")+i(3)+ret),("Custom::ABC",this_enter("ABC")+i(4)+ret)))
# Implicit mode5 matches exact full class name only; otherwise global.
for query in ["Inner","inner"]:
    cases.append(fnprog(load_obj("Custom")+call("Outer",1,2)+ret,
        ("Custom::Outer",this_enter("Outer")+call(query,0,5)+ret),
        ("Custom::Inner",this_enter("Inner")+i(7)+ret),
        ("inner",enter("inner")+i(9)+ret)))
# Plain nested function inherits current this even with no frame-local owner.
cases.append(fnprog(load_obj("Custom")+call("Outer",1,2)+ret,
    ("Custom::Outer",this_enter("Outer")+member_new("n")+named(2,"n")+i(8)+st(255)+b"\x01"+call("Helper",0,3)+ret),
    ("Helper",enter("Helper")+named(2,"n")+ret)))
# Named global entry can explicitly supply pure owner or null.
for actual in [load_obj("Custom"),null]:
    cases.append(fnprog(actual+call("F",1,3)+ret,("F",this_enter("F")+this_value+ret)))
# GetType preroutes pure value types without script callback/host behavior.
for receiver in [null,i(7),r(1.5),s("x"),empty_array,empty_hash,load_obj("Point"),ref(3,0)]:
    add(receiver+call("GetType",1,2)+ret,gm)
cases.append(fnprog(load_obj("Custom")+call("GetType",1,2)+ret,
    ("Custom::GetType",this_enter("GetType")+i(999)+ret)))
# Ordinary missing receiver/method and null current-this reference paths.
add(call("Missing",0,2)+ret)
add(load_obj("Custom")+call("Missing",1,2)+ret)
add(this_value+ret)
for key in [ref(2,0),named(2,"x")]:
    add(key+ret)
    add(key+i(7)+st(255)+ret)
add(member_new("discard")+ret)
add(member_new("discard",3)+this_value+ret)
# Actual authored pure constructors execute a synchronous continuation, but
# their return is discarded; outer stack/frame/pending continuation survive.
ctor=this_enter("Ctor")+member_new("x")+named(2,"x")+i(7)+st(255)+b"\x01"+i(99)+ret
for main in [load_obj("Custom")+ret,enter("Top")+new_obj("o","Custom")+ref(1,0)+ret,new_obj("discard","Custom",0)+ret,i(42)+load_obj("Custom")+key_element("x")+bytes([12,0])+ret]:
    cases.append(fnprog(main,("Custom::Custom",ctor)))
# Last exact duplicate wins and builtin classes skip authored constructor.
cases.append(fnprog(load_obj("Custom")+ret,("Custom::Custom",this_enter("A")+ret),("Custom::Custom",ctor)))
cases.append(fnprog(load_obj("Point")+ret,("Point::Point",ctor)))
# Nested constructor state reaches shared dictionaries, not caller frame;
# subsequent ordinary call must get its source-visible frame identity.
inner=this_enter("Inner")+named(3,"g")+i(5)+st(255)+ret
outer=this_enter("Outer")+load_obj("Inner")+b"\x01"+named(4,"d")+i(6)+st(255)+ret
cases.append(fnprog(enter("Top")+i(42)+load_obj("Custom")+b"\x01"+call("F",0)+ret,
    ("Custom::Custom",outer),("Inner::Inner",inner),("F",enter("F")+named(3,"g")+named(4,"d")+bytes([12,0])+ret)))
# Failure preserves effects and discards temporary continuation, including
# nested failure with no successful outer instruction before child success.
for body in [bytes([12,0]),this_enter("Ctor")+named(3,"g")+i(7)+st(255)+b"\x01"+bytes([12,0]),load_obj("Inner")+ret]:
    cases.append(fnprog(i(42)+load_obj("Custom")+ret,("Custom::Custom",body),("Inner::Inner",this_enter("Inner")+bytes([12,0]))))
cases.append(fnprog(load_obj("Custom")+ret,("Custom::Custom",load_obj("Custom")+ret)))
# Root and nested loops spend the same synchronous shared budget. These
# complete as ordinary outer-step errors, not a bounded differential loop.
ctor_loop=bytes([6])+struct.pack("<i",-5)
cases.append(fnprog(load_obj("Custom")+ret,("Custom::Custom",ctor_loop)))
cases.append(fnprog(load_obj("Custom")+ret,("Custom::Custom",this_enter("Outer")+load_obj("Inner")+ret),("Inner::Inner",ctor_loop)))
Path("execution.tsv").write_text("".join(b.hex()+"\n" for b in cases))
print("execution",len(cases))

# Separate actual load differential; unlike old immutable admission, this
# executes authored constructors while committing storage in source order.
from generate_storage import cases as base_storage_cases,group
storage_cases=list(base_storage_cases[:67])
ctor=this_enter("Ctor")+member_new("x")+named(2,"x")+ref(3,0)+st(255)+b"\x01"+named(3,"future")+i(99)+st(255)+b"\x01"+named(3,"saved")+this_value+st(255)+ret
for val in [obj("Custom"),array(obj("Custom"),obj("Custom")),array(array(obj("Custom"))),obj("Point")]:
    for lane in [b"global",b"data",b"group"]:
        g=vars(b"global",pairs([("previous",integer(7))]+([("object",val)] if lane==b"global" else [])+[("future",integer(11))]))
        d=vars(b"data",pairs([("object",single(val))] if lane==b"data" else [("group",group(pairs([("a",val),("b",integer(8)),("a",val)]))) ] if lane==b"group" else []))
        storage_cases.append(fnprog(ret,("Custom::Custom",ctor),("Point::Point",ctor),storages=(d,g)))
# Exact duplicate slots and name-map effects preserve independent original
# values; only already appended ordinal slots resolve during construction.
g=vars(b"global",pairs([("previous",integer(7)),("object",obj("Custom")),("previous",integer(11)),("object",obj("Custom"))]))
storage_cases.append(fnprog(ret,("Custom::Custom",ctor),storages=(g,)))
ctor_data=this_enter("Ctor")+member_new("x")+named(2,"x")+ref(4,0)+st(255)+ret
d=vars(b"data",pairs([("previous",single(integer(4))),("object",single(obj("Custom")))]))
storage_cases.append(fnprog(ret,("Custom::Custom",ctor_data),storages=(d,)))
# Prior writes survive a failed constructor; unfinished array/group/slot
# is never inserted, and subsequent authored descriptors never execute.
failed=this_enter("Fail")+named(3,"effect")+i(88)+st(255)+b"\x01"+bytes([12,0])
for val in [obj("Fail"),array(obj("Custom"),obj("Fail")),array(array(obj("Fail")))]:
    for lane in [b"global",b"data",b"group"]:
        g=vars(b"global",pairs([("previous",integer(7))]+([("object",val),("later",integer(11))] if lane==b"global" else [])))
        d=vars(b"data",pairs([("prior",single(integer(4)))]+([("object",single(val)),("later",single(integer(11)))] if lane==b"data" else [("group",group(pairs([("a",obj("Custom")),("b",val)]))), ("later",single(integer(11)))] if lane==b"group" else [])))
        storage_cases.append(fnprog(ret,("Custom::Custom",ctor),("Fail::Fail",failed),storages=(d,g)))
for lane in [3,4]:
    g=vars(b"global",pairs([("previous",integer(7)),("object",obj("Fail")),("later",integer(11))])) if lane==3 else vars(b"global",pairs([("previous",integer(7))]))
    d=vars(b"data",pairs([("previous",single(integer(7))),("object",single(obj("Fail"))),("later",single(integer(11)))])) if lane==4 else vars(b"data",[])
    storage_cases.append(fnprog(ret,("Fail::Fail",this_enter("Fail")+ref(lane,1)+ret),storages=(g,d)))
Path("runtime_storage.tsv").write_text("".join(b.hex()+"\n" for b in storage_cases))
print("runtime_storage",len(storage_cases))

# Actual load→ordered prologues→named entry→synchronous interleave→replacement.
def startprog(pros,funcs,storages=()):
    image=b"";pr=[]; entries=[]
    for body in pros:pr.append(len(image));image+=body
    for n,body in funcs:entries.append((len(image),name(n)));image+=body
    return file(sec(b"image",image)+sec(b"function",table(pr,[0xffffffff],entries))+b"".join(storages))
pro_a=named(3,"g")+i(7)+st(255)+ret
pro_b=named(3,"g")+named(3,"g")+i(2)+bytes([12,0])+st(255)+ret
pro_fail=named(3,"bad")+i(8)+st(255)+b"\x01"+bytes([12,0])
main_body=enter("MainFrame",(4,"n"))+ref(1,0)+named(3,"g")+bytes([12,0])+ret
warm_body=enter("WarmFrame",(4,"n"))+named(3,"g")+ref(1,0)+st(255)+ret
replay_body=enter("ReplayFrame",(4,"n"))+ref(1,0)+ret
warm_ctor=enter("WarmFrame")+load_obj("Custom")+ret
custom_ctor=this_enter("Ctor")+named(3,"nested")+i(9)+st(255)+b"\x01"+ret
ordinary=[("main",main_body),("Warm",warm_body),("Replay",replay_body)]
startup_cases=[]
for pros in [[],[pro_a],[pro_a,pro_b],[pro_a,pro_b,pro_b],[pro_fail],[pro_a,pro_fail,pro_b],[ctor_loop]]:
    startup_cases.append(startprog(pros,ordinary))
for funcs in [ordinary[:1]+ordinary[2:],ordinary[:1]+[("Warm",ctor_loop)]+ordinary[2:],ordinary[:1]+[("Warm",warm_ctor),("Custom::Custom",custom_ctor)]+ordinary[2:],ordinary[1:],ordinary+[("MAIN",enter("ExactMain",(4,"n"))+ref(1,0)+ret)],ordinary+[("main",enter("LastMain",(4,"n"))+ref(1,0)+ret)],ordinary[:2]]:
    startup_cases.append(startprog([pro_a],funcs))
# Constructor-created live storage retained through prologues and main.
startup_cases.append(startprog([pro_a],ordinary+[("Custom::Custom",custom_ctor)],(vars(b"global",pairs([("obj",obj("Custom"))])),)))
Path("startup.tsv").write_text("".join(b.hex()+"\n" for b in startup_cases))
print("startup",len(startup_cases))
