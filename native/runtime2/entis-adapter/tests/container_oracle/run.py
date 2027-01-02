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
    "csx_host.gd": "9fbe6d0129ad7513c144e25ac390874642a7c1017857534119c96dabf350fbdf",
    "csx_usage_matcher.gd": "d6c2f0e4ef542ed71c0f12542ee5d7d5d3a8c08825be4b57cae703b2ab88f40b",
    "csx_bytecode.gd": "f6d43d8c53f837393e3dba52f75f50dbbd129e0a25e81e46fd34351d43bece7f",
    "native_decoded_bitmap.gd": "79250fd738c5ceaffd7db80b507ed5119ce17ed65d8c9e9e7d67a5870d38e36e",
    "native_bitmap_compositor.gd": "6add126c71bd66171ba03f4f0466a494228e9f1879ec5fe255a1e154d31748d2",
    "native_render_geometry.gd": "d7d44aba017fad55de5db563bfd9326986d7edebd47d456378ad38ec9f76e944",
    "native_bitmap_tone.gd": "bf3b9f34838d3f67040b5363012f38e327cd4cf626bda5c28fad76546c80cb96",
}

def run(command, cwd, **kwargs):
    return subprocess.run(command, cwd=cwd, check=True, timeout=60, **kwargs)

def norm(value):
    return tuple(norm(item) for item in value) if isinstance(value, (list, tuple)) else value

