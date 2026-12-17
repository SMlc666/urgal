"""Distinguish a pinned original archive candidate from an HTTP interstitial, without printing either."""
from pathlib import Path
import sys


def classify(path, expected_size):
    if path.is_symlink() or not path.is_file():
        return "unavailable"
    with path.open("rb") as f:
        sample = f.read(16384)
    if sample.startswith(b"PK\x03\x04"):
        return "zip_candidate" if path.stat().st_size == expected_size else "zip_size_mismatch"
    if not sample:
        return "empty"
    html = sample.lstrip().lower()
    if html.startswith((b"<!doctype html", b"<html")):
        if any(marker in html for marker in (
            b"download quota exceeded", b"too many users have viewed or downloaded",
        )):
            return "html_quota"
        return "html_other"
    return "non_zip"


def main():
    if len(sys.argv) not in (3, 4):
        return 2
    label = sys.argv[3] if len(sys.argv) == 4 else "ENTIS"
    if label not in ("ENTIS", "HY"):
        return 2
    try:
        kind = classify(Path(sys.argv[1]), int(sys.argv[2]))
    except (OSError, ValueError):
        kind = "unavailable"
    print(label + "_DOWNLOAD_SHAPE=" + kind)
    return 0 if kind == "zip_candidate" else 2


if __name__ == "__main__":
    sys.exit(main())
