"""Shared guarded X11 gesture capture and digest-checked replay."""
from dataclasses import dataclass
import json
import re
import secrets
import time

import modal_pair
import port_preflight
from option_pair import ROLES, digest, grid, private, read_image, require


@dataclass(frozen=True)
class Protocol:
    name: str
    steps: tuple
    transitions: tuple
    prerequisites: tuple


def capture(protocol, host, role, refs, out, project=None, check_fixture=None):
    ready = port_preflight.check(project) if role == "port" else None
    if check_fixture:
        check_fixture()
    out = private(out)
    out.mkdir(mode=0o700, exist_ok=False)
    doc = dict(version=1, role=role, route=protocol.name, run=secrets.token_hex(12),
               driver=host.driver, references=refs.ids, slot=getattr(refs, "slot_hash", None),
               preflight=ready, events=[], complete=False)
    start = time.monotonic_ns()
    held = False

    def record(image):
        key = digest(image.tobytes())
        doc["events"].append(dict(ns=time.monotonic_ns() - start, sha256=key))
        path = out / (key + ".png")
        if not path.exists():
            with path.open("xb") as stream:
                image.save(stream, format="PNG", compress_level=1)
            path.chmod(0o400)

    try:
        for action, op, xy, stage in protocol.steps:
            host.check()
            if op == "click":
                host.click(xy)
            elif op == "key":
                host.command("key", *xy)
            elif op in ("down", "move"):
                host.command("mousemove", *map(str, xy))
                host.check()
                if op == "down":
                    held = True
                    host.command("mousedown", "1")
            elif op == "up":
                host.command("mouseup", "1")
                held = False
            else:
                require(op == "none", "unknown_gesture")
            doc["events"].append(dict(action=action, op=op, xy=list(xy), ns=time.monotonic_ns() - start))
            for n in range(2):
                time.sleep(.40)
                # Transitions may take time. Never wait out a premature input,
                # a cancellation failure, a stale release, or an unstable wait.
                poll = n == 0 and action in protocol.transitions
                deadline = time.monotonic() + 8
                while True:
                    host.check()
                    im = host.grab().convert("RGB")
                    try:
                        refs.observe(im, stage)
                    except ValueError:
                        if poll and time.monotonic() < deadline:
                            time.sleep(.10)
                            continue
                        record(im)
                        raise
                    record(im)
                    break
        if check_fixture:
            check_fixture()
        doc["complete"] = True
    finally:
        try:
            if held:
                host.command("mouseup", "1")
        finally:
            path = out / "manifest.json"
            with path.open("x") as f:
                json.dump(doc, f)
            path.chmod(0o400)


class Divergence(ValueError):
    pass


def inspect(protocol, src, role, refs, stable=None):
    src = private(src)
    path = src / "manifest.json"
    require(not path.is_symlink() and path.stat().st_size <= 32768, "bad_manifest")
    doc = json.loads(path.read_bytes())
    require(doc["version"] == 1 and doc["driver"] == "x11" and doc["role"] == role
            and doc["route"] == protocol.name and doc["references"] == refs.ids
            and doc["slot"] == getattr(refs, "slot_hash", None) and re.fullmatch("[a-f0-9]{24}", doc["run"]),
            "wrong_run")
    if role == "port":
        require(doc["preflight"] == {"cp932": port_preflight.CP932, "fontconfig_ja": True},
                "unverified_environment")
    rows = doc["events"]
    require(isinstance(rows, list) and len(rows) <= 3 * len(protocol.steps), "bad_events")
    last = -1
    pages = []
    for i, (action, op, xy, stage) in enumerate(protocol.steps):
        event = rows[3 * i]
        ns = event["ns"]
        require(type(ns) is int and ns > last and event == dict(action=action, op=op, xy=list(xy), ns=ns),
                "wrong_input")
        last = ns
        for n in (1, 2):
            row = rows[3 * i + n]
            key, ns = row["sha256"], row["ns"]
            require(set(row) == {"ns", "sha256"} and type(ns) is int and
                    modal_pair.HOLD_NS <= ns - last <= 10_000_000_000 and
                    re.fullmatch("[a-f0-9]{64}", key), "bad_sample")
            last = ns
            image = read_image(src / (key + ".png"))
            require(digest(image.tobytes()) == key, "frame_changed")
            try:
                refs.observe(image, stage)
            except ValueError as exc:
                if action in protocol.prerequisites:
                    raise
                raise Divergence(action + "." + str(exc)) from exc
            if stable:
                stable(action, stage, image)
            pages.append((action, grid(image)))
    require(doc["complete"] is True, "incomplete")
    return doc["run"], pages


def compare(root, refs, inspect_run):
    runs = []
    for role in ROLES:
        path = root / role
        if not path.exists():
            return dict(status="NOT_RUN", side=role)
        try:
            runs.append(inspect_run(path, role, refs))
        except Divergence as exc:
            return dict(status="FAIL" if role == "port" else "ENVIRONMENT_BLOCKED",
                        side=role, first=str(exc))
        except (ValueError, OSError, KeyError, IndexError, TypeError, RecursionError) as exc:
            return dict(status="ENVIRONMENT_BLOCKED", side=role, first=modal_pair.reason(exc))
    return modal_pair.paired(*runs)
