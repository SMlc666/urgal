"""Fresh original-five receiver guards on its existing drawable connection."""
import ctypes as c

from opening_a01_actor_tail_bridge import _caught_x_errors
from opening_escape_stable import Unobserved
from opening_escape_x11 import record_authority
from opening_first_route import VirtualOpeningWindow
from opening_x11_diagnostic import checked_hierarchy
from wine_virtual_desktop import TITLE


XA_CARDINAL, XA_STRING, XA_WM_NAME = 6, 31, 39
_TITLE_BYTES = TITLE.encode("ascii")
_PROPERTY_WORDS = 16


class OriginalFiveScope:
    """Same child/desktop, checked afresh; no query on an XRecord connection."""

    def __init__(self, view, window, lease, verify_fixture):
        if (type(window) is not VirtualOpeningWindow or (window.role,window.depth) != ("original",16)
                or window.exact_focus is not True or lease.receiver is not window
                or not callable(verify_fixture)):
            raise Unobserved("native_five_scope")
        self.view,self.window,self.lease,self._fixture = view,window,lease,verify_fixture
        self._key = self._receiver()
        api,display = view.api,view.display
        p,d,ul,i = c.POINTER,c.c_void_p,c.c_ulong,c.c_int
        for name,result,args in (
            ("XInternAtom",ul,[d,c.c_char_p,i]),
            ("XGetInputFocus",i,[d,p(ul),p(i)]),
            ("XGetWindowProperty",i,[d,ul,ul,c.c_long,c.c_long,i,ul,p(ul),p(i),p(ul),p(ul),p(d)]),
        ):
            fn=getattr(api,name)
            fn.restype,fn.argtypes=result,args
        # The retained legacy preflight has already selected this exact root
        # and interned the title atoms. Read only; don't create missing atoms.
        with _caught_x_errors(api,display):
            self.pid = api.XInternAtom(display,b"_NET_WM_PID",1)
            self.preferred_name = api.XInternAtom(display,b"_NET_WM_NAME",1)
            self.utf8 = api.XInternAtom(display,b"UTF8_STRING",1)
        if not all((self.pid,self.preferred_name,self.utf8)):
            raise Unobserved("native_five_scope")
        self.check()

    def _receiver(self):
        window=self.window
        return (window.display,window.xid,window.expected_pid,window.desktop_binding,
                window.env.get("XAUTHORITY"))

    def _property(self, xid, atom, *, cardinal=False):
        view=self.view
        api,display=view.api,view.display
        kind,fmt,count,left,data=c.c_ulong(),c.c_int(),c.c_ulong(),c.c_ulong(),c.c_void_p()
        try:
            rc=api.XGetWindowProperty(display,xid,atom,0,1 if cardinal else _PROPERTY_WORDS,0,
                                       XA_CARDINAL if cardinal else 0,c.byref(kind),c.byref(fmt),
                                       c.byref(count),c.byref(left),c.byref(data))
            if rc or left.value:
                raise Unobserved("native_five_scope")
            if cardinal:
                if (kind.value,fmt.value,count.value) != (XA_CARDINAL,32,1) or not data:
                    raise Unobserved("native_five_scope")
                # Xlib returns format-32 data in native unsigned longs.
                return c.cast(data,c.POINTER(c.c_ulong))[0]
            if not count.value:
                if (kind.value,fmt.value) not in ((0,0),(self.utf8,8),(XA_STRING,8)):
                    raise Unobserved("native_five_scope")
                return b""
            if kind.value not in (self.utf8,XA_STRING) or fmt.value != 8 or count.value > 4*_PROPERTY_WORDS or not data:
                raise Unobserved("native_five_scope")
            return c.string_at(data,count.value)
        finally:
            if data:
                api.XFree(data)

    def check(self):
        # Authenticate the current path and the owned Xvfb/cookie inode
        # lease every time, even if this already-open socket would still work.
        window,view=self.window,self.view
        if self._receiver() != self._key or self._fixture(self.lease) is not True:
            raise Unobserved("native_five_scope")
        record_authority(window)
        api,display=view.api,view.display
        root,desktop=window.desktop_binding
        xid=window.xid
        with _caught_x_errors(api,display):
            focus,revert=c.c_ulong(),c.c_int()
            if (api.XDefaultRootWindow(display) != root or
                    not api.XGetInputFocus(display,c.byref(focus),c.byref(revert)) or focus.value != xid
                    or self._property(xid,self.pid,cardinal=True) != window.expected_pid
                    or checked_hierarchy(view,root,desktop,xid,depth=16)):
                raise Unobserved("native_five_scope")
            # Match xdotool's nonempty EWMH precedence. A corrupt or wrong
            # preferred value doesn't get to fall back to a valid WM_NAME.
            name=self._property(desktop,self.preferred_name)
            if not name:
                name=self._property(desktop,XA_WM_NAME)
            if name.rstrip(b"\n") != _TITLE_BYTES:
                raise Unobserved("native_five_scope")
