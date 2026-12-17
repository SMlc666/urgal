"""Emit the owned original Yosuga title trace, or an explicit unavailable row."""
import argparse
import json
import sys

from adapters import entis_yosuga_native as yosuga
from native import windows_pe32_capture as win

FILES = (("yosuga.exe", yosuga.EXE_SHA256), ("system/yosuga.csx", yosuga.CSX_SHA256))


def _title(read, **scope):
    try:
        return yosuga.observe_title(read, **scope, exe_sha256=yosuga.EXE_SHA256,
                                   csx_sha256=yosuga.CSX_SHA256)
    except yosuga.EvidenceUnavailable as exc:
        raise OSError("native_title_context_unavailable") from exc


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("game_dir")
    args = cli.parse_args()
    row, reason = win.observe(args.game_dir, files=FILES, site_rva=yosuga.POLL_RVA,
                              observe_site=_title)
    print(json.dumps(yosuga.header(row is not None), separators=(",", ":")))
    if row is None:
        print(reason, file=sys.stderr)
        return 2
    print(json.dumps(row, separators=(",", ":")))
    print('{"end":true}')
    return 0


if __name__ == "__main__":
    sys.exit(main())
