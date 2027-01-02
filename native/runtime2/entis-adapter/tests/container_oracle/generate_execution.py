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
# Pure collection member methods act on live owners. Use only source-valid
# direct Variant equality and int(Variant) domains in this differential.
from generate_storage import value,real,group
arrg=vars(b"global",pairs([("a",array(integer(1),value(1),integer(2),integer(3))), ("empty",array())]))
# Source array members default excess/missing arguments exactly.
for owner in [ref(3,0),ref(3,1),empty_array]:
    for method,args in [("GetLength",[]),("GetLength",[i(99)]),("IsEmpty",[]),("Push",[]),("Pop",[]),("Insert",[]),("Insert",[i(1)]),("Remove",[]),("RemoveAll",[]),("Swap",[]),("Swap",[i(1)]),("Clear",[]),("NoSuchPureMember",[])]:
        add(owner+b"".join(args)+call(method,len(args)+1,2)+ret,arrg)
    for idx in [i(-4),i(0),i(1),i(3),i(4),i(999),r(1.9),r(-1.9),s("2"),s("-2")]:
        for method in ["IsEmpty","Remove","RemoveAll"]:
            add(owner+idx+call(method,2,2)+ret,arrg)
        for target in [i(7),null,s("new")]:
            add(owner+idx+target+call("Insert",3,2)+ret,arrg)
        for count in [i(-1),i(0),i(2),i(10)]:
            add(owner+idx+count+call("Remove",3,2)+ret,arrg)
        for j in [i(-1),i(0),i(2),i(99)]:
            add(owner+idx+j+call("Swap",3,2)+ret,arrg)
    for target in [i(2),r(2.0),null]:
        add(owner+target+call("Find",2,2)+ret,arrg)
        for start in [i(-9),i(0),i(2),i(99),r(1.9),s("2")]:
            add(owner+target+start+call("Find",3,2)+ret,arrg)
    for value_ in [i(8),null,s("new"),load_obj("Point"),empty_hash,empty_array]:
        add(owner+value_+call("Push",2,2)+ret,arrg)
# Retained reference follows mutated owner index, not element identity.
for method,args in [("Insert",[i(0),i(8)]),("Remove",[i(0)]),("Swap",[i(0),i(2)]),("Clear",[])]:
    add(ref(3,0)+element(1)+ref(3,0)+b"".join(args)+call(method,1+len(args),2)+b"\x01"+ret,arrg)
# Structural Find uses strict nested equality; scalar mixed number equality.
nested_find=vars(b"global",pairs([("a",array(array(integer(1)),array(real(1.0)))),("needle",array(real(1.0)))]))
add(ref(3,0)+ref(3,1)+call("Find",2,2)+ret,nested_find)
# Hash tag order, default missing method behavior and exact typed key erase.
hg=vars(b"data",pairs([("h",group(pairs([("a",integer(7)),("b",integer(8)),("c",integer(9))]))), ("empty",group([]))]))
for owner in [ref(4,0),ref(4,1),empty_hash]:
    for method,args in [("GetLength",[]),("GetTagName",[]),("IsEmpty",[]),("Remove",[]),("RemoveAll",[]),("Clear",[]),("NoSuchPureMember",[])]:
        add(owner+b"".join(args)+call(method,1+len(args),2)+ret,hg)
    for idx in [i(-1),i(0),i(1),i(2),i(3),r(1.8),s("2")]:
        add(owner+idx+call("GetTagName",2,2)+ret,hg)
    for key in [s("a"),s("c"),s("not"),i(1)]:
        add(owner+key+call("Remove",2,2)+ret,hg)
add(ref(4,0)+element(1)+i(7)+st(255)+b"\x01"+ref(4,0)+key_element("1")+i(8)+st(255)+b"\x01"+ref(4,0)+i(1)+call("Remove",2,2)+ret,hg)
# Capacity error consumes arguments and leaves the full collection unchanged.
fullg=vars(b"global",pairs([("full",array(*([integer(0)]*65536)))]))
add(ref(3,0)+i(7)+call("Push",2,2)+ret,fullg)
add(ref(3,0)+i(0)+i(7)+call("Insert",3,2)+ret,fullg)
# Distinguish numeric direct equality from structural nested strictness.
int_large=vars(b"global",pairs([("a",array(integer(4294967295)))]))
add(ref(3,0)+r(4294967295.0)+call("Find",2,2)+ret,int_large)
# String methods use Unicode codepoints and actual Godot argument defaults.
from generate_storage import string as dstr
for text_ in ["", "A桜😀éZ", "aaaa", "<null> [1] 7", "零　aßİᾀ"]:
    owner=s(text_)
    for method in ["GetLength","MakeUpper","MakeLower","NoSuchPureMember","Find","Replace","Middle","Left","Right","Char"]:
        add(owner+call(method,1,2)+ret)
    for arg in [s(""),s("桜"),s("😀"),s("́"),s("aa"),i(7),null,empty_array]:
        add(owner+arg+call("Find",2,2)+ret)
        for replacement in [s("X"),s(""),i(2),null]:
            add(owner+arg+replacement+call("Replace",3,2)+ret)
    for idx in [i(-9),i(-2),i(-1),i(0),i(1),i(2),i(6),i(100),r(1.9),s("2")]:
        for method in ["Middle","Left","Right","Char"]:
            add(owner+idx+call(method,2,2)+ret)
        for count in [i(-2),i(-1),i(0),i(2),i(99)]:
            add(owner+idx+count+call("Middle",3,2)+ret)
