"""Test-only legacy load_csx differential; no game resources or runtime glue."""
import ast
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
APP = Path("apps/entis/godot_port")
SOURCE_HASHES = {
    "csx_index.gd": "89b063cc9138b845c32710f7c1630cd7b717212648ac70b250abe73d5e005071",
    "csx_vm.gd": "c91e7c393215ac3e7dc7ffb5319d8ebbf4d637f9f5a976a73bc6029822faa74b",
    "csx_bytecode.gd": "f6d43d8c53f837393e3dba52f75f50dbbd129e0a25e81e46fd34351d43bece7f",
}

def run(command, cwd, **kwargs):
    return subprocess.run(command, cwd=cwd, check=True, timeout=60, **kwargs)

def norm(value):
    return tuple(norm(item) for item in value) if isinstance(value, (list, tuple)) else value

def receipts(lines, old, storage=False, execution=False, runtime_storage=False, startup=False):
    results = {}
    for line in lines:
        if not line.startswith("STARTUPCASE\t" if startup else "RUNTIME_STORAGECASE\t" if runtime_storage else "EXECUTIONCASE\t" if execution else "STORAGECASE\t" if storage else "CONTAINERCASE\t"):
            continue
        fields = line.split("\t")
        index = int(fields[1])
        if index in results:
            raise RuntimeError(f"duplicate case {index}")
        if old or storage or execution or runtime_storage or startup:
            if len(fields) != 3:
                raise RuntimeError("invalid legacy receipt")
            result = json.loads(fields[2]) if fields[2].startswith("[") else fields[2]
        elif len(fields) == 8:
            result = [ast.literal_eval(field) for field in fields[2:]]
        elif len(fields) == 3:
            result = fields[2]
        else:
            raise RuntimeError("invalid native receipt")
        results[index] = norm(result)
    return results

