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
            "vm":{"schema":1,"event":host.vm.RAW_EVENT,"fields":dict(predicate,message_finished=False)},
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
                            {"event":"dialogue.waiting","t_us":0,"fields":{"style":"letter"}},None))
                    else:
                        self.assertEqual((row,reason),(None,"inline_input_anchor_unavailable"))