def receipts(lines, old, storage=False, execution=False, runtime_storage=False, startup=False, window=False, scene=False, geometry=False):
    results = {}
    for line in lines:
        if not line.startswith("GEOMETRYCASE\t" if geometry else "SCENECASE\t" if scene else "WINDOWCASE\t" if window else "STARTUPCASE\t" if startup else "RUNTIME_STORAGECASE\t" if runtime_storage else "EXECUTIONCASE\t" if execution else "STORAGECASE\t" if storage else "CONTAINERCASE\t"):
            continue
        fields = line.split("\t")
        index = int(fields[1])
        if index in results:
            raise RuntimeError(f"duplicate case {index}")
        if old or storage or execution or runtime_storage or startup or window or scene or geometry:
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
    observe_execution48 = sys.argv[1:] == ["--observe-4.8-execution"]
    execution = sys.argv[1:] == ["--execution"] or observe_execution48
    runtime_storage = sys.argv[1:] == ["--runtime-storage"]
    startup = sys.argv[1:] == ["--startup"]
    window = sys.argv[1:] == ["--window-updates"]
    scene = sys.argv[1:] == ["--host-scene"]
    owner_geometry = sys.argv[1:] == ["--native-owner-geometry"]
    observe_geometry47 = sys.argv[1:] == ["--observe-4.7-geometry"]
    geometry = sys.argv[1:] == ["--host-geometry"] or observe_geometry47 or owner_geometry
    if sys.argv[1:] and not (storage or execution or runtime_storage or startup or window or scene or geometry):
        raise RuntimeError("expected optional --storage, --execution, --runtime-storage, --startup, --window-updates, --host-scene, --host-geometry, --observe-4.7-geometry or --observe-4.8-execution or --native-owner-geometry")
    # Explicit old-source profiles, not a native compatibility mode.
    # Canonical script arithmetic uses the existing CI Godot4.7 baseline;
    # authored geometry uses the measured Godot4.8 byte-rounding baseline.
    if execution or geometry:
        version=run([os.environ.get("GODOT","godot"),"--version"],REPO,stdout=subprocess.PIPE).stdout.decode().strip()
        expected_version="4.7.stable.official.5b4e0cb0f" if (execution and not observe_execution48) or observe_geometry47 else "4.8.stable.official.6b1d9928d"
        if version != expected_version:
            raise RuntimeError(f"wrong Entis oracle profile: {version} != {expected_version}")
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
                     ADAPTER / "src/storage.rs", ADAPTER / "src/pure_vm.rs", ADAPTER / "src/host_scene.rs", ADAPTER/"tests/fixtures/opacity_reference.rs"):
            shutil.copyfile(path, root / path.name)
        generator = "generate_execution.py" if execution or runtime_storage or startup or window or scene or geometry else "generate_storage.py" if storage else "generate.py"
        corpus = "native_owner_geometry.tsv" if owner_geometry else "host_geometry.tsv" if geometry else "host_scene.tsv" if scene else "window_updates.tsv" if window else "startup.tsv" if startup else "runtime_storage.tsv" if runtime_storage else "execution.tsv" if execution else "storage.tsv" if storage else "container.tsv"
        count = 1 if owner_geometry else 118 if geometry else 93 if scene else 132 if window else 15 if startup else 92 if runtime_storage else 11204 if execution else 100 if storage else 240
        expected = ("9d28e5ae1236d6eb80fc0bdb672a6516b8662254babd3f2b3bfe24591e52ec69" if owner_geometry else "1582a465d92ea7deb385992e48c9e2aadf943d4d629976bf6d8754e4e706355d" if geometry else
                    "3a4eae404472bd9b6b4e1cb5fbaf8358d72ad50ba533a0426f3897f6f02252b2" if scene else
                    "0f033f4225358c66f2f8ebf5ae4c5c66420381cc7afecd81481e598f7de83c22" if window else
                    "30f8535da8117269b797e8878a02ee75f9a50591fff03856640766d1128be38d" if startup else
                    "1665bca95c512749629008c4780445963760c3b75d33740a8c77d5a53569e8ac" if runtime_storage else
                    "da227a3af3be95c7bbaef023df7c5d8e660ef0120fe4cb2e2db15a19acc9e197" if execution else
                    "07f5c781dddc09347efc52c11d371bfed85d99ef5f935fa60173f5936275210b" if storage
                    else "31242ebc6fd04f55f3542b88ea7aa0ea55d8bc151ab2065620c0329328060756")
        run([sys.executable, "-B", generator], root)
        data = (root / corpus).read_bytes()
        if len(data.splitlines()) != count or hashlib.sha256(data).hexdigest() != expected:
            raise RuntimeError("generated corpus changed")
        run(["rustc", "+1.101.0", "--edition", "2024", "probe.rs", "-o", "probe"], root)
        mode = ["--host-geometry"] if geometry else ["--host-scene"] if scene else ["--window-updates"] if window else ["--startup"] if startup else ["--runtime-storage"] if runtime_storage else ["--execution"] if execution else ["--storage"] if storage else []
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
        old, new = receipts(legacy, True, storage, execution, runtime_storage, startup, window, scene, geometry), receipts(native, False, storage, execution, runtime_storage, startup, window, scene, geometry)
        if old.keys() != new.keys() or old.keys() != set(range(count)):
            raise RuntimeError("incomplete container differential")
        different = [i for i in old if old[i] != new[i]]
        if observe_geometry47 or observe_execution48:
            # Pin the complete receipts from BOTH versions, not only a
            # mismatch count. Any new difference or changed raw field fails.
            digest=lambda table: hashlib.sha256(json.dumps([table[i] for i in range(count)],ensure_ascii=False,separators=(",",":")).encode()).hexdigest()
            old_sha,new_sha=digest(old),digest(new)
            if observe_geometry47:
                def without_pixel_bytes(steps):
                    return tuple((*step[:-1],(*step[-1][:-1],tuple(f[:-1] for f in step[-1][-1]))) for step in steps)
                if any(without_pixel_bytes(old[i])!=without_pixel_bytes(new[i]) for i in range(count)):
                    raise RuntimeError("4.7 geometry discrepancy is not confined to RGBA pixels")
                expected=[27,28,29,30,31,32,33,38,39,40,41,42,43,44,45,46,47,48,49,64,65,66,67,72,73,76,77,78,80,81,84,85,87,88,89,90,92,93,94,96,97,98,99,100,102,103,104,106,107,108,110,111,112,113,114,115,116,117]
                if different!=expected or (old_sha,new_sha)!=("adfe1b0bfb3907b209ed440d3ca04b38a040f7f452dca334dca02cc2fed50d5a","6271de06462c4c7d48e35e26edec2f01bff4100eaefdb2d2764baba839fec820"):
                    raise RuntimeError(f"changed pinned 4.7 geometry observation {different} {old_sha} {new_sha}")
                print("ENTIS_CSX_4_7_GEOMETRY_OBSERVATION=PASS cases=118 rgba_only_differences=58")
                return
            if different!=[8401,8445] or (old_sha,new_sha)!=("89d3b5370b13e3937e05af217c50a37de62db54e22b14b55a3028c9e78973ec0","6b86f3d9056fe58ecfdc05c7361bf11f2de8c1be7517dfba958c9f6e34823850"):
                raise RuntimeError(f"changed pinned 4.8 execution observation {different} {old_sha} {new_sha}")
            for index,negative,positive in [(8401,"010000000000f8ff","010000000000f87f"),(8445,"010000000000f0ff","010000000000f07f")]:
                if old[index][-1][4]!=("real",negative) or new[index][-1][4]!=("real",positive):
                    raise RuntimeError("4.8 Abs sign discrepancy changed")
            print("ENTIS_CSX_4_8_EXECUTION_OBSERVATION=PASS cases=11204 abs_nan_sign_differences=2")
            return
        for i in different[:10]:
            print(f"case {i}: old={old[i]!r} new={new[i]!r}",file=sys.stderr)
        if different:
            raise RuntimeError(f"{len(different)} container differences")
        if owner_geometry:
            frames=[f for step in old[0] for f in step[-1][-1]]
            expected=(ADAPTER/"tests/fixtures/native_owner_scene.rgba.hex").read_text().splitlines()
            if (ADAPTER/"tests/fixtures/native_owner_scene.hex").read_text().strip()!=data.splitlines()[0].decode():
                raise RuntimeError("native owner source fixture differs")
            if len(old[0])!=85 or old[0][-1][0]!="halted" or old[0][-1][4]!=("int",2):
                raise RuntimeError("native owner authored state differs")
            if [f[:4] for f in frames]!=[(1,1,0,0),(1,2,0,0),(1,3,0,0)] or [f[-1] for f in frames]!=expected or any(len(f[-1])!=8*6*8 for f in frames):
                raise RuntimeError("native owner source revision/pixels differ")
            print("ENTIS_CSX_NATIVE_OWNER_DIFFERENTIAL=PASS cases=1 steps=85 revisions=3 pixels=144 final_stage=2")
            return
        if geometry:
            # Both fixture bytes and expected RGBA8 consumed by the native
            # GPU owner test are anchored to this actual legacy result.
            for index,name in [(16,"blank_scene"),(7,"blank_clipped_scene"),(20,"blank_child_scene"),(38,"blank_alpha_tie_scene"),(39,"blank_alpha_fma_scene"),(44,"blank_alpha_inherited_scene"),(66,"blank_bitmap_fill_scene"),(72,"blank_bitmap_alpha_scene")]:
                fixture=ADAPTER/f"tests/fixtures/{name}.hex"
                rgba=ADAPTER/f"tests/fixtures/{name}.rgba.hex"
                if fixture.read_text().strip()!=data.splitlines()[index].decode():
                    raise RuntimeError("native GPU input is not the generated source geometry fixture")
                selected=[f for step in old[index] for f in step[-1][-1]]
                if len(selected)!=1 or selected[0][2:4]!=(0,0) or selected[0][-1]!=rgba.read_text().strip():
                    raise RuntimeError("native GPU expected RGBA is not the actual legacy source bitmap")
            steps=sum(map(len,old.values()))
            halted=sum(v[-1][0]=="halted" for v in old.values())
            frames=[f for v in old.values() for step in v for f in step[-1][-1]]
            pixels=sum(len(f[-1])//8 for f in frames)
            if (steps,halted,len(frames),pixels)!=(6515,118,123,6960):
                raise RuntimeError(f"unexpected geometry receipts: {steps}, {halted}, {len(frames)}, {pixels}")
            print(f"ENTIS_CSX_HOST_GEOMETRY_DIFFERENTIAL=PASS cases={count} steps={steps} halted={halted} frames={len(frames)} pixels={pixels}")
            return
        if scene:
            steps=sum(map(len,old.values()))
            halted=sum(v[-1][0]=="halted" for v in old.values())
            running=sum(v[-1][0]=="running" for v in old.values())
            errors=sum(v[-1][0]=="error" for v in old.values())
            if (steps,halted,errors,running)!=(1094,93,0,0):
                raise RuntimeError(f"unexpected retained scene receipts: {steps}, {halted}, {errors}, {running}")
            print(f"ENTIS_CSX_HOST_SCENE_DIFFERENTIAL=PASS cases={count} steps={steps} halted={halted} errors={errors} running={running}")
            return
        if window:
            steps = sum(map(len, old.values()))
            halted = sum(value[-1][0] == "halted" for value in old.values())
            errors = sum(value[-1][0] == "error" for value in old.values())
            revisions = sum(value[-1][-1][0] for value in old.values())
            if (steps, halted, errors, revisions) != (738, 120, 12, 122):
                raise RuntimeError(f"unexpected window receipts: {steps}, {halted}, {errors}, {revisions}")
            print(f"ENTIS_CSX_WINDOW_UPDATES_DIFFERENTIAL=PASS cases={count} steps={steps} halted={halted} errors={errors} redraw_revisions={revisions}")
            return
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
            if (steps, halted, errors, running) != (48726, 10847, 356, 1):
                raise RuntimeError(f"unexpected bounded execution receipts: {steps}, {halted}, {errors}, {running}")
            print(f"ENTIS_CSX_EXECUTION_DIFFERENTIAL=PASS cases={count} steps={steps} halted={halted} errors={errors} running={running}")
            return
        accepted = sum(isinstance(value, tuple) for value in old.values())
        label = "STORAGE" if storage else "CONTAINER"
        print(f"ENTIS_CSX_{label}_DIFFERENTIAL=PASS cases={count} accepted={accepted} rejected={count-accepted}")

if __name__ == "__main__":
    main()
