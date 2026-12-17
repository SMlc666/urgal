import io
import json
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from bind_hy_letter_profile import bind_port_tree
from compare import load_profile, read_trace, Refused
from native import hy_sr_codepage as compat

FIXTURE = r"""
const fs = require('fs'), vm = require('vm'), assert = require('node:assert/strict');
const source = fs.readFileSync(process.argv[1], 'utf8');
const BASE = 0x400000, START = 0x526e43, THUNK = 0x57c030, RETURN = 0x526e4a;
const start = [0x6a, 0x2a, 0xe8, 0xe6, 0x51, 0x05, 0x00, 0x85, 0xc0, 0x0f, 0x95, 0xc3, 0x88, 0x5e, 0x08];
const thunk = [0xff, 0x25, 0x44, 0x6d, 0x60, 0x00];
const ranges = [0x81, 0x9f, 0xe0, 0xfc, 0, 0, 0, 0, 0, 0, 0, 0];

function run(options = {}) {
    let listener, execution, apiCalls = 0, apiLookups = 0, address = 0;
    const bytes = new Uint8Array(192), view = new DataView(bytes.buffer);
    function memory(offset) {
        return {readU32: () => view.getUint32(offset, true), readU16: () => view.getUint16(offset, true),
                writeByteArray: data => bytes.set(data, offset), add: length => memory(offset + length),
                readByteArray: length => bytes.slice(offset, offset + length).buffer, offset};
    }
    const APIs = {
        GetACP() { apiCalls++; return options.acp ?? 932; },
        GetCPInfo(page, out) {
            assert.equal(page, 0);
            view.setUint32(out.offset, options.max ?? 2, true);
            bytes.set(options.ranges ?? ranges, out.offset + 6);
            return options.cpInfo ?? 1;
        },
        MultiByteToWideChar(page, flags, input, n, output, max) {
            assert.deepEqual([page, flags, n, max], [0, 8, 2, 2]);
            assert.equal(bytes[input.offset], 0x82);
            execution.lastError = 37;
            if (bytes[input.offset + 1] === 0x20)
                return options.acceptInvalid ? 1 : 0;
            assert.equal(bytes[input.offset + 1], 0xa0);
            view.setUint16(output.offset, options.decoded ?? 0x3042, true);
            return 1;
        }
    };
    const context = {
        rpc: {},
        Process: {platform: options.platform ?? 'windows', arch: options.arch ?? 'ia32',
                  mainModule: {base: {toUInt32: () => options.base ?? BASE},
                    size: options.size ?? 0x251000, path: options.path ?? 'C:/owned/SR.exe'},
                  getModuleByName(name) {
                      assert.equal(name, 'kernel32.dll');
                      apiLookups++;
                      if (options.noRuntimeExports) throw Error('not loaded');
                      return {getExportByName: name => APIs[name]};
                  }},
        NativeFunction: function(fn, ret, args, call) {
            assert.equal(call, 'stdcall'); assert.equal(typeof fn, 'function'); return fn;
        },
        ptr(value) {
            return {value, readByteArray(size) {
                const data = (value === START ? start : value === THUNK ? thunk : []).slice();
                if (value === options.changedSite) data[0] ^= 1;
                assert.equal(size, data.length);
                return Uint8Array.from(data).buffer;
            }};
        },
        Memory: {alloc(n) { const result = memory(address); address += n; return result; }},
        Interceptor: {attach(p, hooks) { assert.equal(p.value, THUNK); listener = hooks; return {}; },
                      flush() {}}
    };
    vm.runInNewContext(source, context);
    const rpc = context.rpc.exports;
    const installed = rpc.install(options.expected ?? 'C:/owned/SR.exe');
    return {installed, attached: () => !!listener, apiCalls: () => apiCalls, apiLookups: () => apiLookups, receipt: () => rpc.receipt(),
            call(ret, caller = RETURN, metric = 42) {
                execution = {returnAddress: {toUInt32: () => caller}, lastError: 123};
                listener.onEnter.call(execution, [{toInt32: () => metric}]);
                listener.onLeave.call(execution, {
                    toInt32: () => ret, replace(v) { ret = v; }
                });
                assert.equal(execution.lastError, 123);
                return ret;
            }};
}

for (const bad of [{platform:'linux'}, {arch:'x64'}, {base:BASE+1}, {size:7},
                   {path:'C:/other/SR.exe'}, {expected:42}, {changedSite:START}, {changedSite:THUNK}]) {
    const session = run(bad);
    assert.equal(session.installed, false);
    assert.equal(session.attached(), false);
}
const passed = run();
assert.equal(passed.installed, true);
assert.equal(passed.receipt(), 'unavailable');
assert.equal(passed.call(0, RETURN + 1), 0);
assert.equal(passed.call(0, 0x526e48), 0); // Inside the CALL immediate.
assert.equal(passed.call(0, RETURN, 41), 0);
assert.equal(passed.apiCalls(), 0);
assert.equal(passed.apiLookups(), 0);
assert.equal(passed.call(7), 7);
assert.equal(passed.receipt(), 'metric_unchanged');
assert.equal(passed.call(0), 1);
assert.equal(passed.call(0), 1); // Same owned RTL reinit works without changing state.
assert.equal(passed.receipt(), 'adapter_applied');
assert.equal(passed.apiLookups(), 1);
assert.equal(passed.call(4), 4);
assert.equal(passed.call(0, RETURN + 1), 0);
for (const invalid of [{acp:1252}, {acp:65001}, {max:1}, {ranges:new Array(12).fill(0)},
                       {ranges:[0x81, 0x9f, 0xe0, 0xfa, 0, 0, 0, 0, 0, 0, 0, 0]},
                       {cpInfo:0}, {noRuntimeExports:true}, {decoded:0xfffd}, {acceptInvalid:true}]) {
    const session = run(invalid);
    assert.equal(session.call(0), 0);
    assert.equal(session.receipt(), 'unavailable');
}
"""