# All 28 differences between Godot simple mapping and pinned Rust's full
# scalar fallback, plus multi-char expansion/combining and supplementary.
case_chars="ßẞİıΣςσﬃKǰǅＡｚ桜😀"+"".join(chr(c) for a,b in [(0x1f80,0x1f88),(0x1f90,0x1f98),(0x1fa0,0x1fa8)] for c in range(a,b))+"ᾳῃῳ"+"𐐨𐐀"
for method in ["MakeUpper","MakeLower"]:
    add(s(case_chars)+call(method,1,2)+ret)
    for lane in [3,4]:
        gs=vars(b"global",pairs([("s",dstr("aBc"))])) if lane==3 else vars(b"data",pairs([("s",single(dstr("aBc")))]))
        add(ref(lane,0)+ref(lane,0)+call(method,1,2)+b"\x01"+ret,gs)
    add(enter("Top")+new("s",6)+s("aBc")+st(255)+ref(1,0)+call(method,1,2)+b"\x01"+ref(1,0)+ret)
    ga=vars(b"global",pairs([("a",array(dstr("aBc")))]))
    add(ref(3,0)+element(0)+ref(3,0)+element(0)+call(method,1,2)+b"\x01"+ret,ga)
    gh=vars(b"data",pairs([("h",group(pairs([("key",dstr("aBc"))])))]))
    add(ref(4,0)+key_element("key")+ref(4,0)+key_element("key")+call(method,1,2)+b"\x01"+ret,gh)
    go=vars(b"global",pairs([("o",obj("Custom"))]))
    add(ref(3,0)+key_element("key")+s("aBc")+st(255)+b"\x01"+ref(3,0)+key_element("key")+call(method,1,2)+b"\x01"+ref(3,0)+key_element("key")+ret,go)
# Dynamic String.Call passes resolved values and preserves exact source
# duplicate/fallback name rules, including exact non-ASCII function names.
for query in ["F","f","関数"]:
    gs=vars(b"global",pairs([("a",integer(7))]))
    body=enter("Callee",(1,"n"))+ref(1,0)+i(99)+st(255)+ret
    cases.append(fnprog(s(query)+ref(3,0)+call("Call",2,2)+b"\x01"+ref(3,0)+ret,("関数" if query=="関数" else "F",body),storages=(gs,)))
add(s("missing")+call("Call",1,2)+ret)
# Direct case mutation leaves declaration latch intact; upper/lower write
# failure preserves the source's out-of-range duplicate-placeholder ordinal.
gs=vars(b"global",pairs([("s",dstr("aBc"))]))
add(enter("Top")+new("result",6)+ref(3,0)+call("MakeUpper",1,2)+st(255)+ref(1,0)+ret,gs)
add(enter("Top")+new_obj("o","Custom")+ref(1,0)+element(65535)+i(7)+st(255)+b"\x01"+ref(1,0)+key_element("__f_0")+s("aBc")+st(255)+b"\x01"+ref(1,0)+element(65536)+call("MakeUpper",1,2)+ret)
# Qualified pure numeric receiver methods. Integer shifts use signed dwords,
# rotations preserve the source's unusual 64-bit expression.
wide=vars(b"global",pairs([("u32",integer(0xffffffff)),("high",integer(0x80000000))]))
for owner in [i(0),i(1),i(-1),i(7),i(-7),i(2147483647),i(-2147483648),ref(3,0),ref(3,1)]:
    for method in ["Abs","Format","Char","NoSuchPureMember"]:
        add(owner+call(method,1,2)+ret,wide)
    for method in ["ShiftLeft","ShiftRight","TestBit","SetBit","ResetBit","RotateLeft","RotateRight"]:
        add(owner+call(method,1,2)+ret,wide)
        add(owner+i(1)+i(2)+call(method,3,2)+ret,wide)
        for bit in [i(-64),i(-1),i(0),i(1),i(31),i(32),i(63),i(64),i(999),r(1.9),s("-2"),null,empty_array]:
            add(owner+bit+call(method,2,2)+ret,wide)
# Wide runtime integer Char narrows to uint32; Abs source MIN wraps.
min64=i(1)+i(63)+bytes([12,11]);widechar=i(1)+i(32)+bytes([12,11])+i(65)+bytes([12,0])
for method in ["Abs","Char","Format"]:
    add(min64+call(method,1,2)+ret)
    add(widechar+call(method,1,2)+ret)
for cp in [0,1,65,0xd800,0xdfff,0x1f600,0x10ffff,0x110000,-1]:
    add(i(cp)+call("Char",1,2)+ret)
# Direct scalar reference writes, not store declaration latch.
for method in ["ShiftLeft","ShiftRight","SetBit","ResetBit","RotateLeft","RotateRight"]:
    add(ref(3,1)+ref(3,1)+i(1)+call(method,2,2)+b"\x01"+ret,wide)
    add(enter("Top")+new("n",4)+i(7)+st(255)+ref(1,0)+i(1)+call(method,2,2)+b"\x01"+ref(1,0)+ret)
# Raw floating bits avoid GDScript decimal-literal parser artifacts.
real_values=[float("-inf"),-10.0,-2.0,-1.0,-0.0,0.0,0.5,1.0,1.25,2.0,10.0,float("inf"),float("nan"),3.141592653589793,1e-250,1e250]
real_values.extend(struct.unpack("<d",struct.pack("<Q",bits))[0] for bits in [0x7ff8000000000001,0xfff8000000000001,0x7ff0000000000001,0xfff0000000000001,0x0000000000000001,0x8000000000000001])
for x in real_values:
    for method in ["Abs","Sqrt","Sin","Cos","Tan","ASin","ACos","ATan","Log","Pi","NoSuchPureMember"]:
        add(r(x)+call(method,1,2)+ret)
    add(r(x)+call("Power",1,2)+ret)
    for power in [r(-2.5),r(-1.0),r(-0.0),r(0.0),r(1.0),r(2.5),r(float("inf")),r(float("nan")),s("2"),null]:
        add(r(x)+power+call("Power",2,2)+ret)
for x in [-2.5,-1.5,-0.5,-0.0,0.0,0.5,1.5,2.5,1e-250,-1e-250,-9223372036854775808.0,9223372036854774784.0]:
    for method in ["Round","Floor"]:add(r(x)+call(method,1,2)+ret)
