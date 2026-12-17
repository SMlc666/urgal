"""Explicit compatibility profile and verified disposable loader sidecar."""
from pathlib import Path
import stat

ADAPTER = "hy_sr_native_ja_jp_compat_v1"
FLAG = "--ja-jp-compatibility"
SCRIPT = Path(__file__).with_suffix(".js")
SIDECAR = "SR.exe.manifest"
# Reuse the exact byte sequence exercised by the asset-free Windows canary.
MANIFEST = (SCRIPT.parent.parent / "windows_codepage" / "ja-JP.manifest").read_bytes()


def stage_manifest(game):
    # Caller has exclusively created the fixture after matching the archive pin.
    with (game / SIDECAR).open("xb") as f:
        f.write(MANIFEST)


def verify_manifest(game, adapted):
    path = game / SIDECAR
    try:
        info = path.lstat()
    except FileNotFoundError:
        return not adapted
    if not adapted or not stat.S_ISREG(info.st_mode) or info.st_size != len(MANIFEST):
        return False
    if path.resolve(strict=True) != path:
        return False
    with path.open("rb") as f:
        return f.read(len(MANIFEST) + 1) == MANIFEST