def main():
    storage = sys.argv[1:] == ["--storage"]
    execution = sys.argv[1:] == ["--execution"]
    runtime_storage = sys.argv[1:] == ["--runtime-storage"]
    startup = sys.argv[1:] == ["--startup"]
    if sys.argv[1:] and not (storage or execution or runtime_storage or startup):
        raise RuntimeError("expected optional --storage, --execution, --runtime-storage or --startup")
    for filename, expected in SOURCE_HASHES.items():
        actual = hashlib.sha256((REPO / APP / "scripts" / filename).read_bytes()).hexdigest()
        if actual != expected:
            raise RuntimeError(f"legacy source changed: {filename}")
    with tempfile.TemporaryDirectory(prefix="entis-container-oracle-") as tmp:
        root = Path(tmp)
        # Only tracked source/CP932 dependency paths are copied. Never copy
        # local imported resource directories, save files or game folders.
        paths = run(["git", "ls-files", "-z", "--", str(APP / "scripts"),
                     str(APP / "project.godot"), "tools/prepare_entis.py",
                     "addons/urgal_core", "assets/codepages/cp932.tbl"],
                    REPO, stdout=subprocess.PIPE).stdout.decode().split("\0")
        for path in filter(None, paths):
            source = REPO / path
            if not source.is_file() or source.is_symlink():
                raise RuntimeError(f"unexpected tracked source: {path}")
            target = root / path
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, target)
        run([sys.executable, "-B", "tools/prepare_entis.py"], root)
        for path in (HERE / "generate.py", HERE / "generate_storage.py", HERE / "generate_execution.py", HERE / "probe.rs", HERE / "oracle.gd",
                     ADAPTER / "src/image.rs", ADAPTER / "src/container.rs",
                     ADAPTER / "src/storage.rs", ADAPTER / "src/pure_vm.rs"):
            shutil.copyfile(path, root / path.name)
        generator = "generate_execution.py" if execution or runtime_storage or startup else "generate_storage.py" if storage else "generate.py"
        corpus = "startup.tsv" if startup else "runtime_storage.tsv" if runtime_storage else "execution.tsv" if execution else "storage.tsv" if storage else "container.tsv"
        count = 15 if startup else 92 if runtime_storage else 5696 if execution else 100 if storage else 240
        expected = ("30f8535da8117269b797e8878a02ee75f9a50591fff03856640766d1128be38d" if startup else
                    "1665bca95c512749629008c4780445963760c3b75d33740a8c77d5a53569e8ac" if runtime_storage else
                    "46075eec3203e60a15cd7fc907e1f05a691817bdf1cc5d020f322fff06a93552" if execution else
                    "07f5c781dddc09347efc52c11d371bfed85d99ef5f935fa60173f5936275210b" if storage
                    else "31242ebc6fd04f55f3542b88ea7aa0ea55d8bc151ab2065620c0329328060756")
        run([sys.executable, "-B", generator], root)
        data = (root / corpus).read_bytes()
        if len(data.splitlines()) != count or hashlib.sha256(data).hexdigest() != expected:
            raise RuntimeError("generated corpus changed")
        run(["rustc", "+1.101.0", "--edition", "2024", "probe.rs", "-o", "probe"], root)
        mode = ["--startup"] if startup else ["--runtime-storage"] if runtime_storage else ["--execution"] if execution else ["--storage"] if storage else []
        native = run([str(root / "probe"), *mode], root, input=data,
                     stdout=subprocess.PIPE).stdout.decode().splitlines()
        env = os.environ.copy()
        for name in ("home", "cache"):
            (root / name).mkdir()
        env.update(HOME=str(root / "home"), XDG_CACHE_HOME=str(root / "cache"))
        legacy = run([os.environ.get("GODOT", "godot"), "--headless", "--path",
                      str(root / APP), "--script", str(root / "oracle.gd"), "--",
                      str(root / corpus), *mode], root, env=env,
                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT).stdout.decode().splitlines()
        old, new = receipts(legacy, True, storage, execution, runtime_storage, startup), receipts(native, False, storage, execution, runtime_storage, startup)
        if old.keys() != new.keys() or old.keys() != set(range(count)):
            raise RuntimeError("incomplete container differential")
        different = [i for i in old if old[i] != new[i]]
        for i in different[:10]:
            print(f"case {i}: old={old[i]!r} new={new[i]!r}",file=sys.stderr)
        if different:
            raise RuntimeError(f"{len(different)} container differences")
        if startup:
            count_receipts = sum(map(len,old.values()))
            if count_receipts != 178:
                raise RuntimeError(f"unexpected startup receipt count: {count_receipts}")
            print(f"ENTIS_CSX_STARTUP_DIFFERENTIAL=PASS cases={count} receipts={count_receipts}")
            return
        if runtime_storage:
            accepted = sum(value[0] is True for value in old.values())
            rejected = sum(value[0] is False for value in old.values())
            if (accepted,rejected) != (81,11):
                raise RuntimeError(f"unexpected runtime storage receipts: {accepted}, {rejected}")
            print(f"ENTIS_CSX_RUNTIME_STORAGE_DIFFERENTIAL=PASS cases={count} accepted={accepted} rejected={rejected}")
            return
        if execution:
            steps = sum(map(len, old.values()))
            halted = sum(value[-1][0] == "halted" for value in old.values())
            errors = sum(value[-1][0] == "error" for value in old.values())
            running = sum(value[-1][0] == "running" for value in old.values())
            if (steps, halted, errors, running) != (23390, 5600, 95, 1):
                raise RuntimeError(f"unexpected bounded execution receipts: {steps}, {halted}, {errors}, {running}")
            print(f"ENTIS_CSX_EXECUTION_DIFFERENTIAL=PASS cases={count} steps={steps} halted={halted} errors={errors} running={running}")
            return
        accepted = sum(isinstance(value, tuple) for value in old.values())
        label = "STORAGE" if storage else "CONTAINER"
        print(f"ENTIS_CSX_{label}_DIFFERENTIAL=PASS cases={count} accepted={accepted} rejected={count-accepted}")

if __name__ == "__main__":
    main()