# Indexed duplicate placeholder remains readable but mutating numeric method
# reports its own exact source write error; scalar declaration latch survives.
add(enter("Top")+new_obj("o","Custom")+ref(1,0)+element(65535)+i(7)+st(255)+b"\x01"+ref(1,0)+key_element("__f_0")+i(3)+st(255)+b"\x01"+ref(1,0)+element(65536)+i(1)+call("ShiftLeft",2,2)+ret)
add(enter("Top")+new("n",4)+ref(3,1)+i(1)+call("ShiftRight",2,2)+st(255)+ref(1,0)+ret,wide)
# Actual source usage matcher grammar; retaining live capture owner makes
# success/failure and capture order visible in every typed execution receipt.
from itertools import product
mg=vars(b"global",pairs([("captures",array(dstr("old"),integer(7)))]))
def usage_case(text_,usage,capture=ref(3,0)):
    add(s(text_)+s(usage)+capture+call("IsMatchUsage",3,2)+ret,mg)
digit="(<0-9>*)"
# Exhaustive short combinations of source literal/greedy/lazy nodes.
for length in range(3):
    for seq in product(["a","0",digit,"%s"],repeat=length):
        for text_ in ["","a","0","00a","a012b","1234","a\nb","😀a"]:
            usage_case(text_,"".join(seq))
for seq in product(["a","0",digit,"%s"],repeat=3):
    for text_ in ["","a123b","1234x","123a456b"]:
        usage_case(text_,"".join(seq))
for text_,usage in [
    ("abc\ndef","%sdef"),("abc\rdef","%sdef"),("abc\r\ndef","%sdef"),("abc\u0085def","%sdef"),("abc\u2028def","%sdef"),
    ("1234x",digit+digit+"x"),("1234x","%s"+digit+"x"),("1234x",digit+"%s"+digit+"x"),
    ("abc","&"),("&abc","&abc"),("a&b","&a\\&b&"),("a\\b","&a\\\\b&"),("&abc","&abc\\"),
    ("a004xtail","a"+digit+"x"),("😀桜xx","%s桜"),("123a456b",digit+"%s"+digit+"b"),
    ("123a456b","%s"+digit+"%s"+digit+"b"),("&123x","&"+digit+"x"),
    ("(<0-9>*)rest","&(<0-9>*)&"),("%srest","&%s&"),("a\\b","a\\\\b"),
    (".*+?^$[]{}()|\\", "&.*+?^$[]{}()|\\\\&"),("abc","&&"),("abc","\\"),("abc","&\\"),
    ("ID_PAGE_TAG04\\ID_RECmore","&ID_PAGE_TAG&"+digit+"&\\\\ID_REC&"),
]:
    usage_case(text_,usage)
    usage_case(text_,usage,null)
# Default/Variant text arguments and live retained reference capture.
add(s("anything")+call("IsMatchUsage",1,2)+ret)
add(s("<null>rest")+null+ref(3,0)+call("IsMatchUsage",3,2)+ret,mg)
add(s("[1]rest")+i(1)+ref(3,0)+call("IsMatchUsage",3,2)+ret,mg)
add(ref(3,0)+s("x004y")+s("x"+digit+"y")+ref(3,0)+call("IsMatchUsage",3,2)+b"\x01"+ret,mg)
# Pure source global geometry; no sprite/time/filesystem/other host calls.
for mode in [3,5]:
    for args in [[],[null],[null,i(1)],[null,i(1),i(2)],[null,empty_array,empty_hash]]:
        add(b"".join(args)+call("IsHitRect",len(args),mode)+ret)
    for args in [[],[i(7)],[null,empty_hash]]:
        add(b"".join(args)+call("InitRandom",len(args),mode)+ret)
    for bounds in [(i(-2),r(-1.5),s("3"),i(4)),(i(3),i(2),i(-2),i(-1)),(r(float("nan")),i(0),i(3),i(4))]:
        ctor=this_enter("Ctor")+b"".join(named(2,field)+value_+st(255)+b"\x01" for field,value_ in zip(["left","top","right","bottom"],bounds))+ret
        for x in [i(-3),i(-2),i(0),i(2),i(3),r(-1.1),r(float("nan")),r(float("inf")),s("-2")]:
            for y in [r(-1.5),i(-2),i(0),i(3),i(4),s("1"),r(float("nan"))]:
                cases.append(fnprog(load_obj("Box")+x+y+call("IsHitRect",3,mode)+ret,("Box::Box",ctor)))
        # Invalid y cast never runs when x misses the source half-open range.
        cases.append(fnprog(load_obj("Box")+i(99)+null+call("IsHitRect",3,mode)+ret,("Box::Box",ctor)))
    # Script definitions always win before builtin fallback.
    for query in ["IsHitRect","ishitrect","InitRandom"]:
        cases.append(fnprog(call(query,0,mode)+ret,("InitRandom" if query=="InitRandom" else "IsHitRect",enter("Authored")+i(99)+ret)))
# Implicit mode5 class method precedes global pure builtin.
cases.append(fnprog(load_obj("Custom")+call("Outer",1,2)+ret,("Custom::Outer",this_enter("Outer")+call("IsHitRect",0,5)+ret),("Custom::IsHitRect",this_enter("Hit")+i(77)+ret)))
# Builtin Rect uses the same named fields and source half-open edges.
rg=vars(b"global",pairs([("r",obj("Rect"))]))
for x,y in [(0,0),(9,9),(10,9),(9,10),(-1,0)]:
    add(ref(3,0)+key_element("right")+i(10)+st(255)+b"\x01"+ref(3,0)+key_element("bottom")+i(10)+st(255)+b"\x01"+ref(3,0)+i(x)+i(y)+call("IsHitRect",3,3)+ret,rg)
# Null primitive calls do not mutate even reference-backed receiver.
ng=vars(b"global",pairs([("n",value(1))]))
for owner in [null,ref(3,0)]:
    for method in ["IsEmpty","GetLength","Find","Char","Clear","MakeUpper","MakeLower","Middle","Left","Right","Replace","Trim","Missing"]:
        add(owner+call(method,1,2)+ret,ng)
    for method in ["Middle","Left","Right","Find","Char"]:
        for arg in [i(-1),i(0),i(9),s("2")]:add(owner+arg+call(method,2,2)+ret,ng)
    for target in [s("x"),null,i(7)]:
        add(owner+target+s("X")+call("Replace",3,2)+ret,ng)
# Pure object field-based numeric conversion and source Vector2D arithmetic.
def class_fields(class_,fields):
    return (class_+"::"+class_,this_enter("Ctor")+b"".join(named(2,field)+value_+st(255)+b"\x01" for field,value_ in fields)+ret)
