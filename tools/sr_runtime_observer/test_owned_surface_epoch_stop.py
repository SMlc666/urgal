#!/usr/bin/env python3
"""Owned, synthetic Linux producer-stop receipt. No debugger or original data."""
from contextlib import contextmanager
from mmap import mmap
from struct import Struct
import os
import signal
import time
import unittest

HEADER = Struct("<7I")  # Cooperative fixture only, not the original ABI.
DIRECT, SCRATCH = 0, 1
PANEL_RETURN, IN_CALLBACK = 1, 2
ROW = 32
WIDTH = 16
ROWS = 4
SIZE = ROW * ROWS
LIMIT_NS = 50_000_000
HEALTHY = b"\x00\xf8" * (SIZE // 2)
BLACK = bytes(SIZE)


def wait_stop(pid, clock=time.monotonic):
    deadline = clock() + 1
    flags = os.WSTOPPED | os.WEXITED | os.WNOHANG | os.WNOWAIT
    while clock() < deadline:
        status = os.waitid(os.P_PID, pid, flags)
        if status is not None:
            if status.si_pid == pid and status.si_code == os.CLD_STOPPED and status.si_status == signal.SIGSTOP:
                return status
            raise RuntimeError("child did not stop at generated epoch")
        time.sleep(.001)
    raise RuntimeError("stop deadline")


def stopped(pid):
    status = os.waitid(os.P_PID, pid, os.WSTOPPED | os.WNOHANG | os.WNOWAIT)
    return (status is not None and status.si_pid == pid
            and status.si_code == os.CLD_STOPPED and status.si_status == signal.SIGSTOP)


def promote(mapping, pid, epoch, requested_target, clock=time.monotonic_ns):
    started = clock()
    if not stopped(pid):
        return "unleased"
    before = mapping[:HEADER.size]
    observed, edge, has_scratch, target, locked, depth, pitch = HEADER.unpack(before)
    if observed != epoch or edge != PANEL_RETURN:
        return "wrong_epoch_or_edge"
    chosen = SCRATCH if has_scratch else DIRECT
    if has_scratch not in (0, 1) or target != chosen or requested_target != chosen:
        return "wrong_target"
    if locked != 1 or depth != 1 or pitch != ROW or pitch != WIDTH * 2:
        return "invalid_surface"
    start = HEADER.size + chosen * SIZE
    raw = mapping[start:start + SIZE]
    if mapping[:HEADER.size] != before or mapping[start:start + SIZE] != raw or not stopped(pid):
        return "lease_lost"
    elapsed = clock() - started
    if not 0 <= elapsed <= LIMIT_NS:
        return "capture_budget"
    return "generated_visible" if raw == HEALTHY else "generated_blank" if raw == BLACK else "generated_unknown"


def producer(mapping, worlds):
    for fields, direct, scratch in worlds:
        mapping[HEADER.size:] = direct + scratch
        mapping[:HEADER.size] = HEADER.pack(*fields)
        # This child is the only writer. Publication precedes its self-stop;
        # the supervisor does not resume the child until proof is evaluated.
        os.kill(os.getpid(), signal.SIGSTOP)
    os._exit(0)


@contextmanager
def owned(worlds):
    with mmap(-1, HEADER.size + SIZE * 2) as mapping:
        pid = os.fork()
        if not pid:
            try:
                producer(mapping, worlds)
            finally:
                os._exit(2)
        try:
            yield mapping, pid
        finally:
            # Just this never-reaped direct child; no arbitrary PID input.
            finished = os.waitid(os.P_PID, pid, os.WEXITED | os.WNOHANG | os.WNOWAIT)
            if finished is None:
                os.kill(pid, signal.SIGKILL)
            os.waitpid(pid, 0)


def next_epoch(pid):
    # Consume the exact stop receipt before allowing the next producer epoch.
    kid, status = os.waitpid(pid, os.WUNTRACED | os.WNOHANG)
    if kid != pid or not os.WIFSTOPPED(status) or os.WSTOPSIG(status) != signal.SIGSTOP:
        raise RuntimeError("cannot consume exact stop")
    os.kill(pid, signal.SIGCONT)


def wait_clean_exit(pid):
    deadline = time.monotonic() + 1
    while time.monotonic() < deadline:
        status = os.waitid(os.P_PID, pid, os.WEXITED | os.WNOHANG | os.WNOWAIT)
        if status is not None:
            if status.si_code == os.CLD_EXITED and status.si_status == 0:
                return
            raise RuntimeError("fixture exit was not clean")
        time.sleep(.001)
    raise RuntimeError("fixture did not return to execution")


class CoherentEpochControls(unittest.TestCase):
    def test_two_ordered_generated_epochs(self):
        worlds = [
            ((1, PANEL_RETURN, 0, DIRECT, 1, 1, ROW), HEALTHY, BLACK),
            ((2, PANEL_RETURN, 1, SCRATCH, 1, 1, ROW), HEALTHY, BLACK),
        ]
        with owned(worlds) as (mapping, pid):
            wait_stop(pid)
            self.assertEqual(promote(mapping, pid, 1, DIRECT), "generated_visible")
            self.assertEqual(promote(mapping, pid, 2, DIRECT), "wrong_epoch_or_edge")
            next_epoch(pid)
            wait_stop(pid)
            self.assertEqual(promote(mapping, pid, 1, SCRATCH), "wrong_epoch_or_edge")
            self.assertEqual(promote(mapping, pid, 2, DIRECT), "wrong_target")
            self.assertEqual(promote(mapping, pid, 2, SCRATCH), "generated_blank")
            next_epoch(pid)
            wait_clean_exit(pid)

    def test_wrong_phase_and_depth_fail_closed(self):
        known_bad = (
            ((1, IN_CALLBACK, 0, DIRECT, 1, 1, ROW), "wrong_epoch_or_edge"),
            ((1, PANEL_RETURN, 0, DIRECT, 1, 2, ROW), "invalid_surface"),
            ((1, PANEL_RETURN, 0, DIRECT, 0, 0, ROW), "invalid_surface"),
        )
        for fields, expected in known_bad:
            with self.subTest(fields=fields), owned([(fields, HEALTHY, BLACK)]) as (mapping, pid):
                wait_stop(pid)
                self.assertEqual(promote(mapping, pid, 1, DIRECT), expected)

    def test_wrong_clock_budget_fails_closed(self):
        worlds = [((1, PANEL_RETURN, 0, DIRECT, 1, 1, ROW), HEALTHY, BLACK)]
        with owned(worlds) as (mapping, pid):
            wait_stop(pid)
            for samples in ((30, 29), (0, LIMIT_NS + 1)):
                self.assertEqual(promote(mapping, pid, 1, DIRECT, iter(samples).__next__), "capture_budget")


if __name__ == "__main__":
    unittest.main(verbosity=2)
