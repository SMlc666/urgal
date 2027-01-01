"""Optional source differential, test-only. No installed game required."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
ADAPTER = HERE.parent.parent
REPO = ADAPTER.parents[2]
SOURCE = REPO / "apps/entis/godot_port/scripts/csx_bytecode.gd"
SOURCE_SHA = "f6d43d8c53f837393e3dba52f75f50dbbd129e0a25e81e46fd34351d43bece7f"


def check(args, cwd, env=None, **kwargs):
    return subprocess.run(args, cwd=cwd, env=env, check=True,
                          timeout=60, **kwargs)


def normalize(lines):
    result = {}
    for line in lines:
        if not line.startswith("CSXCASE\t"):
            continue
        fields = line.split("\t")
        if len(fields) not in (3, 4):
            raise ValueError(f"malformed result: {fields}")
        i = int(fields[1])
        if i in result:
            raise ValueError(f"duplicate result: {i}")
        result[i] = tuple(json.loads(x) for x in fields[2:]) if len(fields) == 4 else fields[2]
    return result


def main():
    if hashlib.sha256(SOURCE.read_bytes()).hexdigest() != SOURCE_SHA:
        raise RuntimeError("legacy parser changed; re-review differential contract")
    with tempfile.TemporaryDirectory(prefix="entis-csx-oracle-") as tmp:
        root = Path(tmp)
        for p in [HERE / "generate.py", HERE / "oracle.gd", HERE / "probe.rs",
                  SOURCE, ADAPTER / "src/image.rs"]:
            shutil.copyfile(p, root / p.name)
        (root / "project.godot").write_text(
            '[application]\nconfig/name="CSX generated oracle"\n'
            '[rendering]\nrenderer/rendering_method="gl_compatibility"\n'
        )
        check([sys.executable, "generate.py"], root)
        data = (root / "cases.tsv").read_bytes()
        number = len(data.splitlines())
        if number != 8206 or hashlib.sha256(data).hexdigest() != (
            "64a4b8f6f8b5b9f3457608830302a416fe3916142b491117dfe412206e7744f1"
        ):
            raise RuntimeError("unexpected generated corpus")
        check(["rustc", "+1.101.0", "--edition", "2024", "probe.rs",
               "-o", "probe"], root)
        rust = check([str(root / "probe")], root, input=data,
                     stdout=subprocess.PIPE).stdout.decode("utf8").splitlines()
        env = os.environ.copy()
        for name in ("home", "cache"):
            (root / name).mkdir()
        env.update(HOME=str(root / "home"), XDG_CACHE_HOME=str(root / "cache"))
        godot = check([os.environ.get("GODOT", "godot"), "--headless",
                       "--path", str(root), "--script", "oracle.gd"], root,
                      env=env, stdout=subprocess.PIPE,
                      stderr=subprocess.STDOUT).stdout.decode("utf8").splitlines()
        old, new = normalize(godot), normalize(rust)
        if old.keys() != new.keys() or old.keys() != set(range(number)):
            raise RuntimeError("incomplete source differential")
        mismatch = [i for i in old if old[i] != new[i]]
        if mismatch:
            for i in mismatch[:10]:
                print(f"case {i}: old={old[i]!r} new={new[i]!r}", file=sys.stderr)
            raise RuntimeError(f"source differential mismatches: {len(mismatch)}")
        accepted = sum(isinstance(x, tuple) for x in old.values())
        print(f"ENTIS_CSX_SOURCE_DIFFERENTIAL=PASS cases={number} accepted={accepted} rejected={number-accepted}")


if __name__ == "__main__":
    main()