for fields in [[],[("value",i(7))],[("x",i(3)),("value",i(7))],[("x",null),("value",i(7))],[("x",s("-0"))],[("x",r(float("nan")))],[("x",empty_array)]]:
    constructor=class_fields("Box",fields)
    for op in [0,1,2,3]:
        for rhs in [i(0),i(7),r(-2.5),null]:
            cases.append(fnprog(load_obj("Box")+rhs+bytes([12,op])+ret,constructor))
            cases.append(fnprog(rhs+load_obj("Box")+bytes([12,op])+ret,constructor))
    cases.append(fnprog(load_obj("Box")+bytes([13,1])+ret,constructor))
    cases.append(fnprog(r(2.0)+load_obj("Box")+call("Power",2,2)+ret,constructor))
# Nested x/value recursion and denominator-zero short circuit.
cases.append(fnprog(load_obj("Outer")+i(1)+bytes([12,0])+ret,class_fields("Outer",[("x",load_obj("Inner"))]),class_fields("Inner",[("value",i(7))])))
add(s("bad numeric")+i(0)+bytes([12,3])+ret)
# Left Vector2D broadcasts scalar or pairs matching-class fields. Missing
# fields are source null and new result bypasses authored constructor.
for fields in [[],[("x",i(3)),("y",r(2.5))],[("x",s("12")),("y",i(7))],[("x",null),("y",r(-0.0))]]:
    constructor=class_fields("Vector2D",fields)
    for op in [0,1,2,3]:
        for rhs in [i(0),i(2),r(-2.5),null,load_obj("Vector2D")]:
            cases.append(fnprog(load_obj("Vector2D")+rhs+bytes([12,op])+ret,constructor))
        # Right vector only follows ordinary scalar float coercion.
        cases.append(fnprog(i(2)+load_obj("Vector2D")+bytes([12,op])+ret,constructor))
# Scalar types and collection fields retain normal recursive operator behavior.
for a,b in [(empty_array,i(3)),(empty_array,empty_array),(s("x"),s("y")),(s("x"),i(7)),(empty_hash,i(7))]:
    cases.append(fnprog(load_obj("Vector2D")+b+bytes([12,0])+ret,class_fields("Vector2D",[("x",a),("y",i(2))])))
# Source pair fields constructed from a live counter; result must not invoke
# the authored constructor a third time.
seed=vars(b"global",pairs([("seed",integer(1))]))
ctor=this_enter("Ctor")+named(2,"x")+ref(3,0)+st(255)+b"\x01"+named(2,"y")+ref(3,0)+i(1)+bytes([12,0])+st(255)+b"\x01"+ref(3,0)+i(1)+st(0)+ret
for op in [0,1,2,3]:
    cases.append(fnprog(load_obj("Vector2D")+load_obj("Vector2D")+bytes([12,op])+ret,("Vector2D::Vector2D",ctor),storages=(seed,)))
# Nested vectors with live owner identity and missing y field.
vg=vars(b"global",pairs([("outer",obj("Vector2D")),("nested",obj("Vector2D"))]))
for op in [0,1,2,3]:
    add(ref(3,1)+key_element("x")+i(5)+st(255)+b"\x01"+ref(3,0)+key_element("x")+ref(3,1)+st(255)+b"\x01"+ref(3,0)+i(2)+bytes([12,op])+ret,vg)
# Compound assignment replaces the source owner while an earlier field
# reference retains the original object, not the freshly allocated result.
add(ref(3,0)+key_element("x")+i(3)+st(255)+b"\x01"+ref(3,0)+key_element("x")+ref(3,0)+i(2)+st(0)+b"\x01"+ret,vg)
# Recursive array concat failure still produces the vector result, with both
# fields evaluated, and reports the source ordinary error after push.
vfull=vars(b"global",pairs([("outer",obj("Vector2D")),("full",array(*([integer(0)]*65536)))]))
add(ref(3,0)+key_element("x")+ref(3,1)+st(255)+b"\x01"+ref(3,0)+i(2)+bytes([12,0])+ret,vfull)
# Source scalar reference keys retain raw key types; arrays use direct int
# coercion, dictionaries distinguish integer/real/string/null key domains.
karr=vars(b"global",pairs([("a",array(integer(7),integer(8),integer(9)))]))
for key in [s("0"),s("1"),s("-1"),s("+2"),s("000000000000000000001"),r(-1.9),r(-0.9),r(-0.0),r(0.0),r(1.9),r(2.9),r(3.0)]:
    add(ref(3,0)+key+bytes([11])+ret,karr)
    add(ref(3,0)+key+bytes([11])+i(5)+st(255)+ret,karr)
for key in ["0","1","-1","+2","000000000000000000001"]:
    add(ref(3,0)+key_element(key)+ret,karr)
    add(ref(3,0)+key_element(key)+i(5)+st(255)+ret,karr)
# Keep a raw coerced index through live owner mutation and reference writes.
add(ref(3,0)+r(1.9)+bytes([11])+ref(3,0)+key_element("0")+i(12)+st(255)+b"\x01"+ret,karr)
kh=vars(b"global",pairs([("h",value(3)),("other",value(3))]))
raw_nan=[0x7ff8000000000001,0xfff8000000000001,0x7ff0000000000001]
knans=[r(struct.unpack("<d",struct.pack("<Q",bits))[0]) for bits in raw_nan]
keys=[i(0),i(1),s("1"),null,r(1.0),r(1.5),r(-0.0),r(0.0),r(float("inf")),r(float("-inf"))]+knans
for key in keys:
    add(ref(3,0)+key+bytes([11])+i(5)+st(255)+ret,kh)
    add(ref(3,0)+key+bytes([11])+ret,kh)
    add(ref(3,0)+key+bytes([11])+i(5)+st(255)+b"\x01"+ref(3,0)+key+call("Remove",2,2)+b"\x01"+ref(3,0)+ret,kh)
