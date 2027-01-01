"""Generated neutral Godot Color.blend byte comparison; no VM/assets."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

HERE=Path(__file__).resolve().parent
observe47=sys.argv[1:]==["--observe-4.7"]
if sys.argv[1:] and not observe47:
    raise RuntimeError("expected optional --observe-4.7")
def version(bin):
    return subprocess.run([bin,"--version"],check=True,stdout=subprocess.PIPE,timeout=10).stdout.decode().strip()
godot48=os.environ.get("GODOT","godot")
if version(godot48)!="4.8.stable.official.6b1d9928d":
    raise RuntimeError("expected exact Godot 4.8 opacity profile")
if observe47 and version(os.environ["GODOT47"])!="4.7.stable.official.5b4e0cb0f":
    raise RuntimeError("expected exact Godot 4.7 observation profile")
with tempfile.TemporaryDirectory(prefix="entis-opacity-probe-") as tmp:
    root=Path(tmp)
    (root/"project.godot").write_text("config_version=5\n")
    for path in [HERE/"opacity_probe.gd",HERE/"opacity_probe.rs",HERE.parent/"fixtures/opacity_reference.rs"]:
        shutil.copyfile(path,root/path.name)
    subprocess.run(["rustc","+1.101.0","--edition","2024","-O","opacity_probe.rs","-o","probe"],cwd=root,check=True,timeout=60)
    result=subprocess.run([godot48,"--headless","--path",str(root),"-s","opacity_probe.gd"],cwd=root,check=True,timeout=60,stdout=subprocess.PIPE)
    rows=b"\n".join(line for line in result.stdout.splitlines() if line.startswith(b"OP\t"))+b"\n"
    assert len(rows.splitlines())==98_304
    digest=hashlib.sha256(rows).hexdigest()
    assert digest=="f8b792467fb60f280cad68885b2667282fb6a22ce14de6738dca5177d11e6ceb", "source opacity probe changed"
    print("source opacity receipt SHA256="+digest)
    stored=b"\n".join(line for line in result.stdout.splitlines() if line.startswith(b"STORE\t"))+b"\n"
    bitmap=b"\n".join(line for line in result.stdout.splitlines() if line.startswith(b"BMP\t"))+b"\n"
    assert len(stored.splitlines())==257
    assert len(bitmap.splitlines())==98_304
    assert hashlib.sha256(stored).hexdigest()=="89c4774b8e3e0379f5b5b6dcd2b82713b47f26e499305085a0db9d3e4f9319cc"
    assert hashlib.sha256(bitmap).hexdigest()=="a42d07912e6b1e2b3923b13851c1b7fcacb7041cdf8b0b0da1e8940f6722827c"
    subprocess.run([str(root/"probe")],cwd=root,input=rows+stored+bitmap,check=True,timeout=60)

    if observe47:
        other=subprocess.run([os.environ["GODOT47"],"--headless","--path",str(root),"-s","opacity_probe.gd"],cwd=root,check=True,timeout=60,stdout=subprocess.PIPE).stdout
        for prefix,exact,count,diff,expected in [
            (b"OP\t",rows,98_304,91_917,"1a5f130682ddf5816bd068de7c6316e0e80753a074877c05a250c7626e215057"),
            (b"STORE\t",stored,257,128,"aa153979554c343bf952a77cd65d9db5d9e0ca9af67ed11ea389595ba5a6c5c9"),
            (b"BMP\t",bitmap,98_304,94_593,"dc4453d66b4c0ff2b94653e8ede96f8bd51765e2b986e334e623143baec98035"),
        ]:
            old=b"\n".join(line for line in other.splitlines() if line.startswith(prefix))+b"\n"
            if len(old.splitlines())!=count or hashlib.sha256(old).hexdigest()!=expected or sum(a!=b for a,b in zip(old.splitlines(),exact.splitlines()))!=diff:
                raise RuntimeError(f"changed pinned 4.7 opacity observation {prefix!r}")
        print("ENTIS_SOURCE_OPACITY_4_7_OBSERVATION=PASS op_differences=91917 stored_differences=128 bitmap_differences=94593")
