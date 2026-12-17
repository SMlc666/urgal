"""Capture one native inline Title event from the exact owned Yosuga release."""
import argparse
import json
import sys

from adapters import entis_yosuga_native as yosuga
from native import windows_yosuga_inline as win


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("game_dir")
    cli.add_argument("--new-game", action="store_true", help=argparse.SUPPRESS)
    args = cli.parse_args()
    row, reason = win.observe(args.game_dir,new_game=args.new_game)
    print(json.dumps(yosuga.header(row is not None), separators=(",", ":")))
    if row is None:
        print(reason, file=sys.stderr)
        return 2
    for item in row if isinstance(row,list) else [row]:
        print(json.dumps(item, separators=(",", ":")))
    print('{"end":true}')
    return 0


if __name__ == "__main__":
    sys.exit(main())
