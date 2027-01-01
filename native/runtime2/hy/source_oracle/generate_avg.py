"""Neutral AVG controls and click waits; no game artwork/audio."""
from pathlib import Path
from struct import pack
import random
import sys

body=pack("<H",0x49)*200+pack("<H",0x0f)
name=b"Main"
code=pack("<IHHI",12+len(name)+len(body),len(name),0,len(body))+name+body
header=bytearray(52);header[:4]=b"SR01";header[8:16]=pack("<II",1000,0x12345678)
header[28:52]=pack("<IIIIII",52,len(code),1,52+len(code),0,0)
raw=bytes(header)+code
r=random.Random(927)
cases=[]
for i in range(64):
    commands=["A:1","T:0.03333333333333333:0:1","T:1:1:1","M:1","T:3:0:1","M:0","T:0.1:0:1","S:1","K:1:1:0","K:2:1:0","K:1:0:0","H:0"]
    commands += ["T:1:0:1"]*6+["H:1"]+["T:1:0:1"]*6
    commands += ["K:0:1:0","F:0","K:1:1:0","F:1","K:1:1:1","K:1:1:0","X","K:0:0:0"]
    for _ in range(70):
        typ=r.choice("AASKKFTTTTXM")
        if typ=="K":commands.append(f"K:{r.randrange(3)}:{r.randrange(2)}:{r.randrange(2)}")
        elif typ=="T":commands.append(f"T:{r.choice([0,0.001,1/120,1/60,1/30,0.03,0.04,0.1,0.5])}:{r.randrange(2)}:1")
        elif typ=="X":commands.append("X")
        else:commands.append(f"{typ}:{r.randrange(2)}")
    cases.append("\t".join([raw.hex(),str([0,1,33,100,2000,5000][i%6]),*commands]))
Path(sys.argv[1]).write_text("\n".join(cases)+"\n")
print("HY_AVG_CASES=",len(cases))