for a,b in [(i(1),r(1.0)),(i(0),r(-0.0)),(r(-0.0),r(0.0)),(r(0.0),r(-0.0)),(knans[0],knans[1]),(knans[1],knans[2]),(null,s("<null>"))]:
    add(ref(3,0)+a+bytes([11])+i(7)+st(255)+b"\x01"+ref(3,0)+b+bytes([11])+i(8)+st(255)+b"\x01"+ref(3,0)+a+bytes([11])+ret,kh)
    add(ref(3,0)+a+bytes([11])+i(7)+st(255)+b"\x01"+ref(3,1)+b+bytes([11])+i(7)+st(255)+b"\x01"+ref(3,0)+ref(3,1)+bytes([14,1])+ret,kh)
# Null key text and direct null-key immediate variants without unused bytes.
add(ref(3,0)+null+bytes([11])+i(7)+st(255)+b"\x01"+ref(3,0)+i(0)+call("GetTagName",2,2)+ret,kh)
add(ref(3,0)+null+bytes([11])+i(7)+st(255)+b"\x01"+s("hash:")+ref(3,0)+bytes([12,0])+ret,kh)
for kind in [1,2,3]:
    add(ref(3,0)+bytes([10,kind])+i(7)+st(255)+ret,kh)
    add(null+bytes([10,kind])+ret)
    add(null+bytes([10,kind])+i(7)+st(255)+ret)
    add(load_obj("Box")+bytes([10,kind])+i(7)+st(255)+ret)
    add(enter("Top")+new("<null>",4)+i(7)+st(255)+bytes([2,1,kind])+ret)
    for lane,section in [(3,vars(b"global",pairs([("<null>",integer(7))]))),(4,vars(b"data",pairs([("<null>",single(integer(7)))])))]:
        add(bytes([2,lane,kind])+ret,section)
    if kind!=1:
        cases.append(fnprog(load_obj("Box")+call("F",1,2)+ret,("Box::F",this_enter("F")+bytes([2,2,kind])+i(7)+st(255)+ret)))
for key in [null,r(1.0),s("x")]:
    add(null+key+bytes([11])+ret)
    add(null+key+bytes([11])+i(7)+st(255)+ret)
add(load_obj("Box")+null+bytes([11])+i(7)+st(255)+ret)
# Named object <null> and raw null key are the same source field.
ko=vars(b"global",pairs([("o",obj("Box"))]))
add(ref(3,0)+null+bytes([11])+i(7)+st(255)+b"\x01"+ref(3,0)+key_element("<null>")+ret,ko)
# Exact Unicode lower-map dispatch: exact match beats lowercase collision,
# last duplicate and last lowercase collision win independently. The source
# does not normalize or perform expanding/contextual Unicode case folding.
for a,b,q in [("É","é","é"),("ÉX","éx","Éx"),("İX","ix","Ix"),("ΣX","σx","σX"),("ẞX","ßx","ẞx"),("𐐀X","𐐨x","𐐀x"),("KX","kx","Kx"),("ＡX","ａx","Ａx"),("桜X","桜x","桜x")]:
    fs=((a,enter("First")+i(1)+ret),(a,enter("ExactLast")+i(2)+ret),(b,enter("FoldLast")+i(3)+ret))
    for query in [a,b,q]:
        for mode in [3,5]:
            cases.append(fnprog(call(query,0,mode)+ret,*fs))
        cases.append(fnprog(s(query)+call("Call",1,2)+ret,*fs))
for query in ["SS", "ς", "e\u0301", "i\u0307"]:
    cases.append(fnprog(s(query)+call("Call",1,2)+ret,("ß",enter("F")+i(1)+ret),("Σ",enter("F")+i(2)+ret),("é",enter("F")+i(3)+ret),("İ",enter("F")+i(4)+ret)))
for query in ["ÉX","éx","Éx"]:
    fs=(("Box::ÉX",this_enter("First")+i(1)+ret),("Box::ÉX",this_enter("ExactLast")+i(2)+ret),("box::éx",this_enter("FoldLast")+i(3)+ret))
    cases.append(fnprog(load_obj("Box")+call(query,1,2)+ret,*fs))
    # Mode5 exact current-this only; folded fallback applies to global name.
    cases.append(fnprog(load_obj("Box")+call("Outer",1,2)+ret,("Box::Outer",this_enter("Outer")+call(query,0,5)+ret),*fs,("éx",enter("Global")+i(4)+ret)))
# Real text bounded exact dyadic values and source special strings. Test
# every admitted consumer, including retained hash key bits versus text.
format_reals=[0.0,-0.0,1.0,-1.0,-2.5,1.0/256.0,-1.0/256.0,1048576.0,-1048576.0,-1048575.99609375,1048575.99609375,float("inf"),float("-inf"),float("nan")]
format_reals.extend(struct.unpack("<d",struct.pack("<Q",bits))[0] for bits in [0x7ff8000000000001,0xfff8000000000001,0x7ff0000000000001,0xfff0000000000001])
format_reals.extend((n-32)/256 for n in range(64))
format_reals.extend((((n*2654435761)&0x1fffffff)-0x10000000)/256 for n in range(32))
for real_ in format_reals:
    rv=r(real_)
    add(s("x")+rv+bytes([12,0])+ret)
    add(rv+s("x")+bytes([12,0])+ret)
    add(s("")+rv+st(255)+ret)
    add(s("x")+empty_array+rv+bytes([12,0,12,0])+ret)
    add(s("0")+rv+bytes([14,2])+ret)
    add(rv+s("0")+bytes([14,5])+ret)
    add(rv+throw(7,1)+ret)
    # Explicit raw real key stays distinct from integer and textual key.
    add(ref(3,0)+rv+bytes([11])+i(7)+st(255)+b"\x01"+ref(3,0)+i(0)+call("GetTagName",2,2)+ret,kh)
    add(ref(3,0)+rv+bytes([11])+rv+st(255)+b"\x01"+s("hash:")+ref(3,0)+bytes([12,0])+ret,kh)
    add(s("abc")+rv+s("!") +call("Replace",3,2)+ret)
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


# Actual source host redraw request lifecycle. For every base fixture repeat
# three schedules: open throughout, retire before first step, retire before
# step 3. Storage constructors execute before the first external retirement.
window_cases=[]
wg=vars(b"global",pairs([("previous",integer(7))]))
def window_case(src):
    window_cases.extend([src,src,src])
