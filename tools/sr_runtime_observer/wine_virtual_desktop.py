"""Prepare and verify only the owned fixture's named Wine virtual desktop."""

import os
from pathlib import Path
import re
import stat
import subprocess


DESKTOP = "UrgalOpening"
SIZE = "640x480"
LARGE_DESKTOP = "UrgalOpeningWide"
LARGE_SIZE = "800x600"
TITLE = DESKTOP + " - Wine desktop"
UNAVAILABLE = "native_start_virtual_desktop_unavailable"
NO_CHILD = "native_start_virtual_owned_child_unverified"
TERMINALS = {UNAVAILABLE, NO_CHILD}
KEY = r"HKCU\Software\Wine\Explorer"
ROOT_LINE = rb"(?m)^[ \t]+Root window id: (0x[0-9a-fA-F]{1,8})(?:[ \t]|$)"
PARENT_LINE = rb"(?m)^[ \t]+Parent window id: (0x[0-9a-fA-F]{1,8})(?:[ \t]|$)"


class UnverifiedDesktop(ValueError):
    pass


def _matches_user_reg(text, *, large=False):
    desktop, size = (LARGE_DESKTOP, LARGE_SIZE) if large else (DESKTOP, SIZE)
    section = None
    expected = {
        rb"Software\\Wine\\Explorer": f'"Desktop"="{desktop}"'.encode("ascii"),
        rb"Software\\Wine\\Explorer\\Desktops": f'"{desktop}"="{size}"'.encode("ascii"),
    }
    observed = {}
    for line in text.splitlines():
        if line.startswith(b"["):
            section = line[1:].split(b"]", 1)[0]
        if section in expected and line.startswith(expected[section].split(b"=", 1)[0] + b"="):
            if line != expected[section]:
                return False
            observed[section] = observed.get(section, 0) + 1
    return observed == dict.fromkeys(expected, 1)


def configure(run, obs, env=os.environ, *, large=False, private_runtime=None):
    """Mutate only the fresh win32 prefix already selected by isolated_display."""
    prefix = Path(env.get("WINEPREFIX", ""))
    if (prefix != run / "wine16" or prefix.is_symlink() or not prefix.is_absolute()
            or not re.fullmatch(r":[1-9][0-9]{0,4}", env.get("DISPLAY", ""))):
        raise UnverifiedDesktop(UNAVAILABLE)
    info = prefix.lstat()
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise UnverifiedDesktop(UNAVAILABLE)
    desktop, size = (LARGE_DESKTOP, LARGE_SIZE) if large else (DESKTOP, SIZE)
    loader = "/usr/bin/wine" if private_runtime is None else private_runtime.loader
    for key, name, value in ((KEY + r"\Desktops", desktop, size), (KEY, "Desktop", desktop)):
        obs.STOP.checkpoint()
        subprocess.run([loader, "reg.exe", "add", key, "/v", name,
                        "/t", "REG_SZ", "/d", value, "/f"],
                       env=dict(env, WINEDEBUG="-all"), stdin=subprocess.DEVNULL,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True, timeout=12)
    obs.STOP.checkpoint()
    cleanup = (obs.wine_cleanup(prefix) if private_runtime is None
               else obs.wine_cleanup(prefix, server=private_runtime.server))
    if cleanup:
        raise UnverifiedDesktop(UNAVAILABLE)
    with (prefix/"user.reg").open("rb") as stream:
        text = stream.read(1048577)
    if len(text) > 1048576 or not _matches_user_reg(text, large=large):
        raise UnverifiedDesktop(UNAVAILABLE)


def _x(command, env):
    data = subprocess.check_output(command, env=dict(env, LC_ALL="C"),
                                   stdin=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=2)
    if len(data) > 32768:
        raise UnverifiedDesktop(NO_CHILD)
    return data


def _relation(xid, env):
    tree = _x(["xwininfo", "-id", str(xid), "-tree"], env)
    roots, parents = re.findall(ROOT_LINE, tree), re.findall(PARENT_LINE, tree)
    if len(roots) != 1 or len(parents) != 1:
        raise UnverifiedDesktop(NO_CHILD)
    return int(roots[0], 16), int(parents[0], 16)


def verify_parent(xid, root, env):
    """Prove app→named desktop→physical root, not merely the desktop window."""
    seen_root, desktop = _relation(xid, env)
    if seen_root != root or desktop in (0, xid, root) or _relation(desktop, env) != (root, root):
        raise UnverifiedDesktop(NO_CHILD)
    if _x(["xdotool", "getwindowname", str(desktop)], env).rstrip(b"\n") != TITLE.encode("ascii"):
        raise UnverifiedDesktop(NO_CHILD)
    for candidate in (xid, desktop):
        stats = _x(["xwininfo", "-id", str(candidate)], env)
        for field in (rb"Absolute upper-left X: +0", rb"Absolute upper-left Y: +0", rb"Width: +640",
                      rb"Height: +480", rb"Map State: +IsViewable"):
            if not re.search(rb"(?m)^[ \t]+" + field + rb"[ \t]*$", stats):
                raise UnverifiedDesktop(NO_CHILD)
    return desktop
