import json
from pathlib import Path
import shutil
import subprocess
import unittest
from unittest.mock import Mock

from native import windows_yosuga_inline as inline
from test_entis_yosuga_native import _Snapshot


# Run the exact production JS with a synthetic in-memory Frame/Context and a
# minimal Gum API fixture. This doesn't claim Prologue relocation or WOW64.
_GUM_FIXTURE = r"""
const fs = require('fs'), vm = require('vm');
const input = JSON.parse(fs.readFileSync(0, 'utf8'));
const mem = new Map(input.mem.flatMap(([start, bytes]) => bytes.map((b, i) => [start + i, b])));
const output = { messages: [], installs: [] };
let callback;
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
            output.installs.push(site.toUInt32());
            callback = listener.onEnter;
            return {};
        },
        flush() {}
    }
};
vm.runInNewContext(fs.readFileSync(process.argv[1], 'utf8'), scope);
output.ready = scope.rpc.exports.install(input.wrongPath ? 'C:\\Other\\yosuga.exe' : path);
if (output.ready) {
    for (const status of input.callers) {
        callback.call({returnAddress: ptr(status), context: {edi: ptr(input.ctx)}});
    }
}
console.log(JSON.stringify(output));
"""


class YosugaInlineTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("node"), "Node required for generated Gum fixture")
    def test_in_process_checks(self):
        def run(snapshot, *, patch=False, arch="ia32", callers=None, wrong_path=False):
            site = 0x45BCC0
            snapshot.mem[site] = bytes.fromhex("518b4424108b54240c" if not patch else "cc8b4424108b54240c")
            callers = callers or [0x448615, 0x448615]
            sample = dict(mem=[(k, list(v)) for k, v in snapshot.mem.items()],
                          arch=arch, ctx=snapshot.edi, callers=callers, wrongPath=wrong_path)
            out = subprocess.run(["node", "-e", _GUM_FIXTURE, str(inline.SCRIPT)],
                                 input=json.dumps(sample), text=True, capture_output=True, check=True)
            return json.loads(out.stdout)

        good = _Snapshot()
        self.assertEqual(run(good, callers=[0x448FF0, 0x4485D5, 0x448615]),
                         dict(ready=True, installs=[0x45BCC0], messages=["title"]))
        for continuation in (0x14C9D, 0x16EE8, 0x29968, 0x37622):
            with self.subTest(continuation=hex(continuation)):
                s = _Snapshot()
                s.words(s.saved + 0x1C, continuation)
                self.assertIsNone(s.observe())
                self.assertEqual(run(s)["messages"], [])
        self.assertEqual(run(_Snapshot(), callers=[0x448FF0])["messages"], [])
        invalid = _Snapshot()
        invalid.words(invalid.frame + 0x3C, 0)
        self.assertEqual(run(invalid)["messages"], ["context_unavailable"])
        invalid = _Snapshot()
        del invalid.mem[invalid.image + 0x27011]
        self.assertEqual(run(invalid)["messages"], ["context_unavailable"])
        for control in (dict(patch=True), dict(wrong_path=True), dict(arch="x64")):
            self.assertEqual(run(_Snapshot(), **control), dict(ready=False, installs=[], messages=[]))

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
                script.exports_sync.install.assert_called_once_with(str(path))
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


if __name__ == "__main__":
    unittest.main()