for mode in [3,5]:
    for method in ["UpdateWindow","Window::UpdateWindow"]:
        for actual in [b"",i(7),s("ignored"),null,empty_array,ref(3,0)]:
            window_case(fnprog(actual+call(method,int(bool(actual)),mode)+b"\x01"+call("UpdateWindow",0,3)+b"\x01"+call("Window::UpdateWindow",0,5)+ret,storages=(wg,)))
        # Authored case-fallback retains precedence over host method.
        window_case(fnprog(call(method,0,mode)+ret,(method.lower(),enter("Authored")+i(7)+ret)))
        # A call whose arguments are missing must not invoke host.
        window_case(fnprog(call(method,1,mode)+ret))
        # Caller stack and global writes survive an actual redraw request.
        window_case(fnprog(ref(3,0)+call(method,0,mode)+st(255)+ret,storages=(wg,)))
# Actual implicit method precedence and global alias in nested frames.
for query in ["UpdateWindow","Window::UpdateWindow"]:
    window_case(fnprog(load_obj("Box")+call("Outer",1,2)+ret,("Box::Outer",this_enter("Outer")+call(query,0,5)+ret),("Box::"+query,this_enter("Inner")+i(8)+ret)))
    window_case(fnprog(load_obj("Box")+call("Outer",1,2)+ret,("Box::Outer",this_enter("Outer")+call(query,0,5)+ret)))
    ctor=("Box::Box",this_enter("Ctor")+call(query,0,3)+ret)
    window_case(fnprog(call(query,0,3)+ret,ctor,storages=(vars(b"global",pairs([("box",obj("Box"))])),)))
    window_case(fnprog(load_obj("Box")+b"\x01"+call(query,0,3)+ret,ctor))
Path("window_updates.tsv").write_text("".join(b.hex()+"\n" for b in window_cases))
print("window_updates",len(window_cases))


# Actual retained scene host methods, with no images/media/forms or input.
scene_cases=[]
scene_storage=vars(b"global",pairs([("w",obj("Window")),("a",obj("Sprite")),("b",obj("SuperSprite")),("c",obj("MovieSprite")),("w2",obj("Window"))]))
def sc(receiver,method,*args):return ref(3,receiver)+b"".join(args)+call(method,len(args)+1,2)+b"\x01"
def scene_case(body,storage=scene_storage,funcs=()):
    scene_cases.append(fnprog(body+ret,*funcs,storages=(storage,)))
for z in [-5,0,7]:
    for owner in [0,1,4]:
        for child in [1,2,3]:
            scene_case(sc(owner,"AddSprite",i(z),ref(3,child))+sc(owner,"AddSprite",i(z+1),ref(3,child))+sc(owner,"DetachSprite",ref(3,child)))
            scene_case(sc(owner,"AddSprite",i(z),ref(3,child))+sc(owner,"DetachAllSprite"))
for v in [-999,-1,0,1,255,256,999]:
    scene_case(sc(1,"SetVisible",i(v))+sc(1,"SetTransparency",i(v))+ref(3,1)+call("GetTransparency",1,2))
    scene_case(sc(1,"SetVisible",i(v))+ref(3,1)+call("IsVisible",1,2))
for path in ["","\\","missing","a\\b"]:
    scene_case(sc(1,"SetTransparency",i(111),s(path))+ref(3,1)+call("GetTransparency",1,2))
scene_case(sc(0,"AddSprite",i(1),ref(3,1))+sc(0,"AddSprite",i(2),ref(3,2))+sc(0,"AddSprite",i(9),ref(3,1))+sc(1,"AddSprite",i(5),ref(3,2))+sc(2,"AddSprite",i(100),ref(3,1))+sc(4,"AddSprite",i(3),ref(3,2)))
scene_case(sc(1,"AddSprite",i(4),ref(3,2))+sc(2,"AddSprite",i(6),ref(3,3))+sc(3,"AddSprite",i(8),ref(3,1))+sc(4,"AddSprite",i(10),ref(3,2)))
scene_case(sc(0,"AddSprite",i(4),ref(3,1))+sc(4,"AddSprite",i(3),ref(3,1))+sc(0,"DetachSprite",ref(3,1))+sc(4,"DetachAllSprite"))
scene_case(sc(0,"UpdateWindow")+sc(4,"Refresh")+sc(0,"Refresh")+call("UpdateWindow",0,3)+b"\x01"+ref(3,1)+call("GetType",1,2))
for class_ in ["Window","Sprite","SuperSprite","MessageSprite","MovieSprite"]:
    scene_case(load_obj(class_)+call("GetType",1,2))
# Weak-root drop versus retained child ownership. Initial slots hold null,
# so assigning a new handle creates the only live script owner.
scene_null=vars(b"global",pairs([("w",value(1)),("a",value(1)),("b",value(1))]))
def assign(n,x):return ref(3,n)+x+st(255)+b"\x01"
base=assign(0,load_obj("Window"))+assign(1,load_obj("Sprite"))+assign(2,load_obj("Sprite"))
scene_case(base+sc(0,"AddSprite",i(1),ref(3,1))+assign(1,null),scene_null)
scene_case(base+sc(0,"AddSprite",i(1),ref(3,1))+sc(1,"AddSprite",i(3),ref(3,2))+assign(2,null)+assign(1,null),scene_null)
scene_case(base+sc(1,"AddSprite",i(3),ref(3,2))+assign(2,null)+sc(1,"DetachAllSprite"),scene_null)
scene_case(base+sc(0,"AddSprite",i(1),ref(3,1))+assign(0,null)+ref(3,1)+call("GetType",1,2),scene_null)
scene_case(base+sc(0,"AddSprite",i(1),ref(3,1))+assign(0,null)+assign(0,load_obj("Window"))+sc(0,"AddSprite",i(2),ref(3,1)),scene_null)
# Type-1 formal referencing a source host RefCounted resolves to an owner,
# not a raw variable reference. Return and equality preserve object identity.
scene_case(ref(3,1)+call("F",1,3)+ref(3,1)+bytes([14,1]),funcs=(("F",enter("F",(1,"v"))+ref(1,0)+ret),))
# Source direct Variant equality supports both mixed RefCounted object
# categories; the mismatched owner is false, then Find continues normally.
mixed_storage=vars(b"global",pairs([("host",obj("Sprite")),("pure",obj("Box")),("other",obj("Window"))]))
for x,y,target in [(0,1,1),(1,0,0),(0,1,2),(1,0,2),(0,1,0),(1,0,1)]:
    scene_case(empty_array+ref(3,x)+bytes([12,0])+ref(3,y)+bytes([12,0])+ref(3,target)+call("Find",2,2),mixed_storage)
