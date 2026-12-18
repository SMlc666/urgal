"""Capture a native inline route from the exact owned Yosuga release."""
import argparse
import json
import os
import sys

from adapters import entis_yosuga_native as yosuga
from native import windows_yosuga_inline as win


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("game_dir")
    route = cli.add_mutually_exclusive_group()
    route.add_argument("--route", choices=tuple(win.ROUTES), default="title")
    route.add_argument("--new-game", action="store_true", help=argparse.SUPPRESS)
    args = cli.parse_args()
    selected = "new_game" if args.new_game else args.route
    last = None
    if selected == "first_dialogue":
        def progress(phase):
            nonlocal last
            last = phase
            print(win.DIALOGUE_PHASE_PREFIX + phase, file=sys.stderr, flush=True)

        progress("host_entered")
        row, reason = win.observe(args.game_dir, route=selected, progress=progress, close_provider=True)
    else:
        row, reason = win.observe(args.game_dir, route=selected)
    print(json.dumps(yosuga.header(row is not None), separators=(",", ":")))
    if row is None:
        print(reason, file=sys.stderr)
    else:
        for item in row if isinstance(row, list) else [row]:
            print(json.dumps(item, separators=(",", ":")))
        print('{"end":true}')
    status = 2 if row is None else 0
    if last == "provider_closed":
        sys.stdout.flush()
        progress("result_flushed")
        if __name__ == "__main__":
            # This dedicated first-dialogue process has already cleaned its
            # owned child and provider and flushed both output streams. Do
            # not leave its exit at the mercy of interpreter finalization.
            os._exit(status)
    return status


if __name__ == "__main__":
    sys.exit(main())
