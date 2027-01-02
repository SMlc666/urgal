"""Actual generated native player control under a dedicated hosted Xvfb display."""
import os
from pathlib import Path
import selectors
import subprocess
import sys
import time


def remaining(deadline):
    value = deadline - time.monotonic()
    if value <= 0:
        raise RuntimeError("player protocol deadline exceeded")
    return value


class Lines:
    def __init__(self, stream):
        self.stream = stream
        self.pending = b""

    def read(self, deadline):
        with selectors.DefaultSelector() as selector:
            selector.register(self.stream, selectors.EVENT_READ)
            while b"\n" not in self.pending:
                if len(self.pending) >= 128:
                    raise RuntimeError("overlong player protocol line")
                if not selector.select(remaining(deadline)):
                    raise RuntimeError("player protocol read timed out")
                chunk = os.read(self.stream.fileno(), 129 - len(self.pending))
                if not chunk:
                    if self.pending:
                        raise RuntimeError("truncated player protocol line")
                    return None
                self.pending += chunk
        line, self.pending = self.pending.split(b"\n", 1)
        if len(line) >= 128:
            raise RuntimeError("overlong player protocol line")
        return line


def expect(lines, deadline, message):
    if lines.read(deadline) != message.encode("ascii"):
        raise RuntimeError("unexpected player protocol receipt")


def run_case(binary, session, payload, clean):
    # Startup schedules for 15s and explicit cleanup drain for up to 10s.
    # Keep a small transport allowance, without letting a child stall the gate.
    deadline = time.monotonic() + 28
    with subprocess.Popen(
        [str(binary), "window-player", "--session-id", str(session), "--generated"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
    ) as process:
        try:
            lines = Lines(process.stdout)
            # No fixed delay, fixture inference or fabricated output.
            expect(lines, deadline, f"URGAL/1 READY {session}")
            if payload is not None:
                process.stdin.write(payload)
                process.stdin.flush()
            process.stdin.close()  # Empty EOF or after the one terminal request.
            expect(lines, deadline, f"URGAL/1 CLOSED {session}" if clean
                   else f"URGAL/1 ERROR {session} PLAYER_FAILED")
            if lines.read(deadline) is not None:
                raise RuntimeError("unexpected extra player protocol output")
            code = process.wait(timeout=remaining(deadline))
            if (code == 0) != clean or code < 0:
                raise RuntimeError("unexpected player exit status")
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait(timeout=2)


def main():
    if len(sys.argv) != 3 or sys.argv[2] not in ("vulkan", "gl"):
        raise SystemExit("expected built native executable and software backend")
    binary = Path(sys.argv[1]).resolve(strict=True)
    backend = sys.argv[2]
    if not binary.is_file() or not os.access(binary, os.X_OK) or not os.environ.get("DISPLAY"):
        raise SystemExit("actual built native executable and X11 display required")
    if os.environ.get("WGPU_BACKEND") != backend:
        raise SystemExit("explicit backend selection required")
    run_case(binary, 41, b"URGAL/1 CLOSE 41\n", True)
    run_case(binary, 42, None, True)
    run_case(binary, 43, b"URGAL/1 CLOSE 42\n", False)
    run_case(binary, 44, b"URGAL/1 CLOSE 044\n", False)
    print(f"native2 player PASS backend={backend} close=1 eof=1 refused=2", flush=True)


if __name__ == "__main__":
    main()