Path("host_scene.tsv").write_text("".join(b.hex()+"\n" for b in scene_cases))
print("host_scene",len(scene_cases))

# Blank sprite source geometry and full Window.readback_bitmap pixel oracle.
# Qualified authored fills, integer translation, inherited opacity and
# generated blank/opaque-cell bitmap ownership in this projection slice.
geometry_cases=[]
def geo_case(body):
    geometry_cases.append(fnprog(body+ret,storages=(scene_storage,)))
def display(w,h,window=0):
    return sc(window,"CreateDisplay",i(0),i(0),i(w),i(h))
def blank(sprite,w,h,rgb,x,y,enable=-1,visible=-1):
    return sc(sprite,"CreateSprite",i(0x04000001),i(w),i(h))+sc(sprite,"SetBackColor",i(rgb),i(enable))+sc(sprite,"MovePosition",i(x),i(y))+sc(sprite,"SetVisible",i(visible))
for w,h in [(0,-5),(1,1),(3,4),(12,8)]:
    for x,y in [(0,0),(-2,-1),(8,7)]:
        geo_case(display(10,8)+blank(1,w,h,0x123456,x,y)+sc(0,"AddSprite",i(1),ref(3,1))+sc(0,"Refresh"))
# No implicit backdrop from a blank image; authored enable controls pixels.
for enabled in [0,-1]:
    geo_case(display(9,7)+blank(1,6,5,-1,2,1,enabled)+sc(0,"AddSprite",i(1),ref(3,1))+sc(0,"UpdateWindow"))
geo_case(display(9,7)+sc(1,"CreateSprite")+sc(1,"SetVisible",i(1))+sc(0,"AddSprite",i(0),ref(3,1))+sc(0,"Refresh"))
# The source preserves an earlier valid bitmap owner on ordinary rejection.
geo_case(display(9,7)+blank(1,3,2,0x112233,1,2)+sc(1,"CreateSprite",i(0),i(16777217),i(1))+sc(0,"AddSprite",i(0),ref(3,1))+sc(0,"Refresh"))
for za,zb in [(0,0),(3,1),(1,3),(-1,-2)]:
    geo_case(display(10,8)+blank(1,6,5,0xff0000,1,1)+blank(2,5,4,0x00ff00,3,2)+sc(0,"AddSprite",i(za),ref(3,1))+sc(0,"AddSprite",i(zb),ref(3,2))+sc(0,"Refresh"))
# Parent/child translation, no parent clipping, hidden ancestors.
for hide in ["none","visible","transparent"]:
    state=sc(1,"SetVisible",i(0)) if hide=="visible" else sc(1,"SetTransparency",i(256)) if hide=="transparent" else b""
    geo_case(display(12,9)+blank(1,2,2,0x444444,3,2)+blank(2,5,4,0x1122aa,1,-1)+sc(1,"AddSprite",i(0),ref(3,2))+sc(0,"AddSprite",i(0),ref(3,1))+state+sc(0,"Refresh"))
# Multiple legitimate redraw revisions, changes and blank state preservation.
geo_case(display(10,8)+blank(1,3,3,0xff0000,1,1)+sc(0,"AddSprite",i(0),ref(3,1))+sc(0,"Refresh")+sc(1,"SetPos",i(5),i(2))+sc(0,"Refresh")+sc(1,"SetBackColor",i(0),i(0))+sc(0,"Refresh"))
geo_case(display(10,8)+blank(1,3,3,0x111111,0,0)+sc(0,"AddSprite",i(0),ref(3,1))+sc(0,"Refresh")+sc(0,"ChangeDisplaySize",i(-1),i(5))+sc(0,"Refresh")+sc(0,"ChangeDisplaySize",i(5),i(4))+sc(0,"Refresh"))
geo_case(display(0,8)+sc(0,"Refresh"))
geo_case(display(6,5)+blank(1,3,3,0x99aabb,0,0)+sc(0,"AddSprite",i(0),ref(3,1))+sc(0,"Refresh")+sc(0,"DetachAllSprite")+sc(0,"Refresh"))
# Exact inherited opacity and per-layer quantization. Single-pixel ties
# are source-generated real Color.blend cases where rational/FMA differs.
for n in [1,2,3,16,64,127,128,129,192,254,255]:
    geo_case(display(6,5)+blank(1,4,3,0xb97705,1,1)+sc(1,"SetTransparency",i(256-n))+sc(0,"AddSprite",i(0),ref(3,1))+sc(0,"Refresh"))
for dst,da,src,n in [(0x2cb14d,57,0x9b7a44,16),(0xb189d2,21,0x5c7745,18),(0x5d6263,51,0x1800c1,160),(0x9b2e1a,17,0x3e1378,64),(0xa0d041,31,0x7f4b86,4),(0x888c7f,255,0x47462f,120)]:
    back_n=da if da<=128 else da+1
    geo_case(display(1,1)+blank(1,1,1,dst,0,0)+sc(1,"SetTransparency",i(256-back_n))+blank(2,1,1,src,0,0)+sc(2,"SetTransparency",i(256-n))+sc(0,"AddSprite",i(2),ref(3,1))+sc(0,"AddSprite",i(1),ref(3,2))+sc(0,"Refresh"))
for parent_alpha,child_alpha in [(128,128),(127,129),(255,1),(1,255),(64,192),(17,133)]:
    geo_case(display(10,8)+blank(1,5,4,0xff00a0,1,1)+sc(1,"SetTransparency",i(256-parent_alpha))+blank(2,4,4,0x1097ff,2,1)+sc(2,"SetTransparency",i(256-child_alpha))+sc(1,"AddSprite",i(0),ref(3,2))+sc(0,"AddSprite",i(0),ref(3,1))+sc(0,"Refresh"))
