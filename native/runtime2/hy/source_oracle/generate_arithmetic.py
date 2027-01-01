"""Generated SR01 arithmetic programs and independent integer expectations."""
import sys
from struct import pack
from pathlib import Path
MASK=(1<<64)-1
def signed(v): return ((v+(1<<63))&MASK)-(1<<63)
def op(v): return pack('<H',v)
def imm(v): return op(1)+pack('<i',v)
def push64(n): return imm(n>>32)+2*(imm(65536)+op(0x13))+imm((n>>16)&65535)+imm(65536)+op(0x13)+imm(n&65535)+2*op(0x16)
def image(body):
    header=bytearray(52); header[:4]=b'SR01'; header[8:16]=pack('<II',1000,0xf51a3421); header[28:52]=pack('<IIIIII',52,12+len(body),1,64+len(body),0,0); return bytes(header)+pack('<IHHI',12+len(body),0,0,len(body))+body
def oracle(o,a,b):
    q=(abs(a)//abs(b))*(-1 if (a<0)!=(b<0) else 1) if b else 0
    return signed({0x13:a*b,0x14:q,0x15:a-q*b if b else 0,0x16:a+b,0x17:a-b,0x18:a<b,0x19:a<=b,0x1a:a>b,0x1b:a>=b,0x1c:a==b,0x1d:a!=b,0x1e:a!=0 and b!=0,0x1f:a!=0 or b!=0}[o])
values=[0,1,-1,2,-2,-(1<<63),(1<<63)-1,-(1<<31),(1<<31)-1,1<<32,-(1<<32)]; r=0x5851f42d4c957f2d
for _ in range(12):
    r=(r*6364136223846793005+1)&MASK; values.append(signed(r))
lines=[]
for o in range(0x13,0x20):
    for a in values:
        for b in values:
            code=imm(987)+push64(a)+push64(b); pc=12+len(code); body=code+op(o)+op(0x2a)+op(0x2b)+op(0x0f)
            e=oracle(o,a,b); lines.append(f'{image(body).hex()}\t23\t{pc}\t987,{a},{b}\t24\t{pc+2}\t987,{e}\t27\t{pc+8}\t987,{e}\t{e}')
    for b in [None,-7,0,7]:
        n=0 if b is None else 1; code=b'' if b is None else imm(b); pc=12+len(code); e=oracle(o,0,b or 0); lines.append(f'{image(code+op(o)+op(0x0f)).hex()}\t{n}\t{pc}\t{"" if b is None else b}\t{n+1}\t{pc+2}\t{e}\t{n+2}\t{pc+4}\t{e}\t0')
for v in [None,0,-4,4]:
    n=0 if v is None else 1; code=b'' if v is None else imm(v); pc=12+len(code); e=int(not v); lines.append(f'{image(code+op(0x10)+op(0x0f)).hex()}\t{n}\t{pc}\t{"" if v is None else v}\t{n+1}\t{pc+2}\t{e}\t{n+2}\t{pc+4}\t{e}\t0')
Path(sys.argv[1]).write_text('\n'.join(lines)+'\n')
print(len(lines))
