"""Asset-free Linux source-tree preflight for private SR textual comparisons."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess

TABLE = "assets/codepages/cp932.tbl"
CP932 = "b9e878fa3c182aa11104ebd144e0542e30aa4f3b428aff2136735e589cab01ff"


def check(project):
    if not project or not (project / "project.godot").is_file():
        raise ValueError("port.project_missing")
    table = project / TABLE
    if not table.is_file() or table.stat().st_size != 22560 or \
            hashlib.sha256(table.read_bytes()).hexdigest() != CP932:
        raise ValueError("port.cp932_missing_or_changed")
    try:
        langs = subprocess.check_output(
            ["fc-match", "-f", "%{lang}", "MS Gothic:lang=ja"],
            timeout=5, stderr=subprocess.DEVNULL, text=True)
    except (OSError, subprocess.SubprocessError) as exc:
        raise ValueError("port.fontconfig_unavailable") from exc
    if "ja" not in langs.split("|"):
        raise ValueError("port.japanese_font_missing")
    return {"cp932": CP932, "fontconfig_ja": True}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("project", type=Path)
    try:
        print(json.dumps(dict(status="READY", **check(parser.parse_args().project))))
    except (OSError, ValueError) as exc:
        print(json.dumps(dict(status="ENVIRONMENT_BLOCKED",
                              first=str(exc) if type(exc) is ValueError else "port.unreadable")))
        raise SystemExit(2)