# A transparent blank parent with a partially transparent inherited child
# contributes no invented backdrop itself.
geo_case(display(8,7)+blank(1,4,4,0xabcdef,0,0,0)+sc(1,"SetTransparency",i(63))+blank(2,3,3,0x654321,2,2)+sc(2,"SetTransparency",i(89))+sc(1,"AddSprite",i(0),ref(3,2))+sc(0,"AddSprite",i(0),ref(3,1))+sc(0,"Refresh"))
# Authored bitmap replacement, not backdrop blending. Rect source fields
# and clipped/nonpositive-area fallback; only opaque/fully transparent alpha.
fill_storage=vars(b"global",pairs([("w",obj("Window")),("a",obj("Sprite")),("b",obj("SuperSprite")),("c",obj("MovieSprite")),("w2",obj("Window")),("r",obj("Rect"))]))
def fill_case(body):
    geometry_cases.append(fnprog(body+ret,storages=(fill_storage,)))
def set_rect(l,t,r,b):
    return b"".join(ref(3,5)+key_element(k)+i(v)+st(255)+b"\x01" for k,v in zip(("left","top","right","bottom"),(l,t,r,b)))
def fill(color,trans=0,rect=null):
    return sc(1,"FillRect",rect,i(color),i(trans),i(99))
base_fill=display(8,7)+blank(1,6,5,0x112233,1,1,0)+sc(0,"AddSprite",i(0),ref(3,1))
fill_case(base_fill+fill(0xabcdef)+sc(0,"Refresh"))
for rect in [(-2,-1,3,2),(1,1,4,4),(4,3,10,10),(12,12,14,14),(1,1,1,3),(3,3,1,1)]:
    for trans in [0,256]:
        fill_case(base_fill+fill(0x0102fe)+set_rect(*rect)+fill(0x9b3145,trans,ref(3,5))+sc(0,"Refresh"))
# Source bitmap above backdrop but before children. Clear leaves backdrop;
# opaque overwritten cells only contribute once under inherited opacity.
for n in [1,64,128,255,256]:
    fill_case(display(8,7)+blank(1,6,5,0x112233,1,1)+sc(1,"SetTransparency",i(256-n))+sc(0,"AddSprite",i(0),ref(3,1))+fill(0xaabbcc)+set_rect(1,1,5,4)+fill(0x997733,256,ref(3,5))+set_rect(2,0,4,5)+fill(0xd41137,0,ref(3,5))+sc(0,"Refresh"))
fill_case(base_fill+fill(0x123456)+sc(1,"CreateSprite",i(0),i(6),i(5))+sc(0,"Refresh"))
fill_case(base_fill+fill(0x123456)+sc(1,"CreateSprite",i(0),i(16777217),i(1))+sc(0,"Refresh"))
fill_case(display(8,7)+fill(0x123456)+sc(1,"SetVisible",i(1))+sc(0,"AddSprite",i(0),ref(3,1))+sc(0,"Refresh"))
# Real RGBA8 stored alpha from FillRect, distinct from inherited opacity.
# Replacing existing bitmap cells must not composite the fill twice.
fill_case(display(8,7)+blank(1,6,5,0x112233,1,1)+sc(1,"SetTransparency",i(75))+sc(0,"AddSprite",i(0),ref(3,1))+fill(0xaabbcc,91)+set_rect(1,1,5,4)+fill(0x997733,256,ref(3,5))+set_rect(2,0,4,5)+fill(0xd41137,129,ref(3,5))+sc(0,"Refresh"))
for trans in [1,2,17,63,64,127,128,129,192,254,255]:
    for inherited in [1,127,256]:
        fill_case(base_fill+fill(0x31a7c3,trans)+sc(1,"SetTransparency",i(256-inherited))+sc(0,"Refresh"))
    fill_case(display(8,7)+blank(1,6,5,0x112233,1,1)+sc(0,"AddSprite",i(2),ref(3,1))+fill(0x31a7c3,trans)+set_rect(-1,-1,4,4)+fill(0x653823,129,ref(3,5))+sc(0,"Refresh"))
fill_case(display(8,7)+blank(1,6,5,0x112233,1,1)+sc(1,"SetTransparency",i(111))+blank(2,4,3,0x243512,0,0)+sc(2,"FillRect",null,i(0x4989ac),i(133))+sc(2,"SetTransparency",i(137))+sc(1,"AddSprite",i(0),ref(3,2))+sc(0,"AddSprite",i(0),ref(3,1))+fill(0xaabbcc,91)+sc(0,"Refresh"))
Path("host_geometry.tsv").write_text("".join(b.hex()+"\n" for b in geometry_cases))
print("host_geometry",len(geometry_cases))

# Neutral actual named entry lifecycle fixture. The old source main calls
# Start and Advance twice; the native window owner invokes the same named
# bodies separately on actual acquired target/confirm events.
owner_storage=vars(b"global",pairs([("w",obj("Window")),("a",obj("Sprite")),("stage",integer(0))]))
owner_start=enter("Start")+display(8,6)+sc(1,"CreateSprite",i(0x04000001),i(6),i(4))+sc(1,"MovePosition",i(1),i(1))+sc(1,"SetVisible",i(1))+sc(1,"FillRect",null,i(0x903020),i(0))+sc(0,"AddSprite",i(0),ref(3,1))+sc(0,"Refresh")+ref(3,2)+ret
owner_advance=enter("Advance")+ref(3,2)+i(1)+st(0)+b"\x01"+sc(1,"FillRect",null,i(0x205060)+ref(3,2)+i(0x101000)+bytes([12,2])+bytes([12,0]),i(0))+sc(0,"Refresh")+ref(3,2)+ret
owner_main=call("Start",0)+b"\x01"+call("Advance",0)+b"\x01"+call("Advance",0)+ret
owner_scene=fnprog(owner_main,("Start",owner_start),("Advance",owner_advance),storages=(owner_storage,))
Path("native_owner_geometry.tsv").write_text(owner_scene.hex()+"\n")
