"""Unwired launcher seam for one original-only A01 five-pair attempt.

Inputs are held in the protected worker, never a public receipt or user argv.
No launcher mode, resource fetch, report writer or publisher is defined here.
"""
from copy import deepcopy
import json
import re
from subprocess import SubprocessError

import opening_a01_first_actor as actor
from hosted_story_actor_motion import redeem_original_five, validate as passive_result
from opening_a01_actor_tail_bridge import PassiveClose
from opening_a01_ordinary_batch_ledger import Lease, _outline
from opening_a01_original_five_arm import WAITS, observe_original_five
from opening_a01_original_five_diagnostic import fixed, prelude, refusal
from opening_escape_stable import Unobserved
from opening_first_route import VirtualOpeningWindow

DETAIL = b"SR01_ORDINARY_BATCH="
PLAN_LIMIT = 4096
_SEALED = {"checked_prefix_edges": 5, "failure_ordinal": None, "stage": "MODEL_SEALED"}
_IO_FAILURES = (OSError, ValueError, RuntimeError, TypeError, AttributeError, SubprocessError)


def _unique(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("duplicate object key")
    return result


def vetted_plan(rc, output):
    """Only for a bounded, successful run of the trusted pinned planner."""
    if type(rc) is not int or rc != 0 or type(output) is not bytes or not 0 < len(output) <= PLAN_LIMIT:
        raise Unobserved("original_five_plan")
    try:
        lines = [line for line in output.splitlines() if line]
        if lines and re.fullmatch(rb"Godot Engine v[!-~]+(?: [ -~]*)?", lines[0]):
            lines = lines[1:]
        if len(lines) != 1 or not lines[0].startswith(DETAIL):
            raise ValueError("malformed planner receipt")
        plan = json.loads(lines[0][len(DETAIL):].decode("ascii"), object_pairs_hook=_unique)
        edges = _outline(plan)
        if edges is None or (edges[0].source,*(edge.target for edge in edges)) != WAITS:
            raise ValueError("wrong source sequence")
    except (ValueError, TypeError, RecursionError):
        raise Unobserved("original_five_plan") from None
    return plan


def _receiver(window):
    if (not isinstance(window, VirtualOpeningWindow) or window.role != "original"
            or window.depth != 16 or window.exact_focus is not True):
        raise Unobserved("original_five_receiver")
    return (window.expected_pid, window.xid, window.display, window.env.get("XAUTHORITY"),
            window.desktop_binding)


class Attempt:
    """Single solve: the pre-close plan, live aperture and disposal are separate."""
    def __init__(self, process, preflight_window, plan_rc, plan_output, *, fixture_live, disposed):
        self._expected = _receiver(preflight_window)
        if (self._expected[0] != process.pid or not self._expected[3]
                or not callable(fixture_live) or not callable(disposed)):
            raise Unobserved("original_five_receiver")
        self._plan = vetted_plan(plan_rc, plan_output)
        self._process, self._fixture, self._disposed = process, fixture_live, disposed
        self._capture = self._called = self._finished = self._solved = False
        self._lease_lost = False
        self._failure = None
        self._passive_key = object()
        self._passive_receipt = None

    def _live(self):
        live = self._fixture() is True
        if not live:
            self._lease_lost = True
        return live

    def capture(self, obs, run, game):
        if self._capture or self._finished:
            self._solved = False
            raise Unobserved("original_five_once")
        self._capture = True
        if not self._live():
            raise Unobserved("original_five_receiver")
        return actor.capture(obs,run,game,self._process,str(self._expected[1]),effects=True,
                             original_five_tail=(self._passive_key,self._after_close))

    def _after_close(self, grant, checkpoint, verify_process):
        if not self._capture or self._called or self._finished:
            self._solved = False
            raise Unobserved("original_five_once")
        self._called = True
        checkpoint()
        try:
            closed,effects,accepted = redeem_original_five(self._passive_key,grant)
            if type(closed) is not PassiveClose or _receiver(closed.window) != self._expected:
                raise Unobserved("original_five_receiver")
            plan = deepcopy(self._plan)
            this_window = closed.window

            def fixture(epoch):
                return (type(epoch) is Lease and epoch.receiver is this_window and epoch.scope is closed.scope
                        and epoch.role == "original" and self._live())

            def receiver(epoch):
                return epoch.receiver is this_window and _receiver(this_window) == self._expected

            if not self._live() or verify_process() is not None:
                raise Unobserved("original_five_receiver")
            row = observe_original_five(closed,plan,checkpoint,verify_plan=lambda p:p is plan and self._plan == p,
                verify_process=verify_process,verify_fixture=fixture,verify_receiver=receiver)
            self._solved = (type(row) is dict and row == _SEALED and type(row["checked_prefix_edges"]) is int)
            if self._solved:
                self._passive_receipt = effects,accepted
        except _IO_FAILURES as exc:
            self._solved = False
            self._failure = refusal(exc)
        try:
            checkpoint()
        except BaseException:
            self._solved = False
            raise

    def diagnostic(self, row):
        if self._lease_lost:
            detail = self._failure or {}
            return fixed("fixture_lease_lost",detail.get("phase"),detail.get("edge"))
        if self._called:
            if self._solved:
                return prelude(row,callback_observed=True)
            return self._failure or fixed("arm_interrupted")
        return prelude(row)

    def after_teardown(self, row, checkpoint):
        """Private Boolean only. A future worker must derive a fixed original-only row."""
        if self._finished:
            return False
        self._finished = True
        checkpoint()
        try:
            if not self._solved or self._disposed() is not True or type(row) is not dict:
                return False
        except _IO_FAILURES:
            return False
        if set(row) != {"status","stage","effects"} or (row["status"],row["stage"]) != ("OBSERVED",actor.SUCCESS):
            return False
        if self._passive_receipt is None:
            return False
        exact,accepted = self._passive_receipt
        return row["effects"] is exact and passive_result(exact) == accepted
