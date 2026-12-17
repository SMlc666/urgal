import json
from pathlib import Path
import shutil
import subprocess
import unittest
from unittest.mock import Mock, patch

from native import windows_yosuga_inline as inline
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
        readU32: () => read(4).readUInt32LE(),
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
            hooks.get(0x45bcc0).onEnter.call({returnAddress: ptr(step.caller), context: {edi: ptr(step.ctx)}});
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


if __name__ == "__main__":
    unittest.main()
