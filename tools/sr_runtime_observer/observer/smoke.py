"""Run only in a prepared, synthetic-only Wine prefix and Xvfb; no game files."""
import hashlib
import json
import os
from pathlib import Path
import subprocess as sp
import time

def require(value, label):
    if not value:
        raise RuntimeError(label)

def main():
    root = Path(__file__).resolve().parent / "build"
    require(os.environ.get("WINEPREFIX") and os.environ.get("DISPLAY"), "dedicated WINEPREFIX and DISPLAY required")
    require(Path(os.environ["WINEPREFIX"]).is_absolute(), "absolute WINEPREFIX required")
    env = dict(os.environ, WINEDEBUG="-all")
    wine = env.get("WINE", "wine")
    def run(*args, code=0):
        result = sp.run([wine, str(root/"sr_observer.exe"), *map(str,args)], cwd=root, env=env,
                        timeout=45, check=False, stdout=sp.PIPE, stderr=sp.DEVNULL)
        require(result.returncode == code, f"exit {result.returncode}, expected {code}")
        rows = [json.loads(line) for line in result.stdout.splitlines()]
        require(rows and rows[0]["event"] == "dll_loaded" and rows[0]["scope"] == "observer_only",
                "observer load not witnessed")
        return rows
    require(run("--self-test")[-1]["ok"] is True, "pixel vector")
    require(run("--observe", 1, 100, code=4)[-1]["matches"] == 0, "prefix must contain no game")
    fixture = root/"fixture"/"SR.exe"
    require(fixture.is_file() and not fixture.is_symlink() and fixture.stat().st_size < 200000,
            "build the dedicated synthetic fixture first")
    require(b"UrgalSyntheticRgb565" in fixture.read_bytes(), "wrong fixture")
    # The fixture closes itself after ten seconds. A separate target process
    # exercises the real process-name and PID checks without proprietary data.
    with sp.Popen([wine, str(fixture)], cwd=fixture.parent, env=env,
                  stdout=sp.PIPE, stderr=sp.DEVNULL) as child:
        import select
        require(select.select([child.stdout], [], [], 30)[0], "fixture ready timeout")
        fields = child.stdout.readline().split()
        require(len(fields) == 2 and fields[0] == b"FIXTURE_READY", "fixture did not start")
        pid = int(fields[1])
        require(run("--observe", 1, 100, pid + 1, code=4)[-1]["matches"] == 0, "wrong PID accepted")
        rows = run("--observe", 4, 100, pid)
        require(child.wait(timeout=18) == 0, "fixture self-close")
    frames = [e for e in rows if e.get("event") == "window_frame"]
    require(len(frames) >= 2 and all(e["target_pid"] == pid and e["pid"] != pid and
            e["class"] == "UrgalSyntheticRgb565" and e["width"] == 640 and e["height"] == 480
            for e in frames), "target identity and geometry")
    expected = {hashlib.sha256(p * 640 * 480).hexdigest() for p in (b"\x00\xf8", b"\xe0\x07")}
    require(expected <= {e["frame_hash"] for e in frames}, "missing red or green frame")
    require(rows[-1]["event"] == "observer_end" and rows[-1]["frames"] == len(frames), "incomplete output")
    print("PASS synthetic observer:", len(frames), "frames, exact red and green, empty and wrong PID rejected")
if __name__ == "__main__":
    main()
