"""Normalize a completed typed observation stream; never starts a process."""
import argparse
import json
import sys

from compare import _EOF, _done, _header, _lines, _require, _us, Refused, load_profile, normalize_state


def project(profile, side, stream):
    """Verify the build and clock before projecting selected observations."""
    _require(side in profile.get("state_maps", {}), "state_side_not_declared")
    rows = iter(_lines(stream))
    header = next(rows, None)
    status = _header(profile, side, header)
    if status == "unavailable":
        _require(next(rows, _EOF) is _EOF, "unavailable_has_records")
        return [header]
    selected = [header]
    previous = origin = None
    for row in rows:
        if _done(row):
            _require(next(rows, _EOF) is _EOF, "trace_after_end")
            return [*selected, row]
        now = row.get("t_us") if type(row) is dict else None
        _require(_us(now) and (now >= previous if previous is not None else now == 0), "trace_clock")
        previous = now
        event = normalize_state(profile, side, row)
        if event is not None:
            if origin is None:
                origin = now
            event["t_us"] -= origin
            selected.append(event)
    raise Refused("trace_missing_end")


def main():
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("profile", type=argparse.FileType("rb"))
    args.add_argument("side", choices=("left", "right"))
    args.add_argument("observation", type=argparse.FileType("rb"))
    opts = args.parse_args()
    try:
        result = project(load_profile(opts.profile), opts.side, opts.observation)
    except Refused as err:
        print(str(err), file=sys.stderr)
        return 2
    for row in result:
        print(json.dumps(row, separators=(",", ":")))
    return 0


if __name__ == "__main__":
    sys.exit(main())
