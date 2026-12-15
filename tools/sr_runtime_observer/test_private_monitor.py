"""The monitor must fail closed before executing parec."""
import json
import os
import subprocess
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

import rhythm_pair as r


def pulse_listing():
    return {
        ("list", "short", "sinks"): "1\tsr_probe\tmodule-null-sink.c\ts16le 2ch 44100Hz\n",
        ("list", "short", "sources"): "1\tsr_probe.monitor\tmodule-null-sink.c\ts16le 2ch 44100Hz\n",
    }


def wire_listing():
    props = {"node.name": "sr_probe", "factory.name": "support.null-audio-sink",
             "audio.rate": "44100", "pulse.module.id": "536870916"}
    base = dict(driver="PipeWire", index=52, owner_module=536870916,
                sample_specification="float32le 2ch 44100Hz")
    return {
        ("list", "short", "sinks"): "52\tsr_probe\tPipeWire\tfloat32le 2ch 44100Hz\tSUSPENDED\n",
        ("list", "short", "sources"): "52\tsr_probe.monitor\tPipeWire\tfloat32le 2ch 44100Hz\tSUSPENDED\n",
        ("-f", "json", "list", "sinks"): [
            dict(base, name="sr_probe", monitor_source="sr_probe.monitor", properties=props.copy())
        ],
        ("-f", "json", "list", "sources"): [
            dict(base, name="sr_probe.monitor", monitor_source="sr_probe",
                 properties=dict(props, **{"device.class": "monitor"}))
        ],
        ("list", "short", "modules"): "1\tmodule-native-protocol-unix\t\n"
        "536870916\tmodule-null-sink\tsink_name=sr_probe\n",
    }


class Monitor(unittest.TestCase):
    def mock_socket(self):
        sock = Mock()
        sock.__str__ = Mock(return_value="/private/audio/native")
        sock.is_socket.return_value = True
        sock.stat.return_value = SimpleNamespace(st_uid=os.getuid())
        sock.parent.stat.return_value = SimpleNamespace(st_mode=0o40700)
        return sock

    def check(self, listing, accept, error=ValueError, sock=None, queries=None):
        sock = self.mock_socket() if sock is None else sock

        def reply(command, *, env, timeout, stderr):
            self.assertEqual("pactl", command[0])
            self.assertEqual("unix:/private/audio/native", env["PULSE_SERVER"])
            self.assertEqual("C", env["LC_ALL"])
            self.assertEqual(3, timeout)
            response = listing[tuple(command[1:])]
            return (json.dumps(response) if not isinstance(response, str) else response).encode()

        with patch.object(r.subprocess, "check_output", side_effect=reply) as pactl, \
             patch.object(r.subprocess, "Popen") as recorder:
            if accept:
                self.assertIs(r.monitor(sock), recorder.return_value)
                self.assertIn("--device=sr_probe.monitor", recorder.call_args.args[0])
                self.assertEqual("unix:/private/audio/native", recorder.call_args.kwargs["env"]["PULSE_SERVER"])
            else:
                with self.assertRaises(error):
                    r.monitor(sock)
                recorder.assert_not_called()
            if queries is not None:
                self.assertEqual(queries, pactl.call_count)

    def test_accepts_ordinary_pulseaudio_without_extended_queries(self):
        self.check(pulse_listing(), True, queries=2)

    def test_accepts_observed_pipewire_shape(self):
        self.check(wire_listing(), True, queries=5)

    def test_rejects_wrong_or_malformed_endpoint_identity(self):
        for role, key, value in (
            ("sinks", "index", 51), ("sinks", "index", "52"), ("sources", "index", True),
            ("sinks", "name", "hw"), ("sources", "name", "physical"),
            ("sinks", "driver", "Other"), ("sources", "driver", "module-alsa-source.c"),
            ("sinks", "sample_specification", "float32le 2ch 48000Hz"),
            ("sources", "sample_specification", "float32le 1ch 44100Hz"),
            ("sinks", "owner_module", 0xFFFFFFFF), ("sinks", "owner_module", -1),
            ("sources", "owner_module", "536870916"), ("sources", "owner_module", 536870915),
            ("sinks", "monitor_source", "actual.microphone"), ("sources", "monitor_source", "hw"),
            ("sources", "properties", [("device.class", "monitor")]),
        ):
            listing = wire_listing()
            listing[("-f", "json", "list", role)][0][key] = value
            with self.subTest(role=role, key=key, value=value):
                self.check(listing, False)

    def test_rejects_inexact_properties(self):
        for role, key, value in (
            ("sources", "node.name", "hw"),
            ("sinks", "factory.name", "api.alsa.pcm.sink"),
            ("sources", "audio.rate", 44100),
            ("sinks", "audio.rate", "48000"),
            ("sources", "pulse.module.id", "536870915"),
            ("sinks", "device.class", "monitor"),
            ("sources", "device.class", "source"),
        ):
            listing = wire_listing()
            listing[("-f", "json", "list", role)][0]["properties"][key] = value
            with self.subTest(role=role, key=key, value=value):
                self.check(listing, False)

    def test_rejects_bad_module_or_extra_endpoints(self):
        for key, value in (
            (("list", "short", "sinks"), "52\tsr_probe\tPipeWire\tfloat32le 2ch 48000Hz\n"),
            (("list", "short", "sources"), "52\tsr_probe.monitor\tmodule-null-sink.c\n"),
            (("list", "short", "sources"), wire_listing()[("list", "short", "sources")] + "53\thardware\n"),
            (("-f", "json", "list", "sinks"), []),
            (("-f", "json", "list", "sources"), [
                *wire_listing()[("-f", "json", "list", "sources")], dict(name="hardware")]),
            (("-f", "json", "list", "sources"), "{"),
            (("list", "short", "modules"), "536870916\tmodule-alsa-source\t\n"),
            (("list", "short", "modules"), "77\tmodule-null-sink\t\n"),
            (("list", "short", "modules"), "536870916\tmodule-null-sink\t\n" * 2),
        ):
            listing = wire_listing()
            listing[key] = value
            with self.subTest(key=key, value=value):
                self.check(listing, False)

    def test_rejects_nonprivate_socket_without_command(self):
        for case in ("not_socket", "owner", "parent"):
            sock = self.mock_socket()
            if case == "not_socket":
                sock.is_socket.return_value = False
            elif case == "owner":
                sock.stat.return_value.st_uid += 1
            else:
                sock.parent.stat.return_value.st_mode = 0o40755
            with self.subTest(case=case):
                self.check({}, False, sock=sock, queries=0)

    def test_pactl_failure_never_starts_recording(self):
        with patch.object(r.subprocess, "check_output", side_effect=subprocess.TimeoutExpired("pactl", 3)), \
             patch.object(r.subprocess, "Popen") as recorder:
            with self.assertRaises(subprocess.TimeoutExpired):
                r.monitor(self.mock_socket())
            recorder.assert_not_called()
