import io
import json
from pathlib import Path
import unittest
from unittest.mock import Mock, patch

import capture_hy_inline as host


class HyOwnedFlow(unittest.TestCase):
    def test_requires_both_owned_readiness_and_actual_dispatch(self):
        profile = host.load_profile(io.BytesIO(json.dumps(host.bind_port_tree("1"*40)).encode()))
        predicate = profile["state_maps"]["left"]["rules"][0]["where"]
        rows = {
            "ui":{"schema":1,"event":host.ui.RAW_EVENT,"fields":{"surface":"title","start_ready":True}},
            "vm":{"schema":host.vm.SCHEMA,"event":host.vm.RAW_EVENT,"fields":{field: predicate.get(field, True if field in ("dbcs_enabled", "cp932_lead_table") else 0 if kind == "int" else False) for field,kind in host.vm.FIELD_TYPES.items()}},
        }
        p = Path("hy") / "SR.exe"
        for branch in ("complete", "unexpected_wait", "repeated_title"):
            with self.subTest(branch=branch):
                dev, displays = Mock(), {"ui":Mock(), "vm":Mock()}
                dev.spawn.return_value = 123
                session = dev.attach.return_value
                session.is_detached = False
                session.create_script.side_effect = [displays["ui"], displays["vm"]]
                for script in displays.values():
                    script.exports_sync.install.return_value = True

                def observed(name):
                    displays[name].on.call_args.args[1]({"type":"send", "payload":rows[name]}, None)

                dev.resume.side_effect = lambda _: observed("vm" if branch == "unexpected_wait" else "ui")

                def click(pid, *, size, point, before_press):
                    self.assertEqual((pid,size,point),(123,(640,480),(103,48)))
                    self.assertTrue(before_press())
                    observed("ui" if branch == "repeated_title" else "vm")

                with patch.object(host, "tap_owned_client", side_effect=click) as mock:
                    row, reason = host.observe(dev, p.parent, p, profile, ProcessLookupError, timeout=1)
                dev.attach.assert_called_once_with(123)
                dev.kill.assert_called_once_with(123)
                if branch == "unexpected_wait":
                    mock.assert_not_called()
                    self.assertEqual((row, reason),(None,"inline_unexpected_prior_event"))
                else:
                    mock.assert_called_once()
                    if branch == "complete":
                        self.assertEqual((row,reason),(
                            [{"event":"dialogue.waiting","t_us":0,"fields":{"style":"letter"}}],None))
                    else:
                        self.assertEqual((row,reason),(None,"inline_input_anchor_unavailable"))

    def test_normal_intro_has_its_own_budget_before_start(self):
        profile = host.load_profile(io.BytesIO(json.dumps(host.bind_port_tree("1"*40)).encode()))
        dev = Mock()
        dev.spawn.return_value = 123
        session = dev.attach.return_value
        session.is_detached = False
        ui_script, vm_script = Mock(), Mock()
        session.create_script.side_effect = [ui_script, vm_script]
        for script in (ui_script, vm_script):
            script.exports_sync.install.return_value = True
        now = 0.0
        title_seen = False
        click_at = []
        original_queue = host.Queue

        class ClockedQueue(original_queue):
            def get(self, timeout):
                nonlocal now, title_seen
                now += timeout
                if not title_seen and now >= 188.95:
                    title_seen = True
                    ui_script.on.call_args.args[1]({"type":"send", "payload":{
                        "schema":1, "event":host.ui.RAW_EVENT,
                        "fields":{"surface":"title", "start_ready":True},
                    }}, None)
                return original_queue.get(self, block=False)

        def click(_pid, *, size, point, before_press):
            self.assertTrue(before_press())
            click_at.append(now)

        with (patch.object(host, "Queue", ClockedQueue),
              patch.object(host, "monotonic", lambda: now),
              patch.object(host, "observe_owned_window", return_value="foreground_expected"),
              patch.object(host, "tap_owned_client", side_effect=click)):
            row, reason = host.observe(dev, Path("hy"), Path("hy/SR.exe"), profile, ProcessLookupError)
        self.assertEqual((row, reason), (None, "inline_wait_timeout"))
        self.assertEqual(len(click_at), 1)
        self.assertGreaterEqual(click_at[0], 188.95)
        self.assertAlmostEqual(now - click_at[0], 100, places=5)

    def test_two_wait_route_only_advances_after_letter(self):
        profile = host.load_profile(io.BytesIO(json.dumps(host.bind_port_tree("1"*40, advance=True)).encode()))
        rules = profile["state_maps"]["left"]["rules"]
        ui_payload = {"schema":1, "event":host.ui.RAW_EVENT,
                      "fields":{"surface":"title", "start_ready":True}}

        def vm_payload(i, *, dbcs=True, cp932=True, cells=23):
            def zero(t):
                return {"str":"none", "int":0, "bool":False}[t]
            return {"schema":host.vm.SCHEMA, "event":host.vm.RAW_EVENT,
                    "fields":{**{k:zero(t) for k,t in host.vm.FIELD_TYPES.items()}, **rules[i]["where"],
                               "dbcs_enabled": dbcs, "cp932_lead_table": cp932,
                               "message_added_cells": cells}}

        for first, dbcs, cp932, cells in ((0, True, True, 23), (1, True, True, 23),
                                          (0, False, True, 23), (0, True, False, 23),
                                          (0, True, True, 0), (0, True, True, -1)):
            with self.subTest(first=first, dbcs=dbcs, cp932=cp932, cells=cells):
                dev, scripts = Mock(), [Mock(), Mock()]
                dev.spawn.return_value = 123
                session = dev.attach.return_value
                session.is_detached = False
                session.create_script.side_effect = scripts
                for script in scripts:
                    script.exports_sync.install.return_value = True

                def emit(index, payload):
                    scripts[index].on.call_args.args[1]({"type":"send", "payload":payload}, None)

                dev.resume.side_effect = lambda _: emit(0, ui_payload)
                points = []

                def click(_pid, *, size, point, before_press):
                    self.assertTrue(before_press())
                    points.append(point)
                    emit(1, vm_payload(first if len(points) == 1 else 1, dbcs=dbcs, cp932=cp932, cells=cells))

                with patch.object(host, "tap_owned_client", side_effect=click):
                    rows, reason = host.observe(dev, Path("hy"), Path("hy/SR.exe"), profile, ProcessLookupError)
                scripts[0].exports_sync.install.assert_called_once_with(
                    str(Path("hy/SR.exe")), None, False, False, False, False)
                scripts[1].exports_sync.install.assert_called_once_with(str(Path("hy/SR.exe")))
                if not dbcs or not cp932:
                    self.assertEqual((rows, reason), (None, "inline_text_host_incompatible"))
                    self.assertEqual(points, [(103, 48)])
                elif cells <= 0:
                    self.assertEqual((rows, reason), (None, "inline_expected_message_unobserved"))
                    self.assertEqual(points, [(103, 48), (320, 240)])
                elif first == 0:
                    self.assertIsNone(reason)
                    self.assertEqual([r["fields"]["style"] for r in rows], ["letter", "message"])
                    self.assertEqual(rows[0]["t_us"], 0)
                    self.assertGreaterEqual(rows[1]["t_us"], 0)
                    self.assertEqual(points, [(103, 48), (320, 240)])
                else:
                    self.assertEqual((rows, reason), (None, "inline_unexpected_checkpoint"))
                    self.assertEqual(points, [(103, 48)])

    def test_compatibility_receipt_never_replaces_stock_text_qualification(self):
        profile = host.load_profile(io.BytesIO(json.dumps(host.bind_port_tree(
            "1"*40, advance=True, adapted=True)).encode()))
        predicates = [rule["where"] for rule in profile["state_maps"]["left"]["rules"]]
        for metric, dbcs, cp932, cells, result, clicks in (
            ("adapter_applied", True, True, 23, None, 2),
            ("metric_unchanged", True, True, 23, None, 2),
            ("unavailable", True, True, 23, "inline_compatibility_unverified", 1),
            ("adapter_applied", False, True, 23, "inline_text_host_incompatible", 1),
            ("adapter_applied", True, False, 23, "inline_text_host_incompatible", 1),
            ("adapter_applied", True, True, 0, "inline_expected_message_unobserved", 2),
        ):
            with self.subTest(metric=metric, dbcs=dbcs, cp932=cp932, cells=cells):
                dev, scripts = Mock(), [Mock(), Mock(), Mock()]
                dev.spawn.return_value = 123
                session = dev.attach.return_value
                session.is_detached = False
                session.create_script.side_effect = scripts
                for script in scripts:
                    script.exports_sync.install.return_value = True
                scripts[2].exports_sync.receipt.return_value = metric

                def emit(i, payload):
                    scripts[i].on.call_args.args[1]({"type": "send", "payload": payload}, None)

                def resume(_):
                    scripts[2].exports_sync.install.assert_called_once_with(str(Path("hy/SR.exe")))
                    emit(0, {"schema": 1, "event": host.ui.RAW_EVENT,
                             "fields": {"surface": "title", "start_ready": True}})

                dev.resume.side_effect = resume
                points = []

                def click(pid, *, size, point, before_press):
                    self.assertTrue(before_press())
                    which = len(points)
                    points.append(point)
                    fields = {name: {"str": "none", "int": 0, "bool": False}[kind]
                              for name, kind in host.vm.FIELD_TYPES.items()}
                    fields.update(predicates[which], dbcs_enabled=dbcs, cp932_lead_table=cp932,
                                  message_added_cells=cells)
                    emit(1, {"schema": host.vm.SCHEMA, "event": host.vm.RAW_EVENT, "fields": fields})

                with patch.object(host, "tap_owned_client", side_effect=click):
                    rows, reason = host.observe(dev, Path("hy"), Path("hy/SR.exe"),
                                                profile, ProcessLookupError, adapted=True)
                self.assertEqual(reason, result)
                self.assertEqual(len(points), clicks)
                self.assertEqual(session.create_script.call_count, 3)
                self.assertEqual(rows is not None, result is None)

    def test_voiced_route_preserves_identity_stops_and_one_click_per_wait(self):
        profile = host.load_profile(io.BytesIO(json.dumps(host.bind_port_tree(
            "1"*40, advance=True, adapted=True, voiced=True)).encode()))
        rules = profile["state_maps"]["left"]["rules"]
        for arrivals, message_cells, expected_clicks, expected_error in (
            ([0, 1, 2, 3, 4], 23, 5, None),
            ([0, 1, 3], 23, 3, "inline_unexpected_checkpoint"),
            ([0, 1, 2, 2], 23, 4, "inline_unexpected_checkpoint"),
            ([0, 1], 0, 2, "inline_expected_message_unobserved"),
        ):
            with self.subTest(arrivals=arrivals, message_cells=message_cells):
                dev, scripts = Mock(), [Mock(), Mock(), Mock()]
                dev.spawn.return_value = 123
                session = dev.attach.return_value
                session.is_detached = False
                session.create_script.side_effect = scripts
                for script in scripts:
                    script.exports_sync.install.return_value = True
                scripts[2].exports_sync.receipt.return_value = "adapter_applied"

                def emit(index, payload):
                    scripts[index].on.call_args.args[1]({"type":"send", "payload":payload}, None)

                dev.resume.side_effect = lambda _: emit(0, {"schema":1, "event":host.ui.RAW_EVENT,
                                                           "fields":{"surface":"title","start_ready":True}})
                points = []

                def click(pid, *, size, point, before_press):
                    self.assertTrue(before_press())
                    current = arrivals[len(points)]
                    points.append(point)
                    fields = {key: {"str":"none", "int":0, "bool":False}[kind]
                              for key, kind in host.vm.FIELD_TYPES.items()}
                    fields.update(rules[current]["where"], dbcs_enabled=True, cp932_lead_table=True,
                                  message_added_cells=message_cells if current == 1 else 0)
                    emit(1, {"schema": host.vm.SCHEMA, "event": host.vm.RAW_EVENT, "fields": fields})

                with patch.object(host, "tap_owned_client", side_effect=click):
                    rows, error = host.observe(dev, Path("hy"), Path("hy/SR.exe"), profile,
                                               ProcessLookupError, adapted=True)
                self.assertEqual(error, expected_error)
                self.assertEqual(points, [(103,48)] + [(370,270)] * (expected_clicks - 1))
                if expected_error is None:
                    self.assertEqual([r["fields"]["checkpoint"] for r in rows], [134,174,210,230,272])
                else:
                    self.assertIsNone(rows)

    def test_voiced_route_does_not_launch_stock_process(self):
        dev = Mock()
        route = host.bind_port_tree("1"*40, advance=True, adapted=True, voiced=True)
        rows, error = host.observe(dev, Path("hy"), Path("hy/SR.exe"), route, ProcessLookupError)
        self.assertEqual((rows, error), (None, "inline_compatibility_unverified"))
        dev.spawn.assert_not_called()

    def test_voiced_ink_is_optional_once_and_not_in_normalized_route(self):
        profile = host.load_profile(io.BytesIO(json.dumps(host.bind_port_tree(
            "1"*40, advance=True, adapted=True, voiced=True)).encode()))
        rules = profile["state_maps"]["left"]["rules"]
        notice = {"schema": 1, "event": "hy.text.mask_ink", "fields": {"style": "novel"}}
        compare_rows = None
        for case in ("present", "absent", "bad_event", "wrong_style", "duplicate", "before_grant",
                     "out_of_window", "install_refused", "arm_refused"):
            with self.subTest(case=case):
                dev, scripts = Mock(), [Mock(), Mock(), Mock(), Mock()]
                dev.spawn.return_value = 123
                session = dev.attach.return_value
                session.is_detached = False
                session.create_script.side_effect = scripts
                for script in scripts:
                    script.exports_sync.install.return_value = True
                scripts[2].exports_sync.receipt.return_value = "adapter_applied"
                scripts[3].exports_sync.install.return_value = case != "install_refused"
                clock = [1000]
                points = []

                def emit(i, payload, data=None):
                    scripts[i].on.call_args.args[1]({"type": "send", "payload": payload}, data)

                def arm(style):
                    self.assertEqual(style, "novel")
                    self.assertEqual(len(points), 4)
                    if case == "before_grant":
                        emit(3, notice)
                    return case != "arm_refused"

                scripts[3].exports_sync.arm.side_effect = arm
                dev.resume.side_effect = lambda _: emit(0, {"schema": 1, "event": host.ui.RAW_EVENT,
                    "fields": {"surface": "title", "start_ready": True}})

                def click(pid, *, size, point, before_press):
                    clock[0] += 10
                    self.assertTrue(before_press())
                    press_us = clock[0]
                    i = len(points)
                    points.append(point)
                    if i == 4:
                        clock[0] += 151_778
                        if case in ("present", "duplicate"):
                            emit(3, notice)
                            if case == "duplicate":
                                emit(3, notice)
                        elif case == "bad_event":
                            emit(3, dict(notice, debug="PRIVATE_NOT_PUBLIC"))
                        elif case == "wrong_style":
                            emit(3, dict(notice, fields={"style": "message"}))
                        elif case == "out_of_window":
                            clock[0] = press_us + 22_000_001
                            emit(3, notice)
                    clock[0] = max(clock[0], press_us + 23_000_000)
                    fields = {name: {"str": "none", "int": 0, "bool": False}[kind]
                              for name, kind in host.vm.FIELD_TYPES.items()}
                    fields.update(rules[i]["where"], dbcs_enabled=True, cp932_lead_table=True,
                                  message_added_cells=23 if i == 1 else 0)
                    emit(1, {"schema": host.vm.SCHEMA, "event": host.vm.RAW_EVENT, "fields": fields})

                sink = io.StringIO()
                with (patch.object(host, "tap_owned_client", side_effect=click),
                      patch.object(host, "monotonic_ns", side_effect=lambda: clock[0] * 1000),
                      patch.object(host.sys, "stderr", sink)):
                    rows, error = host.observe(dev, Path("hy"), Path("hy/SR.exe"), profile,
                                               ProcessLookupError, adapted=True)
                self.assertIsNone(error)
                self.assertEqual(points, [(103, 48)] + [(370, 270)] * 4)
                self.assertEqual([r["fields"]["checkpoint"] for r in rows], [134, 174, 210, 230, 272])
                if compare_rows is None:
                    compare_rows = rows
                self.assertEqual(rows, compare_rows)
                result = [line for line in sink.getvalue().splitlines() if "FIRST_MASK_INK" in line]
                self.assertEqual(result, ["HY_COMPATIBILITY_FIRST_MASK_INK input_to_mask_us=151778"
                                          if case == "present" else
                                          "HY_COMPATIBILITY_FIRST_MASK_INK=UNAVAILABLE"])
                self.assertNotIn("PRIVATE_NOT_PUBLIC", sink.getvalue())
                if case == "install_refused":
                    scripts[3].exports_sync.arm.assert_not_called()
                else:
                    scripts[3].exports_sync.arm.assert_called_once_with("novel")
