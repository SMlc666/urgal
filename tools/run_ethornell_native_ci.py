#!/usr/bin/env python3
"""Exercise real production native Ethornell with only authored ARC20/BP controls."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import queue
import threading
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
TONE = ROOT / "third_party/ethornell-rs/crates/ethornell-vm/testdata/sine-440hz-10007-frames.ogg"
TONE_SHA = "2fffea1406534113711883b13680a38218a3ee9d61d1ef34ebd42a3496914e99"
WINDOWS_FONT_SHA = "68a3fc98800b2a27b371f2fb79991daf3633bd89309d4ffaa6946fd587f375b5"
PASS = "ETHORNELL_NORMAL_LAUNCH=PASS"
GPU_PASS = "ETHORNELL_NORMAL_GPU_LAUNCH=PASS"
TIMED_PORTABLE_ARC_SHA = "accd004b88ae2838505c5c8feb81e8287459676ef8dbcd47ea9602d324c1e620"
TIMED_NATIVE_ARC_SHA = "7a6a7973d259ad489a25646c68627ec165458961c11828cc9e1b7acb008d49cc"
TIMED_DIRTY = [1, 3, 4, 5, 6, 7, 8, 9, 10, 12]
TIMED_FRAME_BYTES = 800 * 600 * 4
WINDOWS = os.name == "nt"


def write_backmsc_reference(directory: Path) -> None:
    """Independent analytic tile intersection oracle; no engine/shader output."""
    colors = [(255,253,199),(17,211,93),(90,3,241),(255,35,99),
              (7,150,64),(201,120,5),(111,111,199),(251,19,37),
              (11,239,201),(61,79,200),(230,125,27),(4,93,117)]
    front, back = colors, colors[::-1]
    lower = (80,180,50)
    changed_back = [(220,170,10)] * 12
    changed_front = [(20,160,80)] * 12
    # One actual VM configuration per independently expected dirty frame.
    # An unlinked source replacement at tick32 has no submission.
    phases = [
        (1,0,False,None,front), (2,31,False,None,front),
        (4,256,False,None,front), (6,31,True,None,front),
        (8,255,True,None,front), (10,256,True,None,front),
        (12,27,False,back,front), (14,128,True,back,front),
        (16,255,True,front,front), (18,64,True,0,front),
        (20,64,True,255,front), (22,256,False,back,front),
        (24,27,True,back,front), (26,27,True,"stale",front),
        (28,27,True,changed_back,front), (30,27,True,None,front),
        (34,0,False,None,"black"), (36,0,False,None,"disabled"),
        (38,0,False,None,"black"), (40,0,False,None,changed_front),
    ]
    width, height = 800, 600
    def pixels(rgb):
        return bytes((*rgb,255)) * (width*height)
    def fill(out, x, y, w, h, rgb):
        row = bytes((*rgb,255)) * w
        for yy in range(y,y+h):
            start=(yy*width+x)*4
            out[start:start+len(row)]=row
    def native_color(palette, x, y, w, h, average):
        if not average:
            return palette[(y//200)*4+x//200]
        # Intersections with original authored constant tiles, independent
        # of per-texel GPU accumulation or CPU capture output.
        coefficient=lambda n:min(65535,65536//n+1)
        hx=coefficient(w); hy=coefficient(h)
        result=[]
        for channel in range(3):
            vertical=0
            for tr in range(3):
                rows=max(0,min(y+h,(tr+1)*200)-max(y,tr*200))
                if rows==0: continue
                total=sum(max(0,min(x+w,(tc+1)*200)-max(x,tc*200))*palette[tr*4+tc][channel] for tc in range(4))
                vertical+=rows*(((total%65536+1)*hx+1)//65536)
            result.append(((min(vertical,32767)+1)*hy+1)//65536)
        return result
    def apply(out,palette,level,average,k):
        if k==256: return
        if level==0 and k==0:
            for i,rgb in enumerate(palette):
                fill(out,(i%4)*200,(i//4)*200,200,200,rgb)
            return
        step=level+1
        for y in range(0,height,step):
            h=min(step,height-y)
            for x in range(0,width,step):
                w=min(step,width-x)
                color=native_color(palette,x,y,w,h,average)
                if k==0:
                    fill(out,x,y,w,h,[min(255,v) for v in color])
                    continue
                weight=k//2 if level==0 else k
                denominator=128 if level==0 else 256
                lookup=[bytes(min(255,max(0,v+(d-v)*weight//denominator)) for d in range(256)) for v in color]
                for yy in range(y,y+h):
                    start=(yy*width+x)*4
                    end=start+w*4
                    for ch in range(3):
                        out[start+ch:end:4]=out[start+ch:end:4].translate(lookup[ch])
    directory.mkdir()
    cases=[]
    for index,(tick,level,average,second,primary) in enumerate(phases):
        output=bytearray(pixels(lower))
        if primary=="black":
            output[:]=pixels((0,0,0))
        elif primary!="disabled":
            if type(second) is int:
                output[:]=pixels((second,second,second))
            elif isinstance(second,list):
                apply(output,second,256-level,average,0)
            apply(output,primary,level,average,level if second is not None else 0)
        name=f"frame-{index+1}.rgba"
        (directory/name).write_bytes(output)
        cases.append({"file":name,"tick":tick})
    (directory/"manifest.json").write_text(json.dumps({"schema":"ethornell.native-backmsc-tile-oracle.v1",
        "width":width,"height":height,"cases":cases}),encoding="utf-8")


def write_backdst_reference(directory: Path) -> None:
    """Analytic authored tile/map oracle independent of resident executor."""
    colors = [(255,253,199),(17,211,93),(90,3,241),(255,35,99),
              (7,150,64),(201,120,5),(111,111,199),(251,19,37),
              (11,239,201),(61,79,200),(230,125,27),(4,93,117)]
    a,b,c,d=(-2,1,801,599),(3,-2,799,603),(2,-3,805,597),(-5,4,797,605)
    cases = [(1,0,None,None,False),(3,1,a,None,False),(5,27,a,None,False),
             (7,256,a,None,False),(9,256,a,None,True),(11,128,a,None,True),
             (13,256,a,None,True),(15,27,a,b,True),(17,256,b,None,True),
             (21,256,d,None,True),(23,128,c,d,True),(25,128,c,d,False),
             (27,256,d,None,False),(29,0,"black",None,False),(31,256,c,None,False),
             (33,255,c,d,True),(35,0,"black",None,False)]
    def s16(x): return (x+32768)%65536-32768
    def delta(index,axis,p,first,second,linear):
        if first is None: return 0
        n=(800,600)[axis]
        def word(config): return s16((config[axis]-index)*16+index*config[axis+2]*16//n)
        x=word(first)
        if second is not None:
            # Two-map signed packed high-word arithmetic is not a
            # weighted sum of already-rounded coordinate offsets.
            q=s16(x//2+(s16(word(second)-x)*p*128)//65536)
            return q*2 if linear else s16(q+4)//8
        if linear: return x if p==256 else (x*p//512)*2
        return (x*p+8)//4096
    def axis_entries(axis,p,first,second,linear):
        n=(800,600)[axis]
        def tile(i):return i//200 if 0<=i<n else -1
        result=[]
        for i in range(n):
            displacement=delta(i,axis,p,first,second,linear)
            if linear:
                whole,frac=divmod(displacement,16)
                result.append((tile(i+whole),tile(i+whole+1),frac))
            else:
                result.append((tile(i+displacement),-1,0))
        return result
    zero=(0,0,0)
    def mix(a,b,f):return tuple(x+(y-x)*f//16 for x,y in zip(a,b))
    directory.mkdir(); manifest=[]
    for phase,(tick,p,first,second,linear) in enumerate(cases):
        if first=="black": pixels=bytes((0,0,0,255))*(800*600)
        else:
            x_entries=axis_entries(0,p,first,second,linear)
            y_entries=axis_entries(1,p,first,second,linear)
            def color(row,col): return colors[row*4+col] if row>=0 and col>=0 else zero
            horizontal={row:[mix(color(row,a),color(row,b),f) for a,b,f in x_entries]
                        for row in (-1,0,1,2)}
            rows={}
            for a,b,f in set(y_entries):
                if f==0: rows[a,b,f]=bytes(v for rgb in horizontal[a] for v in (*rgb,255))
                else: rows[a,b,f]=bytes(v for top,bottom in zip(horizontal[a],horizontal[b]) for v in (*mix(top,bottom,f),255))
            pixels=b"".join(rows[entry] for entry in y_entries)
        name=f"frame-{phase+1}.rgba"
        (directory/name).write_bytes(pixels)
        manifest.append({"file":name,"tick":tick})
    (directory/"manifest.json").write_text(json.dumps({"schema":"ethornell.native-backdst-oracle.v1",
        "width":800,"height":600,"cases":manifest}),encoding="utf-8")


def write_mode6_projected_reference(directory: Path,kind: str,phases: list) -> None:
    """Whole authored generated RGBX frames from the independently
    recovered, clipped native direct/temporary callbacks. Sparse RGB
    changes are checksum locked, not GPU-derived or tolerance adjusted.
    """
    import base64
    import hashlib
    import struct
    directory.mkdir();cases=[]
    for index,(tick,encoded,digest) in enumerate(phases):
        pixels=bytearray(bytes((100,80,60,255))*800*600)
        previous=-1
        for offset,r,g,b in struct.iter_unpack("<I3B",base64.b64decode(encoded,validate=True)):
            if not previous<offset<800*600:
                raise RuntimeError("Independent Mode6 pixel order or extent differs")
            pixels[offset*4:offset*4+3]=bytes((r,g,b));previous=offset
        if hashlib.sha256(pixels).hexdigest()!=digest:
            raise RuntimeError("Independent Mode6 full reference changed")
        name=f"frame-{index+1}.rgba";(directory/name).write_bytes(pixels);cases.append({"file":name,"tick":tick})
    (directory/"manifest.json").write_text(json.dumps({"schema":f"ethornell.native-mode6-{kind}-oracle.v1",
        "width":800,"height":600,"cases":cases}),encoding="utf-8")


def write_mode6_native_reference(directory: Path, deformation: bool=False, live_dual: bool=False) -> None:
    """Original 4108E0/410C20 direct row-local projection, verified
    independently on the named physical AMD profile. RGB1 direct Q8
    uses an any-valid-tap predicate; ARGB2 direct full-alpha Q15 is not
    the temporary bitmap's Q7 paired/saturated alpha operation.
    """
    assert not (deformation and live_dual)
    phases=[
        (1,"aiIAAAXJA2siAAAWxA5sIgAAJ78ZbSIAADi6JG4iAABJtS9vIgAAWrA6iiUAAGurRYslAAB8plCMJQAAjaFbjSUAAJ6cZo4lAACvl3GPJQAAwJJ8qigAANGNh6soAADiiJKsKAAA84OdrSgAAAR+qK4oAAAVebOvKAAAJnS+yisAADdvycsrAABIatTMKwAAWWXfzSsAAGpg6s4rAAB7W/XPKwAAjFYA6i4AAJ1RC+suAACuTBbsLgAAv0ch7S4AANBCLO4uAADhPTfvLgAA8jhC","0db23b57c9850de1987ae250aa15c2a6513599a00d9807d8c11730eccc2b2120"),
        (2,"aiIAAF9WOWsiAABWYzRsIgAAUnAxbSIAAFF7Mm4iAABVhjVvIgAAXY86iiUAAGmWQoslAAB5nU2MJQAAZFE8jSUAAGxaQY4lAAB3YkmPJQAAh2lUqigAAJpuYasoAACyc3GsKAAAznaErSgAABB3ma4oAAAVeLGvKAAAXVNKyisAAFlXXMsrAABaWXHMKwAAXlmJzSsAAGdZo84rAAB0V8DPKwAAhVUJ6i4AAJpQDesuAABpTznsLgAAdk427S4AAIZLNu4uAACbRznvLgAAs0I/","d11e66a48c7820dc7754c29f0c553ba282448607b122bcb22ec2d41be77c4833"),
        (4,"biIAAGNPO28iAABjTztwIgAAY087iyUAAGBTOYwlAABYYTSNJQAAU20yjiUAAFR4M48lAABYgTaQJQAAU1kzqygAAGB8PKwoAAB2lEutKAAAZVI8rigAAGxaQq8oAAB4YkqwKAAAZ1E/yysAAIZiVMwrAACqb2zNKwAAs3F+zisAABlzk88rAAAyaYvQKwAAX08/6y4AAFpTUewuAABbWGvtLgAAX1iC7i4AAGhYnO8uAAB1VofwLgAAXUMgCzIAAIFJFAwyAABpTzkNMgAAdU43DjIAAIVLOA8yAACaRzsQMgAAckE1LzUAAGNPOzA1AABjTzs=","37b4cffe1f6403cadd52645e178e8313044837e7581dde1f565f7d96bec30e96"),
        (6,"7y4AADpAI/AuAABQajHxLgAATE8vDTIAADdPIQ4yAABFfCoPMgAAY349EDIAAIR0UhEyAABpXVgrNQAAMiweLDUAADaLIC01AABXgTYuNQAAeHhLLzUAAF1uYDA1AAA+ZXUxNQAAWVtZMjUAADwvH0w4AABfZjtNOAAAjXJYTjgAAKBobU84AABhXoNQOAAAb1WQUTgAAI9LR1I4AABsNS1sOwAAV0U/bTsAAGVie247AABjWHZvOwAAg09OcDsAAItDMXE7AABcMyiMPgAANy4mjT4AAHdSNI4+AABvQiWPPgAARzAhrUEAADcqHg==","0af537922eab0c5bddebccf4b11710d550f9f8b1b038e70f60f442136f0d824f"),
        (8,"X0MHAFpYN35GBwBaXDZ/RgcAalxAnEkHAGNPO51JBwBbXDeeSQcAZVQ9n0kHAFNhW7xMBwBdWTi9TAcAbnZEvkwHAIxhV79MBwBhV2vcTwcAXVM43U8HAINfUd5PBwBjVVrfTwcAbU8//FIHAGNPO/1SBwBeUkj+UgcAa1A5/1IHAGJOOg==","37a58ed8fe38c3204d63d0cc3e07572a41ea9d23d27421b2b34018eca2b15b08"),
        (10,"AwAAAGNQOwQAAABjUDsiAwAAY1A8JAMAAGNQO0IGAABjUDxDBgAAY1A8RAYAAGNPO2AJAABkTzthCQAAZE88YwkAAGRQO4EMAABjTzuCDAAAZE87gwwAAGRPO6MPAABjTzs=","fa8fd1a644db44fb7a95c85ea1b1a93935361301e0461cbee5fba2e6a21ad27c"),
        (12,"cjsAAFV8NHM7AABjYjx0OwAAcXJGkj4AAHNgZ5M+AABqZI2UPgAAWF5zskEAAIJPKLNBAAB7TTe0QQAAoEY8","4bb44e4188afda03d0841ad879a1c3dc58a132493f4c91a38525a3f057befc44"),
        (14,"1UQAAAkbBtZEAAArVRvXRAAAXX482EQAACcwGfVHAAAoViT2RwAAaJV390cAAGR6mPhHAAAsM0wVSwAAKiAnFksAAJlhYxdLAAC6S0oYSwAAoCgpNU4AAAkEADZOAABQJQg3TgAAKQ4I","2417103a9165148dc069c234c08a69426d7cc856563628d7bdb187d9f39c6607"),
        (16,"fVQAAGNPO35UAABiTzudVwAAX1I5nlcAAF9VOZ9XAABdVzigVwAAXFY3oVcAAFxUN6JXAABcUTejVwAAXE43pFcAAF1NOLxaAABeTDi9WgAAXWY4vloAAF5tOb9aAABgZDrAWgAAYlg7wVoAAGFeOsJaAABgZDrDWgAAXmo5xFoAAF5oOcVaAABcTTfcXQAAX0053V0AAHVpSN5dAAB4bUrfXQAAcGJF4F0AAGZUPuFdAABnVT7iXQAAallA410AAG1eQuRdAABtX0PlXQAAX005/GAAAGNPP/1gAAB7XVH+YAAAi2FW/2AAAI1iVwBhAABxYFUBYQAAWGBVAmEAAGFgVQNhAABoW0wEYQAAZVJBHGQAAF9QRB1kAABjVVIeZAAAaVdaH2QAAHRZYSBkAABiW2khZAAAS11xImQAAEhfdyNkAABYVlIkZAAAYU89O2cAAF1KNzxnAABmUkQ9ZwAAZVJFPmcAAGVRST9nAABmUlVAZwAAZlNlQWcAAGdUdkJnAABnVGxDZwAAZlQ+RGcAAF1LOFtqAABcSDRcagAAaUksXWoAAGhOOF5qAABpTzlfagAAbk47YGoAAHNOQWFqAAB4TktiagAAfE1JY2oAAHdLL2RqAABfSzd+bQAAYk46f20AAGNNOYBtAABmSziBbQAAbEo4gm0AAHdJOYNtAABvRzg=","7490a7e812c5b735009d14f5a7ab5e23fb3e7acad426817a159323228ddbba62"),
        (18,"x3MAAFqwOshzAADAknzJcwAAJnS+ynMAAIxWAMtzAADyOELndgAASbUv6HYAAK+Xcel2AAAVebPqdgAAe1v163YAAOE9Nwd6AAA4uiQIegAAnpxmCXoAAAR+qAp6AABqYOoLegAA0EIsJ30AACe/GSh9AACNoVspfQAA84OdKn0AAFll3yt9AAC/RyFHgAAAFsQOSIAAAHymUEmAAADiiJJKgAAASGrUS4AAAK5MFmeDAAAFyQNogwAAa6tFaYMAANGNh2qDAAA3b8lrgwAAnVEL","14ce105be79043516c47220ec69d4b3626d589f73c3b6f86a492c4a0422d4a77"),
        (20,"x3MAAFitOchzAAC9j3rJcwAAJXK7ynMAAIlUAMtzAADuN0DndgAASbQv6HYAAK+Wcel2AAAVeLPqdgAAe1ry63YAAOE8Nwd6AAA4uSQIegAAnptmCXoAAAR9qAp6AABqX+oLegAA0EEsJ30AACe+GSh9AACNoFspfQAA8oKdKn0AAFlk3yt9AAC/RiFHgAAAFsQOSIAAAHymUEmAAADiiJJKgAAASGrUS4AAAK5MFmeDAAAEyAJogwAAaqpEaYMAANCMhmqDAAA2bshrgwAAnFAK","7891c315baa2d2a9a50522f21eca21c0a7b68598c1db4ae9ed65104c42915f63"),
        (22,"x3MAAFmjOchzAACziHPJcwAAK26tynMAAIVTBstzAADfOT/ndgAAS6kw6HYAAKeOa+l2AAAdc6bqdgAAeFje63YAANM+Nwd6AAA8rSYIegAAl5NhCXoAAA54nAp6AABpXdcLegAAxEItJ30AAC2yHCh9AACIl1cpfQAA43ySKn0AAFphzSt9AAC1RyNHgAAAHrcSSIAAAHmcTUmAAADUgohKgAAASmfDS4AAAKZMGmeDAAAOuwhogwAAaaBDaYMAAMSFfmqDAAA6arlrgwAAllAP","87c0104c4e11271292ccdf7b7ef849e24deaf3b4855bcb520c2880c78fb1ff3d"),
        (24,"x3MAALkZKchzAAC5GSnJcwAAuRkpynMAALkZKctzAAC5GSnndgAAvRoq6HYAAL0aKul2AAC9GirqdgAAvRoq63YAAL0aKgd6AAC9GioIegAAvRoqCXoAAL0aKgp6AAC9GioLegAAvRoqJ30AAL0aKih9AAC9GiopfQAAvRoqKn0AAL0aKit9AAC9GipHgAAAvRoqSIAAAL0aKkmAAAC9GipKgAAAvRoqS4AAAL0aKmeDAAC8GSlogwAAvBkpaYMAALwZKWqDAAC8GSlrgwAAvBkp","6628ff2f7d5bb56f0a596f4b7b17e22af895aebe78cbed032c6f55ef13e25a67"),
        (26,"","9f314b91b8ec1f3cd040c9b74534fbd2a1f15e070cac77f8ab00e8db720dfcf5"),
    ]
    if deformation:
        phases=[
        (1,"aCIAAAAAAGkiAAAAAABqIgAABckDayIAABbEDmwiAAAnvxltIgAAOLokbiIAAEm1L28iAABasDpwIgAAAAAAcSIAAAAAAIglAAA1VSKJJQAAc6hKiiUAAISjVYslAACVnmCMJQAApplrjSUAALeUdo4lAABgST6PJQAAAAAAkCUAAAAAAJElAAAAAACoKAAAAAAAqSgAAAAAAKooAADRjYerKAAA4oiSrCgAAPODna0oAAAEfqiuKAAAFXmzrygAACZ0vrAoAAAAAACxKAAAAAAAyCsAAAAAAMkrAAAAAADKKwAAAAAAyysAABs3ZMwrAAA/bM7NKwAAUGfZzisAAGFi5M8rAAByXe/QKwAAg1h60SsAAEYrAOguAAAAAADpLgAAAAAA6i4AAJ1RC+suAACuTBbsLgAAv0ch7S4AANBCLO4uAADhPTfvLgAA8jhC8C4AAAAAAPEuAAAAAAA=","b339bd5746c90baa53cf603ee0d955fb980169591eca932122a2c1c81b541b7f"),
        (2,"ZyIAAF9WOWgiAABWYzRpIgAAUnAxaiIAAFF7MmsiAABVhjVsIgAAXY86iiUAAGmWQoslAAB5nU2MJQAAZFE8jSUAAGxaQY4lAAB3YkmPJQAAh2lUrSgAAJpuYa4oAACyc3GvKAAAznaEsCgAABB3mbEoAAAVeLGyKAAAXVNKyisAAFlXXMsrAABaWXHMKwAAXlmJzSsAAGdZo84rAAB0V8DPKwAAhVUJ5y4AAJpQDeguAABpTznpLgAAdk426i4AAIZLNusuAACbRznsLgAAs0I/","00b5bebcacda64d9b88fdd73a0c0072edf3f548460feb9f13ac7bdac4da7e5e3"),
        (4,"biIAAGNPO28iAABjTztwIgAAY087iyUAAGBTOYwlAABYYTSNJQAAU20yjiUAAFR4M48lAABYgTaQJQAAVFkzkSUAAGNPO6woAABTUTKtKAAAb41GrigAAG9rRa8oAABpVz+wKAAAcl5GsSgAAG1WQrIoAABfTDnLKwAAhmJUzCsAAKpvbM0rAACzcX7OKwAAGXOTzysAADJpi9ArAABfTz/pLgAAXk086i4AAFlTVusuAABcV3LsLgAAYliK7S4AAGxXnu4uAABuT1PvLgAAVkIsCzIAAIFJFAwyAABoTzkNMgAAdU43DjIAAIVLNw8yAACZRjoQMgAAcUE1LzUAAGNPOzA1AABjTzs=","2fbf4c94ae9e8bd19859f581c39ac521bf08f64acd436b0eee6386779c2c2301"),
        (6,"0SsAADUzINIrAABGXyvTKwAAWHg21CsAADcyIe8uAAAzQh/wLgAAPXAl8S4AAE54MPIuAAA7QiPzLgAAMige9C4AADIoHg0yAAAyKB4OMgAAMkQeDzIAAFODMxAyAACAdVARMgAAZE4+EjIAADIoHhMyAAAyKB4UMgAAMigeKjUAADIoHis1AAAyKB4sNQAAMyofLTUAAFJSMi41AAB4eEsvNQAAWlE5MDUAADUqIDE1AABQOiQyNQAAPC4eMzUAAF00KDQ1AACYQDk1NQAASy0kSTgAADIoHko4AAAyKB5LOAAAMigeTDgAAFhnQE04AABNbWJOOAAARGF8TzgAAFFMblA4AABtVY9ROAAAgU8+UjgAAJRJMFM4AABpOCpUOAAANykfaTsAADIoHmo7AABQOzFrOwAAi1tXbDsAAGheZW07AABJYH9uOwAAUVF0bzsAAFJAQ3A7AAB2SSNxOwAAUzUiiT4AAEc2K4o+AAByUkeLPgAAQDAnjD4AADQsJo0+AAA2MS+OPgAAMigejz4AADIoHqpBAAAyKB6rQQAAMigerEEAADIoHq1BAAAyKB7KRAAAMige","85a4e907d09d437ab29fa1ddbe91ba5e576f94a912c8565a05172000f38067bd"),
        (8,"X0MHAFpYN35GBwBaXDZ/RgcAY1U8nEkHAGNPO51JBwBbXDeeSQcAallAn0kHAFJfXLxMBwBfVjm9TAcAZVM9vkwHAI1hWL9MBwBdV1/bTwcAXEw33E8HAGpkQd1PBwCDX1HeTwcAX09E308HAGpQPvpSBwBhTjr7UgcAWk42/FIHAGNPO/1SBwBjTzv+UgcAak43/1IHAGJOOg==","63b2adc1b680d7894b95554855fee9f1b5cfc7c54c31ec0e37427d174eecf8ba"),
        (10,"AAAAAGNPOwIAAABjUDwDAAAAY087BAAAAGNPOyADAABjTzwhAwAAY087JAMAAGNPOyUDAABjTzsmAwAAY087QQYAAGNQPEQGAABjTzxFBgAAY087RgYAAGNPO2AJAABkTzthCQAAY087YgkAAGNPPGMJAABkUDtkCQAAY1A8ZQkAAGNQPGYJAABjTzuBDAAAY087ggwAAGNPO4MMAABjTzuEDAAAY087hQwAAGNPPIYMAABjTzujDwAAY087pA8AAGNPO6UPAABjTzvFEgAAY087","aeb848c45f19041dce58979797f0cbdf2985746407bcd36b9a135ae95cde7449"),
        (12,"cjsAAFV8NHM7AABjYjx0OwAAcXJGkj4AAF1LOpM+AAByYW+UPgAAZWKGlT4AAFJPVLJBAACCTyizQQAAe003tEEAAKBGPA==","4c6d8f7710ea4ad47356744ce1b91128cbfbc3fe4cfa440cbd997c98178c3a39"),
        (14,"uEEAAAIEAblBAAAVGw26QQAABAQC1UQAAAAAANZEAAAKHwfXRAAAM3Qg2EQAAGWmQ9lEAAA3SiTaRAAACAoF80cAAAAAAPRHAAAAAAD1RwAADw0T9kcAAEdSYfdHAABXco/4RwAAJjJL+UcAAAAAAPpHAAAAAAATSwAAAAAAFEsAAAAAABVLAABMLC4WSwAAoFZuF0sAAFcnOBhLAAAAAAAZSwAAAAAAGksAAAAAADNOAAAEAgA0TgAAWCgINU4AAIs2FTZOAABkHRc3TgAAFgUFVFEAAAEAAA==","5c38da9ac9ca0c6ef4cd5b9b7d6aa6bd50f342168e35e11d056624dd5b9e9a0a"),
        (16,"fVQAAGNPO35UAABiTzuaVwAAX005m1cAAF1MN5xXAABcSzedVwAAYFM5nlcAAF9VOZ9XAABdVzigVwAAXFY3oVcAAFxUN6JXAABcUTejVwAAXE43pFcAAF1NOLpaAABbTDe7WgAAXVs5vFoAAGZpPr1aAABkYTy+WgAAY1g8v1oAAGNXPMBaAABiWzvBWgAAYWA7wloAAF9jOcNaAABdaDjEWgAAXmg5xVoAAFxNN9ldAABjTzvaXQAAYU06210AAFxMN9xdAABjVDzdXQAAc2BH3l0AAG5aQ99dAABtWELgXQAAbVlD4V0AAG9aROJdAABmVD7jXQAAX1A55F0AAFtON+VdAABgTTn8YAAAYk07/WAAAHhaS/5gAACLYVb/YAAAjWFXAGEAAHRhWAFhAABYYFgCYQAAWFZPA2EAAFxOPwRhAABjTzscZAAAYk47HWQAAGBNPB5kAABjUUYfZAAAbVhXIGQAAF9bYiFkAABJXmsiZAAARl90I2QAAFhWUyRkAABhTz07ZwAAXUo3PGcAAGBGLT1nAABiTTo+ZwAAYk8/P2cAAGJSS0BnAABhU1VBZwAAYFRiQmcAAGBVa0NnAABhVGVEZwAAX01LRWcAAFxIOEZnAABeSzdHZwAAYk87W2oAAFxINFxqAABpSSxdagAAaE44XmoAAGlPOV9qAABtTztgagAAcE9AYWoAAHNOR2JqAAB2T1JjagAAdE5aZGoAAGVMSmVqAABgSTlmagAAXEgyfm0AAGJOOn9tAABjTTmAbQAAZks4gW0AAGxKOIJtAAB3STmDbQAAb0c4hG0AAGFNOoVtAABfTDmGbQAAYE05o3AAAGFNOQ==","568a6462a6d6d05c90bec9f86c681dad7fbc40010c060e410e34af19f5940228"),
        (18,"Z2oAAAAAAGhqAAAAAABpagAAJnS+amoAAAAAAGtqAAAAAACHbQAAAAAAiG0AAAAAAIltAAAVebOKbQAAAAAAi20AAAAAAKdwAAAAAACocAAAAAAAqXAAAAR+qKpwAAAAAACrcAAAAAAAx3MAAAAAAMhzAADAknzJcwAA84OdynMAAIxWAMtzAAAAAADndgAAAAAA6HYAAK+Xcel2AADiiJLqdgAAe1v163YAAAAAAAd6AAAAAAAIegAAnpxmCXoAANGNhwp6AABqYOoLegAAAAAAJ30AAFqwOih9AACNoVspfQAAAAAAKn0AAFll3yt9AADyOEJHgAAASbUvSIAAAHymUEmAAAAAAABKgAAASGrUS4AAAOE9N2eDAAA4uiRogwAAa6tFaYMAAAAAAGqDAAA3b8lrgwAA0EIsh4YAACe/GYiGAAAAAACJhgAAAAAAioYAAAAAAIuGAAC/RyGniQAAFsQOqIkAAAAAAKmJAAAAAACqiQAAAAAAq4kAAK5MFseMAAAFyQPIjAAAAAAAyYwAAAAAAMqMAAAAAADLjAAAnVEL","f56e6b9418c1a8b51fa52b03e830bdf228822af12f6c4631500e4b98398cfaa0"),
        (20,"Z2oAAAAAAGhqAAAAAABpagAAJHC4amoAAAAAAGtqAAAAAACHbQAAAAAAiG0AAAAAAIltAAAVeLOKbQAAAAAAi20AAAAAAKdwAAAAAACocAAAAAAAqXAAAAR9qKpwAAAAAACrcAAAAAAAx3MAAAAAAMhzAAC9j3rJcwAA74KdynMAAIlUAMtzAAAAAADndgAAAAAA6HYAAK+Wcel2AADih5LqdgAAe1ry63YAAAAAAAd6AAAAAAAIegAAnptmCXoAANGMhwp6AABqX+oLegAAAAAAJ30AAFmvOSh9AACNoFspfQAAAAAAKn0AAFlk3yt9AADxN0FHgAAASbUvSIAAAHymUEmAAAAAAABKgAAASGrUS4AAAOE9N2eDAAA3uiNogwAAaqpEaYMAAAAAAGqDAAA2bshrgwAAz0Irh4YAACa/GIiGAAAAAACJhgAAAAAAioYAAAAAAIuGAAC+RyCniQAAFcQNqIkAAAAAAKmJAAAAAACqiQAAAAAAq4kAAK1MFceMAAAExQLIjAAAAAAAyYwAAAAAAMqMAAAAAADLjAAAmk8K","3fd4f4e08d4a6aa4dc2ea3de3293983910afcab1f9dee1852439f00ec1faa3e5"),
        (22,"Z2oAAAoIBmhqAAAKCAZpagAAKmyqamoAAAoIBmtqAAAKCAaHbQAACggGiG0AAAoIBoltAAAdc6aKbQAACggGi20AAAoIBqdwAAAKCAaocAAACggGqXAAAA54nKpwAAAKCAarcAAACggGx3MAAAoIBshzAACziHPJcwAA4HySynMAAIVTBstzAAAKCAbndgAACggG6HYAAKeOa+l2AADUgYjqdgAAeFje63YAAAoIBgd6AAAKCAYIegAAl5NhCXoAAMWFfwp6AABpXdcLegAACggGJ30AAFqkOSh9AACIl1cpfQAACggGKn0AAFphzSt9AADiOUBHgAAAS6owSIAAAHmcTUmAAAAKCAZKgAAASmfDS4AAANM/N2eDAAA7riVogwAAaaBDaYMAAAoIBmqDAAA6arlrgwAAw0Msh4YAACyzG4iGAAAKCAaJhgAACggGioYAAAoIBouGAAC0RyKniQAAHbcRqIkAAAoIBqmJAAAKCAaqiQAACggGq4kAAKVMGceMAAAOuAjIjAAACggGyYwAAAoIBsqMAAAKCAbLjAAAlE8P","d303f6580f75b240da7f31024e662d60101c690f58de2c5a3beef420173697b3"),
        (24,"","9f314b91b8ec1f3cd040c9b74534fbd2a1f15e070cac77f8ab00e8db720dfcf5"),
        ]
    if live_dual:
        phases=[
        (1,"aiIAAAXJA2siAAAWxA5sIgAAJ78ZbSIAADi6JG4iAABJtS9vIgAAWrA6iiUAAGurRYslAAB8plCMJQAAjaFbjSUAAJ6cZo4lAACvl3GPJQAAwJJ8qigAANGNh6soAADiiJKsKAAA84OdrSgAAAR+qK4oAAAVebOvKAAAJnS+yisAADdvycsrAABIatTMKwAAWWXfzSsAAGpg6s4rAAB7W/XPKwAAjFYA6i4AAJ1RC+suAACuTBbsLgAAv0ch7S4AANBCLO4uAADhPTfvLgAA8jhC","0db23b57c9850de1987ae250aa15c2a6513599a00d9807d8c11730eccc2b2120"),
        (2,"aiIAAAXIA2siAAAWww5sIgAAJ74ZbSIAADi5JG4iAABJtC9vIgAAWq86iiUAAGuqRYslAAB8pVCMJQAAjKBbjSUAAJ2bZo4lAACulnGPJQAAv5F8qigAANCNh6soAADhiJKsKAAA8oOcrSgAAAR+p64oAAAVebKvKAAAJnS9yisAADdvyMsrAABHatPMKwAAWGXezSsAAGlg6c4rAAB6WvTPKwAAi1UA6i4AAJxQC+suAACtSxbsLgAAvkYh7S4AAM9BLO4uAADhPTfvLgAA8jhC","884130ba2739df0e086cfa7ee0248b9784d194e27424c32efbc8d377a9dba5e8"),
        (4,"aiIAABi1GWsiAAAnsiNsIgAANa4sbSIAAESrNW4iAABSqD9vIgAAYaVIiiUAAG+hUYslAAB+nluMJQAAjJtkjSUAAJuXbY4lAACplHePJQAAt5GAqigAAMaNiasoAADUipKsKAAA44ecrSgAAAyDpa4oAAAbgK6vKAAAKX24yisAADh5wcsrAABGdsrMKwAAVXPUzSsAAGNw3c4rAAByUebPKwAAgE4L6i4AAI9LFOsuAACdRx3sLgAArEQn7S4AALpBMO4uAADjPTnvLgAA8jpC","f0326586e44b025ac17a2773020974b0eda1c301bbb85257180c1c4fe28188bb"),
        (6,"aiIAAGNtb2siAABocHJsIgAAbXN1bSIAAHJ2eG4iAAB3eXtvIgAAfHx+iiUAAIF/gYslAACGgoSMJQAAi4WHjSUAAJCIio4lAACVi42PJQAAmo6QqigAAJ+Rk6soAACklJasKAAAqZeZrSgAAC6anK4oAAAznZ+vKAAAOKCiyisAAD2jpcsrAABCpqjMKwAAR6mrzSsAAEysrs4rAABRL7HPKwAAVjI06i4AAFs1N+suAABgODrsLgAAZTs97S4AAGo+QO4uAADvQUPvLgAA9ERG","2712603261856f9dad3621b00184fd68001f2acbf07c9377bc765c1ff0cbc518"),
        (8,"aiIAAMAR22siAAC5HNZsIgAAsifRbSIAAKsyzG4iAACkPcdvIgAAnUjCiiUAAJZTvYslAACPXriMJQAAiWmzjSUAAIJ0ro4lAAB7f6mPJQAAdIqkqigAAG2Un6soAABmn5qsKAAAX6qWrSgAAFe1ka4oAABQwIyvKAAAScuHyisAAELWgssrAAA84X3MKwAANex4zSsAAC73c84rAAAnA27PKwAAIA5o6i4AABkZY+suAAASJF7sLgAACy9Z7S4AAAQ6VO4uAAD8RE/vLgAA9U9K","4aff76e7022e4c630f519e7b44cabfbdbf44b17a48b4fd5523af36933ee717c4"),
        (10,"aiIAAMER3GsiAAC6HNdsIgAAsyfSbSIAAKwyzW4iAAClPchvIgAAnkjDiiUAAJdTvoslAACQXrmMJQAAiWm0jSUAAIJ0r44lAAB7f6qPJQAAdIqlqigAAG2VoKsoAABmoJusKAAAX6uWrSgAAFi2ka4oAABRwYyvKAAASsyHyisAAEPXgssrAAA84n3MKwAANe14zSsAAC74c84rAAAnA27PKwAAIA5p6i4AABkZZOsuAAASJF/sLgAACy9a7S4AAAQ6Ve4uAAD9RVDvLgAA9lBL","305cbe777ad81b9acea9dd95e1b2e7a989ef35652f465a37a22d751bdb50ee38"),
        (12,"aCIAAAAAAGkiAAAAAABqIgAAY21vayIAAGhwcmwiAABtc3VtIgAAcnZ4biIAAHd5e28iAAB8fH5wIgAAAAAAcSIAAAAAAIglAABAP0CJJQAAg4CCiiUAAIiDhYslAACNhoiMJQAAkomLjSUAAJeMjo4lAABNR0iPJQAAAAAAkCUAAAAAAJElAAAAAACoKAAAAAAAqSgAAAAAAKooAACfkZOrKAAApJSWrCgAAKmXma0oAAAumpyuKAAAM52frygAADigorAoAAAAAACxKAAAAAAAyCsAAAAAAMkrAAAAAADKKwAAAAAAyysAAB5RUswrAAA/pKbNKwAARKepzisAAEmqrM8rAABOba/QKwAAUzBy0SsAACsZGuguAAAAAADpLgAAAAAA6i4AAFs1N+suAABgODrsLgAAZTs97S4AAGo+QO4uAADvQUPvLgAA9ERG8C4AAAAAAPEuAAAAAAA=","00b0703759bf92454eba1b9a03305a836dafb9f41bbc32f7fe32c6f5fb3a46c4"),
        (14,"aCIAAAAAAGkiAAAAAABqIgAAZm4VayIAAG9sG2wiAAB3aSBtIgAAgGcmbiIAAIhkK28iAACRYjFwIgAAAAAAcSIAAAAAAIglAABMLxuJJQAAnV45iiUAAKZbPoslAACuWUSMJQAAt1ZJjSUAAL9UT44lAABiKSmPJQAAAAAAkCUAAAAAAJElAAAAAACoKAAAAAAAqSgAAAAAAKooAADMUFerKAAA1U5drCgAAN1LYq0oAABmSWiuKAAAbkZtrygAAHdEc7AoAAAAAACxKAAAAAAAyCsAAAAAAMkrAAAAAADKKwAAAAAAyysAAD8gPMwrAACDQHvNKwAAjD2AzisAAJQ7hs8rAACdOIvQKwAApTZR0SsAAFUaCuguAAAAAADpLgAAAAAA6i4AALIyGesuAAC7MB/sLgAAwy0k7S4AAMwrKu4uAADUKC/vLgAA3SY18C4AAAAAAPEuAAAAAAA=","71e644a7efea2248594884db2a9bd88fca22f29d9b5c79eadc05cdfc8e5e57fc"),
        (16,"aCIAAAoIBmkiAAAKCAZqIgAAZWoZayIAAG1pHmwiAAB0ZiJtIgAAfWQobiIAAIRhLG8iAACMYDJwIgAACggGcSIAAAoIBoglAABOMh6JJQAAllw5iiUAAJ9ZPYslAACmWEOMJQAArlVHjSUAALVTTI4lAABiLSuPJQAACggGkCUAAAoIBpElAAAKCAaoKAAACggGqSgAAAoIBqooAADBUFSrKAAAyU5ZrCgAANBLXa0oAABlSWOuKAAAbEdnrygAAHRFbbAoAAAKCAaxKAAACggGyCsAAAoIBskrAAAKCAbKKwAACggGyysAAEIlPMwrAAB/QXTNKwAAhz94zisAAI49fs8rAACWOoLQKwAAnjhO0SsAAFYfD+guAAAKCAbpLgAACggG6i4AAKk1HOsuAACxMyLsLgAAuDAm7S4AAMEuK+4uAADILDDvLgAA0Co18C4AAAoIBvEuAAAKCAY=","6cf7da87c0225df1bee2d65202ffd65ff424d7ff7e6f15d3aab0b345684c325d"),
        (18,"aCIAAAoIBmkiAAAKCAZqIgAAD7wJayIAAB+2E2wiAAAwsh5tIgAAQK0pbiIAAFGoM28iAAA0WyFwIgAACggGcSIAAAoIBoglAAAuQhyJJQAAapVDiiUAAICZUoslAACPlFyMJQAAoJBmjSUAAJZ5X44lAAA/MCiPJQAACggGkCUAAAoIBpElAAAKCAaoKAAACggGqSgAAAoIBqooAADEhX6rKAAA1IGIrCgAALh8k60oAAASd56uKAAAInGnrygAABs9XrAoAAAKCAaxKAAACggGyCsAAAoIBskrAAAKCAbKKwAACggGyysAACY+aMwrAABGaL/NKwAAU2LKzisAAGRe1M8rAAB0WKjQKwAAXT400SsAACAVBuguAAAKCAbpLgAACggG6i4AAJZQD+suAAClShrsLgAAtkcn7S4AAMVBM+4uAADVPj7vLgAAfCQq8C4AAA4KCPEuAAALCAYLMgAACwgGDDIAAA0JBg0yAAAPCQcOMgAAEQoIDzIAAA8JBxAyAAAKCAYRMgAACggG","9ea2ee2e6abe52f845d2fe56097d57f7eb5aa5c33afd1fb735abab6844064909"),
        (20,"aCIAAAoIBmkiAAAKCAZqIgAAIKoLayIAAC+lFWwiAAA+oR5tIgAATZwobiIAAFuZMm8iAAA5UyBwIgAACggGcSIAAAoIBoglAAAxPRuJJQAAcog/iiUAAIaLTYslAACUh1aMJQAAooNfjSUAAJZuWY4lAAA/LCWPJQAACggGkCUAAAoIBpElAAAKCAaoKAAACggGqSgAAAoIBqooAADDenSrKAAA0nV+rCgAALhxh60oAAAkbJCuKAAAMmiZrygAACM4VrAoAAAKCAaxKAAACggGyCsAAAoIBskrAAAKCAbKKwAACggGyysAAC04YMwrAABSX67NKwAAXlq4zisAAG1Wws8rAAB8UZnQKwAAYjkz0SsAACAUBuguAAAKCAbpLgAACggG6i4AAJlJEesuAACnRRvsLgAAtkEm7S4AAMQ9Me4uAADSODzvLgAAeyEn8C4AAA4KCPEuAAALCAYLMgAACwgGDDIAAA0JBg0yAAAPCQcOMgAAEQkHDzIAAA8JBxAyAAAKCAYRMgAACggG","f4c43586766b668edf77a63984e32f4acbbd9ff7e010b6919d668f4ae2790561"),
        (22,"","9f314b91b8ec1f3cd040c9b74534fbd2a1f15e070cac77f8ab00e8db720dfcf5"),
        ]
    write_mode6_projected_reference(directory,"dual" if live_dual else "deform" if deformation else "native",phases)


def native_argb_dual_reference(first: bytes,second: bytes,mix: int)->bytes:
    """Independent binary32 RCPPS profile model of native 40D4A0.
    The runtime shader instead uses an exact bounded integer RTE result.
    """
    import hashlib
    import struct
    text=(ROOT/"third_party/ethornell-rs/crates/ethornell-vm/src/runtime/perspective_rcp_amd_q12.rs").read_text(encoding="utf-8")
    header,body=text.split("\n[\n",1);body,tail=body.rsplit("\n]",1)
    if tail.strip() or any(line.strip() and not line.startswith("//") for line in header.splitlines()):
        raise RuntimeError("Native numeric profile framing differs")
    tokens=body.split(",")
    if len(tokens)!=4097 or tokens[-1].strip() or any(not re.fullmatch(r"0x[0-9a-f]{3}",t.strip()) for t in tokens[:-1]):
        raise RuntimeError("Native numeric profile words malformed")
    values=[int(t.strip(),16) for t in tokens[:-1]]
    if hashlib.sha256(struct.pack("<4096H",*values)).hexdigest()!="952d8fccecab68b989288fe863e00e6e4c481238bb851e6259148fd87b34dd3d":
        raise RuntimeError("Native numeric profile checksum differs")
    table=[struct.unpack("<f",struct.pack("<I",0x3f000000|(v<<11)))[0] for v in values]
    assert len(first)==len(second) and len(first)%4==0 and 0<=mix<=256
    out=bytearray()
    for i in range(0,len(first),4):
        a,b=first[i:i+4],second[i:i+4]
        wp=(256-mix)*a[3];total=wp+mix*b[3]
        if total:
            bits=struct.unpack("<I",struct.pack("<f",total))[0]
            estimate=table[(bits&0x7fffff)>>11]/(2**((bits>>23)-127))
            coefficient=int(struct.unpack("<f",struct.pack("<f",(wp*128)*estimate))[0])
        else:coefficient=0
        out.extend([min(255,max(0,(a[c]*coefficient+b[c]*(128-coefficient))//128)) for c in range(3)]+[total//256])
    return bytes(out)


def write_mode6_dual_mip_reference(directory: Path,argb: bool=False) -> None:
    """Independent authored odd dual-pyramid/explicit update identity
    direct projection, including the separately qualified ARGB2 raw cache.
    """
    import math
    a=bytes(v for i in range(33*33) for v in ((17*i+5)&255,(201-5*i)&255,(11*i+3)&255,(0,1,127,254,255)[i%5] if argb else 255))
    b=bytes(v for i in range(33*33) for v in ((193-7*i)&255,(17+11*i)&255,(220-5*i)&255,(0,255,1,254,127,0,27)[i%7] if argb else 255))
    a1=bytes((60,17,210,127 if argb else 255))*33*33;b1=bytes((200,20,40,128 if argb else 255))*33*33;b2=bytes((5,100,235,254 if argb else 255))*33*33
    dims=(33,17,9,5,3)
    def half(raw: bytes,w: int)->bytes:
        n=(w+1)//2;out=bytearray()
        def pixel(x: int,y: int)->bytes:return raw[(y*w+x)*4:(y*w+x+1)*4]
        for y in range(n):
            for x in range(n):
                l,r=2*x,min(2*x+1,w-1);t,d=2*y,min(2*y+1,w-1)
                for aa,ab,ba,bb in zip(pixel(l,t),pixel(l,d),pixel(r,t),pixel(r,d)):
                    out.append(((aa+ab+1)//2+(ba+bb+1)//2+1)//2)
        return bytes(out)
    def pyramid(raw: bytes)->list[bytes]:
        levels=[]
        for w in dims[:-1]:raw=half(raw,w);levels.append(raw)
        return levels
    pa,pb,fa,fb=map(pyramid,(a,b,a1,b1))
    # Graph90:53 authored partial [1,1,7,9]. Rectangles are inclusive,
    # expanding singleton source axes before reducing; subsequent levels
    # sample the actually updated prior level, not the new whole raw image.
    partial=[];left,top,right,bottom=1,1,7,9;raw=b2
    for level,w in enumerate(dims[:-1]):
        if left==right:
            if left<1:right+=1
            else:left-=1
        if top==bottom:
            if top<1:bottom+=1
            else:top-=1
        left,top,right,bottom=left//2,top//2,right//2,bottom//2;n=dims[level+1]
        fresh=half(raw,w);out=bytearray(fb[level])
        for y in range(top,min(bottom,n-1)+1):
            for x in range(left,min(right,n-1)+1):
                at=(y*n+x)*4;out[at:at+4]=fresh[at:at+4]
        raw=bytes(out);partial.append(raw)
    phases=[(1,a,b,0,27,False),(2,a,b1,0,27,False),(4,pa[0],pb[0],1,27,False),
        (6,pa[0],pb[0],1,128,False),(8,pa[0],pb[0],1,128,False),(10,fa[0],fb[0],1,128,False),
        (12,fa[1],fb[1],2,128,False),(14,fa[1],fb[1],2,128,True),(16,fa[1],fb[1],2,128,True),
        (18,fa[1],partial[1],2,128,True),(20,fa[2],partial[2],3,128,True),(22,fa[3],partial[3],4,128,True),
        (24,a1,b2,0,128,False),(26,fa[0],fa[0],1,128,False),(28,b"",b"",0,0,False)]
    directory.mkdir();cases=[]
    for i,(tick,first,second,level,mix,deform) in enumerate(phases):
        out=bytearray(bytes((100,80,60,255))*800*600)
        if tick!=28:
            n=dims[level];mixed=native_argb_dual_reference(first,second,mix) if argb else bytes((x*(256-mix)+y*mix)//256 for x,y in zip(first,second))
            width=n+((n*98304//65536-n+1)&~1) if deform else n
            x0=10-(width-n)//2;y0=11
            def tap(x: int,y: int,lane: int)->int:return mixed[(y*n+x)*4+lane] if 0<=x<n else 0
            for y in range(n):
                # Integer authored wavelength at each level; exact for
                # periods 4,2,1. Independent hardware SSE confirms these
                # unrotated projected source pixels are identity samples.
                offset=(n-width)*32768+(int(math.sin(math.tau*y/(16>>level))*32768*n)>>1) if deform else 0
                f=(offset>>12)&15
                samples=[]
                for x in range(width):
                    left=x+(offset>>16)
                    samples.append(tuple((tap(left,y,lane)*(16-f)+tap(left+1,y,lane)*f)//16 for lane in range(4)))
                for x,sample in enumerate(samples):
                    at=((y+y0)*800+x+x0)*4
                    for lane in range(3):
                        if not argb:out[at+lane]=sample[lane]
                        else:out[at+lane]+=(sample[lane]-out[at+lane])*sample[3]//256
        name=f"frame-{i+1}.rgba";(directory/name).write_bytes(out);cases.append({"file":name,"tick":tick})
    (directory/"manifest.json").write_text(json.dumps({"schema":"ethornell.native-mode6-argb-dual-mip-oracle.v1" if argb else "ethornell.native-mode6-dual-mip-oracle.v1",
        "width":800,"height":600,"cases":cases}),encoding="utf-8")


def write_mode6_argb_dual_reference(directory: Path) -> None:
    """Independent named raw AMD cache, original row-local direct Q15,
    and full RGBX frame reference for actual authored phases.
    """
    phases=[
        (1,"ayIAAGNQO2wiAABGhittIgAAOLclbiIAAEmzMIslAABvekWMJQAAi59ajSUAAJyaZaooAACZbmGrKAAA4IeRrCgAAPCCm64oAABjUDyvKAAARWF7yisAADduxssrAABHadLOKwAAblSWzysAAIpUAOouAACaUAvsLgAAZE877S4AAJhINO4uAADgPTfvLgAA8ThB","26383c262335e8b5921f93ef7cb4cf0f1acd2498f3d2240b1468966de7cc31e7"),
        (2,"bCIAAEaFK20iAAA4tyVuIgAASbMwiyUAAG95RYwlAACLn1qNJQAAnJplqigAAJluYKsoAADfh5CsKAAA74KbrigAAGNQPK8oAABFYnvKKwAAN27GyysAAEdp0c4rAABuVJbPKwAAilQA6i4AAJpQC+0uAACYSDTuLgAA3z037y4AAPE4QQ==","801ab0b0456ff980e3410088d679a7654cce80e0d0b3a3282c1a7711acec6e44"),
        (4,"ayIAAGxLS2wiAABJgCxtIgAARKo2biIAAE+nOIolAABkUD2LJQAAbnVEjCUAAIuZY40lAACWkmGOJQAAZlRHjyUAAGVTQaooAACUal2rKAAA04KJrCgAAOF9ka0oAABiWkSuKAAAY1A8rygAAEVsfcorAAA5crvLKwAASmfCzCsAAGNRPM4rAABnTJLPKwAAhlQG6i4AAI1KFOsuAABfTT3tLgAAkUk17i4AANI/N+8uAADxOkE=","809ee2a8cbf6ea00438add00ec6fd5ab18c45cec2393962b2d43b736df5048ad"),
        (6,"ayIAAI82iWwiAABVazNtIgAAcXN4biIAAGZ8WIolAABmUEKLJQAAaWRAjCUAAImDh40lAACAdVGOJQAAb2dyjyUAAGheVqooAAB+X06rKAAAoW9rrCgAAKlpa60oAABegmauKAAAY1A8rygAAEeWgcorAABFgJLLKwAAVVyGzCsAAGFXP84rAABKK4LPKwAAd1Ie6i4AAFs1N+suAABPRUTtLgAAeUs57i4AAKJGOe8uAADzREU=","efc6bdf5b0e127e947b0c628cf4bb184599372ae6e9d7cda9adc0a702c7ba1e4"),
        (8,"ayIAALkc1W0iAACrMstuIgAAhEaBiiUAAGlQSYwlAACIaLOOJQAAen6ojyUAAGtsb6soAABkWEWtKAAAWLWQrigAAGNQPK8oAABKyobKKwAAU5JezCsAAF9fQs4rAAAnA23PKwAAY0876i4AABkZY+suAAA7Ok3tLgAAWk0+7y4AAPVQSg==","400edd5c5bafd6cfc39a2602e3be7ff945da57f728c972330f60856e31ec7094"),
        (10,"ayIAALkc1mwiAABkTzxtIgAAqzLLbiIAAIRGgYolAABpUEmMJQAAiGizjiUAAHp+qY8lAABrbHCrKAAAZFhGrSgAAFi1kK4oAABjUDyvKAAASsuGyisAAFOSXswrAABfYELOKwAAJwNtzysAAGNPPOouAAAZGWPrLgAAOzpN7S4AAFlNPu8uAAD1UEo=","2afb10dbab9360f13a335af78dee5d01ca9950ac73823f58fada7f6b7fd3f678"),
        (12,"ayIAAI82iWwiAABVazNtIgAAcXN4biIAAGZ8WIglAABjTjyJJQAAaVZGiiUAAHd5WYslAACHf2iMJQAAd25hjSUAAGtjY44lAABeTj6qKAAAfl9OqygAAKFva6woAACpaWutKAAAXoJmrigAAGNQPK8oAABHloHLKwAASU1GzCsAAE5rjs0rAABZaFjOKwAAY1I+zysAAF5KbdArAABlQkbRKwAAXEYt6i4AAFs1N+suAABPRUTtLgAAeUs57i4AAKJGOe8uAADzREU=","2871352c964d4073db49d9345f5423ceff31a0a5a72bfbefeb89ff5ba9a2ff7d"),
        (14,"aiIAAH1BN2siAAB9QTdsIgAAbVsubSIAAGZ1Km4iAABvcjBvIgAAfUE3iCUAAGRHN4klAACCRjeKJQAAiV0/iyUAAJVnSIwlAACOSDyNJQAAfUE3jiUAAGRHN6ooAACXT0irKAAAu1xhrCgAAMNZZq0oAAB9QTeuKAAAfUE3rygAAG1JVssrAABRQUDMKwAAak5/zSsAAIBATs4rAAB9QTfPKwAAgkBH0CsAAIlCRdErAABcPSfqLgAAmEEe6y4AAH1BN+wuAAB9QTftLgAAlz0y7i4AALo3M+8uAADCNDk=","12e8c26a7020512c67c2420a148402e61befb4436f2586fbe39683d68a272017"),
        (16,"aiIAAHpCN2siAAB6QjdsIgAAbFovbSIAAGZxLG4iAABubjFvIgAAekI3iCUAAGRIN4klAAB+RziKJQAAhVw/iyUAAJBkR4wlAACKSTyNJQAAekI3jiUAAGRIN6ooAACST0erKAAAsltdrCgAALlYYq0oAAB6QjeuKAAAekI3rygAAGxKU8srAABTQkDMKwAAak54zSsAAH1BTM4rAAB6QjfPKwAAfkFF0CsAAIVDRNErAABdPyrqLgAAk0Ih6y4AAHpCN+wuAAB6QjftLgAAkT8z7i4AALE5NO8uAAC4Nzk=","d7bd11a2695755f441558035cb59bb4da56a44a4a68067270b649c75c99b56bf"),
        (18,"ayIAAGBVOWwiAABFiiptIgAAQKwpbiIAAFiGN4klAABlXz2KJQAAeYZMiyUAAI2QWowlAAB7aUyOJQAAY087qigAAJNqXKsoAADTgIisKAAApnOBrigAAFdWUK8oAABRS0TLKwAAQkZUzCsAAEllsM0rAABeVmzOKwAAZFFKzysAAGtTbtArAABgRTfRKwAAWEUy6i4AAJVQD+wuAABtTzntLgAAoUY27i4AANE+Pu8uAABwOTLwLgAAYU468S4AAGNPOw0yAABiTjsOMgAAYU06DzIAAGJOOg==","429efbbdf1c9d60c6f7d4fff99510f699d9587bd0bd3f88f16d4c4a1739a7464"),
        (20,"aiIAAGhNO2siAABqTDlsIgAATX8qbSIAAEqdKW4iAABxYTJvIgAAZE47iCUAAGNPO4klAABvUDqKJQAAfHxJiyUAAI6AUowlAACBTDyNJQAAZk06jiUAAGNOO6ooAACTZFerKAAAy3d9rCgAALxeaK0oAABoTTuuKAAAa0pCrygAAFNKQssrAABGRVDMKwAAWVmVzSsAAHVFR84rAABtSj7PKwAAd0lW0CsAAGJENtErAABYRjPqLgAAlEwS6y4AAGhNO+wuAABxSTntLgAAoEM07i4AAMs7Oe8uAABvOTHwLgAAYU468S4AAGNPOw0yAABiTjsOMgAAYU06DzIAAGJOOg==","942e9aac7fe7ddd31c47dbb75b2c1a8622038b80fc43a5e36108ec440e114519"),
        (22,"","9f314b91b8ec1f3cd040c9b74534fbd2a1f15e070cac77f8ab00e8db720dfcf5"),
    ]
    write_mode6_projected_reference(directory,"argb-dual",phases)


def native_filter_row(row,kind,strength,color):
    """Independent exact BGI1.656.2 ARGB temporary row definition."""
    def s16(n):return (n+32768)%65536-32768
    result=[]
    for x,rgba in enumerate(row):
        if kind in (1,2) and rgba[3]==0 and ((x^1)>=len(row) or row[x^1][3]==0):
            result.append((0,0,0,0))
            continue
        if kind==3 and color==0:
            a=rgba[3]
            if not a or not strength:result.append(tuple(rgba));continue
            w=(256-a)*a;total=a*256+w
            sc=(a*(256-strength)*65536%2**32)//total
            dc=(w*65536%2**32)//total
            result.append(tuple((v*sc+v*dc)%2**32//65536%256 for v in rgba[:3])+(total//256,))
            continue
        out=list(rgba);grey=sum(v*w for v,w in zip(rgba,(77,150,29)))
        color_lanes=(color>>16&255,color>>8&255,color&255,color>>24&255)
        for lane,(d,c) in enumerate(zip(rgba,color_lanes)):
            if lane==3 and kind!=5:continue
            if kind==1:value=d+s16(((d^c)-d)*(s16(strength)//2))//128
            elif kind==2:value=d+s16((grey*c//65536-d)*(strength//2))//128
            elif kind==3:value=min((d*(256-strength))%65536+(c*strength)%65536,65535)//256
            elif kind==4:value=d+(c*strength)%65536//256
            elif kind==5:value=d-(c*strength)%65536//256
            else:raise ValueError("invalid native filter kind")
            out[lane]=min(255,max(0,value))
        result.append(tuple(out))
    return result


def native_filter_image(pixels,width,filters):
    result=list(pixels)
    for kind,strength,color in filters:
        for y in range(0,len(result),width):
            result[y:y+width]=native_filter_row(result[y:y+width],kind,strength,color)
    return result


def write_mode6_filter_reference(directory: Path) -> None:
    """Original filtered route keeps the selected raw source format
    through clipped 4104F0 temporary + same-format 42FA60 filters.
    Final current 40B6B0 uses its source1 Q7 or source2 saturated p0
    bitmap math. Unfiltered endpoints still use the direct projector.
    """
    phases=[
        (1,"DRkAABMlDA4ZAAABAwEqHAAAAQsBKxwAABVRDSwcAAA1kyEtHAAAZqtBLhwAAC8zHkgfAAAADABJHwAABYIDSh8AAB3BE0sfAABVsDZMHwAAjKBaTR8AAJ6Qfk4fAABET2BpIgAAQq8qaiIAAHymUGsiAACvlHNsIgAAK4SWbSIAACF0uG4iAABNW1iJJQAAcWdIiiUAANmJi4slAAC6ebCMJQAAWWnTjSUAAH5Z5I4lAAC0SDSPJQAAJAkIqSgAAC8wQ6ooAABHbcirKAAAbV2frCgAAKVNZK0oAADQPC+uKAAAjCIkrygAABoGB8krAAAKCQrKKwAAlFIeyysAAIE3EMwrAABHGQzNKwAAAQAA6i4AABEJAQ==","1fe1ab90dc66204d0b053666e5d518b61562f0bdfba7b6ed1faa52b1b309461b"),
        (2,"CBkAAO84AQkZAADvOAEKGQAA7zgBCxkAAO84AQwZAADvOAENGQAA/B0NDhkAAO47AA8ZAADvOAEoHAAA7zgBKRwAAO84ASocAADuMwArHAAA+mkMLBwAANqrIC0cAACJk0AuHAAAwAsfLxwAAO84AUgfAADvNAFJHwAA6roCSh8AAPL5EksfAAC6iDdMHwAAY5hbTR8AAHGof04fAACrd2FPHwAA7zgBaCIAAO84AWkiAACtlytqIgAAk55RayIAAECscmwiAADEvJdtIgAAzky5biIAAKJjWW8iAADvOAGIJQAA7zgBiSUAAJ5fSYolAAA2sYqLJQAAVUGxjCUAALZR0o0lAACRYeWOJQAAW3A1jyUAAMoxCagoAADvOAGpKAAAwAhCqigAAKhVyasoAACCZZ6sKAAASnVlrSgAAD8ELq4oAABjGiWvKAAA9T4GyCsAAO84AckrAADlMQvKKwAAe2ofyysAAG4PEcwrAACoIQ3NKwAA7jgBzisAAO84Ac8rAADvOAHoLgAA7zgB6S4AAO84AeouAAD+MQDrLgAA7zgB7C4AAO84Ae0uAADvOAHuLgAA7zgB7y4AAO84AQ==","5dc4aa99c726e64c99ab4248bdf1169359c4f0ee54fca03b543c3399ce9f79cb"),
        (4,"CBkAAHtNKgkZAAB7TSoKGQAAe00qCxkAAHtNKgwZAAB7TSoNGQAAgTosDhkAAHpPKg8ZAAB7TSooHAAAe00qKRwAAHtNKiocAAB6SSgrHAAAgnU9LBwAAHOlVC0cAABJiFYuHAAAYiUqLxwAAHtNKkgfAAB7SilJHwAAe7FJSh8AAIHkYUsfAABihlRMHwAANohhTR8AAD2Zek4fAABaeWVPHwAAe00qaCIAAHtNKmkiAABbj09qIgAATpNjayIAACSUbmwiAABotZZtIgAAa2GPbiIAAFVoW28iAAB7TSqIJQAAe00qiSUAAFNjUYolAAAgmHuLJQAALUd6jCUAAF9jm40lAABNa6WOJQAAMWZCjyUAAGhDKKgoAAB7TSqpKAAAYiQ9qigAAFhklqsoAABFaX2sKAAAKGpbrSgAACAOIa4oAAAzJCavKAAAflMvyCsAAHtNKskrAAB2Ry3KKwAAQWU4yysAADgcGswrAABWMiPNKwAAek0qzisAAHtNKs8rAAB7TSroLgAAe00q6S4AAHtNKuouAACCSSrrLgAAe00q7C4AAHtNKu0uAAB7TSruLgAAe00q7y4AAHtNKg==","ff329de3c3b72a6a9f897252dadd3def04ad6f252d57242d48831f71200c3432"),
        (6,"CBkAAFVefQkZAABVXn0KGQAAVV59CxkAAFVefQwZAABVXn0NGQAAWFR+DhkAAFVffQ8ZAABVXn0oHAAAVV59KRwAAFVefSocAABVXHwrHAAAWXKGLBwAAFGKki0cAAA8fJMuHAAASUp9LxwAAFVefUgfAABVXHxJHwAAVZCMSh8AAFiqmUsfAABJe5JMHwAAM3yZTR8AADaEpU4fAABFdJtPHwAAVV59aCIAAFVefWkiAABFf49qIgAAP4GaayIAACmCn2wiAABMkrNtIgAATWiwbiIAAEJrlm8iAABVXn2IJQAAVV59iSUAAEFpkIolAAAnhKaLJQAALluljCUAAEdpto0lAAA+bbuOJQAAMGqJjyUAAExZfKgoAABVXn2pKAAASUmGqigAAERps6soAAA6bKesKAAAK2yWrSgAACc+eK4oAAAxSXuvKAAAV2F/yCsAAFVefckrAABTW37KKwAAOGqEyysAADRFdcwrAABDUHnNKwAAVV59zisAAFVefc8rAABVXn3oLgAAVV596S4AAFVefeouAABZXH3rLgAAVV597C4AAFVefe0uAABVXn3uLgAAVV597y4AAFVefQ==","76256bdda394f2f6a98c8a9d3fb72c3f38fe8b458329973f16313c0e6e14754a"),
        (8,"CBkAAG3/+wkZAABt//sKGQAAbf/7CxkAAG3/+wwZAABt//sNGQAAcP/8DhkAAG3/+w8ZAABt//soHAAAbf/7KRwAAG3/+yocAABt//orHAAAcf//LBwAAGn//y0cAABU//8uHAAAYf/7LxwAAG3/+0gfAABt//pJHwAAbf//Sh8AAHD//0sfAABh//9MHwAAS///TR8AAE7//04fAABd//9PHwAAbf/7aCIAAG3/+2kiAABd//9qIgAAV///ayIAAEH//2wiAABk//9tIgAAZf//biIAAFr//28iAABt//uIJQAAbf/7iSUAAFn//4olAAA///+LJQAARv//jCUAAF///40lAABW//+OJQAASP//jyUAAGT/+qgoAABt//upKAAAYf//qigAAFz//6soAABS//+sKAAAQ///rSgAAD/99q4oAABJ//mvKAAAb//9yCsAAG3/+8krAABr//zKKwAAUP//yysAAEz/88wrAABb//fNKwAAbf/7zisAAG3/+88rAABt//voLgAAbf/76S4AAG3/++ouAABx//vrLgAAbf/77C4AAG3/++0uAABt//vuLgAAbf/77y4AAG3/+w==","ab5c47e30579a5dd71b93a492cd23f488f13924e0a58a5f75c5779449b2e0b9f"),
        (10,"CBkAAAD97wkZAAAA/e8KGQAAAP3vCxkAAAD97wwZAAAA/e8NGQAAAP3wDhkAAAD97w8ZAAAA/e8oHAAAAP3vKRwAAAD97yocAAAA/e4rHAAAAP3zLBwAAAD98y0cAAAA/fMuHAAAAP3vLxwAAAD970gfAAAA/e5JHwAAAP3zSh8AAAD980sfAAAA/fNMHwAAAP3zTR8AAAD9804fAAAA/fNPHwAAAP3vaCIAAAD972kiAAAA/fNqIgAAAP3zayIAAAD982wiAAAA/fNtIgAAAP3zbiIAAAD9828iAAAA/e+IJQAAAP3viSUAAAD984olAAAA/fOLJQAAAP3zjCUAAAD9840lAAAA/fOOJQAAAP3zjyUAAAD97qgoAAAA/e+pKAAAAP3zqigAAAD986soAAAA/fOsKAAAAP3zrSgAAAD76q4oAAAA/e2vKAAAAP3xyCsAAAD978krAAAA/fDKKwAAAP3zyysAAAD958wrAAAA/evNKwAAAP3vzisAAAD9788rAAAA/e/oLgAAAP3v6S4AAAD97+ouAAAA/e/rLgAAAP3v7C4AAAD97+0uAAAA/e/uLgAAAP3v7y4AAAD97w==","af03ec7c4c5b4d06d585c7584cc7a63d9ecf20528d8f71e921f706e0c3d8194a"),
        (12,"CBkAAAD02gkZAAAA9NoKGQAAAPTaCxkAAAD02gwZAAAA9NoNGQAAAP3iDhkAAAD12g8ZAAAA9NooHAAAAPTaKRwAAAD02iocAAAA+NsrHAAAAP3oLBwAAAD98y0cAAAA/fMuHAAAAP3rLxwAAAD02kgfAAAA+dtJHwAAAP3qSh8AAAD980sfAAAA/fNMHwAAAP3zTR8AAAD9804fAAAA/fNPHwAAAPTaaCIAAAD02mkiAAAA/fNqIgAAAP3zayIAAAD982wiAAAA/fNtIgAAAP3zbiIAAAD9828iAAAA9NqIJQAAAPTaiSUAAAD984olAAAA/fOLJQAAAP3zjCUAAAD9840lAAAA/fOOJQAAAP3zjyUAAAD636goAAAA9NqpKAAAAP3zqigAAAD986soAAAA/fOsKAAAAP3zrSgAAAD9864oAAAA/fCvKAAAAPjeyCsAAAD02skrAAAA+N7KKwAAAP3zyysAAAD97MwrAAAA/eTNKwAAAPTazisAAAD02s8rAAAA9NroLgAAAPTa6S4AAAD02uouAAAA+dzrLgAAAPTa7C4AAAD02u0uAAAA9NruLgAAAPTa7y4AAAD02g==","681966e97f944f990fece0a305763f3d6cf1236ca2b07d252394f1b760c24feb"),
        (14,"CBkAAAD02gkZAAAA9NoKGQAAAPTaCxkAAAD02gwZAAAA9NoNGQAAOPTfDhkAAAD02g8ZAAAA9NooHAAAAPTaKRwAAAD02iocAAAA9NorHAAAAPTzLBwAAAD96i0cAAAA9PMuHAAAAP3pLxwAAAD02kgfAAA4+vNJHwAAAPTbSh8AAAD940sfAAAA/fNMHwAAAP3aTR8AAAf92k4fAAAA/dpPHwAAAPTaaCIAAAD02mkiAAA4/fNqIgAAAP3zayIAAA/082wiAAA49NptIgAAAPTabiIAAAD0828iAAAA9NqIJQAAAPTaiSUAAAD92oolAAAA/dqLJQAAAPTajCUAAAD02o0lAAAA9POOJQAAEvTzjyUAAAD586goAAAA9NqpKAAAAPTzqigAADj086soAAAA/dqsKAAACv3arSgAACH08a4oAAAA/eyvKAAAAPfayCsAAAD02skrAAAA9NrKKwAAAPTzyysAAAD94cwrAAAA9N/NKwAAAPTazisAAAD02s8rAAAA9NroLgAAAPTa6S4AAAD02uouAAAA9NrrLgAAAPTa7C4AAAD02u0uAAAA9NruLgAAAPTa7y4AAAD02g==","b31cff7fca14a8843ec59d7a704f32f41c5728648ce9d743fa219d6fb1af594e"),
        (16,"CBkAAAD//wkZAAAA//8KGQAAAP//CxkAAAD//wwZAAAA//8NGQAAAP9fDhkAAAD//w8ZAAAA//8oHAAAAP//KRwAAAD//yocAAAA//8rHAAAAP9zLBwAAAB9/y0cAAAA/3MuHAAAAH1pLxwAAAD//0gfAAAA/3NJHwAAAP9bSh8AAAB9Y0sfAAAAfXNMHwAAAH3/TR8AAId9/04fAAAAff9PHwAAAP//aCIAAAD//2kiAAAAfXNqIgAAAH1zayIAAI//c2wiAAAA//9tIgAAAP//biIAAAD/c28iAAAA//+IJQAAAP//iSUAAAB9/4olAAAAff+LJQAAAP//jCUAAAD//40lAAAA/3OOJQAAAP9zjyUAAAB5c6goAAAA//+pKAAAAP9zqigAAAD/c6soAAAAff+sKAAAAH3/rSgAAKH/ca4oAAAAff+vKAAAAHf/yCsAAAD//8krAAAA///KKwAAAP9zyysAAAB9YcwrAAAA/1/NKwAAAP//zisAAAD//88rAAAA///oLgAAAP//6S4AAAD//+ouAAAA///rLgAAAP//7C4AAAD//+0uAAAA///uLgAAAP//7y4AAAD//w==","5ca13dfce90abd008305da1edc4d53c69a2f67b824f9f0b028b75200663a0980"),
        (18,"CBkAAAA98gkZAAAAPfIKGQAAAD3yCxkAAAA98gwZAAAAPfINGQAA/z0ADhkAAAA9AA8ZAAAAPfIoHAAAAD3yKRwAAAA98iocAAAAPfIrHAAAAD1zLBwAAAB9/y0cAACFPf8uHAAAAP//LxwAAAA98kgfAAD/SXNJHwAAAD30Sh8AAAB9/0sfAAAAfXNMHwAAAH3yTR8AAAB98k4fAAAAffJPHwAAAD3yaCIAAAA98mkiAAD/fXNqIgAAAH3/ayIAAM89ZWwiAAD/PfJtIgAAAD3ybiIAAAA9/28iAAAAPfKIJQAAAD3yiSUAAAB98oolAAAAffKLJQAAAD3yjCUAAAA98o0lAAAAPXOOJQAAAD1zjyUAAAD/c6goAAAAPfKpKAAAAD01qigAAP89c6soAAAAffKsKAAAxX3yrSgAAPE9/64oAAAAX/+vKAAAAEPyyCsAAAA98skrAAAAPfLKKwAAAD1zyysAAKH/AcwrAAAAPQDNKwAAAD3yzisAAAA98s8rAAAAPfLoLgAAAD3y6S4AAAA98uouAAAAPfLrLgAAAD3y7C4AAAA98u0uAAAAPfLuLgAAAD3y7y4AAAA98g==","e32e45190628e60cca0aa7855153b846373090bd8b583d2743b8f699a283e41a"),
        (20,"XkMHAFFYYF9DBwBSTF9+RgcAXk4/f0YHAG5MW59JBwAvRli9TAcAKmk+vkwHAENeTb9MBwBxX3vcTwcAak9D3U8HAIdeSN5PBwBOWUjfTwcAWVRC/lIHAGhRPQ==","ac3cf378446a632ef8822443876abbf98127e142946faa9884164dde38e51bf4"),
        (22,"XkMHAEJHTV9DBwBDPk1+RgcAWUo7f0YHAFs/Sp9JBwAZISe9TAcAFioavkwHAC8/M79MBwBIPEzcTwcAZUxA3U8HAFg/MN5PBwA8RTffTwcAT0s6/lIHAGVOOw==","6d2a526245e6e57a761a6d36b7b57f2af59a7d1c6dedd28c9c03485891d473fe"),
        (26,"PkAHAF9FSD9ABwBnPSldQwcAY045XkMHACQ5TV9DBwAvK059RgcAZzo5fkYHADU2N39GBwBdLE6cSQcAZ008nUkHAGdGOZ5JBwBHQEufSQcADREVvEwHAGc9Or1MBwAMFA2+TAcAMC4pv0wHAEkrQNxPBwBmN1DdTwcATS0l3k8HACw2MN9PBwAuPjX9UgcAR0FL/lIHAGZDOP9SBwBoSjs=","3c4c67294a699382fad5a9c76078897bd898327e4051ab7a9ff437ff07763dc9"),
        (28,"PkAHAFpKNj9ABwBWTDRdQwcAYU46XkMHAFRuNF9DBwB5b0t9RgcAVVwzfkYHAGdpP39GBwBwaFicSQcAXFI3nUkHAF1lOJ5JBwBrW0OfSQcAJnKMu0wHAGNPO7xMBwBVZjO9TAcAdpRLvkwHAKNvZ79MBwBmYYzcTwcAVE8y3U8HAI12Wd5PBwB9Ym7fTwcAZlVj/VIHAF5MPP5SBwBbV13/UgcAbE86","26a9621c0144cdb3e4bd8ff11a7496e85593512f1f37732f7935bbf9699273d9"),
        (30,"","9f314b91b8ec1f3cd040c9b74534fbd2a1f15e070cac77f8ab00e8db720dfcf5"),
    ]
    write_mode6_projected_reference(directory,"filter",phases)


def write_fixed16_filter_reference(directory: Path, argb: bool = False) -> None:
    """Authored RGB1 or ARGB2 source, exact fixed16 geometry, filters after Q4/nearest."""
    import hashlib
    raw=bytes(v for i in range(63) for v in ((17*i+5)&255,(201-5*i)&255,(11*i+3)&255,(0,0,1,127,254,255,64)[i%7] if argb else 255))
    peer=bytes(v for i in range(63) for v in ((193-7*i)&255,(17+11*i)&255,(220-5*i)&255,255))
    def reduce(image):
        def pixel(x,y):return image[(y*9+x)*4:(y*9+x+1)*4]
        return bytes(z for y in range(4) for x in range(5)
            for a,b,c,d in zip(pixel(2*x,2*y),pixel(2*x,min(2*y+1,6)),pixel(min(2*x+1,8),2*y),pixel(min(2*x+1,8),min(2*y+1,6)))
            for z in [((a+b+1)//2+(c+d+1)//2+1)//2])
    mixed=reduce(raw) if argb else bytes((a+b)//2 for a,b in zip(reduce(raw),reduce(peer)))
    def lerp(a,b,k):return tuple(x+(y-x)*k//16 for x,y in zip(a,b))
    def mip_tap(x,y):return mixed[(y*5+x)*4:(y*5+x+1)*4] if 0<=x<5 else bytes(4)
    virtual=[]
    for y,offset in enumerate((-65536,16384,-65536,-147456)):
        for x in range(7):
            left=x+(offset>>16);virtual.extend(lerp(mip_tap(left,y),mip_tap(left+1,y),(offset>>12)&15))
    # Native authored geometric controls: exact clipped Q16 inverse
    # raster, nearest vs signed Q4, with source1 coverage promotion.
    nearest=(8,9,17,13,0,0,32768,0,0,32768,False,256)
    rotated=(794,587,6,13,270094,-366979,23170,30893,-23170,30893,True,229)
    projected=(8,6,11,10,115864,-283779,56755,32767,-32767,56755,True,256)
    dual=(8,10,7,5,-32768,-32768,65536,0,0,65536,True,256)
    ticks=[1, 2, 4, 6, 8, 10, 12, 14, 16, 18, 22, 24]
    digests=['6731472da8abdfbf0d4a10a41376fe6d2154d8deb99a6a9b831ddf7052efaa30', 'cb0a6acf526d92f120db5fa665ac5550292c9a48b7275c8739b3726f99025a8c', '08230c486b0170f944e4653648ece709dbe3522db09921032b99bc8917c88e53', '6106157ca014e365bc6ee7ffff58002c3a4de41d0ca85897de01ea279a4ee6c0', '0aeba8a0d2066c4aab0d6ec1e523bb2f488a81a623865568473c6bdbe2fca7ab', '177fd7ce8d3b47f084f85733ec22285a32f810f0f350b131a7abb3f8ff35df92', 'cca5b07cf2d495ae8b7674defeb91a26ffc587b75fe47992cca577fa6acaded5', '65359da02a40bd361fd844a1cae2ab55292d1d1c3370b7c8429589da8354c883', '00e360ef7fe17e8791cbd71ead70c1eaa5f5bf4ffa0deca55f6355ed000196c8', '1254131ef1f5c493428250fb0ed307896dea21cbb2b63c98bc60ab0125349eed', 'fb3157e93039a29fc7bb50556d57e826a93575615d82235e572b0c90c6260ecb', '9f314b91b8ec1f3cd040c9b74534fbd2a1f15e070cac77f8ab00e8db720dfcf5']
    if argb:digests=['e41eb96963c171a466b82a62a1285b88fd0919ea7ee67934a1e1bd58a148103a', '22ea840cb0020343ed9702b1c4c6ad4d7324f863e8cc389bba1559afabdd28e7', 'e7879a0b7a1c1c0e4ddea04d975cebf407b064beb5c8accc50f49d5e40597b7e', '799eae6e2b958e73fc7888c02daf82bdd4d49a4f87f22bcc81dede89efd68a21', '08031e3e12fac2afd25e8048cb1ff220a3b268576b4e55d36ccd9d6e0fe0882d', '551fb8967440998ec4b30d907655a3df701adadeaecfcc559f0b7386cdee3846', '7de95bfd4e1ae1b40b6b42ce8fe2f67e9845756c0dd50387de959c27f4f08abc', 'b48686367793a6dc862674b20cfebdb9a6f1e7bfa222fd67cc091520710ae5cf', 'dc20119f7260fc0d648774ebf712f6b2c5222ad03580b415af6426a734f8ab8f', 'be9b546ecdd6ab2fecb48f0c8f06dbaeb070640d5792418d9d91f59ddbe08569', 'a325d8d2acf60a8370fd9b145160e634f5add997080d6927c6a1367e2e2b4eb7', '9f314b91b8ec1f3cd040c9b74534fbd2a1f15e070cac77f8ab00e8db720dfcf5']
    updates={2:[(0,1,256,0xef3801)],4:[(1,2,128,0x13f1ce)],6:[(2,3,127,0x3070d2)],8:[(2,3,127,0)],
        10:[(3,4,255,0x19c07f),(4,5,129,0x80f00419)],14:[(1,2,65535,0xc9138f)],18:[(5,1,32768,0xa153e7)]}
    active={};directory.mkdir();cases=[]
    for phase,tick in enumerate(ticks):
        for slot,kind,strength,color in updates.get(tick,[]):active[slot]=kind,strength,color
        if tick==22:active.clear()
        out=bytearray(bytes((100,80,60,255))*800*600)
        if tick!=24:
            dx,dy,w,h,u0,v0,ux,vx,uy,vy,q4,coverage=nearest if tick<=6 else rotated if tick<=10 else projected if tick<=14 else dual
            src,sw,sh=(raw,9,7) if tick<16 else (virtual,7,4)
            def tap(x,y):
                if not(0<=x<sw and 0<=y<sh):return (0,0,0,0)
                sample=tuple(src[(y*sw+x)*4:(y*sw+x+1)*4])
                return sample if argb else (*sample[:3],255)
            tmp=[]
            for y in range(h):
                for x in range(w):
                    u,v=u0+x*ux+y*uy,v0+x*vx+y*vy
                    if q4:
                        i,j=u>>16,v>>16;fx,fy=(u>>12)&15,(v>>12)&15
                        pixel=lerp(lerp(tap(i,j),tap(i+1,j),fx),lerp(tap(i,j+1),tap(i+1,j+1),fx),fy)
                    else:pixel=tap((u+32768)>>16,(v+32768)>>16)
                    tmp.append(pixel)
            tmp=native_filter_image(tmp,w,[active[slot] for slot in sorted(active)])
            for y in range(h):
                for x in range(w):
                    pixel=tmp[y*w+x];alpha=pixel[3]
                    if alpha<2:continue
                    peer_x=x^1
                    direct=argb and not active
                    copy=not direct and coverage==256 and alpha>=254 and (peer_x>=w or tmp[y*w+peer_x][3]>=254)
                    k=(128 if direct and alpha>=254 else alpha//2)*coverage//256
                    at=((dy+y)*800+dx+x)*4
                    for lane,s in enumerate(pixel[:3]):
                        d=out[at+lane];out[at+lane]=s if copy else d+(s-d)*k//128
        if hashlib.sha256(out).hexdigest()!=digests[phase]:raise RuntimeError("Independent fixed16 filter pixels differ")
        name=f"frame-{phase+1}.rgba";(directory/name).write_bytes(out);cases.append({"file":name,"tick":tick})
    (directory/"manifest.json").write_text(json.dumps({"schema":"ethornell.native-fixed16-argb-filter-oracle.v1" if argb else "ethornell.native-fixed16-filter-oracle.v1",
        "width":800,"height":600,"cases":cases}),encoding="utf-8")



def write_plain_argb_filter_reference(directory: Path) -> None:
    """Authored deterministic plain ARGB first slot, then exact in-place rows."""
    raw=[((17*i+5)&255,(201-5*i)&255,(11*i+3)&255,(0,0,1,127,254,255)[i]) for i in range(6)]
    replacement=[(63,127,169,254)]*6
    ticks=[1,2,4,6,8,12,14,16,18,20,22,24]
    digests=['27dd77b283fb30d512464c7a36f6aa4a46104f1ac5c14509c59b96d4eab45959', '0da64dac1c0ea33defdb136ac6e217e91e4eaa46eab56700d99ab4e31ead2b36', 'd9265adfd2de442f4f7f9fe2b54e8c951dd6506e994f5a19e8fefc856155bc9f', 'd142c7eaddb1050f0b9d4ea79fda60ed782b259306ec9beafe37012fb4d93ed8', '433b17313dbc1d0c8022961a8d93a6d75468f7459445cd3614521bd3b7288a88', '013bfef0a03c46fd383c4b1854534952d83dfb115169d8a82bcc160c4777e075', 'd6d47d54fefd8c96c8059dff76aefedd6b81d7447d7ead66ae4519c19bff219e', 'a24b92739e75f9d58decd85f7f1fb453fb69d68f6ed14ad9ec32ef2ee8343fc9', 'fe30ce14b239e1d8440e631ac6d08cf8be35763de20ca2c254d1eea39d40c845', '9f314b91b8ec1f3cd040c9b74534fbd2a1f15e070cac77f8ab00e8db720dfcf5', '9099a39966961cbb2d886e73f948196b691103bd24f4973a3cab9e4521fa9758', '9ad08cf62e23f6ce665b07b0c6708cead053cf69e32d3740ba4f5b31a1a3ef49']
    updates={2:(0,1,256,0xef3801),4:(1,3,127,0),6:(2,5,129,0x80f00419),
             12:(0,3,0,0),16:(0,4,256,0xff19384f)}
    active={};directory.mkdir();cases=[]
    for phase,tick in enumerate(ticks):
        if tick in updates:
            slot,kind,strength,color=updates[tick];active[slot]=(kind,strength,color)
        if tick==24:active.clear()
        out=bytearray(bytes((100,80,60,255))*800*600)
        if tick!=20:
            x,y,p=(2,3,0) if tick<=6 else (-1,598,27) if tick==8 else (798,598,27) if tick==12 else (5,6,27) if tick<=16 else (6,8,27)
            dx,dy=max(x,0),max(y,0);right,bottom=min(x+3,800),min(y+2,600);w,h=right-dx,bottom-dy
            source=raw if tick<22 else replacement
            tmp=[source[(yy-y)*3+xx-x] for yy in range(dy,bottom) for xx in range(dx,right)]
            tmp=native_filter_image(tmp,w,[active[slot] for slot in sorted(active)])
            for yy in range(h):
                for xx in range(w):
                    src=tmp[yy*w+xx];a=src[3];peer=xx^1
                    if a<2:continue
                    copy=p==0 and a>=254 and (peer>=w or tmp[yy*w+peer][3]>=254)
                    k=(a//2)*(256-p)//256;at=((dy+yy)*800+dx+xx)*4
                    for lane,c in enumerate(src[:3]):
                        d=out[at+lane];out[at+lane]=c if copy else d+(c-d)*k//128
        if hashlib.sha256(out).hexdigest()!=digests[phase]:raise RuntimeError("Independent plain ARGB filter pixels differ")
        name=f"frame-{phase+1}.rgba";(directory/name).write_bytes(out);cases.append({"file":name,"tick":tick})
    (directory/"manifest.json").write_text(json.dumps({"schema":"ethornell.native-plain-argb-filter-oracle.v1",
        "width":800,"height":600,"cases":cases}),encoding="utf-8")

def write_backml_version_reference(directory: Path) -> None:
    """Independent native 1.656.2 virtual bitmap final-router, authored source bytes."""
    directory.mkdir()
    phases=[
        (1,2,128,65536,0),(1,3,128,65536,0),(1,4,27,32768,1),(1,5,255,65536,0),
        (1,6,128,32768,1),(1,7,27,65536,0),(1,8,256,65536,0),(1,9,127,32768,1),
        (1,0x21,0,65536,0),(1,0x26,27,32768,1),(1,0x27,255,65536,0),(1,0x40,0,65536,0),
        (1,0x41,0,65536,0),(1,0xff,4,32768,1),
        (2,2,128,65536,0),(2,3,27,32768,1),(2,4,255,65536,0),(2,5,0,65536,0),
        (2,6,256,32768,1),(2,7,27,65536,0),(2,8,256,65536,0),(2,9,127,32768,1),
        (2,0x22,0,65536,0),(2,0x24,0,32768,1),(2,0x26,27,32768,1),
        (2,0x40,0,65536,0),(2,0x80,17,65536,0),(2,0xc1,0,65536,0),
        (2,0xff,3,65536,0),(2,0xff,4,65536,0),
    ]
    rgb=((200,100,40),(20,240,190),(255,0,127),(1,250,5),(0,0,0),(80,160,240))
    alphas=(254,255,128,27,0,1)
    def sample(x: int,y: int,anchor: int,linear: int) -> tuple[int,...]:
        q=x*65536-anchor
        def tap(i: int)->tuple[int,...]:return (*rgb[y*3+i],alphas[y*3+i]) if 0<=i<3 and 0<=y<2 else (0,0,0,0)
        if not linear:return tap((q+32768)//65536)
        left,right=tap(q//65536),tap(q//65536+1)
        return tuple(v+(z-v)*((q>>12)&15)//16 for v,z in zip(left,right))
    def bitmap(s: tuple[int,...],d: tuple[int,...],fmt: int,mode: int,p: int,peer_alpha: int)->bytes:
        if 0x21<=mode<=0x27:mode,p=(2,3,4,6,7,8,9)[mode-0x21],256-p
        a=s[3]
        if mode==0x40:return bytes((0,0,0,255) if (any(s[:3]) if fmt==1 else (a==255 if p==0 else a!=0)) else (*d,255))
        if mode==0x41:return bytes((0,0,0,255))
        if mode==0xff:
            if p==3:return bytes((a,a,a,255))
            return bytes((*s[:3],255) if fmt==1 or a>=254 and peer_alpha>=254 else (*d,255))
        if mode==0x80:return bytes((*s[:3],255) if fmt==1 else (0,0,0,255))
        if mode==0xc1:return bytes((*tuple((v*(256-p)+255*p)//256 for v in s[:3]),255) if fmt==1 else (*d,255))
        if mode in (5,0xc0):return bytes((*tuple(v*(256-p)//256 for v in s[:3]),255) if fmt==1 else ((0,0,0,255) if p==0 else (*d,255)))
        result=[]
        k=(a//2)*p//256
        for sv,dv in zip(s[:3],d):
            weighted=sv*p//256 if fmt==1 else sv*k//128
            if mode==2:v=dv if fmt==2 and p==256 else dv+weighted
            elif mode==3:v=dv if fmt==1 or p==256 else dv-weighted
            elif mode==4:v=dv+((sv-256)*(p//2)*(dv*2)//65536 if fmt==1 else (sv*dv//256-dv)*k//128)
            elif mode==6:
                if fmt==2:weighted=sv*(a*p//256)//256
                v=dv+weighted-dv*weighted//256
            elif mode==7:v=dv if fmt==1 else dv*(256-a*p//256)//256
            else:
                product=sv*dv//128
                overlay=2*(sv+dv)-255-product if (dv if mode==8 else sv)>127 else product
                v=dv+(overlay-dv)*p//256 if fmt==1 else dv+(overlay-dv)*(a*p//16)//4096
            result.append(min(255,max(0,v)))
        return bytes((*result,255))
    cases=[]
    for i,(fmt,mode,parameter,anchor,linear) in enumerate(phases):
        base=tuple(v*(256-i%2)//256 for v in (100,80,60))
        def pixel(x: int,y: int)->bytes:
            return bitmap(sample(x,y,anchor,linear),base,fmt,mode,parameter,sample(x^1,y,anchor,linear)[3])
        rows=[b"".join(pixel(x,y) for x in range(800)) for y in range(3)]
        pixels=rows[0]+rows[1]+rows[2]*598
        name=f"frame-{i+1}.rgba";(directory/name).write_bytes(pixels)
        cases.append({"file":name,"tick":1 if i==0 else 2*i})
    for i in range(30,35):
        color=(0,0,0,255) if i%2==0 else (80,180,50,255)
        name=f"frame-{i+1}.rgba";(directory/name).write_bytes(bytes(color)*800*600)
        cases.append({"file":name,"tick":2*i})
    (directory/"manifest.json").write_text(json.dumps({"schema":"ethornell.native-backml-version-oracle.v1",
        "width":800,"height":600,"cases":cases}),encoding="utf-8")


def write_backml_argb_reference(directory: Path) -> None:
    """Independent RGBX original fast pair and scaled direct LUT."""
    directory.mkdir()
    parameters=[0,1,27,128,255,256,0,27,0,128,0,0,256]
    front=(200,100,40);back=(100,80,60)
    alpha_full=(255,254,127,255)
    alpha_small=(254,255,128,27,0,1)
    def full_alpha(x: int) -> int:return alpha_full[x] if x<4 else 128
    def tap(x: int,y: int) -> tuple[int,...]:
        return (*front,alpha_small[y*3+x]) if 0<=x<3 and 0<=y<2 else (0,0,0,0)
    manifest=[]
    for i,p in enumerate(parameters):
        def pixel(x: int,y: int) -> bytes:
            if i in (5,12):return bytes((*back,255))
            full=i<5 or i==10
            if full or i==11:
                # For phase 11 actual Q16 nearest step 65537 maps these
                # 800 pixels to the same coordinates but uses the scaled LUT.
                a=full_alpha(x);rgb=front
            elif i in (6,7):
                v=tap(x-1,y);rgb,a=v[:3],v[3]
            else:
                q=x*65536-32768;xx=q//65536;f=(q>>12)&15
                l,r=tap(xx,y),tap(xx+1,y)
                v=tuple(v+(z-v)*f//16 for v,z in zip(l,r));rgb,a=v[:3],v[3]
            if full and p==0:
                return bytes((*rgb,255)) if a>=254 and full_alpha(x^1)>=254 else bytes((*back,255))
            weight=(((a>>1) if full or a<254 else 128)*(256-p))>>8
            return bytes((*[d+(s-d)*weight//128 for s,d in zip(rgb,back)],255))
        rows=[b"".join(pixel(x,y) for x in range(800)) for y in range(3)]
        pixels=rows[0]+rows[1]+rows[2]*598
        assert len(pixels)==800*600*4
        name=f"frame-{i+1}.rgba";(directory/name).write_bytes(pixels)
        manifest.append({"file":name,"tick":1+2*i})
    (directory/"manifest.json").write_text(json.dumps({"schema":"ethornell.native-backml-argb-oracle.v1",
        "width":800,"height":600,"cases":manifest}),encoding="utf-8")


def write_backml_reference(directory: Path) -> None:
    """Independent original RGB1 direct/temporary BackML pixel formula."""
    directory.mkdir()
    phases=[(0,0,False),(1,128,False),(0x20,27,False),(1,256,False),
            (2,128,False),(5,27,False),(0x80,0,False),(0xc1,128,False),
            (0xf0,128,False),(0xf0,256,False),(1,128,True),(2,128,True),
            (1,27,False),(0,0,False),(2,128,False)]
    base=(100,80,60);front=(200,100,10)
    manifest=[]
    for i,(mode,p,bilinear) in enumerate(phases):
        def color(x: int,y: int) -> bytes:
            dest=tuple(v*192//256 for v in base) if i<13 else (0,0,0)
            if i==13:return bytes((*dest,255))
            if i==12:source=base
            elif i==14:source=front if x<3 and y<2 else (0,0,0)
            else:
                cover=0 if y>=2 else ((8 if x in (0,3) else 16 if x in (1,2) else 0) if bilinear else (16 if 1<=x<=3 else 0))
                source=tuple(v*cover//16 for v in front)
            out=[]
            for d,v in zip(dest,source):
                if mode in (0,1,0x20,0xf0):value=d if p==256 else v+(d-v)*(p//2)//128
                elif mode==2:value=min(255,d+v*p//256)
                elif mode==5:value=v*(256-p)//256
                elif mode==0x80:value=v
                elif mode==0xc1:value=(v*(256-p)+255*p)//256
                else:raise AssertionError(mode)
                out.append(value)
            return bytes((*out,255))
        rows=[b"".join(color(x,y) for x in range(800)) for y in range(3)]
        pixels=rows[0]+rows[1]+rows[2]*598
        assert len(pixels)==800*600*4
        name=f"frame-{i+1}.rgba";(directory/name).write_bytes(pixels)
        manifest.append({"file":name,"tick":1+2*i})
    (directory/"manifest.json").write_text(json.dumps({"schema":"ethornell.native-backml-oracle.v1",
        "width":800,"height":600,"cases":manifest}),encoding="utf-8")


def write_backaffine_reference(directory: Path) -> None:
    """Independent authored native inverse coefficient and full-pixel oracle.

    Each six-word receipt was independently evaluated from the recovered
    original target/source descriptor math, not captured from Urgal's plan.
    """
    coefficients=[(-65518,65549,737,0,0,764),(-51694,51726,702,0,0,787),(13,15,573,0,0,873),
                  (65545,-65518,409,0,0,982),(131087,-131062,655,0,0,546),(-32768,-16384,819,0,0,819),
                  (177894,-44569,515,297,-297,515),(55962,50164,597,0,0,597),(-2190,193581,518,-299,299,518),
                  (-12288,638976,0,-1024,1024,0)]
    palette=[((17*i+1)%256,(200-7*i)%256,(3+11*i)%256) for i in range(63)]
    zero=(0,0,0)
    def mix(a,b,f): return tuple(x+(y-x)*f//16 for x,y in zip(a,b))
    directory.mkdir(); manifest=[]
    for phase in range(16):
        tick=1 if phase==0 else phase*2
        if phase in (10,15): pixels=bytes((80,180,50,255))*(800*600)
        elif phase in (12,14): pixels=bytes((0,0,0,255))*(800*600)
        else:
            startx,starty,dx,dy,ex,ey=coefficients[phase if phase<10 else 5]
            source=[(188,63,128)]*63 if phase==13 else palette
            def tap(x,y):return source[y*9+x] if 0<=x<9 and 0<=y<7 else zero
            if phase<5:
                # STR's diagonal inverse map is separable. Only the
                # independently defined integer taps/weights are cached.
                rows={}
                for y in range(600):
                    yy,frac=divmod(starty+ey*y,65536);fy=frac//4096
                    key=(yy,fy)
                    if key in rows:continue
                    row=bytearray()
                    for x in range(800):
                        xx,frac=divmod(startx+dx*x,65536);fx=frac//4096
                        rgb=mix(mix(tap(xx,yy),tap(xx+1,yy),fx),mix(tap(xx,yy+1),tap(xx+1,yy+1),fx),fy)
                        row.extend((*rgb,255))
                    rows[key]=bytes(row)
                pixels=b"".join(rows[((starty+ey*y)//65536,((starty+ey*y)%65536)//4096)] for y in range(600))
            else:
                out=bytearray()
                for y in range(600):
                    qx=startx+ex*y+32768;qy=starty+ey*y+32768
                    for x in range(800):
                        out.extend((*tap((qx+dx*x)//65536,(qy+dy*x)//65536),255))
                pixels=out
        name=f"frame-{phase+1}.rgba";(directory/name).write_bytes(pixels)
        manifest.append({"file":name,"tick":tick})
    (directory/"manifest.json").write_text(json.dumps({"schema":"ethornell.native-backaffine-oracle.v1",
        "width":800,"height":600,"cases":manifest}),encoding="utf-8")


def run(args: list[object], *, env=None, capture=False, timeout=1800) -> str:
    try:
        result = subprocess.run(
            [str(x) for x in args], check=False, cwd=ROOT, env=env,
            stdout=subprocess.PIPE if capture else None,
            stderr=subprocess.STDOUT if capture else None,
            text=True, timeout=timeout,
        )
    except subprocess.TimeoutExpired as exc:
        # These subprocesses are real source-authored fixture gates. A timeout
        # must retain their original error instead of losing captured output.
        # Python may supply bytes here even with text=True.
        partial = exc.output
        if partial:
            print(partial.decode("utf-8", errors="replace") if isinstance(partial, bytes)
                  else partial, file=sys.stderr)
        raise
    if result.returncode:
        if result.stdout:
            print(result.stdout, file=sys.stderr)
        raise RuntimeError(f"{args[0]} exited with status {result.returncode}")
    return result.stdout or ""


def verify_writer_sessions(proof: Path, core: Path, game: Path, scratch: Path, env: dict[str, str]) -> None:
    """Two actual independent native VM processes, not mock mutex calls."""
    save = scratch / "writer-save"
    independent = scratch / "independent-writer-save"
    args = [str(proof), "--writer-scope", str(core), str(game)]

    def start_holder() -> subprocess.Popen[str]:
        holder = subprocess.Popen([*args, str(save), "hold"], cwd=ROOT, env=env,
                                  text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.STDOUT)
        result: queue.Queue[bool] = queue.Queue(1)
        def ready() -> None:
            for line in holder.stdout:
                if line.strip() == "WRITER_READY":
                    result.put(True)
                    return
            result.put(False)
        thread = threading.Thread(target=ready, daemon=True)
        thread.start()
        try:
            if not result.get(timeout=30):
                raise RuntimeError("Native writer process failed before ready")
            thread.join(timeout=2)
            return holder
        except BaseException:
            holder.kill()
            holder.wait(timeout=10)
            thread.join(timeout=2)
            if holder.stdin:
                holder.stdin.close()
            if holder.stdout:
                holder.stdout.close()
            raise

    def attempt(root: Path, mode: str) -> None:
        receipt = run([*args, root, mode], env=env, capture=True, timeout=60)
        if f"WRITER_{mode.upper()}=PASS" not in receipt:
            raise RuntimeError("Actual independent writer receipt absent")

    for abrupt in (False, True):
        holder = start_holder()
        try:
            attempt(save, "busy")
            attempt(independent, "open")
            if abrupt:
                holder.kill()  # own generated fixture process; OS must release
                holder.communicate(timeout=10)
            else:
                output, _ = holder.communicate("release\n", timeout=30)
                if holder.returncode or "WRITER_OPEN=PASS" not in output:
                    raise RuntimeError("Owned writer did not retire cleanly")
        finally:
            if holder.poll() is None:
                holder.kill()
                holder.communicate(timeout=10)
        attempt(save, "open")
    print("ETHORNELL_WRITER_SESSIONS=PASS SAME_ROOT=BUSY INDEPENDENT_ROOT=OPEN CLEAN_AND_ABRUPT_EXIT=REACQUIRED")


def verify_timed_wgpu_reference(game: Path, scratch: Path, target: Path, env: dict[str, str],
                                debug: bool, profile: str) -> Path:
    """Independent WGPU exact portable Raw128 and true native F0 timing controls."""
    arc = game / "system.arc"
    if profile not in ("portable-raw128","native-f0"):
        raise RuntimeError("Unknown timed reference profile")
    expected_sha = TIMED_NATIVE_ARC_SHA if profile=="native-f0" else TIMED_PORTABLE_ARC_SHA
    if arc.is_symlink() or arc.stat().st_size != 262 or hashlib.sha256(arc.read_bytes()).hexdigest() != expected_sha:
        raise RuntimeError("Unexpected authored timed ARC identity")
    output = scratch / ("timed-wgpu-reference-" + profile)
    xdg = scratch / ("timed-wgpu-xdg-" + profile)
    xdg.mkdir(mode=0o700)
    ref_env = dict(env, ETHORNELL_TIMED_VM_INPUT=str(arc),
                   ETHORNELL_TIMED_VM_OUTPUT=str(output), ETHORNELL_TIMED_VM_PROFILE=profile,
                   XDG_RUNTIME_DIR=str(xdg), WGPU_BACKEND="vulkan")
    receipt = run(["cargo", "test", "--locked", "--manifest-path",
                   ROOT / "third_party/ethornell-rs/Cargo.toml", "--target-dir", target,
                   "-p", "ethornell-vm", "--no-default-features", "--features", "embedded",
                   "--test", "embedded", *([] if debug else ["--release"]),
                   "authored_runtime_wgpu_timed_fixture", "--", "--ignored", "--exact", "--nocapture"],
                  env=ref_env, capture=True, timeout=1800)
    print(receipt, end="")
    if f"ETHORNELL_TIMED_RUNTIME_WGPU=PASS VM_STEPS=13 DIRTY_FRAMES=10 EXACT_RGBA VULKAN PROFILE={profile}" not in receipt:
        raise RuntimeError("Missing independent upstream WGPU runtime receipt")
    expected_names = {"manifest.json", *(f"frame-{tick}.rgba" for tick in TIMED_DIRTY)}
    if output.is_symlink() or {p.name for p in output.iterdir()} != expected_names:
        raise RuntimeError("Independent reference does not contain the exact expected frames")
    if any(p.is_symlink() or not p.is_file() for p in output.iterdir()):
        raise RuntimeError("Invalid independent reference files")
    manifest = json.loads((output / "manifest.json").read_text(encoding="utf-8"))
    if manifest != {
        "backend": "Vulkan", "source": "HostRuntime.render_to",
        "archive_sha256": expected_sha, "width": 800, "height": 600,
        "step_ms": 16, "vm_steps": 13, "dirty_ticks": TIMED_DIRTY,
    }:
        raise RuntimeError("Independent WGPU provenance changed")
    for tick in TIMED_DIRTY:
        frame = (output / f"frame-{tick}.rgba").read_bytes()
        green = 25 * (tick - 2) if 3 <= tick <= 10 else 0
        analytical = bytes([200 - green, green, 0, 255]) * (800 * 600)
        if len(frame) != TIMED_FRAME_BYTES or frame != analytical:
            raise RuntimeError(f"Independent upstream WGPU full frame {tick} differs from analytic expectation")
    return output


def verify_window_native_reference(scratch: Path, target: Path, env: dict[str, str], debug: bool) -> Path:
    """Exact source-format and parameter oracle; the normal GPU never supplies expected bytes."""
    output = scratch / "window-native-reference"
    receipt = run(["cargo", "test", "--locked", "--manifest-path",
                   ROOT / "third_party/ethornell-rs/Cargo.toml", "--target-dir", target,
                   "-p", "ethornell-vm", "--no-default-features", "--features", "embedded",
                   "--lib", *([] if debug else ["--release"]),
                   "authored_window_rgbx_reference_matrix", "--", "--nocapture"],
                  env=dict(env, ETHORNELL_WINDOW_REFERENCE_DIR=str(output)), capture=True, timeout=1800)
    print(receipt, end="")
    expected_names = {"manifest.json", *(f"frame-{i}.rgba" for i in range(1, 86))}
    if output.is_symlink() or {p.name for p in output.iterdir()} != expected_names:
        raise RuntimeError("Window independent reference set differs")
    if any(p.is_symlink() or not p.is_file() for p in output.iterdir()):
        raise RuntimeError("Invalid Window independent reference files")
    phases = [(raw, own, global_p, x, y, True, False, 0, 256)
              for raw in (*range(10), *range(0x20, 0x28), 0x40, 0x41, 0x80, 0xc0, 0xc1, 0xf0, 0xff)
              for own, global_p, x, y in ((0,0,8,12),(27,64,-3,20),(256,0,781,590))]
    phases += [(0xff,p,0,6,6,True,False,0,256) for p in (1,2,3,4)]
    phases += [(5,128,32,5,4,True,False,64,128),(0xc0,128,32,5,4,True,False,64,128),
               (5,128,0,5,4,True,False,256,256),(5,128,0,5,4,True,False,0,0),
               (0x80,0,0,10,10,False,False,0,256),(0x80,128,256,3,5,True,True,0,256)]
    records = []
    for i,(raw,own,global_p,x,y,enabled,opaque,mask,multiplier) in enumerate(phases,1):
        native_own = (256 - ((multiplier*(256-own)*(256-mask)) >> 16)
                      if raw == 1 or 0x20 <= raw <= 0x24 else
                      (own*multiplier*(256-mask)) >> 16 if raw in (2,3,4,0xc0,0xc1) else own)
        file = f"frame-{i}.rgba"
        if (output / file).stat().st_size != 800*600*4:
            raise RuntimeError("Window independent frame byte length differs")
        records.append(dict(mode=raw,own=own,global_p=global_p,x=x,y=y,enabled=enabled,opaque=opaque,
                            mask=mask,multiplier=multiplier,effective=256-(((256-global_p)*(256-native_own))>>8),
                            visible=enabled and mask<256 and multiplier!=0,file=file))
        records[-1]["global"]=records[-1].pop("global_p")
    manifest = json.loads((output / "manifest.json").read_text(encoding="utf-8"))
    if manifest != dict(schema="ethornell.native-window-oracle.v1",reference_backend="native_bitmap_blend",
                        width=800,height=600,cases=records):
        raise RuntimeError("Window independent reference source/parameter manifest changed")
    return output


def verify_mode2_axis_reference(scratch: Path, target: Path, env: dict[str, str], debug: bool) -> Path:
    """Independent Q16 nearest-plane source and exact native bitmap kernel."""
    output=scratch/"mode2-nearest-reference"
    receipt=run(["cargo","test","--locked","--manifest-path",ROOT/"third_party/ethornell-rs/Cargo.toml",
                 "--target-dir",target,"-p","ethornell-vm","--no-default-features","--features","embedded",
                 "--lib",*([] if debug else ["--release"]),"authored_mode2_axis_reference_matrix","--","--nocapture"],
                 env=dict(env,ETHORNELL_MODE2_AXIS_REFERENCE_DIR=str(output)),capture=True,timeout=1800)
    print(receipt,end="")
    phases=((0x80,256,8,12,2,1,0),(0x80,27,-2,20,4,1,0),(4,128,795,599,8,1,0),(2,256,20,11,16,1,0),
            (5,85,10,5,2,1,0),(0xc0,85,10,5,4,1,0),(0xff,3,4,4,2,1,0),(0x40,0,5,8,4,1,0),(0x40,1,5,8,4,1,0),
            (0x41,0,799,12,8,1,0),(0xc1,27,6,3,2,1,0),(0xf0,256,6,3,2,1,0),
            (0,0,8,12,2,1,0),(0,27,-2,20,4,1,0),(0,256,10,10,2,1,0),(1,0,797,599,2,1,0),(1,27,20,11,8,1,0),(1,256,0,0,2,1,0),
            (0x20,0,6,3,4,1,0),(0x20,27,10,11,2,1,0),(0x20,256,0,0,2,1,0),
            (0x80,256,8,-1,1,2,0),(4,128,-2,598,2,4,0),(1,27,799,-2,4,2,0),
            (0,0,10,10,1,8,0),(0x20,27,2,3,2,4,0),(5,85,12,14,8,16,0),
            (0x80,0,8,12,2,2,1),(4,128,-1,-1,4,2,1),(0,27,796,598,4,4,1),
            (1,0,7,7,2,4,1),(0x20,256,0,0,1,2,1),(0xff,3,10,10,8,2,1))
    # Synthetic native pure-math receipts; validate independent generator
    # scope and exact values without using production host geometry.
    affine_phases=(
        (4,128,-1,12,0,[1,0],0,[98304,163840],[-3,12,4,3],[0,12,1,3],[109226,0],[43690,0],[0,26214]),
        (0,27,1,1,1,[1,1],5898240,[131072,65536],[0,-1,2,5],[0,0,2,4],[98304,0],[0,65536],[-32768,0]),
        (1,0,795,590,0,[-1,1],-5898240,[131072,65536],[795,592,2,5],[795,592,2,5],[0,65536],[0,-65536],[32768,0]),
        (32,27,3,3,1,[1,0],2949120,[131072,131072],[1,1,5,5],[1,1,5,5],[65535,-92681],[23170,23170],[-23170,23170]),
        (128,256,799,598,1,[1,-1],-1966080,[196608,98304],[794,597,7,6],[794,597,6,3],[-39979,5853],[18918,-21845],[10922,37837]),
        (240,27,-1,0,0,[0,0],65536,[131072,65536],[-1,-1,5,2],[0,0,4,1],[32763,1143],[32763,1143],[-571,65526]),
        (64,1,4,7,1,[0,1],-8847360,[81920,98304],[2,7,4,3],[2,7,4,3],[74145,127323],[-37072,-30893],[37072,-30893]),
        (255,4,14,12,0,[1,0],11796480,[131072,65536],[12,11,5,2],[12,11,5,2],[131072,65535],[-32768,0],[0,-65536]),
        (4,128,23,25,1,[0,0],0,[49152,98304],[23,25,2,2],[23,25,2,2],[0,0],[87381,0],[0,43690]),
        (6,256,791,591,1,[1,1],1474560,[114688,147456],[788,588,5,4],[788,588,5,4],[4734,-48633],[34598,11146],[-14331,26909]),
        (193,27,4,7,1,[1,0],-2949120,[131072,131072],[1,5,5,5],[1,5,5,5],[-50316,23170],[23170,-23170],[23170,23170]),
        (0,256,3,3,1,[1,0],2949120,[131072,131072],[1,1,5,5],[1,1,5,5],[65535,-92681],[23170,23170],[-23170,23170]),
        (65,0,2,599,0,[0,1],8847360,[131072,163840],[-3,596,6,5],[0,596,3,4],[115852,84072],[-23170,18536],[-23170,-18536]),
        (128,0,-1,5,1,[0,1],-98304,[131072,131072],[-1,3,5,3],[0,3,4,3],[31041,-835],[32756,-857],[857,32756]),
    )
    rgb_affine_phases=(
        (0,256,3,3,1,[1,0],2949120,[131072,131072],[1,1,5,5],[1,1,5,5],[65535,-92681],[23170,23170],[-23170,23170]),
        (1,256,23,25,1,[0,0],0,[49152,98304],[23,25,2,2],[23,25,2,2],[0,0],[87381,0],[0,43690]),
        (32,27,-1,5,1,[0,1],-98304,[131072,131072],[-1,3,5,3],[0,3,4,3],[31041,-835],[32756,-857],[857,32756]),
        (0,27,799,598,1,[1,-1],-1966080,[196608,98304],[794,597,7,6],[794,597,6,3],[-39979,5853],[18918,-21845],[10922,37837]),
        (1,0,791,591,1,[1,1],1474560,[114688,147456],[788,588,5,4],[788,588,5,4],[4734,-48633],[34598,11146],[-14331,26909]),
        (32,256,-1,12,0,[1,0],0,[98304,163840],[-3,12,4,3],[0,12,1,3],[109226,0],[43690,0],[0,26214]),
        (2,256,-1,0,0,[0,0],65536,[131072,65536],[-1,-1,5,2],[0,0,4,1],[32763,1143],[32763,1143],[-571,65526]),
        (3,128,4,7,1,[1,0],-2949120,[131072,131072],[1,5,5,5],[1,5,5,5],[-50316,23170],[23170,-23170],[23170,23170]),
        (4,128,1,1,1,[1,1],5898240,[131072,65536],[0,-1,2,5],[0,0,2,4],[98304,0],[0,65536],[-32768,0]),
        (5,85,4,7,1,[0,1],-8847360,[81920,98304],[2,7,4,3],[2,7,4,3],[74145,127323],[-37072,-30893],[37072,-30893]),
        (6,256,3,3,1,[1,0],2949120,[131072,131072],[1,1,5,5],[1,1,5,5],[65535,-92681],[23170,23170],[-23170,23170]),
        (7,128,795,590,0,[-1,1],-5898240,[131072,65536],[795,592,2,5],[795,592,2,5],[0,65536],[0,-65536],[32768,0]),
        (8,128,14,12,0,[1,0],11796480,[131072,65536],[12,11,5,2],[12,11,5,2],[131072,65535],[-32768,0],[0,-65536]),
        (9,128,2,599,0,[0,1],8847360,[131072,163840],[-3,596,6,5],[0,596,3,4],[115852,84072],[-23170,18536],[-23170,-18536]),
        (33,27,3,3,1,[1,0],2949120,[131072,131072],[1,1,5,5],[1,1,5,5],[65535,-92681],[23170,23170],[-23170,23170]),
        (34,85,23,25,1,[0,0],0,[49152,98304],[23,25,2,2],[23,25,2,2],[0,0],[87381,0],[0,43690]),
        (35,128,-1,5,1,[0,1],-98304,[131072,131072],[-1,3,5,3],[0,3,4,3],[31041,-835],[32756,-857],[857,32756]),
        (36,27,799,598,1,[1,-1],-1966080,[196608,98304],[794,597,7,6],[794,597,6,3],[-39979,5853],[18918,-21845],[10922,37837]),
        (37,85,791,591,1,[1,1],1474560,[114688,147456],[788,588,5,4],[788,588,5,4],[4734,-48633],[34598,11146],[-14331,26909]),
        (38,128,-1,12,0,[1,0],0,[98304,163840],[-3,12,4,3],[0,12,1,3],[109226,0],[43690,0],[0,26214]),
        (39,27,-1,0,0,[0,0],65536,[131072,65536],[-1,-1,5,2],[0,0,4,1],[32763,1143],[32763,1143],[-571,65526]),
        (64,1,4,7,1,[1,0],-2949120,[131072,131072],[1,5,5,5],[1,5,5,5],[-50316,23170],[23170,-23170],[23170,23170]),
        (65,0,1,1,1,[1,1],5898240,[131072,65536],[0,-1,2,5],[0,0,2,4],[98304,0],[0,65536],[-32768,0]),
        (255,3,4,7,1,[0,1],-8847360,[81920,98304],[2,7,4,3],[2,7,4,3],[74145,127323],[-37072,-30893],[37072,-30893]),
        (255,4,3,3,1,[1,0],2949120,[131072,131072],[1,1,5,5],[1,1,5,5],[65535,-92681],[23170,23170],[-23170,23170]),
        (128,256,795,590,0,[-1,1],-5898240,[131072,65536],[795,592,2,5],[795,592,2,5],[0,65536],[0,-65536],[32768,0]),
        (240,27,14,12,0,[1,0],11796480,[131072,65536],[12,11,5,2],[12,11,5,2],[131072,65535],[-32768,0],[0,-65536]),
        (192,85,2,599,0,[0,1],8847360,[131072,163840],[-3,596,6,5],[0,596,3,4],[115852,84072],[-23170,18536],[-23170,-18536]),
        (193,27,3,3,1,[1,0],2949120,[131072,131072],[1,1,5,5],[1,1,5,5],[65535,-92681],[23170,23170],[-23170,23170]),
    )
    dynamic_phases=(
        ("initial",[0,0,0,131072,131072],[5,6,5,3],[5,6,5,3],[0,0],[32768,0],[0,32768]),
        ("pending-pivot",[0,0,0,131072,131072],[5,6,5,3],[5,6,5,3],[0,0],[32768,0],[0,32768]),
        ("immediate-rotation",[65536,65536,2949120,131072,131072],[2,3,5,5],[2,3,5,5],[65535,-73486],[23170,23170],[-23170,23170]),
        ("pending-offset",[65536,65536,2949120,131072,131072],[2,3,5,5],[2,3,5,5],[65535,-73486],[23170,23170],[-23170,23170]),
        ("pending-coefficients",[65536,65536,2949120,131072,131072],[2,3,5,5],[2,3,5,5],[65535,-73486],[23170,23170],[-23170,23170]),
        ("progress-quarter",[73728,57344,5206230,156672,142848],[2,3,4,6],[2,3,4,6],[139505,-47857],[5023,29557],[-26949,5509]),
        ("progress-half",[81920,49152,7119720,184320,153600],[2,3,5,7],[2,3,5,7],[170500,-3525],[-7447,26495],[-22079,-8936]),
        ("same-scale",[81920,49152,7119720,258048,215040],[1,2,7,10],[1,2,7,10],[166281,-1016],[-5319,18925],[-15771,-6383]),
        ("coupled-scale",[81920,49152,7119720,262144,278528],[1,2,7,10],[1,2,7,10],[164963,10418],[-5236,14611],[-15524,-4928]),
        ("apply-pending-reset",[0,0,0,196608,262144],[5,6,7,5],[5,6,7,5],[0,0],[21845,0],[0,16384]),
        ("invalid-retained",[0,0,0,196608,262144],[5,6,7,5],[5,6,7,5],[0,0],[21845,0],[0,16384]),
        ("recover",[0,0,0,131072,131072],[5,6,5,3],[5,6,5,3],[0,0],[32768,0],[0,32768]),
        ("position-no-rebuild",[0,0,0,131072,131072],[0,0,5,3],[0,0,5,3],[0,0],[32768,0],[0,32768]),
        ("reconfigure",[163840,-81920,-1966080,98304,163840],[-1,2,5,5],[0,2,4,5],[-63183,-3276],[37837,-13107],[21845,22702]),
        ("progress-end",[196608,-98304,-1966080,98304,163840],[-2,2,5,5],[0,2,3,5],[-30415,-19660],[37837,-13107],[21845,22702]),
    )
    expected_names={"manifest.json",*(f"frame-{i}.rgba" for i in range(1,len(phases)+len(affine_phases)+len(rgb_affine_phases)+len(dynamic_phases)+1))}
    if output.is_symlink() or {p.name for p in output.iterdir()}!=expected_names or any(p.is_symlink() or not p.is_file() for p in output.iterdir()):
        raise RuntimeError("Native nearest independent reference set changed")
    records=[]
    for i,(raw,p,x,y,sx,sy,filter) in enumerate(phases,1):
        file=f"frame-{i}.rgba"
        if (output/file).stat().st_size!=800*600*4:
            raise RuntimeError("Native nearest independent frame byte length differs")
        records.append(dict(mode=raw,effective=p,x=x,y=y,scale=[sx,sy],filter=filter,visible=not(p==256 and raw in (0,1,0x20,0xf0)),file=file))
    for i,(raw,p,x,y,filter,pivot,rotation,scale,rect,dest,start,step_x,step_y) in enumerate(affine_phases,len(phases)+1):
        file=f"frame-{i}.rgba"
        if (output/file).stat().st_size!=800*600*4:
            raise RuntimeError("Native affine independent frame byte length differs")
        records.append(dict(mode=raw,effective=p,x=x,y=y,pivot=pivot,rotation=rotation,scale_fixed16=scale,rect=rect,
                            destination=dest,start=start,step_x=step_x,step_y=step_y,filter=filter,
                            visible=not(p==256 and raw in (0,1,0x20,0xf0)),file=file))
    for i,(raw,p,x,y,filter,pivot,rotation,scale,rect,dest,start,step_x,step_y) in enumerate(rgb_affine_phases,len(phases)+len(affine_phases)+1):
        file=f"frame-{i}.rgba"
        if (output/file).stat().st_size!=800*600*4:
            raise RuntimeError("Native RGB promotion reference frame byte length differs")
        records.append(dict(mode=raw,effective=p,x=x,y=y,pivot=pivot,rotation=rotation,scale_fixed16=scale,rect=rect,
                            destination=dest,start=start,step_x=step_x,step_y=step_y,filter=filter,source_format=1,
                            visible=not(p==256 and raw in (1,0x20,0xf0)),file=file))
    for i,(label,effective,rect,dest,start,step_x,step_y) in enumerate(dynamic_phases,len(phases)+len(affine_phases)+len(rgb_affine_phases)+1):
        file=f"frame-{i}.rgba"
        if (output/file).stat().st_size!=800*600*4:
            raise RuntimeError("Native dynamic transform reference frame byte length differs")
        submission=label not in ("pending-pivot","pending-offset","pending-coefficients","invalid-retained")
        if not submission and (output/file).read_bytes()!=(output/f"frame-{i-1}.rgba").read_bytes():
            raise RuntimeError("Pending/invalid native dynamic state must retain exact independent pixels")
        records.append(dict(mode=4,effective=128,dynamic_phase=label,effective_transform=effective,rect=rect,
                            destination=dest,start=start,step_x=step_x,step_y=step_y,filter=1,source_format=2,visible=True,submission=submission,file=file))
    if json.loads((output/"manifest.json").read_text(encoding="utf-8"))!=dict(
            schema="ethornell.native-mode2-axis-oracle.v1",reference_backend="native_q16_q4_and_bitmap_blend",
            width=800,height=600,cases=records):
        raise RuntimeError("Native nearest independent source manifest changed")
    return output


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--godot", type=Path, required=True)
    parser.add_argument("--scratch", type=Path, required=True)
    parser.add_argument("--debug", action="store_true", help="local same-product build without release optimizations")
    parser.add_argument("--gpu-normal", action="store_true",
                        help="also verify the ordinary hardware launcher on a real Linux Vulkan device")
    args = parser.parse_args()
    if args.gpu_normal and WINDOWS:
        raise ValueError("The actual Vulkan launcher lane currently runs on Linux")

    scratch = args.scratch.resolve()
    if scratch == ROOT or scratch.is_relative_to(ROOT) or scratch.exists():
        raise ValueError("Use a fresh scratch directory outside the project")
    scratch.mkdir(parents=True)
    if hashlib.sha256(TONE.read_bytes()).hexdigest() != TONE_SHA:
        raise ValueError("Authored test tone hash mismatch")
    godot = args.godot.resolve(strict=True)
    if not run([godot, "--version"], capture=True).startswith("4.7.stable.official"):
        raise ValueError("Expected verified Godot 4.7")
    env = dict(os.environ)
    env["YOSUGA_GAME_DIR"] = env["URGAL_SR_DIR"] = env["KOGADO_SR_DIR"] = ""
    if WINDOWS:
        env["APPDATA"] = str(scratch / "data")
        env["LOCALAPPDATA"] = str(scratch / "cache")
    else:
        env["XDG_DATA_HOME"] = str(scratch / "data")
        env["XDG_CACHE_HOME"] = str(scratch / "cache")
    for dirname in ("data", "cache"):
        (scratch / dirname).mkdir()
    if WINDOWS:
        # The ordinary font finder uses LOCALAPPDATA; retain the exact public
        # OFL font installed by the Windows job in the isolated test profile.
        font = Path(env["ETHORNELL_TEST_PROPORTIONAL_FONT"]).resolve(strict=True)
        if hashlib.sha256(font.read_bytes()).hexdigest() != WINDOWS_FONT_SHA:
            raise ValueError("Pinned Windows OFL test font hash mismatch")
        font_dir = scratch / "cache/Microsoft/Windows/Fonts"
        font_dir.mkdir(parents=True)
        shutil.copy2(font, font_dir / "NotoSansCJKjp-Regular.otf")
    target = scratch / "rust-target"
    manifest = ROOT / "native/cores/ethornell/Cargo.toml"
    graph = run(["cargo", "tree", "--locked", "--manifest-path", manifest,
                 "-e", "normal", "--prefix", "none"], env=env, capture=True)
    if re.search(r"(?m)^(?:wgpu(?:-[\w-]+)?|winit|cpal|ruffle_[\w_]+|raw-window-handle) v[0-9]", graph):
        raise RuntimeError("Native wrapper inherited a standalone graphics or audio-device dependency")
    run(["cargo", "fmt", "--manifest-path", manifest, "--", "--check"], env=env)
    run(["cargo", "clippy", "--locked", "--manifest-path", manifest, "--target-dir", target,
         "--no-deps", "--all-targets", "--", "-D", "warnings"], env=env)
    run(["cargo", "build", "--locked", "--manifest-path", manifest, "--target-dir", target,
         "--lib", *([] if args.debug else ["--release"])], env=env)
    build = scratch / "native"
    run(["cmake", "-S", "native", "-B", build, "-DCMAKE_BUILD_TYPE=Release",
         "-DBUILD_TESTING=ON", "-DURGAL_CODEC_USE_HIGHWAY=OFF",
         *(["-A", "x64"] if WINDOWS else [])], env=env)
    run(["cmake", "--build", build, "--config", "Release", "--target",
         "urgal_native", "test_ethornell_core_bridge", "--parallel", "4"], env=env)
    binary_dir = ROOT / "native/bin" / ("windows" if WINDOWS else "linux")
    binary_dir.mkdir(parents=True, exist_ok=True)
    if WINDOWS:
        shutil.copy2(build / "Release/urgal_native.dll", binary_dir)
    profile = "debug" if args.debug else "release"
    core_name = "urgal_ethornell_core.dll" if WINDOWS else "liburgal_ethornell_core.so"
    standard_core = binary_dir / core_name
    if standard_core.exists():
        raise RuntimeError("Use a checkout without a preinstalled Ethornell core for the native path test")
    core = scratch / "reference-core" / core_name
    core.parent.mkdir()
    shutil.copy2(target / profile / core_name, core)
    proof = build / ("Release/test_ethornell_core_bridge.exe" if WINDOWS else "test_ethornell_core_bridge")
    native = run([proof, core, TONE], env=env, capture=True, timeout=90)
    print(native,end="")
    if "ETHORNELL_HOST_MESSAGES=PASS FORMS=5 CASES=16 EXACT_BRANCH_AND_SAVE PAUSED_CLOCK_OWNER" not in native:
        raise RuntimeError("Native host message contract not witnessed")
    # Same exact authored fixture for normal launcher, two patch conditions.
    game = scratch / "game"
    run([proof, "--fixture", game, TONE], env=env, timeout=60)
    verify_writer_sessions(proof, core, game, scratch, env)
    timed_game, slow_game = scratch / "timed-game", scratch / "timed-slow"
    run([proof, "--timed-fixture", timed_game, "128", "native-f0"], env=env, timeout=60)
    run([proof, "--timed-fixture", slow_game, "160", "native-f0"], env=env, timeout=60)
    portable_timed = scratch / "timed-portable-raw128"
    run([proof, "--timed-fixture", portable_timed, "128"], env=env, timeout=60)
    rgbx_game = scratch / "rgbx-game"
    run([proof, "--blend-selector-fixture", rgbx_game], env=env, timeout=60)
    background_games = {family: scratch / (family + "-game") for family in ("backb", "backf", "backf-sentinel", "backf-masked", "backn")}
    for family, background_game in background_games.items():
        run([proof, "--" + family + "-fixture", background_game], env=env, timeout=60)
    mode2_game = scratch / "mode2-nearest-game"
    run([proof,"--mode2-nearest-fixture",mode2_game],env=env,timeout=60)
    mode5_game = scratch / "mode5-raw-game"
    run([proof,"--mode5-raw-fixture",mode5_game],env=env,timeout=60)
    mip_game = scratch / "mode5-mip-game"
    run([proof,"--mode5-mip-fixture",mip_game],env=env,timeout=60)
    deform_game = scratch / "mode5-deform-game"
    run([proof,"--mode5-deform-fixture",deform_game],env=env,timeout=60)
    sprite_mode1_game = scratch / "sprite-mode1-game"
    run([proof,"--sprite-mode1-fixture",sprite_mode1_game],env=env,timeout=60)
    mode6_native_game = scratch / "mode6-native-game"
    run([proof,"--mode6-native-fixture",mode6_native_game],env=env,timeout=60)
    mode6_deform_game = scratch / "mode6-deform-game"
    run([proof,"--mode6-deform-fixture",mode6_deform_game],env=env,timeout=60)
    mode6_dual_game = scratch / "mode6-dual-game"
    run([proof,"--mode6-dual-fixture",mode6_dual_game],env=env,timeout=60)
    mode6_dual_mip_game = scratch / "mode6-dual-mip-game"
    run([proof,"--mode6-dual-mip-fixture",mode6_dual_mip_game],env=env,timeout=60)
    mode6_argb_dual_game = scratch / "mode6-argb-dual-game"
    run([proof,"--mode6-dual-argb-fixture",mode6_argb_dual_game],env=env,timeout=60)
    mode6_argb_dual_mip_game = scratch / "mode6-argb-dual-mip-game"
    run([proof,"--mode6-dual-mip-argb-fixture",mode6_argb_dual_mip_game],env=env,timeout=60)
    mode6_filter_game = scratch / "mode6-filter-game"
    run([proof,"--mode6-filter-fixture",mode6_filter_game],env=env,timeout=60)
    fixed16_filter_game = scratch / "fixed16-filter-game"
    run([proof,"--fixed16-filter-fixture",fixed16_filter_game],env=env,timeout=60)
    fixed16_argb_filter_game = scratch / "fixed16-argb-filter-game"
    run([proof,"--fixed16-argb-filter-fixture",fixed16_argb_filter_game],env=env,timeout=60)
    plain_argb_filter_game = scratch / "plain-argb-filter-game"
    run([proof,"--plain-argb-filter-fixture",plain_argb_filter_game],env=env,timeout=60)
    backml_version_game = scratch / "backml-version-game"
    run([proof,"--backml-version-fixture",backml_version_game],env=env,timeout=60)
    backml_argb_game = scratch / "backml-argb-game"
    run([proof,"--backml-argb-fixture",backml_argb_game],env=env,timeout=60)
    backml_game = scratch / "backml-game"
    run([proof,"--backml-fixture",backml_game],env=env,timeout=60)
    backs_game = scratch / "backs-game"
    run([proof,"--backs-fixture",backs_game],env=env,timeout=60)
    backaffine_game = scratch / "backaffine-game"
    run([proof,"--backaffine-fixture",backaffine_game],env=env,timeout=60)
    backdst_game = scratch / "backdst-game"
    run([proof,"--backdst-fixture",backdst_game],env=env,timeout=60)
    backmsc_game = scratch / "backmsc-game"
    run([proof,"--backmsc-fixture",backmsc_game],env=env,timeout=60)
    backgrd_game = scratch / "backgrd-game"
    run([proof,"--backgrd-fixture",backgrd_game],env=env,timeout=60)
    backd_game = scratch / "backd-game"
    run([proof,"--backd-fixture",backd_game],env=env,timeout=60)
    backrpl_game = scratch / "backrpl-game"
    run([proof,"--backrpl-fixture",backrpl_game],env=env,timeout=60)
    sprite_vector_game = scratch / "sprite-vector-game"
    run([proof,"--sprite-vector-fixture",sprite_vector_game],env=env,timeout=60)
    sprite_mask_game = scratch / "sprite-mask-game"
    run([proof,"--sprite-mask-fixture",sprite_mask_game],env=env,timeout=60)
    dual_game = scratch / "mode5-dual-game"
    run([proof,"--mode5-dual-fixture",dual_game],env=env,timeout=60)
    argb_dual_game = scratch / "mode5-argb-dual-game"
    run([proof,"--mode5-dual-argb-fixture",argb_dual_game],env=env,timeout=60)
    window_game = scratch / "window-game"
    run([proof, "--window-selector-fixture", window_game], env=env, timeout=60)
    touch_game = scratch / "touch-game"
    run([proof, "--fixture", touch_game, TONE, "touch"], env=env, timeout=60)
    patch = game / "patches/blue"
    patch.mkdir(parents=True)
    run([proof, "--fixture", patch / "overlay", TONE, "blue"], env=env, timeout=60)
    (patch / "urgal_patch.toml").write_text(
        'schema_version = 1\nid = "blue_patch"\nengine = "ethornell"\n'
        '[[file_overlays]]\npath = "overlay"\nmount_point = ""\npriority = 100\n',
        encoding="utf-8",
    )
    run([sys.executable, "-B", ROOT / "tools/prepare_entis_player.py"], env=env)
    imported = run([godot, "--headless", "--audio-driver", "Dummy", "--path", ROOT,
                    "--editor", "--import", "--quit"], env=env, capture=True, timeout=180)
    if any(marker in imported for marker in ("SCRIPT ERROR:", "Parse Error:", "native registration was stopped")):
        raise RuntimeError("Native project import failed:\n" + imported)
    contract = run([godot, "--headless", "--audio-driver", "Dummy", "--path", ROOT,
                    "--script", "res://tests/ethornell/affine_draw_plan_contract.gd"],
                   env=env, capture=True, timeout=30)
    print(contract, end="")
    if "AFFINE_PLAN_CONTRACT=PASS RETIREMENT_ACK=PASS" not in contract or "SCRIPT ERROR" in contract:
        raise RuntimeError("Affine packet/retirement contract failed")
    handoff = run([godot, "--headless", "--audio-driver", "Dummy", "--path", ROOT,
                   "--script", "res://tests/ethornell/native_affine_handoff.gd",
                   "--", core, game], env=env, capture=True, timeout=30)
    print(handoff, end="")
    if ("ETHORNELL_NATIVE_AFFINE_HANDOFF=PASS ACTUAL_GDEXT_IR SAME_OWNER_GENERATION "
            "STRING_KEY_REQUIRED WRONG_GENERATION_REFUSED GPU_NOT_RUN" not in handoff
            or "SCRIPT ERROR" in handoff or "ObjectDB instance" in handoff):
        raise RuntimeError("Actual native affine admission failed")
    for family, background_game in background_games.items():
        background_handoff = run([godot, "--headless", "--audio-driver", "Dummy", "--path", ROOT,
                                  "--script", "res://tests/ethornell/native_affine_handoff.gd", "--",
                                  core, background_game], env=env, capture=True, timeout=30)
        print(background_handoff,end="")
        if ("ETHORNELL_NATIVE_AFFINE_HANDOFF=PASS ACTUAL_GDEXT_IR SAME_OWNER_GENERATION "
                "STRING_KEY_REQUIRED WRONG_GENERATION_REFUSED GPU_NOT_RUN" not in background_handoff
                or "SCRIPT ERROR" in background_handoff or "ObjectDB instance" in background_handoff):
            raise RuntimeError(f"Actual {family} native mixed-format affine admission failed")
    provenance = run([godot, "--headless", "--audio-driver", "Dummy", "--path", ROOT,
                      "--script", "res://tests/test_native_render_texture_provenance.gd", "--",
                      core, game, "ethornell", scratch / "provenance"], env=env, capture=True, timeout=45)
    print(provenance, end="")
    if ("NATIVE_TEXTURE_PACKET_PROVENANCE=PASS ENGINE=ethornell" not in provenance
            or "SCRIPT ERROR" in provenance or "ObjectDB instance" in provenance):
        raise RuntimeError("Actual Ethornell texture provenance contract failed")
    # Standalone C++ fixture programs keep their ordinary argv paths.
    # Only the actual Godot launcher consumes a Unicode directory.
    launcher_core = scratch / "core,引擎" / core_name
    launcher_core.parent.mkdir()
    shutil.copy2(core, launcher_core)
    for mode in ("disabled", "selected", "touch"):
        receipt = run([godot, "--headless", "--audio-driver", "Dummy", "--path", ROOT,
                       "--script", "res://tests/ethornell/normal_native_launch.gd", "--",
                       touch_game if mode == "touch" else game, scratch / mode, mode, launcher_core.parent],
                      env=env, capture=True, timeout=60)
        print(receipt, end="")
        if PASS not in receipt or "SAME_ROOT_RETAINED=PASS" not in receipt or "ObjectDB instance" in receipt or "SCRIPT ERROR" in receipt:
            raise RuntimeError(f"Native BGI {mode} launcher acceptance failed")
        if mode == "touch" and "INPUT=ENTER_NEGATIVE_VIEWPORT_POINTER_GREEN" not in receipt:
            raise RuntimeError("Ordinary native pointer path was not witnessed")
    for default in ("first", "second"):
        message_game = scratch / ("message-" + default)
        run([proof, "--host-message-fixture", message_game, default], env=env, timeout=60)
        receipt = run([godot, "--headless", "--audio-driver", "Dummy", "--path", ROOT,
                       "--script", "res://tests/ethornell/normal_native_launch.gd", "--",
                       message_game, scratch / ("message-save-" + default), "message-" + default, launcher_core.parent],
                      env=env,capture=True,timeout=60)
        print(receipt,end="")
        marker = ("ETHORNELL_NORMAL_HOST_MESSAGE=PASS DEFAULT=YES ANSWER=NO" if default == "first"
                  else "ETHORNELL_NORMAL_HOST_MESSAGE=PASS DEFAULT=NO ANSWER=YES")
        if marker not in receipt or "ERROR:" in receipt or "SCRIPT ERROR" in receipt or "ObjectDB instance" in receipt:
            raise RuntimeError("Ordinary native host message did not retain explicit response/owner")
    timed_args = [godot, "--headless", "--audio-driver", "Dummy", "--path", ROOT,
                  "--script", "res://tests/ethornell/timed_native_transition.gd", "--"]
    reference_dir = None
    if args.gpu_normal:
        verify_timed_wgpu_reference(portable_timed,scratch,target,env,args.debug,"portable-raw128")
        reference_dir = verify_timed_wgpu_reference(timed_game,scratch,target,env,args.debug,"native-f0")
    ref_args = [reference_dir] if reference_dir is not None else []
    timed = run([*timed_args, timed_game, scratch / "timed-save", launcher_core.parent, "cpu", *ref_args],
                env=env, capture=True, timeout=120)
    print(timed,end="")
    if ("ETHORNELL_TIMED_NORMAL=PASS BACKEND=cpu VM_STEPS=13 DIRTY_FRAMES=10" not in timed or
            f"WGPU_REFERENCE={'PASS' if reference_dir is not None else 'NOT_RUN'}" not in timed or
            "SCRIPT ERROR" in timed or "ObjectDB instance" in timed):
        raise RuntimeError("Actual ordinary timed native CPU fixture failed")
    negative = subprocess.run([str(x) for x in [*timed_args, slow_game, scratch / "timed-slow-save",
                               launcher_core.parent, "cpu"]], env=env, cwd=ROOT, timeout=120,
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if (negative.returncode != 1 or "ETHORNELL_TIMED_FIRST_DIVERGENCE=3" not in negative.stdout or
            "SCRIPT ERROR" in negative.stdout):
        raise RuntimeError("Actual native duration mutation was not rejected at the first changed frame:\n"+negative.stdout)
    print("ETHORNELL_TIMED_DURATION_MUTATION=PASS FIRST=3")
    if args.gpu_normal:
        # Deliberately corrupt one independent reference pixel, without
        # changing the generated program or the production renderer.
        assert reference_dir is not None
        bad_reference = scratch / "timed-wgpu-mutated"
        shutil.copytree(reference_dir, bad_reference)
        bad_path = bad_reference / "frame-3.rgba"
        data = bytearray(bad_path.read_bytes())
        data[len(data)//2] ^= 1
        bad_path.write_bytes(data)
        bad = subprocess.run([str(x) for x in [*timed_args, timed_game, scratch / "timed-bad-ref-save",
                             launcher_core.parent, "cpu", bad_reference]], env=env, cwd=ROOT, timeout=120,
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if (bad.returncode != 1 or "ETHORNELL_TIMED_FIRST_DIVERGENCE=3 independent WGPU full RGBA differs" not in bad.stdout
                or "SCRIPT ERROR" in bad.stdout):
            raise RuntimeError("Independent WGPU pixel mutation did not produce the correct first divergence:\n"+bad.stdout)
        print("ETHORNELL_TIMED_REFERENCE_MUTATION=PASS FIRST=3")
        shutil.copy2(core, standard_core)
        # Reuse the already-built real core, actual launcher and same
        # authored native ARC20/BP fixture, not a separate projected path.
        xdg = scratch / "gpu-xdg"
        xdg.mkdir(mode=0o700)
        env["XDG_RUNTIME_DIR"] = str(xdg)
        for mode in ("disabled", "selected"):
            receipt = run(["xvfb-run", "-a", "-s", "-screen 0 1280x720x24 +extension GLX +render -noreset",
                           godot, "--rendering-method", "mobile", "--rendering-driver", "vulkan",
                           "--audio-driver", "Dummy", "--path", ROOT,
                           "--script", "res://tests/ethornell/normal_native_gpu_launch.gd", "--",
                           game, scratch / ("gpu-" + mode), mode], env=env, capture=True, timeout=120)
            print(receipt, end="")
            if any(marker not in receipt for marker in (GPU_PASS, "GPU_EXACT", "CPU_SUBMISSIONS=0",
                                                        "SAME_ROOT_RETAINED=PASS")):
                raise RuntimeError(f"Native BGI {mode} hardware launcher acceptance failed")
            if "ObjectDB instance" in receipt or "SCRIPT ERROR" in receipt:
                raise RuntimeError("Native BGI hardware launcher leaked or failed")
        for default in ("first","second"):
            receipt = run(["xvfb-run", "-a", "-s", "-screen 0 1280x720x24 +extension GLX +render -noreset",
                           godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy",
                           "--path",ROOT,"--script","res://tests/ethornell/normal_native_gpu_launch.gd","--",
                           scratch / ("message-" + default),scratch / ("gpu-message-save-" + default),"message-" + default],
                          env=env,capture=True,timeout=120)
            print(receipt,end="")
            marker = ("ETHORNELL_NORMAL_GPU_HOST_MESSAGE=PASS DEFAULT=YES ANSWER=NO" if default=="first"
                      else "ETHORNELL_NORMAL_GPU_HOST_MESSAGE=PASS DEFAULT=NO ANSWER=YES")
            if (marker not in receipt or "EXACT_RGBA CPU_SUBMISSIONS=0 OWNER_RETIRED" not in receipt or
                    "SCRIPT ERROR" in receipt or "ERROR:" in receipt or "ObjectDB instance" in receipt):
                raise RuntimeError("Actual ordinary GPU native host message acceptance failed")
        timed_gpu=run(["xvfb-run", "-a", "-s", "-screen 0 1280x720x24 +extension GLX +render -noreset",
                       godot,"--rendering-method","mobile","--rendering-driver","vulkan",
                       "--audio-driver","Dummy","--path",ROOT,"--script",
                       "res://tests/ethornell/timed_native_transition.gd","--",
                       timed_game,scratch/"timed-gpu-save",launcher_core.parent,"vulkan",*ref_args],
                      env=env,capture=True,timeout=120)
        print(timed_gpu,end="")
        if ("ETHORNELL_TIMED_NORMAL=PASS BACKEND=vulkan VM_STEPS=13 DIRTY_FRAMES=10" not in timed_gpu or
                "CPU_SUBMISSIONS=0" not in timed_gpu or "WGPU_REFERENCE=PASS" not in timed_gpu or "SCRIPT ERROR" in timed_gpu or "ObjectDB instance" in timed_gpu):
            raise RuntimeError("Actual ordinary timed native hardware fixture failed")
        rgbx_gpu=run(["xvfb-run", "-a", "-s", "-screen 0 1280x720x24 +extension GLX +render -noreset",
                      godot,"--rendering-method","mobile","--rendering-driver","vulkan",
                      "--audio-driver","Dummy","--path",ROOT,"--script",
                      "res://tests/ethornell/timed_native_transition.gd","--",
                      rgbx_game,scratch/"rgbx-gpu-save",launcher_core.parent,"rgbx-vulkan"],
                     env=env,capture=True,timeout=120)
        print(rgbx_gpu,end="")
        if ("ETHORNELL_RGBX_NORMAL=PASS BACKEND=VULKAN VM_STEPS=16 DIRTY_FRAMES=13 EXACT_RGBA CPU_SUBMISSIONS=0 PLAIN_AND_DIRECT" not in rgbx_gpu or
                "SCRIPT ERROR" in rgbx_gpu or "ObjectDB instance" in rgbx_gpu):
            raise RuntimeError("Actual ordinary RGBX native hardware fixture failed")
        nearest_reference=verify_mode2_axis_reference(scratch,target,env,args.debug)
        nearest_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                         godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                         "--script","res://tests/ethornell/timed_native_transition.gd","--",mode2_game,scratch/"nearest-gpu-save",
                         launcher_core.parent,"mode2-nearest-vulkan",nearest_reference],env=env,capture=True,timeout=300)
        print(nearest_gpu,end="")
        if ("ETHORNELL_MODE2_AXIS_NORMAL=PASS BACKEND=VULKAN VM_STEPS=182 DIRTY_FRAMES=87 PHASES=91 EXACT_RGBA CPU_SUBMISSIONS=0 PENDING_REBUILD_INVALID_RETAINED ROTATION_PIVOT_FRACTIONAL_Q16_NEAREST_Q4_BILINEAR RGB_PROMOTION_AND_DIRECT_ALPHA_LUT" not in nearest_gpu
                or "SCRIPT ERROR" in nearest_gpu or "ObjectDB instance" in nearest_gpu):
            raise RuntimeError("Actual ordinary native nearest Sprite failed")
        projected_reference=scratch/"mode5-raw-reference"
        receipt=run(["cargo","test","--locked","--manifest-path",ROOT/"third_party/ethornell-rs/Cargo.toml",
                     "--target-dir",target,"-p","ethornell-vm","--no-default-features","--features","embedded",
                     "--lib",*([] if args.debug else ["--release"]),"authored_mode2_axis_reference_matrix","--","--nocapture"],
                     env=dict(env,ETHORNELL_MODE5_RAW_REFERENCE_DIR=str(projected_reference)),capture=True,timeout=1800)
        print(receipt,end="")
        original=json.loads((nearest_reference/"manifest.json").read_text(encoding="utf-8"))
        expected=[]
        for i in (27,29,36,43,44,46,47,49,54,57,61,68):
            row=dict(original["cases"][i],mode2_reference_index=i,file=f"frame-{len(expected)+1}.rgba")
            if (projected_reference/row["file"]).read_bytes()!=(nearest_reference/original["cases"][i]["file"]).read_bytes():
                raise RuntimeError("Projected integral reference differs from independent source-equivalent pixels")
            expected.append(row)
        for mode,p,sf,vector,pivot,rotation,rect,dest,start,dx,dy in (
            (4,128,2,[-12926976,-9625600],[0,0],0,[5,6,5,3],[5,6,5,3],[-16384,-8192],[32768,0],[0,32768]),
            (0,256,1,[-13123584,-9756672],[0,0],0,[-1,2,5,3],[0,2,4,3],[16384,-8192],[32768,0],[0,32768]),
            (1,27,2,[13090816,9773056],[1,0],2949120,[797,596,6,6],[797,596,3,4],[59743,-110059],[23170,23170],[-23170,23170])):
            expected.append(dict(mode=mode,effective=p,source_format=sf,vector_q16=vector,pivot=pivot,rotation=rotation,rect=rect,
                                 destination=dest,start=start,step_x=dx,step_y=dy,filter=1,visible=True,file=f"frame-{len(expected)+1}.rgba"))
        manifest=json.loads((projected_reference/"manifest.json").read_text(encoding="utf-8"))
        if manifest!=dict(schema="ethornell.native-mode5-raw-oracle.v1",reference_backend="native_q16_q4_and_bitmap_blend",
                         width=800,height=600,cases=expected):
            raise RuntimeError("Projected independent source/coordinate manifest differs")
        projected_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                          godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                          "--script","res://tests/ethornell/timed_native_transition.gd","--",mode5_game,scratch/"projected-gpu-save",
                          launcher_core.parent,"mode5-raw-vulkan",projected_reference],env=env,capture=True,timeout=120)
        print(projected_gpu,end="")
        if ("ETHORNELL_MODE5_RAW_NORMAL=PASS BACKEND=VULKAN VM_STEPS=30 DIRTY_FRAMES=15 EXACT_RGBA CPU_SUBMISSIONS=0 FRACTIONAL_PROJECTED_LEVEL0" not in projected_gpu
                or "SCRIPT ERROR" in projected_gpu or "ObjectDB instance" in projected_gpu):
            raise RuntimeError("Actual ordinary native projected Sprite failed")
        mip_reference=scratch/"mode5-mip-reference"
        receipt=run(["cargo","test","--locked","--manifest-path",ROOT/"third_party/ethornell-rs/Cargo.toml",
                     "--target-dir",target,"-p","ethornell-vm","--no-default-features","--features","embedded",
                     "--lib",*([] if args.debug else ["--release"]),"authored_mode2_axis_reference_matrix","--","--nocapture"],
                     env=dict(env,ETHORNELL_MODE5_MIP_REFERENCE_DIR=str(mip_reference)),capture=True,timeout=1800)
        print(receipt,end="")
        cases=[]
        for mode,p,sf,level,x,y,pivot,rotation,filter_,rect,dest,start,dx,dy in (
            (4,128,2,1,5,7,[0,0],0,0,[5,7,17,18],[5,7,17,18],[0,0],[65536,0],[0,65536]),
            (1,27,2,2,797,596,[2,1],2949120,1,[796,590,13,13],[796,590,4,10],[264472,-308002],[46340,46340],[-46340,46340]),
            (128,0,2,3,0,5,[1,2],-5898240,0,[-4,4,5,6],[0,4,1,6],[-57344,16383],[0,-65536],[65536,0]),
            (0,128,2,4,3,2,[0,0],-2949120,1,[1,2,4,4],[1,2,4,4],[-92681,92681],[46340,-46340],[46340,46340]),
            (0,256,1,1,4,6,[2,1],2949120,1,[2,-5,25,24],[2,0,25,19],[250899,-337959],[46340,46340],[-46340,46340]),
            (2,256,1,2,-1,0,[0,1],0,0,[-1,-1,9,10],[0,0,8,9],[65536,16384],[65536,0],[0,65536]),
            (255,3,1,3,10,11,[3,2],8847360,0,[7,5,7,8],[7,5,7,8],[441644,155406],[-46340,46340],[-46340,-46340]),
            (192,85,1,4,799,599,[1,1],0,1,[798,598,4,4],[798,598,2,2],[-61440,-61440],[65536,0],[0,65536])):
            cases.append(dict(mode=mode,effective=p,source_format=sf,mip_level=level,x=x,y=y,pivot=pivot,rotation=rotation,filter=filter_,
                              rect=rect,destination=dest,start=start,step_x=dx,step_y=dy,visible=True,file=f"frame-{len(cases)+1}.rgba"))
        manifest=json.loads((mip_reference/"manifest.json").read_text(encoding="utf-8"))
        if manifest!=dict(schema="ethornell.native-mode5-mip-oracle.v1",reference_backend="native_q16_q4_and_bitmap_blend",
                         width=800,height=600,cases=cases):
            raise RuntimeError("Native mip independent source/coordinate manifest differs")
        mip_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                    godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                    "--script","res://tests/ethornell/timed_native_transition.gd","--",mip_game,scratch/"mip-gpu-save",
                    launcher_core.parent,"mode5-mip-vulkan",mip_reference],env=env,capture=True,timeout=120)
        print(mip_gpu,end="")
        if ("ETHORNELL_MODE5_MIP_NORMAL=PASS BACKEND=VULKAN VM_STEPS=16 DIRTY_FRAMES=8 EXACT_RGBA CPU_SUBMISSIONS=0 FOUR_ODD_NATIVE_LEVELS_PAVGB" not in mip_gpu
                or "SCRIPT ERROR" in mip_gpu or "ObjectDB instance" in mip_gpu):
            raise RuntimeError("Actual ordinary native projected mip Sprite failed")
        deform_reference=scratch/"mode5-deform-reference"
        receipt=run(["cargo","test","--locked","--manifest-path",ROOT/"third_party/ethornell-rs/Cargo.toml",
                     "--target-dir",target,"-p","ethornell-vm","--no-default-features","--features","embedded",
                     "--lib",*([] if args.debug else ["--release"]),"authored_mode2_axis_reference_matrix","--","--nocapture"],
                     env=dict(env,ETHORNELL_MODE5_DEFORM_REFERENCE_DIR=str(deform_reference)),capture=True,timeout=1800)
        print(receipt,end="")
        cases=[]
        for sf,mode,p,phase,amp,x,y,pivot,rotation,scale,filter_,rect,dest,start,dx,dy,vw,level in (
            (2,4,128,0,32768,5,7,[0,0],0,65536,0,[3,7,8,4],[3,7,8,4],[-65536,0],[65536,0],[0,65536],7,0),
            (2,1,27,1,32768,797,596,[2,1],2949120,131072,1,[790,589,15,15],[790,589,10,11],[196607,-258850],[23170,23170],[-23170,23170],7,0),
            (2,128,0,2,65536,0,5,[1,2],-5898240,65536,0,[-1,1,4,10],[0,1,3,10],[0,131071],[0,-65536],[65536,0],11,0),
            (2,0,128,3,32768,3,2,[0,0],-2949120,131072,1,[-4,0,15,14],[0,0,11,14],[-50316,23170],[23170,-23170],[23170,23170],7,0),
            (1,0,256,0,32768,4,6,[2,1],2949120,131072,1,[-3,-1,15,15],[0,0,12,14],[242948,-166168],[23170,23170],[-23170,23170],7,0),
            (1,2,256,1,65536,-1,0,[0,1],0,65536,0,[-4,-1,10,4],[0,0,6,3],[262144,65536],[65536,0],[0,65536],11,0),
            (1,255,3,2,32768,10,11,[3,2],8847360,65536,0,[6,8,8,8],[6,8,8,8],[586530,84731],[-46340,46340],[-46340,-46340],7,0),
            (1,192,85,3,65536,799,599,[1,1],0,131072,1,[792,597,19,7],[792,597,8,3],[32768,0],[32768,0],[0,32768],11,0),
            (2,1,27,1,32768,5,7,[0,0],0,32768,1,[3,7,8,4],[3,7,8,4],[-65536,0],[65536,0],[0,65536],7,1),
            (1,4,128,3,65536,799,598,[2,1],2949120,32768,1,[796,593,9,10],[796,593,4,7],[354825,-337959],[46340,46340],[-46340,46340],11,1),
            (2,128,0,2,65536,-1,0,[1,2],-5898240,16384,0,[-4,-3,5,9],[0,0,1,6],[212992,-32768],[0,-65536],[65536,0],11,2),
            (1,0,256,0,32768,10,11,[3,2],8847360,16384,1,[6,6,8,8],[6,6,8,8],[531756,79108],[-46340,46340],[-46340,-46340],7,2)):
            cases.append(dict(mode=mode,effective=p,source_format=sf,phase=phase,amplitude=amp,mip_level=level,x=x,y=y,pivot=pivot,
                              rotation=rotation,scale=scale,filter=filter_,rect=rect,destination=dest,start=start,step_x=dx,step_y=dy,
                              virtual_extent=[vw,4],visible=True,file=f"frame-{len(cases)+1}.rgba"))
        manifest=json.loads((deform_reference/"manifest.json").read_text(encoding="utf-8"))
        if manifest!=dict(schema="ethornell.native-mode5-deform-oracle.v1",reference_backend="native_q16_q4_and_bitmap_blend",
                         width=800,height=600,cases=cases):
            raise RuntimeError("Native row-deformation independent source/coordinate manifest differs")
        deform_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                    godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                    "--script","res://tests/ethornell/timed_native_transition.gd","--",deform_game,scratch/"deform-gpu-save",
                    launcher_core.parent,"mode5-deform-vulkan",deform_reference],env=env,capture=True,timeout=120)
        print(deform_gpu,end="")
        if ("ETHORNELL_MODE5_DEFORM_NORMAL=PASS BACKEND=VULKAN VM_STEPS=24 DIRTY_FRAMES=12 EXACT_RGBA CPU_SUBMISSIONS=0 SIGNED_ROW_Q16_TWO_STAGE" not in deform_gpu
                or "SCRIPT ERROR" in deform_gpu or "ObjectDB instance" in deform_gpu):
            raise RuntimeError("Actual ordinary native projected row deformation failed")
        dual_reference=scratch/"mode5-dual-reference"
        receipt=run(["cargo","test","--locked","--manifest-path",ROOT/"third_party/ethornell-rs/Cargo.toml",
                     "--target-dir",target,"-p","ethornell-vm","--no-default-features","--features","embedded",
                     "--lib",*([] if args.debug else ["--release"]),"authored_mode2_axis_reference_matrix","--","--nocapture"],
                     env=dict(env,ETHORNELL_MODE5_DUAL_REFERENCE_DIR=str(dual_reference)),capture=True,timeout=1800)
        print(receipt,end="")
        cases=[]
        for mode,p,mix,level,x,y,pivot,rotation,scale,filter_,amp,phase,rect,dest,start,dx,dy,vw in (
            (4,128,0,0,5,7,[0,0],0,131072,0,0,0,[5,7,9,7],[5,7,9,7],[0,0],[32768,0],[0,32768],5),
            (1,27,1,0,797,596,[2,1],2949120,131072,1,0,0,[792,591,11,11],[792,591,8,9],[131071,-166168],[23170,23170],[-23170,23170],5),
            (128,0,27,0,0,5,[1,2],-5898240,65536,0,0,0,[-1,4,4,5],[0,4,3,5],[0,131072],[0,-65536],[65536,0],5),
            (0,256,128,0,3,2,[0,0],-2949120,131072,1,0,0,[-2,2,11,10],[0,2,9,10],[-69511,69511],[23170,-23170],[23170,23170],5),
            (2,256,255,1,-1,0,[0,1],0,32768,0,0,0,[-1,-1,5,4],[0,0,4,3],[65536,32768],[65536,0],[0,65536],5),
            (255,3,256,1,10,11,[3,2],8847360,32768,0,0,0,[7,7,6,7],[7,7,6,7],[422690,111876],[-46340,46340],[-46340,-46340],5),
            (192,85,64,0,799,599,[1,1],0,131072,1,32768,1,[794,597,14,7],[794,597,6,3],[-32768,0],[32768,0],[0,32768],7),
            (4,128,192,1,799,598,[2,1],2949120,32768,1,65536,3,[796,593,9,10],[796,593,4,7],[354825,-337959],[46340,46340],[-46340,46340],11)):
            cases.append(dict(mode=mode,effective=p,source_format=1,mix=mix,phase=phase,amplitude=amp,mip_level=level,x=x,y=y,pivot=pivot,
                              rotation=rotation,scale=scale,filter=filter_,rect=rect,destination=dest,start=start,step_x=dx,step_y=dy,
                              virtual_extent=[vw,4],visible=True,file=f"frame-{len(cases)+1}.rgba"))
        manifest=json.loads((dual_reference/"manifest.json").read_text(encoding="utf-8"))
        if manifest!=dict(schema="ethornell.native-mode5-dual-oracle.v1",reference_backend="native_q16_q4_and_bitmap_blend",
                         width=800,height=600,cases=cases):
            raise RuntimeError("Native RGB dual cache independent source/coordinate manifest differs")
        dual_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                    godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                    "--script","res://tests/ethornell/timed_native_transition.gd","--",dual_game,scratch/"dual-gpu-save",
                    launcher_core.parent,"mode5-dual-vulkan",dual_reference],env=env,capture=True,timeout=120)
        print(dual_gpu,end="")
        if ("ETHORNELL_MODE5_DUAL_NORMAL=PASS BACKEND=VULKAN VM_STEPS=16 DIRTY_FRAMES=8 EXACT_RGBA CPU_SUBMISSIONS=0 BOTH_RETAINED_RGB_SOURCES_PRE_ROW" not in dual_gpu
                or "SCRIPT ERROR" in dual_gpu or "ObjectDB instance" in dual_gpu):
            raise RuntimeError("Actual ordinary native projected RGB dual cache failed")
        argb_dual_reference=scratch/"mode5-argb-dual-reference"
        receipt=run(["cargo","test","--locked","--manifest-path",ROOT/"third_party/ethornell-rs/Cargo.toml",
                     "--target-dir",target,"-p","ethornell-vm","--no-default-features","--features","embedded",
                     "--lib",*([] if args.debug else ["--release"]),"authored_mode2_axis_reference_matrix","--","--nocapture"],
                     env=dict(env,ETHORNELL_MODE5_ARGB_DUAL_REFERENCE_DIR=str(argb_dual_reference)),capture=True,timeout=1800)
        print(receipt,end="")
        argb_cases=[dict(row,source_format=2,visible=row["mode"]!=0 or row["effective"]!=256) for row in cases]
        manifest=json.loads((argb_dual_reference/"manifest.json").read_text(encoding="utf-8"))
        if manifest!=dict(schema="ethornell.native-mode5-argb-dual-oracle.v1",reference_backend="native_q16_q4_and_bitmap_blend",
                         width=800,height=600,cases=argb_cases):
            raise RuntimeError("Native named ARGB dual cache independent source/coordinate manifest differs")
        argb_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                    godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                    "--script","res://tests/ethornell/timed_native_transition.gd","--",argb_dual_game,scratch/"argb-dual-gpu-save",
                    launcher_core.parent,"mode5-argb-dual-vulkan",argb_dual_reference],env=env,capture=True,timeout=120)
        print(argb_gpu,end="")
        if ("ETHORNELL_MODE5_ARGB_DUAL_NORMAL=PASS BACKEND=VULKAN VM_STEPS=16 DIRTY_FRAMES=8 EXACT_RGBA CPU_SUBMISSIONS=0 NAMED_RAW_AMD_Q7_CACHE_MIP_ROW" not in argb_gpu
                or "SCRIPT ERROR" in argb_gpu or "ObjectDB instance" in argb_gpu):
            raise RuntimeError("Actual ordinary native projected ARGB dual cache failed")
        sprite_mask_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                             godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                             "--script","res://tests/ethornell/timed_native_transition.gd","--",sprite_mask_game,scratch/"sprite-mask-gpu-save",
                             launcher_core.parent,"sprite-mask-vulkan"],env=env,capture=True,timeout=120)
        print(sprite_mask_gpu,end="")
        if ("ETHORNELL_SPRITE_MASK_NORMAL=PASS BACKEND=VULKAN VM_STEPS=44 DIRTY_FRAMES=22 EXACT_RGBA CPU_SUBMISSIONS=0 DIRECT_Q12_AND_FORMAT2_INTERMEDIATE" not in sprite_mask_gpu
                or "SCRIPT ERROR" in sprite_mask_gpu or "ObjectDB instance" in sprite_mask_gpu):
            raise RuntimeError("Actual ordinary native Sprite mode3 mask failed")
        backs_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                               godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                               "--script","res://tests/ethornell/timed_native_transition.gd","--",backs_game,scratch/"backs-gpu-save",
                               launcher_core.parent,"backs-vulkan"],env=env,capture=True,timeout=120)
        print(backs_gpu,end="")
        if ("ETHORNELL_BACKS_NORMAL=PASS BACKEND=VULKAN VM_STEPS=20 DIRTY_FRAMES=10 EXACT_RGBA CPU_SUBMISSIONS=0 FULL_QUAD_ROLES_OFFSCREEN_SKIP" not in backs_gpu
                or "SCRIPT ERROR" in backs_gpu or "ObjectDB instance" in backs_gpu):
            raise RuntimeError("ordinary native BackS Vulkan comparison failed")
        for kind,game_path in (("native",mode6_native_game),("deform",mode6_deform_game),("dual",mode6_dual_game),("dual-mip",mode6_dual_mip_game),("filter",mode6_filter_game),
                               ("argb-dual",mode6_argb_dual_game),("argb-dual-mip",mode6_argb_dual_mip_game)):
            reference=scratch/("mode6-"+kind+"-reference")
            if kind=="dual-mip":write_mode6_dual_mip_reference(reference)
            elif kind=="filter":write_mode6_filter_reference(reference)
            elif kind=="argb-dual":write_mode6_argb_dual_reference(reference)
            elif kind=="argb-dual-mip":write_mode6_dual_mip_reference(reference,True)
            else:write_mode6_native_reference(reference,kind=="deform",kind=="dual")
            result=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                        godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                        "--script","res://tests/ethornell/timed_native_transition.gd","--",game_path,scratch/("mode6-"+kind+"-gpu-save"),
                        launcher_core.parent,"mode6-"+kind+"-vulkan",reference],env=env,capture=True,timeout=120)
            print(result,end="")
            steps,frames,suffix={"native":(28,14,"AMD_Q12_NATIVE_ROWS_SAME_STEP_MUTATION"),
                                 "deform":(26,13,"SHARED_Q16_Q4_THEN_AMD_Q15"),
                                 "dual":(24,12,"LIVE_RGB1_Q8_ROW_Q4_AMD_Q15"),
                                  "dual-mip":(30,15,"FOUR_RETAINED_LEVELS_ODD_PAVGB_EXPLICIT_PARTIAL"),
                                 "filter":(32,15,"FIVE_ORDERED_INTEGER_KINDS_CLIP_RAW_SOURCE_QUIET_RELEASE"),
                                  "argb-dual":(24,12,"NAMED_RAW_AMD_Q7_CACHE_DIRECT_Q15"),
                                  "argb-dual-mip":(30,15,"FOUR_ARGB_LEVELS_PARTIAL_ALIAS_DIRECT_Q15")}[kind]
            marker=f"ETHORNELL_MODE6_{kind.replace('-', '_').upper()}_NORMAL=PASS BACKEND=VULKAN VM_STEPS={steps} DIRTY_FRAMES={frames} EXACT_RGBA CPU_SUBMISSIONS=0 {suffix}"
            if marker not in result or "SCRIPT ERROR" in result or "ObjectDB instance" in result:
                raise RuntimeError("Ethornell calibrated native Mode6 ordinary GPU matrix failed: "+kind)
        for format_name,game_path in (("fixed16-filter",fixed16_filter_game),("fixed16-argb-filter",fixed16_argb_filter_game),("plain-argb-filter",plain_argb_filter_game)):
            reference=scratch/(format_name+"-reference")
            argb=format_name=="fixed16-argb-filter"
            plain=format_name=="plain-argb-filter"
            if plain:write_plain_argb_filter_reference(reference)
            else:write_fixed16_filter_reference(reference,argb)
            result=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                "--script","res://tests/ethornell/timed_native_transition.gd","--",game_path,scratch/(format_name+"-save"),
                launcher_core.parent,format_name+"-vulkan",reference],env=env,capture=True,timeout=120)
            print(result,end="")
            marker=("ETHORNELL_PLAIN_ARGB_FILTER_NORMAL=PASS BACKEND=VULKAN VM_STEPS=26 DIRTY_FRAMES=12 EXACT_RGBA CPU_SUBMISSIONS=0 EXACT_IDENTITY_CLIP_FIRST_SLOT_STALE_REBIND" if plain else
                    "ETHORNELL_FIXED16_ARGB_FILTER_NORMAL=PASS BACKEND=VULKAN VM_STEPS=26 DIRTY_FRAMES=12 EXACT_RGBA CPU_SUBMISSIONS=0 DIRECT_LUT_TOGGLE_NEAREST_Q4_MIP_ROW_POSTFILTER" if argb else
                    "ETHORNELL_FIXED16_FILTER_NORMAL=PASS BACKEND=VULKAN VM_STEPS=26 DIRTY_FRAMES=12 EXACT_RGBA CPU_SUBMISSIONS=0 RGB1_NEAREST_Q4_DUAL_MIP_ROW_POSTFILTER")
            if marker not in result or "SCRIPT ERROR" in result or "ObjectDB instance" in result:
                raise RuntimeError("Ordinary native fixed16 color filter GPU matrix failed: "+format_name)
        backml_version_reference=scratch/"backml-version-reference"
        write_backml_version_reference(backml_version_reference)
        backml_version_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                               godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                               "--script","res://tests/ethornell/timed_native_transition.gd","--",backml_version_game,scratch/"backml-version-gpu-save",
                               launcher_core.parent,"backml-version-vulkan",backml_version_reference],env=env,capture=True,timeout=120)
        print(backml_version_gpu,end="")
        if ("ETHORNELL_BACKML_VERSION_NORMAL=PASS BACKEND=VULKAN VM_STEPS=70 DIRTY_FRAMES=35 EXACT_RGBA CPU_SUBMISSIONS=0 VERSIONED_TWO_FORMATS_BASE_CLEAR_NOOP" not in backml_version_gpu
                or "SCRIPT ERROR" in backml_version_gpu or "ObjectDB instance" in backml_version_gpu):
            raise RuntimeError("Ethornell version-qualified BackML ordinary GPU matrix failed")
        backml_argb_reference=scratch/"backml-argb-reference"
        write_backml_argb_reference(backml_argb_reference)
        backml_argb_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                               godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                               "--script","res://tests/ethornell/timed_native_transition.gd","--",backml_argb_game,scratch/"backml-argb-gpu-save",
                               launcher_core.parent,"backml-argb-vulkan",backml_argb_reference],env=env,capture=True,timeout=120)
        print(backml_argb_gpu,end="")
        if ("ETHORNELL_BACKML_ARGB_NORMAL=PASS BACKEND=VULKAN VM_STEPS=27 DIRTY_FRAMES=13 EXACT_RGBA CPU_SUBMISSIONS=0 FULL_PAIR_ONLY_P0_SCALED_LUT" not in backml_argb_gpu
                or "SCRIPT ERROR" in backml_argb_gpu or "ObjectDB instance" in backml_argb_gpu):
            raise RuntimeError("ordinary native BackML direct ARGB Vulkan comparison failed")
        backml_reference=scratch/"backml-reference"
        write_backml_reference(backml_reference)
        backml_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                               godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                               "--script","res://tests/ethornell/timed_native_transition.gd","--",backml_game,scratch/"backml-gpu-save",
                               launcher_core.parent,"backml-vulkan",backml_reference],env=env,capture=True,timeout=120)
        print(backml_gpu,end="")
        if ("ETHORNELL_BACKML_NORMAL=PASS BACKEND=VULKAN VM_STEPS=31 DIRTY_FRAMES=15 EXACT_RGBA CPU_SUBMISSIONS=0 DIRECT_Q7_VIRTUAL_TEMP_Q4_STALE_ALIAS" not in backml_gpu
                or "SCRIPT ERROR" in backml_gpu or "ObjectDB instance" in backml_gpu):
            raise RuntimeError("ordinary native BackML Vulkan comparison failed")
        backaffine_reference=scratch/"backaffine-reference"
        write_backaffine_reference(backaffine_reference)
        backaffine_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                               godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                               "--script","res://tests/ethornell/timed_native_transition.gd","--",backaffine_game,scratch/"backaffine-gpu-save",
                               launcher_core.parent,"backaffine-vulkan",backaffine_reference],env=env,capture=True,timeout=120)
        print(backaffine_gpu,end="")
        if ("ETHORNELL_BACKAFFINE_NORMAL=PASS BACKEND=VULKAN VM_STEPS=32 DIRTY_FRAMES=16 EXACT_RGBA CPU_SUBMISSIONS=0 STR_Q4_RTT_NEAREST" not in backaffine_gpu
                or "SCRIPT ERROR" in backaffine_gpu or "ObjectDB instance" in backaffine_gpu):
            raise RuntimeError("ordinary native BackSTR/RTT Vulkan comparison failed")
        backdst_reference=scratch/"backdst-reference"
        write_backdst_reference(backdst_reference)
        backdst_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                               godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                               "--script","res://tests/ethornell/timed_native_transition.gd","--",backdst_game,scratch/"backdst-gpu-save",
                               launcher_core.parent,"backdst-vulkan",backdst_reference],env=env,capture=True,timeout=120)
        print(backdst_gpu,end="")
        if ("ETHORNELL_BACKDST_NORMAL=PASS BACKEND=VULKAN VM_STEPS=37 DIRTY_FRAMES=17 EXACT_RGBA CPU_SUBMISSIONS=0 SIGNED_Q4_Q3_SINGLE_DUAL" not in backdst_gpu
                or "SCRIPT ERROR" in backdst_gpu or "ObjectDB instance" in backdst_gpu):
            raise RuntimeError("ordinary native BackDST Vulkan comparison failed")
        backmsc_reference=scratch/"backmsc-reference"
        write_backmsc_reference(backmsc_reference)
        backmsc_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                               godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                               "--script","res://tests/ethornell/timed_native_transition.gd","--",backmsc_game,scratch/"backmsc-gpu-save",
                               launcher_core.parent,"backmsc-vulkan",backmsc_reference],env=env,capture=True,timeout=120)
        print(backmsc_gpu,end="")
        if ("ETHORNELL_BACKMSC_NORMAL=PASS BACKEND=VULKAN VM_STEPS=42 DIRTY_FRAMES=20 EXACT_RGBA CPU_SUBMISSIONS=0 Q16_Q7_Q8_BOTH_ROLES" not in backmsc_gpu
                or "SCRIPT ERROR" in backmsc_gpu or "ObjectDB instance" in backmsc_gpu):
            raise RuntimeError("ordinary native BackMsc Vulkan comparison failed")
        backgrd_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                               godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                               "--script","res://tests/ethornell/timed_native_transition.gd","--",backgrd_game,scratch/"backgrd-gpu-save",
                               launcher_core.parent,"backgrd-vulkan"],env=env,capture=True,timeout=120)
        print(backgrd_gpu,end="")
        if ("ETHORNELL_BACKGRD_NORMAL=PASS BACKEND=VULKAN VM_STEPS=29 DIRTY_FRAMES=14 EXACT_RGBA CPU_SUBMISSIONS=0 UNSIGNED_Q16_EFFECTIVE_PARAMETER" not in backgrd_gpu
                or "SCRIPT ERROR" in backgrd_gpu or "ObjectDB instance" in backgrd_gpu):
            raise RuntimeError("ordinary native BackGRD Vulkan comparison failed")
        backd_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                               godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                               "--script","res://tests/ethornell/timed_native_transition.gd","--",backd_game,scratch/"backd-gpu-save",
                               launcher_core.parent,"backd-vulkan"],env=env,capture=True,timeout=120)
        print(backd_gpu,end="")
        if ("ETHORNELL_BACKD_NORMAL=PASS BACKEND=VULKAN VM_STEPS=18 DIRTY_FRAMES=8 EXACT_RGBA CPU_SUBMISSIONS=0 SELECTED_GENERATION_RAW_RGBX" not in backd_gpu
                or "SCRIPT ERROR" in backd_gpu or "ObjectDB instance" in backd_gpu):
            raise RuntimeError("ordinary native BackD Vulkan comparison failed")
        backrpl_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                               godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                               "--script","res://tests/ethornell/timed_native_transition.gd","--",backrpl_game,scratch/"backrpl-gpu-save",
                               launcher_core.parent,"backrpl-vulkan"],env=env,capture=True,timeout=120)
        print(backrpl_gpu,end="")
        if ("ETHORNELL_BACKRPL_NORMAL=PASS BACKEND=VULKAN VM_STEPS=17 DIRTY_FRAMES=8 EXACT_RGBA CPU_SUBMISSIONS=0 DIRECT_RGBX_VECTOR_NEAREST_Q4" not in backrpl_gpu
                or "SCRIPT ERROR" in backrpl_gpu or "ObjectDB instance" in backrpl_gpu):
            raise RuntimeError("ordinary native BackRPL Vulkan comparison failed")
        sprite_vector_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                               godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                               "--script","res://tests/ethornell/timed_native_transition.gd","--",sprite_vector_game,scratch/"sprite-vector-gpu-save",
                               launcher_core.parent,"sprite-vector-vulkan"],env=env,capture=True,timeout=120)
        print(sprite_vector_gpu,end="")
        if ("ETHORNELL_SPRITE_VECTOR_NORMAL=PASS BACKEND=VULKAN VM_STEPS=24 DIRTY_FRAMES=12 EXACT_RGBA CPU_SUBMISSIONS=0 SAME_FORMAT_VECTOR_Q16_Q4_FLAT_AND_XY" not in sprite_vector_gpu
                or "SCRIPT ERROR" in sprite_vector_gpu or "ObjectDB instance" in sprite_vector_gpu):
            raise RuntimeError("Actual ordinary native Sprite mode4 vector failed")
        sprite_mode1_gpu=run(["xvfb-run","-a","-s","-screen 0 1280x720x24 +extension GLX +render -noreset",
                              godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                              "--script","res://tests/ethornell/timed_native_transition.gd","--",sprite_mode1_game,scratch/"sprite-mode1-gpu-save",
                              launcher_core.parent,"sprite-mode1-vulkan"],env=env,capture=True,timeout=120)
        print(sprite_mode1_gpu,end="")
        if ("ETHORNELL_SPRITE_MODE1_NORMAL=PASS BACKEND=VULKAN VM_STEPS=32 DIRTY_FRAMES=16 EXACT_RGBA CPU_SUBMISSIONS=0 DIRECT_ARGB_RGB1_CACHE_NOOP_INDEPENDENT_OWNERS" not in sprite_mode1_gpu
                or "SCRIPT ERROR" in sprite_mode1_gpu or "ObjectDB instance" in sprite_mode1_gpu):
            raise RuntimeError("Actual ordinary native Sprite mode1 direct/cache failed")
        window_reference = verify_window_native_reference(scratch,target,env,args.debug)
        window_gpu=run(["xvfb-run", "-a", "-s", "-screen 0 1280x720x24 +extension GLX +render -noreset",
                        godot,"--rendering-method","mobile","--rendering-driver","vulkan","--audio-driver","Dummy","--path",ROOT,
                        "--script","res://tests/ethornell/timed_native_transition.gd","--",window_game,scratch/"window-gpu-save",
                        launcher_core.parent,"window-vulkan",window_reference],env=env,capture=True,timeout=250)
        print(window_gpu,end="")
        if ("ETHORNELL_WINDOW_NORMAL=PASS BACKEND=VULKAN VM_STEPS=170 DIRTY_FRAMES=85 EXACT_RGBA CPU_SUBMISSIONS=0 OWN_FORMAT2_GLOBAL_MASK_MULTIPLIER" not in window_gpu
                or "SCRIPT ERROR" in window_gpu or "ObjectDB instance" in window_gpu):
            raise RuntimeError("Actual ordinary native Window matrix failed")
        for family, background_game in background_games.items():
            background_gpu = run(["xvfb-run", "-a", "-s", "-screen 0 1280x720x24 +extension GLX +render -noreset",
                                  godot,"--rendering-method","mobile","--rendering-driver","vulkan",
                                  "--audio-driver","Dummy","--path",ROOT,"--script",
                                  "res://tests/ethornell/timed_native_transition.gd","--",
                                  background_game,scratch/(family+"-gpu-save"),launcher_core.parent,family+"-vulkan"],
                                 env=env,capture=True,timeout=120)
            print(background_gpu,end="")
            expected = (f"ETHORNELL_{family.replace('-', '_').upper()}_NORMAL=PASS BACKEND=VULKAN VM_STEPS={16 if family == 'backn' else 17} DIRTY_FRAMES=8 EXACT_RGBA CPU_SUBMISSIONS=0 "
                        + {"backb":"MIXED_FORMAT_ORDER","backf":"UNMASKED_RAW1_CLIPPED","backf-sentinel":"CONDITIONAL_1PX_FILL","backf-masked":"Q7_Q8_Q12_NATIVE_NOOP","backn":"LITERAL_COPY_STALE_BLACK"}[family])
            if expected not in background_gpu or "SCRIPT ERROR" in background_gpu or "ObjectDB instance" in background_gpu:
                raise RuntimeError(f"Actual ordinary {family} native hardware fixture failed")
    print("ETHORNELL_NATIVE_CI=PASS ORIGINAL_GAME=NOT_RUN CPU_AUTHORED=PASS INPUT=PASS PCM=PASS SAVE=PASS PATCH_PROJECTION=PASS")



if __name__ == "__main__":
    main()
