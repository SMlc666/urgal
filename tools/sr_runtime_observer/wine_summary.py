#!/usr/bin/env python3
"""Private Wine log reduction. API entry != successful display/audio or VM state."""
from collections import Counter
from pathlib import Path
import argparse,json,re

ENTRY = re.compile(r":(?P<level>trace|warn|err|fixme):(?P<channel>[a-z0-9_]+):(?P<name>[A-Za-z0-9_]+)\b")
LIBS = re.compile(r'\b(?P<module>DDRAW|DSOUND|DINPUT|USER32|GDI32|SR)\.(?:DLL|EXE)\b',re.I)
def category(channel, name):
    n=name.lower()
    if channel in ("ddraw","d3d","wined3d"):
        if "setdisplaymode" in n or "cooperativelevel" in n: return "display_config"
        if "creat" in n and ("surface" in n or "directdraw" in n): return "surface_create"
        if re.search(r"(?:_blt(?:fast|batch)?|_flip|swapchain_present)$",n): return "render_api"
        if n.endswith(("_lock","_unlock")):return "surface_access"
    if channel in ("dsound","mmdevapi","pulse"):
        if n.startswith("directsoundcreate") or "createsoundbuffer" in n: return "audio_create"
        if re.search(r"(?:_play|_stop|_setvolume|_setpan|_lock|_unlock)$",n): return "audio_api"
    if channel in ("event","msg","message"): return "win32_event"
    if channel in ("dialog","msgbox"): return "dialog_api"
    return None

def reduce_file(path,limit=200000):
    counts=Counter(); errors=Counter(); modules=Counter(); rows=0; truncated=False
    with path.open("rb") as stream:
        for raw in stream:
            if rows>=limit: truncated=True;break
            rows+=1
            line=raw[:32768].decode("utf-8","replace")
            m=ENTRY.search(line)
            if not m: continue
            d=m.groupdict(); key=d["channel"],d["name"]
            if d["level"]=="err":
                errors[":".join(key)]+=1
                continue
            if d["level"]!="trace":continue
            if d["channel"]=="loaddll" and d["name"]=="build_module":
                lib=LIBS.search(line[m.end():])
                if lib: modules[lib["module"].upper()]+=1
            label=category(*key)
            if label:counts[label+":"+":".join(key)]+=1
    return {"schema":"sr.wine.summary.1","lines":rows,"truncated":truncated,
            "modules_seen":dict(modules),"error_sites":dict(errors),"api_entries":dict(counts),
            "limits":["may include helper processes","no confirmation of returned success","no VM or mixer ground truth"]}

if __name__=="__main__":
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument("log",type=Path);args=cli.parse_args()
    print(json.dumps(reduce_file(args.log),sort_keys=True))
