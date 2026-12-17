"""Emit the owned original Yosuga title trace, or an explicit unavailable row."""
import argparse
import json
import sys

from adapters import entis_yosuga_native as yosuga
from native import windows_pe32_capture as win
from native.windows_game_input import tap_owned_client

FILES = (("yosuga.exe", yosuga.EXE_SHA256), ("system/yosuga.csx", yosuga.CSX_SHA256))


def _title(read, **scope):
    try:
        return yosuga.observe_title(read, **scope, exe_sha256=yosuga.EXE_SHA256,
                                   csx_sha256=yosuga.CSX_SHA256)
    except yosuga.EvidenceUnavailable as exc:
        raise OSError("native_title_context_unavailable") from exc


def _new_game(read, **scope):
    try:
        return yosuga.observe_new_game(read, **scope, exe_sha256=yosuga.EXE_SHA256,
                                      csx_sha256=yosuga.CSX_SHA256)
    except yosuga.EvidenceUnavailable as exc:
        raise OSError("native_new_game_context_unavailable") from exc


def capture_new_game(game_dir):
    # The pinned Start rect (338,324,127,24) is from the authored
    # 800×600 layout and was used in the codec-enabled Godot control run.
    return win.observe(game_dir, files=FILES, site_rva=yosuga.POLL_RVA, observe_site=_title,
                       follow=win.Follow(yosuga.SCENE_ENTRY_RVA, _new_game,
                           lambda pid: tap_owned_client(pid, size=(800, 600), point=(401, 336))))


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("game_dir")
    cli.add_argument("--new-game", action="store_true", help=argparse.SUPPRESS)
    args = cli.parse_args()
    if args.new_game:
        row, reason = capture_new_game(args.game_dir)
    else:
        row, reason = win.observe(args.game_dir, files=FILES, site_rva=yosuga.POLL_RVA,
                                  observe_site=_title)
    print(json.dumps(yosuga.header(row is not None), separators=(",", ":")))
    if row is None:
        print(reason, file=sys.stderr)
        return 2
    for item in row if isinstance(row, list) else [row]:
        print(json.dumps(item, separators=(",", ":")))
    print('{"end":true}')
    return 0


if __name__ == "__main__":
    sys.exit(main())
