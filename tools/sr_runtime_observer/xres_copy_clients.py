"""Bind the separate Wine X11 connections to one live local process.

Only for the already-owned, authenticated disposable Xvfb. XRes 1.2
PID comes from the local transport, not from a writable window property.
"""
import ctypes as c

from opening_escape_stable import Unobserved
from opening_escape_x11 import D, I, XL, P


MAX_DISPLAY_CLIENTS = 64
MAX_OWNED_CLIENTS = 8
LOCAL_PID = 2


class Client(c.Structure):
    _fields_ = [("base", XL), ("mask", XL)]


class Spec(c.Structure):
    _fields_ = [("client", XL), ("mask", c.c_uint)]


class Value(c.Structure):
    _fields_ = [("spec", Spec), ("length", c.c_long), ("value", D)]


def xres():
    lib = c.CDLL("libXRes.so.1")
    for name, (restype, argtypes) in {
        "XResQueryVersion": (I, [D, P(I), P(I)]),
        "XResQueryClients": (I, [D, P(I), P(P(Client))]),
        "XResQueryClientIds": (I, [D, c.c_long, P(Spec), P(c.c_long), P(P(Value))]),
        "XResGetClientPid": (I, [P(Value)]),
        "XResClientIdsDestroy": (None, [c.c_long, P(Value)]),
    }.items():
        function = getattr(lib, name)
        function.restype, function.argtypes = restype, argtypes
    return lib


def select_owner(bases, records, *, expected_pid, window_bases, mask):
    if (not 0 < len(bases) <= MAX_DISPLAY_CLIENTS or type(expected_pid) is not int or expected_pid <= 1
            or not window_bases or not window_bases <= bases
            or any(type(base) is not int or not base or base & mask != base for base in bases)
            or len(records) > len(bases)):
        raise Unobserved("copyarea_client_binding")
    seen, owner = set(), set()
    for base, pid in records:
        if base not in bases or base in seen or type(pid) is not int or pid <= 0:
            raise Unobserved("copyarea_client_binding")
        seen.add(base)
        if pid == expected_pid:
            owner.add(base)
    if not window_bases <= owner or not 0 < len(owner) <= MAX_OWNED_CLIENTS:
        raise Unobserved("copyarea_client_binding")
    return tuple(sorted(owner))


def owned_clients(x11, display, expected_pid, *, windows, mask):
    api = xres()
    major, minor = I(), I()
    if not api.XResQueryVersion(display, c.byref(major), c.byref(minor)) or (major.value, minor.value) < (1, 2):
        raise Unobserved("copyarea_client_binding")
    n, clients = I(), P(Client)()
    query_ok = api.XResQueryClients(display, c.byref(n), c.byref(clients))
    try:
        if not query_ok or not clients or not 0 < n.value <= MAX_DISPLAY_CLIENTS:
            raise Unobserved("copyarea_client_binding")
        # QueryClients may include the server (base zero); do not subscribe.
        ids = [clients[i].base for i in range(n.value) if clients[i].base]
        if not ids or len(set(ids)) != len(ids):
            raise Unobserved("copyarea_client_binding")
    finally:
        if clients:
            x11.XFree(clients)
    count, values = c.c_long(), P(Value)()
    specs = (Spec * len(ids))(*(Spec(base, LOCAL_PID) for base in ids))
    status = api.XResQueryClientIds(display, len(ids), specs, c.byref(count), c.byref(values))
    try:
        if status != 0 or not 0 <= count.value <= len(ids) or (count.value and not values):
            raise Unobserved("copyarea_client_binding")
        rows = []
        for i in range(count.value):
            item = values[i]
            if item.spec.mask != LOCAL_PID or item.length != 4 or not item.value:
                raise Unobserved("copyarea_client_binding")
            pid = api.XResGetClientPid(c.byref(item))
            if pid <= 0:
                raise Unobserved("copyarea_client_binding")
            rows.append((item.spec.client, pid))
        return select_owner(set(ids), rows, expected_pid=expected_pid,
                            window_bases={xid & mask for xid in windows}, mask=mask)
    finally:
        if values:
            api.XResClientIdsDestroy(count, values)
