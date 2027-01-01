import random, struct
r=random.Random(221601)
cases=[]
def add(b,c=-1): cases.append((c, bytes(b)))
def prefixes(b):
    for n in range(1,len(b)+1): add(b[:n])
def i32(n): return struct.pack('<i',n)
def s(t): return i32(len(t.encode('utf-16le'))//2)+t.encode('utf-16le')
def ref(n): return i32(-2147483648)+i32(n)
add(b'')
for x in range(256): add([x])
for op in [1,5,11,3,9,12,13,14]: prefixes(bytes([op,255]) if op not in [1,5,11] else bytes([op]))
for mode in range(7):
    for t in range(9):
        imm = {0:s("Class"),4:i32(-42),5:struct.pack('<d',1.25),6:s("桜光")}.get(t,b'')
        prefixes(bytes([2,mode,t])+imm)
        prefixes(bytes([10,t])+imm)
        prefixes(bytes([0,mode,t])+(s("Class") if t==0 else b'')+s("Name"))
    for n in [-1,0,1,4096,4097,2147483647]:
        prefixes(bytes([8,mode])+i32(n)+s("call")+(b'\xff\xff' if mode==0 else b''))
for n in [-2,-1,0,1,4097]:
    prefixes(bytes([4])+s("enter")+i32(n)+(bytes([255])+i32(0)+bytes([5]) if n==-1 else (bytes([0])+s("Class")+s("param") if n==1 else b'')))
for t in [-2,-1,0,1,16,65537]:
    prefixes(bytes([10,6])+i32(t)+(b'a\x00'*t if 0<=t<=16 else b''))
for idx in [-1,0,1,2147483647]:
    for count in [-1,0,1,2]: add(bytes([2,0,6])+ref(idx),count)
for op in [6,7]:
    for delta in [-7,-6,-5,-4,0,1,2,2147483647,-2147483648]:
        prefixes(bytes([op])+(bytes([255]) if op==7 else b'')+i32(delta)+bytes([5]))
for _ in range(5000):
    b=bytes(r.randrange(256) for _ in range(r.randrange(1,50)))
    add(b,r.choice([-1,0,1,2]))
add(bytes([5])*10001)
with open('cases.tsv','w') as f:
    for count,b in cases: print(count,b.hex(),sep='\t',file=f)
print(len(cases))
