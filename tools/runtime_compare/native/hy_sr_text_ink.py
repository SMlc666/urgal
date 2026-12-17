"""Optional one-receipt side channel; not part of the normalized route."""
from pathlib import Path
from threading import Lock

SCRIPT = Path(__file__).with_suffix(".js")
EVENT = "hy.text.mask_ink"
REPORT = "HY_COMPATIBILITY_FIRST_MASK_INK"
MAX_US = 22_000_000


class TextInk:
    def __init__(self):
        self._lock = Lock()
        self._script = None
        self._grant = self._at = None
        self._invalid = self._closed = False

    def install(self, session, exe, host_usec):
        try:
            script = session.create_script(SCRIPT.read_text(encoding="utf-8"))
            script.on("message", lambda message, data: self.received(message, data, host_usec()))
            script.load()
            if script.exports_sync.install(str(exe)) is True:
                self._script = script
        except Exception:
            # Optional observation must not affect the input route or disclose
            # messages and error text from the instrumented process.
            pass

    def arm(self):
        try:
            return self._script is not None and self._script.exports_sync.arm("novel") is True
        except Exception:
            return False

    def grant(self, t_us):
        with self._lock:
            self._grant = t_us

    def received(self, message, data, t_us):
        with self._lock:
            if self._closed or self._invalid:
                return
            payload = message.get("payload") if type(message) is dict and message.get("type") == "send" else None
            if (self._grant is None or self._at is not None or data is not None
                    or type(payload) is not dict or type(payload.get("schema")) is not int
                    or payload != {"schema": 1, "event": EVENT, "fields": {"style": "novel"}}
                    or not 0 <= t_us - self._grant <= MAX_US):
                self._invalid = True
                return
            self._at = t_us

    def finish(self, end_us):
        with self._lock:
            self._closed = True
            at, grant = self._at, self._grant
            if not self._invalid and at is not None and grant is not None and at <= end_us:
                return f"{REPORT} input_to_mask_us={at - grant}"
        return REPORT + "=UNAVAILABLE"
