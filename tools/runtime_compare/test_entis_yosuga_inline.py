import json
from pathlib import Path
import shutil
import subprocess
import struct
import unittest
from unittest.mock import Mock, patch

from native import windows_yosuga_inline as inline
from native.windows_yosuga_cancel import _KeyInput, tap_owned_escape
from compare import compare, load_profile, normalize_state
import ctypes as C
import io
from test_entis_yosuga_native import _Snapshot


# Run the exact production JS with a synthetic in-memory Frame/Context and a
# minimal Gum API fixture. This doesn't claim Prologue relocation or WOW64.
_GUM_FIXTURE = r"""
const fs = require('fs'), vm = require('vm');
const input = JSON.parse(fs.readFileSync(0, 'utf8'));
let mem;
function load(slices) {
    mem = new Map(slices.flatMap(([start, bytes]) => bytes.map((b, i) => [start + i, b])));
}
const output = { messages: [], installs: [], detached: [] };
const hooks = new Map();
function ptr(address) {
    function read(count) {
        const slice = Array.from({length: count}, (_, i) => mem.get(address + i));
        if (slice.some(byte => byte === undefined)) throw new Error('synthetic unreadable');
        return Buffer.from(slice);
    }
    return {
        toUInt32: () => address,
        toInt32: () => address | 0,
        readU32: () => read(4).readUInt32LE(),
        readDouble: () => read(8).readDoubleLE(),
        readByteArray: read
    };
}
const path = 'C:\\Fixture\\yosuga.exe';
const scope = {
    ptr, send: row => output.messages.push(row), rpc: {},
    Process: { platform: 'windows', arch: input.arch,
               mainModule: { base: ptr(0x400000), size: 0x1d0000, path }},
    Interceptor: {
        attach(site, listener) {
            const address = site.toUInt32();
            output.installs.push(address);
            if (input.failSecond && output.installs.length === 2) throw new Error();
            hooks.set(address, listener);
            return {detach: () => { output.detached.push(address); hooks.delete(address); }};
        },
        flush() {}
    }
};
load(input.siteBytes);
vm.runInNewContext(fs.readFileSync(process.argv[1], 'utf8'), scope);
output.ready = scope.rpc.exports.install(input.wrongPath ? 'C:\\Other\\yosuga.exe' : path, input.rules);
if (output.ready) {
    for (const step of input.steps) {
        load(step.mem);
        if (step.family === 'script.call') {
            hooks.get(0x41aa50).call({context: {eax: ptr(step.entry), ebp: ptr(step.ctx)}});
        } else {
            const listener = hooks.get(0x45bcc0);
            const invocation = {returnAddress: ptr(step.caller), context: {edi: ptr(step.ctx),
                ecx: ptr(step.window ?? 0x50100), esp: ptr(step.esp ?? 0x70000)}};
            listener.onEnter.call(invocation);
            if (step.retval !== undefined) listener.onLeave.call(invocation, ptr(step.retval));
        }
    }
}
console.log(JSON.stringify(output));
"""


class YosugaInlineTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("node"), "Node required for generated Gum fixture")
    def test_in_process_checks(self):
        rules = json.loads(inline.SCRIPT.with_name("entis_yosuga_family_rules.json").read_text())
        sites = [0x45BCC0, 0x41AA50]

        def step(snapshot=None, caller=0x448615):
            snapshot = snapshot or _Snapshot()
            return dict(family="window.poll", caller=caller, ctx=snapshot.edi,
                        mem=[(k, list(v)) for k, v in snapshot.mem.items()])

        def script_call(entry=0x8F83, continuation=0x251EB, *, torn=False):
            snapshot = _Snapshot()
            snapshot.words(snapshot.edi + 0xBC, entry + int(torn))
            snapshot.words(snapshot.values + 32, snapshot.saved)
            snapshot.words(snapshot.saved + 0x1C, continuation)
            return dict(family="script.call", entry=entry, ctx=snapshot.edi,
                        mem=[(k, list(v)) for k, v in snapshot.mem.items()])

        def run(*steps, route=rules[:1], patch=False, arch="ia32", wrong_path=False, fail_second=False):
            site_bytes = ["518b4424108b54240c", "8b456485c0760f" if not patch else "cc456485c0760f"]
            sample = dict(siteBytes=[(site, list(bytes.fromhex(raw))) for site, raw in zip(sites, site_bytes)],
                          steps=steps, arch=arch, wrongPath=wrong_path, rules=route, failSecond=fail_second)
            out = subprocess.run(["node", "-e", _GUM_FIXTURE, str(inline.SCRIPT)],
                                 input=json.dumps(sample), text=True, capture_output=True, check=True)
            return json.loads(out.stdout)

        self.assertEqual(run(step(caller=0x448FF0), step(caller=0x4485D5), step()),
                         dict(ready=True, installs=sites, messages=["title"], detached=[]))
        for continuation in (0x14C9D, 0x16EE8, 0x29968, 0x37622):
            with self.subTest(continuation=hex(continuation)):
                snapshot = _Snapshot()
                snapshot.words(snapshot.saved + 0x1C, continuation)
                self.assertIsNone(snapshot.observe())
                self.assertEqual(run(step(snapshot))["messages"], [])
        invalid = _Snapshot()
        invalid.words(invalid.frame + 0x3C, 0)
        self.assertEqual(run(step(invalid))["messages"], ["context_unavailable"])
        invalid = _Snapshot()
        del invalid.mem[invalid.image + 0x27011]
        self.assertEqual(run(step(invalid))["messages"], ["context_unavailable"])
        for control in (dict(patch=True), dict(wrong_path=True), dict(arch="x64"),
                        dict(route=[dict(rules[0], rva=0x45BCC0)]),
                        dict(route=[dict(rules[0], where={"continuation": 0x45BCC0, "address": 0x45BCC0})]),
                        dict(route=[rules[0], rules[0]])):
            self.assertEqual(run(**control), dict(ready=False, installs=[], messages=[], detached=[]))
        self.assertEqual(run(fail_second=True),
                         dict(ready=False, installs=sites, messages=[], detached=[sites[0]]))

        # A real source-derived alternate continuation (Continue/re-entry) can
        # reach the same virtual function, but cannot stand in for Starting.
        call = script_call()
        self.assertEqual(run(call, step(), script_call(continuation=0x2525F),
                             script_call(entry=0x8F84), call, call, route=rules[:2]),
                         dict(ready=True, installs=sites, messages=["title", "new_game"], detached=[]))
        self.assertEqual(run(step(), script_call(torn=True), call, route=rules[:2])["messages"],
                         ["title", "context_unavailable"])
        self.assertEqual(run(step(), script_call(continuation=0x2525F), route=rules[:2])["messages"], ["title"])
        # The same two installed sites can be reused without any game/scene
        # special case by an independently described alternative route.
        reroute = [dict(rules[1], marker="another_call", where={"entry": 0x8F83, "continuation": 0x2525F})]
        self.assertEqual(run(call, script_call(continuation=0x2525F), route=reroute),
                         dict(ready=True, installs=sites, messages=["another_call"], detached=[]))

        def config_poll():
            snapshot = _Snapshot()
            snapshot.words(snapshot.saved + 0x1C, 0x37622)
            snapshot.mem[snapshot.image + 0x37604] = snapshot.mem[snapshot.image + 0x27011]
            return step(snapshot)

        config_route = [rules[0], rules[2]]
        config = config_poll()
        self.assertEqual(run(config, step(), call, script_call(continuation=0x2525F), config, config,
                             route=config_route),
                         dict(ready=True, installs=sites, messages=["title", "config"], detached=[]))
        self.assertEqual(run(step(), call, script_call(continuation=0x2525F),
                             route=config_route)["messages"], ["title"])
        self.assertEqual(run(step(), config, call, route=rules[:2])["messages"], ["title", "new_game"])
        invalid_config = _Snapshot()
        invalid_config.words(invalid_config.saved + 0x1C, 0x37622)
        self.assertEqual(run(step(), step(invalid_config), route=config_route)["messages"],
                         ["title", "context_unavailable"])

        # Same GetCommand used by Story Save, but only the immediate original
        # Title Continue parent and its load form instruction can qualify.
        load_rule = next(rule for rule in rules if rule["marker"] == "continue_load")
        load_route = [rules[0], load_rule]

        def load_poll(parent_return=0x27233, *, wrong_mode=False, same_boundary=False,
                      lower_decoy=False, wrong_poll=False):
            snapshot = _Snapshot()
            parent, parent_saved = 0x20500, 0x30500
            snapshot.words(snapshot.frames + 8, parent)
            snapshot.words(parent, 0x52CC54)
            snapshot.words(parent + 0x3C, 7 if same_boundary else 6)
            snapshot.words(snapshot.values + 20, parent_saved)
            snapshot.words(parent_saved, 0x529DA0, 4)
            snapshot.words(parent_saved + 0x1C, parent_return)
            snapshot.words(snapshot.saved + 0x1C, 0x37622 if wrong_poll else 0x33CBA)
            poll = snapshot.mem[snapshot.image + 0x27011]
            snapshot.mem[snapshot.image + 0x33C9C] = poll
            snapshot.mem[snapshot.image + 0x37604] = poll
            mode = "00000000" if wrong_mode else "ffffffff"
            snapshot.mem[snapshot.image + 0x27167] = bytes.fromhex(
                "020004" + mode + "08020200000006000000630072006500610074006500")
            snapshot.mem[snapshot.image + 0x2721C] = bytes.fromhex(
                "0201040a00000008020100000003000000720075006e00")
            if lower_decoy:
                lower, lower_saved = 0x20600, 0x30600
                snapshot.words(snapshot.frames + 4, lower)
                snapshot.words(lower, 0x52CC54)
                snapshot.words(lower + 0x3C, 5)
                snapshot.words(snapshot.values + 16, lower_saved)
                snapshot.words(lower_saved, 0x529DA0, 4)
                snapshot.words(lower_saved + 0x1C, 0x27233)
            return step(snapshot)

        self.assertEqual(run(load_poll(), step(), load_poll(), load_poll(), route=load_route),
                         dict(ready=True, installs=sites, messages=["title", "continue_load"], detached=[]))
        self.assertEqual(run(step(), load_poll(0x1A0B4, lower_decoy=True),
                             load_poll(wrong_poll=True), route=load_route)["messages"], ["title"])
        for rejected in (load_poll(wrong_mode=True), load_poll(same_boundary=True)):
            self.assertEqual(run(step(), rejected, load_poll(), route=load_route)["messages"],
                             ["title", "context_unavailable"])
        self.assertFalse(run(route=[rules[0], dict(load_rule, where={
            **load_rule["where"], "parent_continuation": 0x1A0B4})])["ready"])

        return_route = [rules[0], rules[2], rules[3]]
        self.assertEqual(run(step(), step(), config, config, call, step(), step(),
                             route=return_route),
                         dict(ready=True, installs=sites,
                              messages=["title", "config", "title_return"], detached=[]))
        self.assertEqual(run(step(), step(), config, config, call, route=return_route)["messages"],
                         ["title", "config"])

        # Exact authored single-Real receipt uses the existing CALL_COMMIT.
        # The initial Config apply invokes the same callee, from another PC.
        bgm_rule = {"family": "script.call", "marker": "bgm_submitted",
                    "where": {"entry": 0x21E18, "continuation": 0x37B92, "value": "bgm_step"}}
        bgm_route = config_route + [bgm_rule]
        set_bgm = "530065007400420067006d0056006f006c0075006d006500"
        caller_bytes = bytes.fromhex("02000500000000000070400c030805010000000c000000" + set_bgm)
        callee_bytes = bytes.fromhex("040c000000" + set_bgm + "01000000050300000076006f006c00")

        def numeric(value=60 / 256, continuation=0x37B92, fault=None):
            s = _Snapshot()
            real, return_value = 0x31000, 0x31100
            s.words(s.edi + 0xBC, 0x21E18)
            s.words(s.edi + 0x34, 10)
            s.words(s.values + 28, 0x31080, real, return_value)
            # The lower slot is a well-typed but unrelated Real.
            s.words(0x31080, 0x529D38, 5)
            s.mem[0x310A0] = struct.pack("<d", 128 / 256)
            s.words(real, 0x529D38, 5)
            s.mem[real + 0x20] = struct.pack("<d", value)
            s.words(return_value, 0x529DA0, 4)
            s.words(return_value + 0x1C, continuation)
            call_addr = s.image + 0x37B92 - len(caller_bytes)
            s.mem[call_addr] = caller_bytes
            s.mem[s.image + 0x21E18] = callee_bytes
            if fault == "caller_shape":
                s.mem[call_addr] = b"\xff" + caller_bytes[1:]
            elif fault == "callee_shape":
                s.mem[s.image + 0x21E18] = b"\xff" + callee_bytes[1:]
            elif fault == "non_real":
                s.words(real, 0x529D38, 4)
            elif fault == "wrong_vtable":
                s.words(real, 0x529DA0, 5)
            elif fault == "unreadable":
                del s.mem[real + 0x20]
            elif fault == "inactive":
                s.words(s.frame + 0x3C, 9)
            elif fault == "misaligned":
                s.words(s.values + 32, real + 1)
            elif fault == "stale_stack_top":
                s.words(s.values + 36, 0x31080)
            return dict(family="script.call", entry=0x21E18, ctx=s.edi,
                        mem=[(k, list(v)) for k, v in s.mem.items()])

        for step_value in (0, 60, 256):
            with self.subTest(step_value=step_value):
                actual = run(numeric(), step(), config,
                             numeric(continuation=0x3621E), numeric(step_value / 256),
                             numeric(90 / 256), route=bgm_route)
                self.assertEqual(actual["installs"], sites)
                self.assertEqual(actual["messages"], ["title", "config",
                                                       {"marker": "bgm_submitted", "step": step_value}])
        self.assertEqual(run(step(), config, numeric(continuation=0x3621E), route=bgm_route)["messages"],
                         ["title", "config"])
        for value, fault in [(float("nan"), None), (float("inf"), None), (-1 / 256, None),
                             (257 / 256, None), (60.5 / 256, None), (-0.0, None)] + [
                                 (60 / 256, key) for key in (
                                     "caller_shape", "callee_shape", "non_real", "wrong_vtable",
                                     "unreadable", "inactive", "misaligned", "stale_stack_top")]:
            with self.subTest(value=value, fault=fault):
                self.assertEqual(run(step(), config, numeric(value, fault=fault), numeric(),
                                     route=bgm_route)["messages"], ["title", "config", "context_unavailable"])
        def command(*, retval=0, ident="ID_VOL_BGM", notification=3, position=60,
                    window=0x50100, caller=0x448615, wrong_pc=False, wrong_context=False,
                    invalid_vtable=False):
            s = _Snapshot()
            s.words(s.saved + 0x1C, 0x2702F if wrong_pc else 0x37622)
            s.mem[s.image + 0x37604] = s.mem[s.image + 0x27011]
            record, string = 0x70300, 0x70400
            s.words(s.esp + 4, record)
            s.words(record, 0x52AF20 + int(invalid_vtable))
            s.words(record + 8, string, len(ident))
            s.words(record + 0x24, notification, position)
            s.mem[string] = (ident + "\0").encode("utf-16le")
            return dict(step(s, caller=caller), retval=retval, window=window,
                        ctx=s.edi + 4 if wrong_context else s.edi)

        result = run(step(), config, command(position=0xdeadbeef), numeric(), route=bgm_route)
        self.assertEqual(result["installs"], sites)
        self.assertEqual(result["messages"], ["title", "config",
                                             {"marker": "bgm_command", "notification": 3},
                                             {"marker": "bgm_submitted", "step": 60}])
        self.assertEqual(run(step(), config, command(notification=5, position=0),
                             route=bgm_route)["messages"], ["title", "config",
                                 {"marker": "bgm_command", "notification": 5}])
        for invalid in (command(retval=4, invalid_vtable=True), command(ident="ID_VOL_SFX"),
                        command(window=0x50104), command(caller=0x448FF0),
                        command(wrong_pc=True), command(wrong_context=True)):
            with self.subTest(invalid=invalid):
                self.assertEqual(run(step(), config, invalid, route=bgm_route)["messages"],
                                 ["title", "config"])
        for invalid in (command(invalid_vtable=True), command(notification=6)):
            self.assertEqual(run(step(), config, invalid, route=bgm_route)["messages"],
                             ["title", "config", "bgm_command_context_unavailable"])
        self.assertEqual(run(step(), config, dict(numeric(), ctx=0x40004), route=bgm_route)["messages"],
                         ["title", "config"])

        for altered in ({"value": "raw_pointer"}, {"continuation": 0x3621E},
                        {"entry": 0x21E19}, {"stack_slot": 2}):
            with self.subTest(altered=altered):
                invalid = dict(bgm_rule, where={**bgm_rule["where"], **altered})
                self.assertEqual(run(route=config_route + [invalid]),
                                 dict(ready=False, installs=[], messages=[], detached=[]))

    def test_owned_lifecycle(self):
        class AlreadyExited(Exception):
            pass

        for branch, expected, value in (
            ("title", (inline.TITLE, None), {"type": "send", "payload": "title"}),
            ("natural-exit", (inline.TITLE, None), {"type": "send", "payload": "title"}),
            ("raced-exit", (inline.TITLE, None), {"type": "send", "payload": "title"}),
            ("cleanup-refused", None, {"type": "send", "payload": "title"}),
            ("invalid", (None, "inline_message_unavailable"), {"type": "send", "payload": {}}),
            ("corrupt", (None, "inline_context_unavailable"), {"type": "send", "payload": "context_unavailable"}),
            ("timeout", (None, "inline_title_timeout"), None),
            ("refused", (None, "inline_site_unavailable"), None),
        ):
            with self.subTest(branch=branch):
                path = Path("fixture") / "yosuga.exe"
                device = Mock()
                device.spawn.return_value = 123
                session = device.attach.return_value
                session.is_detached = False
                script = session.create_script.return_value
                script.exports_sync.install.return_value = branch != "refused"
                def resume(_):
                    script.on.call_args.args[1](value, None)
                    script.on.call_args.args[1]({"type": "send", "payload": {}}, None)
                    if branch == "natural-exit":
                        session.is_detached = True
                        session.on.call_args.args[1]("process-terminated", None)

                if value is not None:
                    device.resume.side_effect = resume
                if branch == "raced-exit":
                    device.kill.side_effect = AlreadyExited
                if branch == "cleanup-refused":
                    device.kill.side_effect = PermissionError
                    with self.assertRaises(inline.CleanupUnavailable):
                        inline._owned(device, path.parent, path, 0, AlreadyExited)
                else:
                    self.assertEqual(inline._owned(device, path.parent, path, 0, AlreadyExited), expected)
                device.spawn.assert_called_once_with([str(path)], cwd=str(path.parent), stdio="pipe")
                device.attach.assert_called_once_with(123)
                script.exports_sync.install.assert_called_once_with(str(path), json.loads(inline.RULES.read_text())[:1])
                if branch == "refused":
                    device.resume.assert_not_called()
                else:
                    device.resume.assert_called_once_with(123)
                if branch == "natural-exit":
                    device.kill.assert_not_called()
                    session.detach.assert_not_called()
                else:
                    device.kill.assert_called_once_with(123)
                    session.detach.assert_called_once()

    def test_new_game_requires_physical_start(self):
        for early in (False, True):
            with self.subTest(early=early):
                path = Path("fixture") / "yosuga.exe"
                dev = Mock()
                dev.spawn.return_value = 123
                session = dev.attach.return_value
                session.is_detached = False
                script = session.create_script.return_value
                script.exports_sync.install.return_value = True

                def emit(marker):
                    script.on.call_args.args[1]({"type": "send", "payload": marker}, None)

                def resume(_):
                    emit("title")
                    if early:
                        emit("new_game")

                def tap(pid, *, size, point, before_press):
                    self.assertEqual((pid, size, point), (123, (800, 600), (401, 336)))
                    if not before_press():
                        return "native_input_unexpected_prior_event"
                    emit("new_game")
                    return None

                dev.resume.side_effect = resume
                with patch.object(inline, "tap_owned_client", side_effect=tap) as mocked:
                    rows, reason = inline._owned(dev, path.parent, path, 1, ProcessLookupError, route="new_game")
                mocked.assert_called_once()
                if early:
                    self.assertIsNone(rows)
                    self.assertEqual(reason, "native_input_unexpected_prior_event")
                else:
                    self.assertIsNone(reason)
                    self.assertEqual([(r["event"], r["fields"]["scene"]) for r in rows],
                                     [("scene.ready", "title"), ("scene.entered", "00_Z000")])


    def test_continue_load_requires_its_owned_click(self):
        for premature in (False, True):
            with self.subTest(premature=premature):
                path = Path("fixture") / "yosuga.exe"
                dev = Mock()
                dev.spawn.return_value = 123
                session = dev.attach.return_value
                session.is_detached = False
                script = session.create_script.return_value
                script.exports_sync.install.return_value = True

                def emit(marker):
                    script.on.call_args.args[1]({"type": "send", "payload": marker}, None)

                def resume(_):
                    emit("title")
                    if premature:
                        emit("continue_load")

                def tap(pid, *, size, point, before_press):
                    self.assertEqual((pid, size, point), (123, (800, 600), (401, 367)))
                    if not before_press():
                        return "native_input_unexpected_prior_event"
                    emit("continue_load")
                    emit("continue_load")
                    return None

                dev.resume.side_effect = resume
                with patch.object(inline, "tap_owned_client", side_effect=tap) as mocked:
                    rows, reason = inline._owned(
                        dev, path.parent, path, 1, ProcessLookupError, route="continue_load")
                mocked.assert_called_once()
                if premature:
                    self.assertIsNone(rows)
                    self.assertEqual(reason, "native_input_unexpected_prior_event")
                else:
                    self.assertIsNone(reason)
                    self.assertEqual([(r["event"], r["fields"]["scene"]) for r in rows],
                                     [("scene.ready", "title"), ("scene.ready", "load")])

    def test_config_requires_owned_title_and_its_normal_click(self):
        path = Path("fixture") / "yosuga.exe"
        for early, marker, wanted in (
            (True, "config", "native_input_unexpected_prior_event"),
            (False, "new_game", "inline_message_unavailable"),
            (False, "config", None),
        ):
            with self.subTest(early=early, marker=marker):
                device = Mock()
                device.spawn.return_value = 123
                session = device.attach.return_value
                session.is_detached = False
                script = session.create_script.return_value
                script.exports_sync.install.return_value = True

                def send(name):
                    script.on.call_args.args[1]({"type": "send", "payload": name}, None)

                def resume(_):
                    send("title")
                    if early:
                        send(marker)

                def tap(pid, *, size, point, before_press):
                    self.assertEqual((pid, size, point), (123, (800, 600), (401, 398)))
                    if not before_press():
                        return "native_input_unexpected_prior_event"
                    send(marker)
                    return None

                device.resume.side_effect = resume
                with patch.object(inline, "tap_owned_client", side_effect=tap) as mocked:
                    rows, reason = inline._owned(device, path.parent, path, 1, ProcessLookupError, route="config")
                mocked.assert_called_once()
                rules = json.loads(inline.RULES.read_text())
                script.exports_sync.install.assert_called_once_with(str(path), [rules[0], rules[2]])
                self.assertEqual(reason, wanted)
                if wanted:
                    self.assertIsNone(rows)
                else:
                    self.assertEqual([r["fields"] for r in rows], [{"scene":"title"}, {"scene":"config"}])

    def test_config_return_requires_new_owned_input_and_post_cancel_title(self):
        for mode, wanted in (("valid", None), ("early", "native_input_unexpected_prior_event"),
                             ("stale_marker", "inline_message_unavailable"),
                             ("lost_window", "native_input_foreground_refused"),
                             ("no_return", "inline_route_timeout"),
                             ("wrong_action", "inline_message_unavailable")):
            with self.subTest(mode=mode):
                path = Path("fixture") / "yosuga.exe"
                device = Mock()
                device.spawn.return_value = 123
                session = device.attach.return_value
                session.is_detached = False
                script = session.create_script.return_value
                script.exports_sync.install.return_value = True

                def send(name):
                    script.on.call_args.args[1]({"type": "send", "payload": name}, None)

                def tap(pid, *, size, point, before_press, recheck, expected_window):
                    self.assertEqual((pid, size, point, recheck, expected_window),
                                     (123, (800, 600), (401, 398), True, 91))
                    self.assertTrue(before_press())
                    send("config")
                    if mode == "early":
                        send("title_return")
                    return None

                def escape(pid, *, window, before_press):
                    self.assertEqual((pid, window), (123, 91))
                    if mode == "early":
                        self.assertFalse(before_press())
                        return "native_input_unexpected_prior_event"
                    if mode == "lost_window":
                        return "native_input_foreground_refused"
                    self.assertTrue(before_press())
                    if mode == "valid":
                        send("title_return")
                    if mode == "stale_marker":
                        send("title")
                    if mode == "wrong_action":
                        send("config")
                    return None

                device.resume.side_effect = lambda _: send("title")
                with patch.object(inline, "foreground_owned_client", return_value=91), \
                        patch.object(inline, "tap_owned_client", side_effect=tap) as click, \
                        patch.object(inline, "tap_owned_escape", side_effect=escape) as cancel:
                    rows, reason = inline._owned(device, path.parent, path, .03, ProcessLookupError,
                                                 route="config_return")
                click.assert_called_once()
                cancel.assert_called_once()
                self.assertEqual(reason, wanted)
                if wanted:
                    self.assertIsNone(rows)
                else:
                    self.assertEqual([(r["event"], r["fields"]["scene"]) for r in rows],
                                     [("scene.ready", "title"), ("scene.ready", "config"),
                                      ("scene.reentered", "title")])

    def test_config_bgm_requires_owned_rail_click_and_typed_receipt(self):
        movement = {"marker": "bgm_submitted", "step": 60}
        for name, payload, want in (
            ("measured", movement, None),
            ("zero", dict(movement, step=0), None),
            ("max", dict(movement, step=256), None),
            ("early", movement, "native_input_unexpected_prior_event"),
            ("focus_lost", movement, "native_input_foreground_refused"),
            ("absent", None, "inline_bgm_command_timeout"),
            ("command_only", None, "inline_bgm_call_timeout"),
            ("scalar_only", movement, "inline_bgm_submission_without_command"),
            ("thumb", movement, "inline_bgm_thumb_release"),
            ("drag", movement, "inline_bgm_not_rail_action"),
            ("duplicate", movement, "inline_bgm_command_duplicate"),
            ("invalid_command", movement, "inline_bgm_command_invalid"),
            ("early_command", movement, "native_input_unexpected_prior_event"),
            ("typed_content_missing", "bgm_submitted", "inline_message_unavailable"),
            ("boolean", dict(movement, step=True), "inline_message_unavailable"),
            ("negative", dict(movement, step=-1), "inline_message_unavailable"),
            ("over_max", dict(movement, step=257), "inline_message_unavailable"),
            ("not_integral", dict(movement, step=60.0), "inline_message_unavailable"),
            ("wrong_marker", dict(movement, marker="config"), "inline_message_unavailable"),
            ("extra_fields", dict(movement, extra="untrusted"), "inline_message_unavailable"),
            ("command_unavailable", "bgm_command_context_unavailable", "inline_bgm_command_context_unavailable"),
            ("unavailable", "context_unavailable", "inline_context_unavailable"),
        ):
            with self.subTest(name=name):
                exe = Path("fixture") / "yosuga.exe"
                device = Mock()
                device.spawn.return_value = 123
                session = device.attach.return_value
                session.is_detached = False
                script = session.create_script.return_value
                script.exports_sync.install.return_value = True
                pressed = []

                def send(value):
                    script.on.call_args.args[1]({"type": "send", "payload": value}, None)

                def tap(pid, *, size, point, before_press, recheck, expected_window):
                    self.assertEqual((pid, size, recheck, expected_window), (123, (800, 600), True, 91))
                    pressed.append(point)
                    if len(pressed) == 1:
                        self.assertTrue(before_press())
                        send("config")
                        if name == "early":
                            send(payload)
                        if name == "early_command":
                            send({"marker": "bgm_command", "notification": 3})
                        return None
                    if name in ("early", "early_command"):
                        self.assertFalse(before_press())
                        return "native_input_unexpected_prior_event"
                    if name == "focus_lost":
                        return "native_input_foreground_refused"
                    self.assertTrue(before_press())
                    if name in ("measured", "zero", "max", "command_only",
                                "thumb", "drag", "duplicate", "invalid_command"):
                        action = 5 if name == "thumb" else 4 if name == "drag" else 3
                        receipt = {"marker": "bgm_command", "notification": action}
                        if name == "invalid_command":
                            receipt["notification"] = True
                        send(receipt)
                        if name == "duplicate":
                            send(receipt)
                    if payload is not None:
                        send(payload)
                    return None

                device.resume.side_effect = lambda _: send("title")
                with patch.object(inline, "foreground_owned_client", return_value=91), \
                        patch.object(inline, "tap_owned_client", side_effect=tap), \
                        patch.object(inline, "tap_owned_escape") as escape:
                    rows, reason = inline._owned(device, exe.parent, exe, .03, ProcessLookupError,
                                                 route="config_bgm")
                self.assertEqual(pressed, [(401, 398), (446, 113)])
                escape.assert_not_called()
                self.assertEqual(reason, want)
                if want:
                    self.assertIsNone(rows)
                else:
                    self.assertEqual([(row["event"], row["fields"]) for row in rows], [
                        ("scene.ready", {"scene": "title"}), ("scene.ready", {"scene": "config"}),
                        ("setting.submitted", {"name": "bgm", "step": payload["step"]})])

    def test_escape_submits_only_the_fixed_pair_and_releases_after_focus_loss(self):
        for mode in ("normal", "focus_lost", "arm_refused", "moved_before_press", "wrong_dimensions"):
            with self.subTest(mode=mode):
                api = Mock()
                api.GetForegroundWindow.return_value = 91
                api.IsWindowVisible.return_value = 1
                seen = []

                def owner(_window, result):
                    result._obj.value = 123
                    return 1

                def rect(_window, result):
                    result._obj.right = 799 if mode == "wrong_dimensions" else 800
                    result._obj.bottom = 600
                    return 1

                def send(count, event, size):
                    key = C.cast(event, C.POINTER(_KeyInput)).contents
                    self.assertEqual((count, size, key.type, key.payload.key.vk),
                                     (1, C.sizeof(_KeyInput), 1, 0x1b))
                    seen.append(key.payload.key.flags)
                    return 1

                def arm():
                    if mode == "moved_before_press":
                        api.GetForegroundWindow.return_value = 17
                    return mode != "arm_refused"

                def wait(_seconds):
                    if mode == "focus_lost":
                        api.GetForegroundWindow.return_value = 17

                api.GetWindowThreadProcessId.side_effect = owner
                api.GetClientRect.side_effect = rect
                api.SendInput.side_effect = send
                self.assertEqual(tap_owned_escape(123, window=91, before_press=arm, api=api, wait=wait), {
                    "normal": None, "focus_lost": "native_input_up_unverified",
                    "arm_refused": "native_input_unexpected_prior_event",
                    "moved_before_press": "native_input_foreground_refused",
                    "wrong_dimensions": "native_input_foreground_refused",
                }[mode])
                self.assertEqual(seen, [0, 2] if mode in ("normal", "focus_lost") else [])

    def test_config_return_profile_keeps_return_separate_from_first_title(self):
        profile_path = inline.PROFILES / inline.ROUTES["config_return"][0]
        with profile_path.open("rb") as f:
            profile = load_profile(f)
        original = [normalize_state(profile, "left", {
            "event": "entis.marker", "t_us": i, "fields": {"name": marker}
        }) for i, marker in enumerate(("title", "config", "title_return"))]

        def tape(side, rows):
            header = {"schema": 1, "status": "ready", **profile[side]}
            return io.BytesIO(("\n".join(map(json.dumps, (header, *rows, {"end": True}))) + "\n").encode())

        for right, status in ((original, "pass"), (original[:2], "diff"),
                              ([*original[:2], dict(original[0], t_us=2)], "diff"),
                              ([*original, dict(original[2], t_us=3)], "diff")):
            self.assertEqual(compare(profile, tape("left", original), tape("right", right))["status"], status)


if __name__ == "__main__":
    unittest.main()
