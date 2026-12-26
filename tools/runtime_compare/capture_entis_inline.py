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
    route.add_argument("--title-accessibility", action="store_true",
                       help="passively test whether the owned Title exposes supported UIA button properties")
    route.add_argument("--title-window-entry", action="store_true",
                       help="passively qualify the owned Title window's native procedure metadata")
    route.add_argument("--title-window-locator", action="store_true",
                       help="passively locate an owned instance and observe a verified registered callback, not a live control")
    args = cli.parse_args()
    if args.title_accessibility or args.title_window_entry or args.title_window_locator:
        phases = []
        result, reason = win.observe(args.game_dir, title_accessibility=args.title_accessibility,
                                     title_window_entry=args.title_window_entry,
                                     title_window_locator=args.title_window_locator,
                                     close_provider=True, progress=phases.append)
        summary = result if result is not None else {"status": "unavailable", "reason": reason}
        status = 0 if summary["status"] in ("candidate_pair", "review_candidate") else 2
        print(json.dumps(summary, separators=(",", ":")), flush=True)
        if __name__ == "__main__" and phases and phases[-1] == "provider_closed":
            os._exit(status)
        return status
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