class HyCodepageExperiment(unittest.TestCase):
    @unittest.skipUnless(shutil.which("node"), "requires Node for the generated Frida API fixture")
    def test_exact_owned_legacy_gate_only(self):
        subprocess.run(["node", "-e", FIXTURE, str(compat.SCRIPT)], timeout=10, check=True)

    def test_sidecar_is_explicit_exact_and_created_exclusively(self):
        with tempfile.TemporaryDirectory() as directory:
            game = Path(directory).resolve()
            path = game / compat.SIDECAR
            self.assertTrue(compat.verify_manifest(game, False))
            self.assertFalse(compat.verify_manifest(game, True))
            compat.stage_manifest(game)
            self.assertFalse(compat.verify_manifest(game, False))
            self.assertTrue(compat.verify_manifest(game, True))
            with self.assertRaises(FileExistsError):
                compat.stage_manifest(game)
            path.write_bytes(compat.MANIFEST.replace(b"ja-JP", b"en-US"))
            self.assertFalse(compat.verify_manifest(game, True))

    def test_adapted_trace_cannot_be_replayed_as_stock(self):
        tree = "1" * 40
        with self.assertRaises(ValueError):
            bind_port_tree(tree, adapted=True)
        stock = load_profile(io.BytesIO(json.dumps(bind_port_tree(tree, advance=True)).encode()))
        adapted = load_profile(io.BytesIO(json.dumps(bind_port_tree(tree, advance=True, adapted=True)).encode()))
        self.assertNotEqual(stock["id"], adapted["id"])
        for profile, other in ((stock, adapted), (adapted, stock)):
            blob = (json.dumps({"schema": 1, **profile["left"], "status": "ready"}) + '\n{"end":true}\n').encode()
            self.assertEqual(read_trace(profile, "left", io.BytesIO(blob)), [])
            with self.assertRaisesRegex(Refused, "unsupported_adapter"):
                read_trace(other, "left", io.BytesIO(blob))
