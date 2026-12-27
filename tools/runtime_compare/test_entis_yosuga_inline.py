import base64
from contextlib import contextmanager
import os
import json
from pathlib import Path
import sys
import shutil
import subprocess
import struct
import unittest
from unittest.mock import Mock, patch

from native import windows_yosuga_inline as inline
from native.windows_yosuga_cancel import (_KeyInput, tap_owned_escape, tap_owned_story_key,
                                           tap_owned_navigation_key, navigation_virtual_key)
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
        if (input.watchInput && address < 0x827e8 && address + count > 0x827d8)
            (output.inputReads ??= []).push([address, count]);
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
            const address = typeof site === "string" ? site : site.toUInt32();
            output.installs.push(address);
            if ((input.failSecond && output.installs.length === 2) || input.failInstall === output.installs.length)
                throw new Error();
            hooks.set(address, listener);
            return {detach: () => {
                if (!hooks.has(address)) throw new Error('duplicate detach');
                output.detached.push(address);
                hooks.delete(address);
                if (input.failDetach === address) throw new Error('fixture detach failure');
            }};
        },
        flush() {}
    }
};
let activeInvocation, currentThread = 456, now = 0, user32, moduleObserver;
scope.Date = {now: () => now};
if (input.nativeEntry) {
    let sample = -1;
    output.winCalls = [];
    output.lastErrors = [];
    const module = (name, base, path) => ({name, base: ptr(base), path, getExportByName: fn => name + ':' + fn});
    user32 = input.nativeEntry.lateUser32 ? null : module('user32.dll', 0x74000000, 'C:/Windows/System32/user32.dll');
    Object.assign(scope.Process, {
        id: 123, getCurrentThreadId: () => currentThread, getModuleByName: lib => {
            if (lib === 'user32.dll') { if (!user32) throw Error('not loaded'); return user32; }
            return module(lib, 0x75000000, 'C:/Windows/System32/' + lib);
        },
        attachModuleObserver(callback) {
            output.moduleObservers = (output.moduleObservers ?? 0) + 1;
            moduleObserver = {callback, module, detach() {
                output.moduleObserverDetached = (output.moduleObserverDetached ?? 0) + 1;
                moduleObserver = null;
                if (input.nativeEntry.failModuleDetach) throw new Error('fixture module detach failure');
            }};
            return moduleObserver;
        }
    });
    scope.Memory = {alloc(size) {
        const words = new Uint32Array(size / 4);
        const ptrAt = i => ({
            readU32: () => words[i], writeU32: x => { words[i] = x; }, add: byte => ptrAt(i + byte / 4),
        });
        return ptrAt(0);
    }};
    scope.NativeFunction = function (symbol, _ret, _args, options) {
        if (options?.abi !== 'stdcall' || options?.traps !== 'none') throw Error('native ABI');
        const [lib, fn] = symbol.split(':');
        if (lib !== (fn === 'VirtualQuery' ? 'kernel32.dll' : 'user32.dll')) throw Error('unexpected module');
        return (...args) => {
            output.winCalls.push(fn);
            activeInvocation.lastError = 99;
            if (fn === 'GetForegroundWindow') sample++;
            const s = input.nativeEntry.samples?.[sample] ?? {};
            if (fn === 'GetForegroundWindow') return ptr(s.window ?? 91);
            if (args[0]?.toUInt32() !== 91 && fn !== 'VirtualQuery') throw Error('foreign handle queried');
            if (fn === 'GetWindowThreadProcessId') {
                args[1].writeU32(s.pid ?? 123);
                return s.creator ?? 456;
            }
            if (fn === 'GetAncestor') return ptr((args[1] === 2 ? s.root : s.rootOwner) ?? 91);
            if (fn === 'IsWindowUnicode') return s.ansi ? 0 : 1;
            if (fn === 'GetClassLongW' || fn === 'GetClassLongA') {
                if (fn.endsWith('A') !== !!s.ansi) throw Error('wrong A/W');
                return args[1] === -32 ? s.atom ?? 274 : s.class ?? 0x420000;
            }
            if (fn === 'GetWindowLongW' || fn === 'GetWindowLongA') {
                if (fn.endsWith('A') !== !!s.ansi || args[1] !== -4) throw Error('wrong A/W or index');
                return s.current ?? 0x420000;
            }
            if (fn === 'VirtualQuery' && args[0].toUInt32() >= 0x400000 &&
                args[0].toUInt32() < 0x5d0000 && args[2] === 28) {
                args[1].add(4).writeU32(s.imageBase ?? 0x400000);
                args[1].add(16).writeU32(0x1000);
                args[1].add(20).writeU32(s.protect ?? 0x20);
                args[1].add(24).writeU32(0x1000000);
                if (input.nativeEntry.afterMapping) load(input.nativeEntry.afterMapping);
                return s.querySize ?? 28;
            }
            throw Error('unexpected native call');
        };
    };
}
function leave(listener, invocation, result) {
    activeInvocation = invocation;
    listener.onLeave.call(invocation, ptr(result));
    if (input.nativeEntry) output.lastErrors.push(invocation.lastError);
    activeInvocation = null;
}
load(input.siteBytes);
vm.runInNewContext(fs.readFileSync(process.argv[1], 'utf8'), scope);
output.ready = scope.rpc.exports.install(input.wrongPath ? 'C:\\Other\\yosuga.exe' : path,
                                         input.rules, input.diagnostic);
if (output.ready) {
    let deferred = null, deferredCallback = null;
    for (const step of input.steps) {
        currentThread = step.thread ?? 456;
        if (step.advanceMs !== undefined) { now += step.advanceMs; continue; }
        if (step.unloadUser32) { user32 = null; continue; }
        if (step.loadModule) {
            const m = step.loadModule;
            // An observed foreign/incorrect module must not replace the actual named module.
            const incoming = moduleObserver?.module(m.name ?? 'user32.dll', m.base ?? 0x74000000,
                                                   m.path ?? 'C:/Windows/System32/user32.dll');
            if (m.real) user32 = incoming ?? {...user32, base: ptr(m.base ?? 0x74100000)};
            if (incoming) moduleObserver?.callback.onAdded(incoming);
            continue;
        }
        if (step.register) {
            const r = step.register, extended = r.extended ?? true, offset = extended ? 4 : 0;
            const words = Buffer.alloc(extended ? 48 : 40);
            if (extended) words.writeUInt32LE(r.size ?? 48);
            words.writeUInt32LE(r.proc ?? 0x420000, offset + 4);
            words.writeUInt32LE(r.instance ?? 0x400000, offset + 16);
            load([[0x90000, [...words]]]);
            const hook = hooks.get('user32.dll:RegisterClass' + (extended ? 'Ex' : '') + (r.ansi ? 'A' : 'W'));
            if (!hook) continue;
            const invocation = {lastError: 171};
            hook.onEnter.call(invocation, [ptr(0x90000)]);
            if (r.changed) load([]);
            leave(hook, invocation, r.atom ?? 274);
            continue;
        }
        if (step.unregister) {
            leave(hooks.get('user32.dll:UnregisterClass' + (step.ansi ? 'A' : 'W')), {lastError: 171}, step.result ?? 1);
            continue;
        }
        if (step.callback) {
            const a = step.callback, listener = hooks.get(a.address ?? 0x420000);
            if (!listener) continue;
            const invocation = {lastError: 171};
            activeInvocation = invocation;
            listener.onEnter.call(invocation, [ptr(a.window ?? 91), ptr(a.message ?? 0x113), ptr(0), ptr(a.param ?? 0)]);
            output.lastErrors.push(invocation.lastError);
            activeInvocation = null;
            if (a.defer) deferredCallback = {listener, invocation};
            else leave(listener, invocation, 0);
            continue;
        }
        if (step.closeCallback) {
            leave(deferredCallback.listener, deferredCallback.invocation, 0);
            deferredCallback = null;
            continue;
        }
        if (step.phase !== undefined) {
            (output.phases ??= []).push(scope.rpc.exports.accessibilityphase(step.phase, step.expectedWindow));
            continue;
        }
        if (step.requestWindow !== undefined) {
            (output.requests ??= []).push(scope.rpc.exports.requesttitlewindowentry(step.requestWindow));
            continue;
        }
        load(step.mem);
        if (step.closeDeferred !== undefined) {
            leave(hooks.get(0x45bcc0), deferred, step.closeDeferred);
            deferred = null;
            continue;
        }
        if (step.family === 'script.call') {
            hooks.get(0x41aa50).call({context: {eax: ptr(step.entry), ebp: ptr(step.ctx)}});
        } else {
            const listener = hooks.get(0x45bcc0);
            const invocation = {lastError: 171, returnAddress: ptr(step.caller), context: {edi: ptr(step.ctx),
                ecx: ptr(step.window ?? 0x50100), esp: ptr(step.esp ?? 0x70000)}};
            listener.onEnter.call(invocation);
            if (step.defer) deferred = invocation;
            if (step.leaveMem !== undefined) load(step.leaveMem);
            if (step.retval !== undefined) leave(listener, invocation, step.retval);
        }
    }
}
console.log(JSON.stringify(output));
"""


class YosugaInlineTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("node"), "Node required for generated Gum fixture")
    def test_first_dialogue_poll_requires_owned_fresh_reveal(self):
        definitions = json.loads(inline.SCRIPT.with_name("entis_yosuga_family_rules.json").read_text())
        ready = {"family": "window.poll", "marker": "dialogue_ready",
                 "where": {"continuation": 0x14C9D, "value": "dialogue_ready"}}
        route = definitions[:2] + [ready]
        sites = [[0x45BCC0, list(bytes.fromhex("518b4424108b54240c"))],
                 [0x41AA50, list(bytes.fromhex("8b456485c0760f"))]]

        def step(s, *, window=0x50100, **kw):
            return dict(ctx=s.edi, caller=0x448615, window=window,
                        mem=[[a, list(v)] for a, v in s.mem.items()], **kw)

        def script_call_bytes(name, argc):
            return bytes((8, 5)) + struct.pack("<II", argc, len(name)) + name.encode("utf-16le")

        def starting(resume=0x251EB, *, wrong_start=False):
            s = _Snapshot()
            s.words(s.edi + 0xBC, 0x8F83)
            s.words(s.values + 32, s.saved)
            s.words(s.saved + 0x1C, resume)
            if not wrong_start:
                s.mem[s.image + 0x251C9] = script_call_bytes("ScenarioLoop", 1)
            return step(s, family="script.call", entry=0x8F83)

        def poll(blink=0, count=1, total=12, *, frame_move=False, wrapper_move=False,
                 wrong_parent=False, wrong_class=False, wrong_child=False, wrong_native=False,
                 wrong_continuation=False, wrong_tag=False, window=0x50100, aliases=False,
                 wrong_formal=False, scenario_move=False, input_buffer=None):
            s = _Snapshot()
            def wide(where, name):
                raw = name.encode("utf-16le")
                buffer = where + 0x20000
                s.words(where, 0x529518, buffer, len(name), len(name))
                s.mem[buffer] = raw

            def field(where, name, value):
                wide(where, name)
                s.words(where + 0x10, value)

            def cls(addr, name, ary, fields):
                s.words(addr, 0x52CB58, 0)
                wide(addr + 0x50, name)
                s.words(addr + 0x20, ary, len(fields))
                s.words(ary, *fields)

            def ref(where, obj):
                s.words(where, 0x529C68, 1)
                s.words(where + 0x1C, obj)
                return where

            s.words(s.edi + 0x30, s.values, 26)
            wrapper = 0x20A00 if wrapper_move else s.frame
            s.words(s.frames + 12, wrapper)
            s.words(wrapper, 0x52CC54)
            s.words(wrapper + 0x3C, 24)
            s.words(s.values + 23 * 4, s.saved)
            cont = 0x37622 if wrong_continuation else 0x14C9D
            s.words(s.saved + 0x1C, cont)
            s.mem[s.image + cont - 30] = s.mem[s.image + 0x27011]
            owner = 0x20900 if frame_move else 0x20700
            for i, (address, boundary, resume, name) in enumerate([
                (0x20800 if scenario_move else 0x20500, 3, 0x91FF, "sc00_Z000"),
                (0x20600, 6, 0xBB55AB if wrong_parent else 0xBB55AA, "Hitret"),
                (owner, 11, 0x28345, "AdvScreen::hitret"),
            ]):
                s.words(s.frames + 4 * i, address)
                s.words(address, 0x52CC54)
                wide(address + 0x2C, name)
                s.words(address + 0x3C, boundary)
                saved = s.saved + 0x100 * (i + 1)
                s.words(s.values + (boundary - 1) * 4, saved)
                s.words(saved, 0x529DA0, 4)
                s.words(saved + 0x1C, resume)

            s.words(owner + 4, 0x32000, 3)
            s.words(0x32000, 0x32100)
            wide(0x32100, "other" if wrong_formal else "this")
            adv, message, glyphs = 0x80000, 0x81000, 0x82000
            if wrong_child:
                message += 0x4000
            cls(adv, "OtherScreen" if wrong_class else "AdvScreen", 0x88000, [0x88600])
            cls(message, "MessageFrame", 0x88010, [0x88700, 0x88800])
            s.words(s.values + 11 * 4, ref(0x88200, adv) if aliases else adv)
            field(0x88600, "msgFrame", ref(0x88300, message) if aliases else message)
            field(0x88700, "isShowBlinkHit", 0x88900)
            field(0x88800, "msprMess", ref(0x88400, glyphs) if aliases else glyphs)
            s.words(glyphs, 0x52BE20 if wrong_native else 0x52C5A8, 0)
            s.words(glyphs + 0x738, total)
            s.words(glyphs + 0x74C, count)
            if input_buffer is not None:
                # The embedded header exists, but no UTF-16 payload is mapped.
                s.words(glyphs + 0x7D8, *input_buffer)
            s.words(0x88900, 0x529DA0, 5 if wrong_tag else 4)
            s.words(0x88900 + 0x1C, blink)
            return step(s, window=window)

        def commit(entry, resume, name=None, roles=(), *, frame=0x20500,
                   owner="sc00_Z000", parent=0x91FF, wrong_tag=False, wrong_call=False):
            s = _Snapshot()
            s.words(s.edi + 0xBC, entry)
            s.words(s.edi + 0x30, s.values, 8)
            s.words(s.edi + 0x60, s.frames, 1)
            s.words(s.frames, frame)
            s.words(frame, 0x52CC54)
            s.words(frame + 0x3C, 3)
            s.words(frame + 0x2C, 0x529518, 0xA0000, len(owner), len(owner))
            s.mem[0xA0000] = owner.encode("utf-16le")
            s.words(s.values + 8, 0x30500)
            s.words(0x30500, 0x529DA0, 4)
            s.words(0x30500 + 0x1C, parent)
            s.words(s.values + 28, s.saved)
            s.words(s.saved + 0x1C, resume)
            if name:
                authored = script_call_bytes(name, len(roles))
                s.mem[s.image + resume - len(authored)] = authored[:1] + bytes([2]) + authored[2:] if wrong_call else authored
            for i, role in enumerate(roles):
                value = 0x80200 + 0x100 * i
                s.words(s.values + (7 - len(roles) + i) * 4, value)
                if role == "id":
                    s.words(value, 0x529DA0, 4)
                    s.words(value + 0x1C, 1)
                else:
                    units = int(role == "present")
                    s.words(value, 0x529B30, 4 if wrong_tag else 6)
                    # No payload bytes exist in this fixture: the observer may not read them.
                    s.words(value + 0x1C, 0x529518, 0xA2000 if units else 0, units, units)
            return step(s, family="script.call", entry=entry)

        def run(*events, selected=route):
            wire = dict(rules=selected, arch="ia32", siteBytes=sites, steps=list(events), watchInput=True)
            out = subprocess.run(["node", "-e", _GUM_FIXTURE, str(inline.SCRIPT)],
                                 input=json.dumps(wire), text=True, capture_output=True, check=True)
            result = json.loads(out.stdout)
            result["probes"] = []
            semantic = []
            for message in result["messages"]:
                if isinstance(message, dict):
                    self.assertEqual(set(message), {"dialogue_probe"})
                    self.assertIs(type(message["dialogue_probe"]), str)
                    result["probes"].append(message["dialogue_probe"])
                else:
                    semantic.append(message)
            result["messages"] = semantic
            return result

        title = step(_Snapshot())
        start = starting()
        early, settled = poll(), poll(0xFFFFFFFF, 12)
        # The logical wait's direct parent chain persists across two distinct
        # GetCommand invocations even when their temporary frames differ.
        for trace in [(early, settled), (early, poll(0xFFFFFFFF, 12, wrapper_move=True)),
                      (poll(aliases=True), poll(0xFFFFFFFF, 12, aliases=True)),
                      (early, poll(count=5), poll(count=12), settled, settled)]:
            result = run(title, start, *trace)
            self.assertEqual(result["installs"], [0x45BCC0, 0x41AA50])
            self.assertEqual(result["messages"], ["title", "new_game", "dialogue_ready"])
            self.assertEqual(result["probes"], ["armed"])
            self.assertNotIn("inputReads", result)
        self.assertEqual(run(title, starting(0x2525F), early, settled)["messages"], ["title"])
        self.assertEqual(run(early, settled, selected=[ready])["messages"], [])
        for trace in [(settled,), (settled, early, settled), (early,), (poll(total=0, count=1), settled),
                      (early, poll(0xFFFFFFFF, 10), settled), (early, poll(0xFFFFFFFF, 8, 8), settled),
                      (early, poll(count=4), poll(count=3), settled),
                      (early, poll(0xFFFFFFFF, 12, frame_move=True), settled),
                      (early, poll(0xFFFFFFFF, 12, frame_move=True, wrapper_move=True), settled),
                      (early, poll(0xFFFFFFFF, 12, wrong_child=True), settled),
                      (early, poll(0xFFFFFFFF, 12, window=0x50104), settled),
                      (early, poll(0xFFFFFFFF, 12, wrong_parent=True), settled),
                      (early, poll(wrong_continuation=True), settled)]:
            self.assertEqual(run(title, start, *trace)["messages"], ["title", "new_game"], trace)
        for trace, probes in (
            ((poll(wrong_continuation=True),), []),
            ((poll(wrong_parent=True), poll(wrong_parent=True)), ["owner_missing"]),
            ((poll(count=0, total=0),), ["no_active_text"]),
            ((poll(count=12), poll(count=12)), ["first_complete"]),
            ((settled, early, settled), ["first_ready"]),
            ((early, early), ["armed"]),
            ((early, poll(wrong_continuation=True), settled), ["armed", "source_retired"]),
            ((early, poll(0xFFFFFFFF, 12, wrong_parent=True), settled), ["armed", "owner_retired"]),
            ((early, poll(0xFFFFFFFF, 12, frame_move=True), settled), ["armed", "owner_retired"]),
            # Empty has priority even for the stock empty-cursor sentinel.
            # A stale latch cannot re-arm on this or a different wait owner.
            ((poll(0xFFFFFFFF, 0, 0), early, settled), ["first_latch_empty"]),
            ((poll(0xFFFFFFFF, 1, 0), poll(frame_move=True),
              poll(0xFFFFFFFF, 12, frame_move=True)), ["first_latch_empty"]),
            ((poll(0xFFFFFFFF, 3), early, settled), ["first_latch_pending"]),
            ((poll(0xFFFFFFFF, 13), early, settled), ["first_latch_overshoot"]),
            ((early, poll(0xFFFFFFFF, 8, 8), settled), ["armed", "total_retired"]),
            ((early, poll(0xFFFFFFFF, 13, 8), settled), ["armed", "total_retired"]),
            ((early, poll(count=5), poll(0xFFFFFFFF, 4), settled), ["armed", "regression_retired"]),
            ((early, poll(0xFFFFFFFF, 13), settled), ["armed", "overshoot_retired"]),
            ((early, poll(0xFFFFFFFF, 10), settled), ["armed", "early_latch_retired"]),
            ((poll(wrong_parent=True), poll(count=0, total=0), poll(count=12), early),
             ["owner_missing", "no_active_text", "first_complete", "armed"]),
        ):
            measured = run(title, start, *trace)
            self.assertEqual(measured["probes"], probes)
            self.assertEqual(measured["messages"], ["title", "new_game"])
        talk = commit(0x28234, 0xBB5515, "Talk", ("present", "empty"))
        mess = commit(0x28290, 0xBB5569, "Mess", ("present",))
        suffix = commit(0x28290, 0xBB5585, "Mess", ("present",))
        hitret = commit(0x282D6, 0xBB55AA, "Hitret", ("id",))
        empty = poll(0xFFFFFFFF, 1, 0)
        expected = ["first_latch_empty_after_authored_calls"]
        for trace in (
            (talk, mess, suffix, hitret),
            (commit(0x28000, 0xBB54EE), talk,
             commit(0x28336, 0xF650, owner="NestedHelper"), mess, suffix, hitret),
        ):
            got = run(title, start, *trace, empty)
            self.assertEqual(got["probes"], expected)
            self.assertEqual(got["messages"], ["title", "new_game"])
        self.assertEqual(run(title, start, talk, mess, suffix, hitret, early, settled)["messages"],
                         ["title", "new_game", "dialogue_ready"])
        present = (0x529518, 0xA3000, 42, 64)
        for header, suffix_name in (
            (present, "_input_present"),
            ((0x529518, 0, 0, 0), "_input_empty"),
            ((0x529518, 0xA3000, 0, 64), "_input_empty"),
            (None, ""),  # unreadable optional descriptor must not fail the route
            ((0x529518, 0xA3000, 42), ""),  # cut before capacity
            ((0, 0xA3000, 42, 64), ""),
            ((0x529518, 0xA3000, 65, 64), ""),
            ((0x529518, 0, 1, 64), ""),
            ((0x529518, 0, 0, 64), ""),
            ((0x529518, 0xA3001, 1, 64), ""),
            ((0x529518, 0xFFFF_FFFE, 1, 64), ""),
            ((0x529518, 0xA3000, 1, 0x10001), ""),
        ):
            latch = poll(0xFFFFFFFF, 1, 0, input_buffer=header)
            for chain, authored_name in (((), ""), ((talk, mess, suffix, hitret),
                                                         "_authored" if suffix_name else "_after_authored_calls")):
                with self.subTest(header=header, authored=bool(chain)):
                    got = run(title, start, *chain, latch, early, settled)
                    self.assertEqual(got["probes"], ["first_latch_empty" + authored_name + suffix_name])
                    self.assertEqual(got["messages"], ["title", "new_game"])
                    self.assertEqual(got["inputReads"], [[0x827D8, 16]])
        for pre_owner in (poll(0xFFFFFFFF, 1, 0, wrong_parent=True, input_buffer=present),
                          poll(0xFFFFFFFF, 1, 0, wrong_continuation=True, input_buffer=present),
                          poll(0, 1, 0, input_buffer=present),
                          poll(0xFFFFFFFF, 1, 12, input_buffer=present)):
            self.assertNotIn("inputReads", run(title, start, pre_owner))
        self.assertNotIn("inputReads", run(title, start, early,
                                         poll(0xFFFFFFFF, 1, 0, input_buffer=present)))
        self.assertNotIn("inputReads", run(title, start, poll(0xFFFFFFFF, 1, 0, input_buffer=present),
                                         selected=definitions[:2]))
        for begin, trace, latch in (
            (start, (talk, mess, suffix), empty),
            (start, (talk, suffix, mess, hitret), empty),
            (start, (talk, mess, mess, suffix, hitret), empty),
            (start, (talk, commit(0x28290, 0xBB5569, "Mess", ("present",), wrong_call=True),
                     suffix, hitret), empty),
            (start, (talk, commit(0x28290, 0xBB5569, "Mess", ("present",), wrong_tag=True),
                     suffix, hitret), empty),
            (start, (talk, commit(0x28290, 0xBB5569, "Mess", ("empty",)), suffix, hitret), empty),
            (start, (talk, commit(0x28290, 0xBB5569, "Mess", ("present",), frame=0x20800),
                     suffix, hitret), empty),
            (start, (talk, mess, suffix, hitret), poll(0xFFFFFFFF, 1, 0, scenario_move=True)),
            (start, (talk, mess, commit(0x30372, 0x2EE0F), suffix, hitret), empty),
            (start, (talk, mess, suffix, hitret, commit(0x8F83, 0x2525F)), empty),
            (starting(wrong_start=True), (talk, mess, suffix, hitret), empty),
        ):
            got = run(title, begin, *trace, latch)
            self.assertEqual(got["probes"], ["first_latch_empty"])
            self.assertEqual(got["messages"], ["title", "new_game"])
        got = run(title, commit(0x30372, 0x2EE0F), start, talk, mess, suffix, hitret, empty)
        self.assertEqual(got["probes"], ["first_latch_empty"])
        stock = run(title, start, early, settled, selected=definitions[:2])
        self.assertEqual(stock["probes"], [])
        self.assertEqual(stock["messages"], ["title", "new_game"])
        for bad in [poll(wrong_class=True), poll(wrong_native=True), poll(wrong_tag=True),
                    poll(wrong_formal=True)]:
            self.assertEqual(run(title, start, bad, settled)["messages"],
                             ["title", "new_game", "context_unavailable"])
        self.assertFalse(run(selected=[dict(ready, where={"continuation": 0x37622,
                                                          "value": "dialogue_ready"})])["ready"])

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

    @unittest.skipUnless(shutil.which("node"), "Node required for generated Gum fixture")
    def test_passive_title_command_requires_its_live_queue_and_owner(self):
        rules = json.loads(inline.RULES.read_text(encoding="utf-8"))
        sites = [[0x45BCC0, list(bytes.fromhex("518b4424108b54240c"))],
                 [0x41AA50, list(bytes.fromhex("8b456485c0760f"))]]

        def poll(*, command="ID_CONFIG", retval=0, window=0x50100, parent=0x20500,
                 frame_name="Title", resume=0x25196, caller=0x448615, ctx=None,
                 wrong_tag=False, continuation=0x2702F, next_scene=None, modal=0x20800,
                 modal_name=None, load_mode=True):
            s = _Snapshot()
            s.words(s.frames + (4 if next_scene else 8), parent)
            s.words(parent, 0x52CC54)
            s.words(parent + 0x2C, 0x529518, 0x70500, len(frame_name), len(frame_name))
            s.mem[0x70500] = frame_name.encode("utf-16le")
            s.words(parent + 0x3C, 4)
            s.words(s.values + 12, 0x30500)
            s.words(0x30500, 0x529DA0, 4)
            s.words(0x3051C, resume)
            if next_scene:
                load = next_scene == "load"
                continuation = 0x33CBA if load else 0x37622
                s.mem[s.image + continuation - 30] = s.mem[s.image + 0x27011]
                name = modal_name or ("LoadSaveWindow::run" if load else "ConfigWindow::run")
                s.words(s.frames + 8, modal)
                s.words(modal, 0x52CC54)
                s.words(modal + 0x2C, 0x529518, 0x70600, len(name), len(name))
                s.mem[0x70600] = name.encode("utf-16le")
                s.words(modal + 0x3C, 6)
                s.words(s.values + 20, 0x30600)
                s.words(0x30600, 0x529DA0, 4)
                # Load's parent continuation is source-pinned. Config only
                # checks the live modal frame's typed identity at both samples.
                s.words(0x3061C, 0x27233 if load else 0x27342)
                mode = "ffffffff" if load_mode else "00000000"
                s.mem[s.image + 0x27167] = bytes.fromhex(
                    "020004" + mode + "08020200000006000000630072006500610074006500")
                s.mem[s.image + 0x2721C] = bytes.fromhex(
                    "0201040a00000008020100000003000000720075006e00")
            s.words(s.saved + 0x1C, continuation)
            s.words(s.esp + 4, 0x70300)
            if command is not None:
                s.words(0x70300, 0x52AF20 + int(wrong_tag))
                s.words(0x70308, 0x70400, len(command))
                s.mem[0x70400] = (command + "\0").encode("utf-16le")
            step = {"ctx": s.edi if ctx is None else ctx, "caller": caller, "window": window,
                    "mem": [[address, list(data)] for address, data in s.mem.items()]}
            if retval is not None:
                step["retval"] = retval
            return step

        def run(*steps, mode="title_command", route=None):
            wire = {"siteBytes": sites, "arch": "ia32", "rules": rules[:1] if route is None else route,
                    "steps": steps}
            if mode is not None:
                wire["diagnostic"] = mode
            proc = subprocess.run(["node", "-e", _GUM_FIXTURE, str(inline.SCRIPT)],
                                  input=json.dumps(wire), text=True, capture_output=True, check=True)
            return json.loads(proc.stdout)

        idle = poll(command=None, retval=4)
        for raw, control in (("ID_CONFIG", "config"), ("ID_CONTINUE", "continue")):
            with self.subTest(control=control):
                recognized = {"marker": "title_command_seen", "control": control}
                self.assertEqual(run(idle, poll(command=raw))["messages"], ["title", recognized])
        self.assertEqual(run(idle, poll())["installs"], [0x45BCC0])
        command_seen = ["title", {"marker": "title_command_seen", "control": "config"}]
        config = poll(next_scene="config", command=None, retval=4)
        load = poll(next_scene="load", command=None, retval=4)
        for scene, ready in (("config", config), ("load", load)):
            with self.subTest(scene=scene):
                # No synthesized Config from ID_CONFIG: the next observed
                # poll may have a different typed modal but isn't an action.
                self.assertEqual(run(idle, poll(), ready, poll())["messages"],
                                 [*command_seen, {"marker": "title_command_next_poll", "scene": scene}])
        invalid_next = (
            poll(), poll(next_scene="config", window=0x50104, retval=4),
            poll(next_scene="config", parent=0x20600, retval=4),
            poll(next_scene="config", modal_name="Unrelated::run", retval=4),
            poll(next_scene="load", load_mode=False, retval=4),
            dict(config, leaveMem=poll(next_scene="config", modal=0x21200)["mem"]),
            dict(config, leaveMem=load["mem"]),
        )
        for bad in invalid_next:
            # No looking ahead to an unrelated/deeper poll to salvage a
            # candidate rejected in the same interpreter.
            self.assertEqual(run(idle, poll(), bad, config)["messages"],
                             [*command_seen, "title_command_next_scope_lost"])
        self.assertEqual(run(idle, poll(), dict(config, retval=0), config)["messages"],
                         [*command_seen, "title_command_next_busy"])
        self.assertEqual(run(idle, poll(), dict(config, ctx=0x40004))["messages"], command_seen)
        self.assertEqual(run(idle, poll(), poll(next_scene="config", retval=None))["messages"], command_seen)
        self.assertEqual(run(idle, config, poll())["messages"], ["title", "title_command_context_unavailable"])
        self.assertEqual(run(idle, poll(), mode=None)["messages"], ["title"])
        self.assertEqual(run(idle, poll(), mode=None)["installs"], [0x45BCC0, 0x41AA50])
        for mode, route in (("any_command", None), ("title_command", rules[:2]), (False, None)):
            with self.subTest(mode=mode, route=route):
                self.assertFalse(run(mode=mode, route=route)["ready"])
        self.assertEqual(run(poll(), idle, poll())["messages"], ["title", "title_command_prebaseline"])
        self.assertEqual(run(idle, poll(retval=4, wrong_tag=True))["messages"], ["title"])
        self.assertEqual(run(idle, poll(caller=0x448FF0), poll())["messages"],
                         ["title", {"marker": "title_command_seen", "control": "config"}])
        self.assertEqual(run(idle, poll(command="ID_EXITGAME"), poll())["messages"],
                         ["title", "title_command_other"])
        self.assertEqual(run(idle, poll(command="ID_HIDDEN"), poll())["messages"],
                         ["title", "title_command_other"])
        for invalid in (poll(window=0x50104), poll(parent=0x20600), poll(frame_name="Alien"),
                        poll(resume=0x27233), poll(wrong_tag=True), poll(ctx=0x40004),
                        poll(continuation=0x37622), poll(command=None),
                        dict(poll(), leaveMem=poll(parent=0x20600)["mem"])):
            with self.subTest(index=repr(invalid)[:60]):
                self.assertEqual(run(idle, invalid, poll())["messages"],
                                 ["title", "title_command_context_unavailable"])
        self.assertEqual(run(poll(retval=None), poll())["messages"],
                         ["title", "title_command_context_unavailable"])
        self.assertEqual(run(dict(idle, leaveMem=poll(parent=0x20600)["mem"]), poll())["messages"],
                         ["title", "title_command_context_unavailable"])

    @unittest.skipUnless(shutil.which("node"), "Node required for generated Gum fixture")
    def test_passive_title_accessibility_earns_fresh_before_and_after(self):
        rules = json.loads(inline.RULES.read_text(encoding="utf-8"))
        site = [[0x45BCC0, list(bytes.fromhex("518b4424108b54240c"))],
                [0x41AA50, list(bytes.fromhex("8b456485c0760f"))]]
        s = _Snapshot()
        s.words(s.frames + 8, 0x20500)
        s.words(0x20500, 0x52CC54)
        s.words(0x2052C, 0x529518, 0x70500, 5, 5)
        s.mem[0x70500] = "Title".encode("utf-16le")
        s.words(0x2053C, 4)
        s.words(s.values + 12, 0x30500)
        s.words(0x30500, 0x529DA0, 4)
        s.words(0x3051C, 0x25196)
        # No output argument/record exists in these snapshots; the census
        # must never access command bytes even on an unexpected success.
        poll = {"ctx": s.edi, "caller": 0x448615, "retval": 4,
                "mem": [[address, list(data)] for address, data in s.mem.items()]}
        pending = {k: v for k, v in poll.items() if k != "retval"} | {"defer": True}
        close = {"mem": poll["mem"], "closeDeferred": 4}

        def run(*steps):
            wire = {"siteBytes": site, "arch": "ia32", "rules": rules[:1],
                    "diagnostic": "title_accessibility", "steps": steps}
            proc = subprocess.run(["node", "-e", _GUM_FIXTURE, str(inline.SCRIPT)],
                                  input=json.dumps(wire), text=True, capture_output=True, check=True)
            return json.loads(proc.stdout)

        ready, before, after = ["title_accessibility_" + name for name in ("ready", "before", "after")]
        result = run({"phase": 1}, poll, {"phase": 2}, pending, {"phase": 1}, close,
                     poll, pending, {"phase": 2}, close, poll, {"phase": 2})
        self.assertEqual(result["installs"], [0x45BCC0])
        self.assertEqual(result["phases"], [False, False, True, True, False])
        self.assertEqual(result["messages"], [ready, before, after])
        self.assertEqual(run(poll, {"phase": 1}, poll, pending, {"phase": 2}, close)["messages"],
                         [ready, before])  # a poll that began before the request cannot seal
        for invalid in (dict(poll, retval=0), dict(poll, window=0x50104), dict(poll, ctx=0x40004)):
            with self.subTest(mode=list(invalid.keys())):
                self.assertEqual(run(poll, {"phase": 1}, poll, invalid, {"phase": 2}, poll)["messages"],
                                 [ready, before, "title_accessibility_scope_lost"])

    @unittest.skipUnless(shutil.which("node"), "Node required for generated Gum fixture")
    def test_owned_entry_is_sampled_once_at_closed_exact_title_poll(self):
        site = [[0x45BCC0, list(bytes.fromhex("518b4424108b54240c"))],
                [0x41AA50, list(bytes.fromhex("8b456485c0760f"))]]
        rules = json.loads(inline.RULES.read_text(encoding="utf-8"))
        vm = _Snapshot()
        vm.words(vm.frames + 8, 0x20500)
        vm.words(0x20500, 0x52CC54)
        vm.words(0x2052C, 0x529518, 0x70500, 5, 5)
        vm.mem[0x70500] = "Title".encode("utf-16le")
        vm.words(0x2053C, 4)
        vm.words(vm.values + 12, 0x30500)
        vm.words(0x30500, 0x529DA0, 4)
        vm.words(0x3051C, 0x25196)
        poll = {"ctx": vm.edi, "caller": 0x448615, "retval": 4,
                "mem": [[address, list(data)] for address, data in vm.mem.items()]}
        ready, closed = "title_window_entry_ready", "title_window_entry_closed"
        armed = {"requestWindow": 91}
        pending = {k: v for k, v in poll.items() if k != "retval"} | {"defer": True}
        close = {"mem": poll["mem"], "closeDeferred": 4}
        other = [[at, list(struct.pack("<I", 0x37622)) if at == vm.saved + 0x1C else data]
                 for at, data in poll["mem"]]

        def run(*steps, sightings=(), mode="title_window_entry", after_mapping=None, fail_second=False, late_user32=False,
                fail_install=None, fail_detach=None, fail_module_detach=False):
            data = dict(siteBytes=site, arch="ia32", rules=rules[:1], diagnostic=mode, steps=steps,
                        nativeEntry={"samples": sightings, "afterMapping": after_mapping, "lateUser32": late_user32,
                                     "failModuleDetach": fail_module_detach},
                        failSecond=fail_second, failInstall=fail_install, failDetach=fail_detach)
            if mode is None:
                data.pop("diagnostic")
            proc = subprocess.run(["node", "-e", _GUM_FIXTURE, str(inline.SCRIPT)], input=json.dumps(data),
                                  text=True, capture_output=True, check=True)
            return json.loads(proc.stdout)

        for sightings, entry, procedure_reads in (
                ((), "same_entry", True),
                (({"ansi": True}, {"ansi": True}), "same_entry", True),
                (({"class": 0x430000}, {"class": 0x430000}), "distinct_entries", True),
                (({"class": 0xFFFF1000}, {"class": 0xFFFF1000}), "instance_only", True),
                (({"current": 0xFFFF1000, "class": 1}, {"current": 0xFFFF1000, "class": 1}),
                 "no_game_entry_candidate", True),
                (({"window": 90},), "window_changed", False),
                (({"pid": 122},), "owner_unverified", False),
                (({"creator": 457},), "scope_mismatch", False),
                (({"root": 92},), "child_or_owned_window", False),
                (({"rootOwner": 93},), "child_or_owned_window", False),
                (({}, {"window": 0}), "window_changed", True),
                (({}, {"atom": 275}), "window_changed", True),
                (({}, {"protect": 0x104}), "no_game_entry_candidate", True),
                (({}, {"querySize": 0}), "no_game_entry_candidate", True)):
            with self.subTest(entry=entry, sightings=sightings):
                result = run(poll, armed, poll, poll, armed, sightings=sightings)
                self.assertEqual(result["messages"], [ready, {"marker": closed, "entry": entry}], result)
                self.assertEqual(result["installs"], [0x45BCC0])
                self.assertEqual(result["requests"], [True, False])
                self.assertTrue(all(x == 171 for x in result["lastErrors"]))
                self.assertEqual(any(j.startswith("GetWindowLong") for j in result["winCalls"]), procedure_reads)
                self.assertLessEqual(result["winCalls"].count("VirtualQuery"), 2)
                if sightings and sightings[0].get("class") == 1:
                    self.assertNotIn("VirtualQuery", result["winCalls"])
        off = {"creator": 457}
        registration_hooks = ["user32.dll:" + name + suffix for suffix in ("A", "W")
                              for name in ("RegisterClass", "RegisterClassEx", "UnregisterClass")]
        for sightings, result_entry, read_count in (
                ((off, off), "installed_instance_candidate", 2),
                ((dict(off, ansi=True),) * 2, "installed_instance_candidate", 2),
                ((dict(off, **{"class": 0xFFFF1000}),) * 2, "installed_instance_candidate", 2),
                (({},), "creator_not_distinct", 0),
                (({"creator": 0},), "owner_unverified", 0),
                ((dict(off, pid=122),), "owner_unverified", 0),
                ((dict(off, root=92),), "child_or_owned_window", 0),
                ((dict(off, window=90),), "window_changed", 0),
                ((off, {"creator": 458}), "window_changed", 2),
                ((off, {}), "window_changed", 1),
                ((off, dict(off, window=90)), "window_changed", 1),
                ((off, dict(off, current=0x430000)), "window_changed", 2),
                ((off, dict(off, **{"class": 0x430000})), "window_changed", 2),
                ((dict(off, current=0xFFFF1000),) * 2, "no_installed_game_entry_candidate", 2),
                ((off, dict(off, protect=0x104)), "no_installed_game_entry_candidate", 2)):
            with self.subTest(locator=result_entry, sightings=sightings):
                result = run(poll, armed, poll, poll, armed, sightings=sightings, mode="title_window_locator")
                outcome = {"marker": closed, "entry": result_entry}
                if result_entry == "installed_instance_candidate":
                    outcome["execution"] = "unverified"
                self.assertEqual(result["messages"], [ready, outcome])
                self.assertEqual(result["requests"], [True, False])
                self.assertEqual(result["installs"], [0x45BCC0] + registration_hooks)
                self.assertEqual(result["detached"], registration_hooks)
                self.assertEqual(sum(x.startswith("GetWindowLong") for x in result["winCalls"]), read_count)
                self.assertLessEqual(result["winCalls"].count("VirtualQuery"), 1)
                self.assertTrue(all(x == 171 for x in result["lastErrors"]))
        # Generated exact JS control: normal successful registration supplies
        # the actual function pointer, not a numeric GetWindowLong candidate.
        # The simulated return and next fresh closed Title poll earn execution.
        qualified = {"marker": closed, "entry": "installed_instance_candidate", "execution": "executed"}
        rejected = dict(qualified, execution="unverified")
        register = {"thread": 457, "register": {}}
        timer = {"thread": 457, "callback": {}}
        pending_timer = {"thread": 457, "callback": {"defer": True}}
        callback_close = {"thread": 457, "closeCallback": True}
        deadline = {"advanceMs": 3001}

        def witness(*events, sightings=(off,) * 12, registration=(register,)):
            return run(*registration, poll, armed, poll, *events, mode="title_window_locator", sightings=sightings)

        for ansi in (False, True):
            for extended in (False, True):
                with self.subTest(ansi=ansi, extended=extended):
                    win = dict(off, ansi=ansi)
                    result = witness(timer, poll, sightings=(win,) * 12,
                                     registration=({"thread": 457, "register": {"ansi": ansi, "extended": extended}},))
                    self.assertEqual(result["messages"], [ready, qualified], result)
                    self.assertIn(0x420000, result["installs"])
                    self.assertEqual(result["detached"], [0x420000] + registration_hooks)
                    self.assertTrue(all(x == 171 for x in result["lastErrors"]))
        self.assertEqual(witness({"thread": 457, "callback": {"message": 0x0f}}, poll)["messages"], [ready, qualified])
        self.assertEqual(witness(pending_timer, callback_close, poll)["messages"], [ready, qualified])
        # A poll which was already open when the callback returned cannot seal it.
        self.assertEqual(witness(pending_timer, pending, callback_close, close)["messages"], [ready])
        self.assertEqual(witness(pending_timer, pending, callback_close, close, poll)["messages"], [ready, qualified])
        for registration in (
            (), (dict(register, thread=458),), (dict(register, register={"atom": 273}),),
            (dict(register, register={"atom": 0}),), (dict(register, register={"proc": 0x430000}),),
            (dict(register, register={"instance": 0x500000}),), (dict(register, register={"size": 40}),),
            (dict(register, register={"changed": True}),), (register, {"unregister": True}),
            (register, {"thread": 457, "register": {"proc": 0x430000}}),
        ):
            with self.subTest(registration=registration):
                result = witness(timer, poll, registration=registration)
                self.assertEqual(result["messages"], [ready, rejected])
                self.assertNotIn(0x420000, result["installs"])
        for changed in (dict(off, **{"class": 0x430000}), dict(off, current=0x430000), dict(off, ansi=True)):
            with self.subTest(metadata=changed):
                result = witness(timer, poll, sightings=(changed,) * 12)
                self.assertEqual(result["messages"], [ready, rejected])
                self.assertNotIn(0x420000, result["installs"])
        for events in (
            (deadline, poll), (dict(timer, thread=456), deadline, poll),
            ({"thread": 457, "callback": {"window": 92}}, deadline, poll),
            ({"thread": 457, "callback": {"param": 1}}, deadline, poll),
            ({"thread": 457, "callback": {"message": 0x0010}}, deadline, poll),
            (pending_timer, deadline, poll), (pending_timer, timer, callback_close, poll),
            (timer, {"thread": 457, "callback": {"message": 0x82}}, poll),
            (timer, {"unregister": True}, poll),
        ):
            with self.subTest(events=events):
                self.assertEqual(witness(*events)["messages"], [ready, rejected])
        self.assertEqual(witness(timer, poll, sightings=(off,) * 6 + (dict(off, window=90),) * 2)["messages"],
                         [ready, rejected])
        self.assertEqual(witness(timer, dict(poll, retval=0))["messages"],
                         [ready, "title_window_entry_command_retired"])
        self.assertEqual(run(register, timer, poll, armed, poll, deadline, poll,
                             mode="title_window_locator", sightings=(off,) * 12)["messages"], [ready, rejected])
        self.assertEqual(run(poll, armed, poll, mode="title_window_locator", sightings=(off,) * 2,
                             fail_second=True)["messages"], [ready, rejected])
        # A partial registration install and metadata retirement share one
        # idempotent close; never detach a failed/uninstalled hook twice.
        partial = run(poll, armed, poll, mode="title_window_locator", sightings=(off,) * 2, fail_install=4)
        self.assertEqual(partial["messages"], [ready, rejected])
        self.assertEqual(partial["detached"], registration_hooks[:2])
        # Even a failed callback or registration detach attempts all other
        # retirements, and cannot issue an executed receipt.
        for failed in (0x420000, registration_hooks[0]):
            result = run(register, poll, armed, poll, timer, poll, mode="title_window_locator",
                         sightings=(off,) * 12, fail_detach=failed)
            self.assertEqual(result["messages"], [ready, "title_window_entry_context_retired"])
            self.assertEqual(result["detached"], [0x420000] + registration_hooks)
        result = run({"loadModule": {"name": "other.dll"}}, {"loadModule": {"base": 0x74100000}},
                     register, {"loadModule": {"real": True}}, register, poll, armed, poll, timer, poll,
                     mode="title_window_locator", sightings=(off,) * 12, late_user32=True)
        self.assertEqual(result["messages"], [ready, qualified], result)
        self.assertEqual(result["moduleObservers"], 1)
        self.assertEqual(result["moduleObserverDetached"], 1)
        self.assertEqual(sum(i == 0x420000 for i in result["installs"]), 1)
        self.assertEqual(result["detached"], [0x420000] + registration_hooks)
        failed_observer = run({"loadModule": {"real": True}}, register, poll, armed, poll, timer, poll,
                              mode="title_window_locator", sightings=(off,) * 12,
                              late_user32=True, fail_module_detach=True)
        self.assertEqual(failed_observer["messages"], [ready, "title_window_entry_context_retired"])
        self.assertEqual(failed_observer["moduleObserverDetached"], 1)
        self.assertEqual(failed_observer["detached"], registration_hooks)
        self.assertNotIn(0x420000, failed_observer["installs"])
        self.assertNotIn("moduleObservers", witness(timer, poll))
        # An unrelated module never installs RegisterClass; missing USER32
        # retires the one pending observer without an attempted load.
        result = run({"loadModule": {"name": "other.dll"}}, poll, armed, poll,
                     mode="title_window_locator", sightings=(off,) * 2, late_user32=True)
        self.assertEqual(result["messages"], [ready, {"marker": closed, "entry": "window_metadata_unavailable"}])
        self.assertEqual(result["installs"], [0x45BCC0])
        self.assertEqual(result["moduleObserverDetached"], 1)
        self.assertEqual(witness(timer, {"unloadUser32": True}, poll)["messages"], [ready, rejected])
        self.assertEqual(witness(timer, {"loadModule": {"real": True, "base": 0x74100000}}, poll)["messages"],
                         [ready, rejected])
        result = run(poll, armed, dict(poll, retval=0), poll, mode="title_window_locator")
        self.assertEqual(result["messages"], [ready, "title_window_entry_command_retired"])
        self.assertEqual(result["winCalls"], [])
        result = run(armed, poll, {"requestWindow": 0}, {"phase": 1}, poll)
        self.assertEqual(result["messages"], [ready])
        self.assertEqual(result["requests"], [False, False])
        self.assertEqual(result["phases"], [False])
        self.assertEqual(result["winCalls"], [])
        result = run(poll, pending, armed, armed, close)
        self.assertEqual(result["messages"], [ready])
        self.assertEqual(result["requests"], [True, False])
        self.assertEqual(result["winCalls"], [])
        result = run(poll, pending, armed, close, poll)
        self.assertEqual(result["messages"], [ready, {"marker": closed, "entry": "same_entry"}])
        for invalid, retirement in (
                (dict(poll, retval=0), "command_retired"),
                (dict(poll, window=0x50104), "context_retired"),
                (dict(poll, mem=other), "context_retired"),
                (dict(poll, leaveMem=other), "close_invalid")):
            result = run(poll, armed, invalid, armed, poll)
            self.assertEqual(result["messages"], [ready, "title_window_entry_" + retirement])
            self.assertEqual(result["requests"], [True, False])
            self.assertEqual(result["winCalls"], [])
        result = run(dict(poll, leaveMem=other), armed)
        self.assertEqual(result["messages"], ["title_window_entry_ready_invalid"])
        self.assertEqual(result["requests"], [False])
        result = run(poll, armed, poll, after_mapping=other)
        self.assertEqual(result["messages"], [ready, "title_window_entry_close_invalid"])
        self.assertIn("VirtualQuery", result["winCalls"])
        self.assertTrue(all(x == 171 for x in result["lastErrors"]))
        result = run(poll, armed, {"phase": 1}, poll, {"phase": 2}, poll, mode="title_accessibility")
        self.assertEqual(result["messages"], ["title_accessibility_" + x for x in ("ready", "before", "after")])
        self.assertEqual(result["requests"], [False])
        self.assertEqual(result["winCalls"], [])
        result = run(poll, mode=None)
        self.assertEqual(result["messages"], ["title"])
        self.assertEqual(result["winCalls"], [])

    def test_window_entry_cli_requires_its_own_explicit_switch(self):
        import capture_entis_inline as cli
        from contextlib import redirect_stderr, redirect_stdout

        result = {"status": "review_candidate", "entry": "same_entry", "scope": "single_poll_lifetime_unverified"}
        unsupported = {"status": "unavailable", "reason": "no_supported_pair"}
        env = {"ENTIS_TITLE_WINDOW_ENTRY": "true", "URGAL_ENTIS_TITLE_WINDOW_ENTRY": "1",
               "ENTIS_TITLE_WINDOW_LOCATOR": "true", "GAME_PROFILE": "entis-yosuga-title-static"}
        located = dict(result, entry="installed_instance_candidate", execution="unverified")
        for flags, observation, expected, entry, uia, locator in (
                ([], (None, "inline_title_timeout"), 2, False, False, False),
                (["--title-accessibility"], (unsupported, None), 2, False, True, False),
                (["--title-window-entry"], (result, None), 0, True, False, False),
                (["--title-window-locator"], (located, None), 0, False, False, True),
        ):
            with self.subTest(flags=flags), patch.dict(os.environ, env), \
                    patch.object(sys, "argv", ["capture", "owned", *flags]), \
                    patch.object(cli.win, "observe", return_value=observation) as observe, redirect_stdout(io.StringIO()) as stdout, \
                    redirect_stderr(io.StringIO()):
                self.assertEqual(cli.main(), expected)
                observe.assert_called_once()
                self.assertIs(observe.call_args.kwargs.get("title_window_entry", False), entry)
                self.assertIs(observe.call_args.kwargs.get("title_accessibility", False), uia)
                self.assertIs(observe.call_args.kwargs.get("title_window_locator", False), locator)
                if flags:
                    self.assertEqual(json.loads(stdout.getvalue()), observation[0])
        for flags in (["--title-window-entry", "--title-accessibility"],
                      ["--title-window-locator", "--title-window-entry"],
                      ["--title-window-locator", "--title-accessibility"],
                      ["--title-window-locator", "--route", "config"]):
            with patch.object(sys, "argv", ["capture", "owned", *flags]), \
                    patch.object(cli.win, "observe") as observe, redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit):
                    cli.main()
                observe.assert_not_called()
        self.assertFalse(inline._valid_title_modes("title", False, False, True, True))
        self.assertFalse(inline._valid_title_modes("config", False, False, False, True))

    def test_window_entry_host_accepts_one_fresh_scalar_reply_and_fails_by_phase(self):
        exe = Path("fixture") / "yosuga.exe"
        marker = "title_window_entry_"
        prefix = "inline_title_window_entry_"
        candidate = {"marker": marker + "closed", "entry": "same_entry"}
        summary = {"status": "review_candidate", "entry": "same_entry", "scope": "single_poll_lifetime_unverified"}
        old_cases = (
                ("valid", candidate, (summary, None)),
                ("valid", dict(candidate, entry="scope_mismatch"), ({"status": "unavailable", "reason": "scope_mismatch"}, None)),
                ("valid", dict(candidate, hwnd=91), (None, prefix + "marker_invalid")),
                ("valid", dict(candidate, entry=["same_entry"]), (None, prefix + "marker_invalid")),
                ("valid", marker + "closed", (None, prefix + "marker_invalid")),
                ("valid", marker + "close_invalid", (None, prefix + "close_unavailable")),
                ("valid", marker + "command_retired", (None, prefix + "command_retired")),
                ("no_ready", None, (None, prefix + "ready_unavailable")),
                ("bad_ready", None, (None, prefix + "ready_unavailable")),
                ("wrong_ready", None, (None, prefix + "marker_invalid")),
                ("premature", None, (None, prefix + "marker_invalid")),
                ("retired_before_arm", None, (None, prefix + "context_retired")),
                ("arm_refused", None, (None, prefix + "arm_unavailable")),
                ("arm_error", None, (None, prefix + "arm_unavailable")),
                ("arm_refused", candidate, (None, prefix + "arm_unavailable")),
                ("arm_refused", marker + "command_retired", (None, prefix + "command_retired")),
                ("valid", None, (None, prefix + "close_unavailable")),
                ("focus_lost", candidate, (None, "inline_title_accessibility_focus_unavailable")))
        located = dict(candidate, entry="installed_instance_candidate", execution="unverified")
        locator_cases = (
            ("valid", located, (dict(summary, entry="installed_instance_candidate", execution="unverified"), None)),
            ("valid", dict(located, execution="executed"),
             (dict(summary, entry="installed_instance_candidate", execution="executed"), None)),
            ("valid", dict(located, execution="unknown"), (None, prefix + "marker_invalid")),
            ("valid", {k: v for k, v in located.items() if k != "execution"}, (None, prefix + "marker_invalid")),
            ("valid", dict(located, execution=["executed"]), (None, prefix + "marker_invalid")),
            ("valid", candidate, (None, prefix + "marker_invalid")),
            ("valid", dict(candidate, entry="class_only"), (None, prefix + "marker_invalid")),
            ("valid", dict(located, hwnd=91), (None, prefix + "marker_invalid")),
            ("valid", dict(located, entry=["installed_instance_candidate"]), (None, prefix + "marker_invalid")),
            ("valid", dict(candidate, entry="creator_not_distinct"), ({"status": "unavailable", "reason": "creator_not_distinct"}, None)),
            ("valid", dict(candidate, entry="no_installed_game_entry_candidate"),
             ({"status": "unavailable", "reason": "no_installed_game_entry_candidate"}, None)),
            ("premature", None, (None, prefix + "marker_invalid")),
            ("focus_lost", located, (None, "inline_title_accessibility_focus_unavailable")))
        for locator, (mode, outcome, expected) in (
                *[(False, case) for case in old_cases + (("valid", located, (None, prefix + "marker_invalid")),)],
                *[(True, case) for case in locator_cases]):
            with self.subTest(locator=locator, mode=mode, outcome=outcome):
                dev = Mock()
                dev.spawn.return_value = 123
                session = dev.attach.return_value
                session.is_detached = False
                script = session.create_script.return_value
                script.exports_sync.install.return_value = True
                history = []

                def send(payload):
                    script.on.call_args.args[1]({"type": "send", "payload": payload}, None)

                def resume(_):
                    if mode == "no_ready":
                        return
                    if mode == "bad_ready":
                        send(marker + "ready_invalid")
                        return
                    send("title_accessibility_ready" if mode == "wrong_ready" else marker + "ready")
                    if mode == "premature":
                        send(candidate)
                    if mode == "retired_before_arm":
                        send(marker + "context_retired")

                def request(window):
                    history.append(window)
                    if mode == "arm_error":
                        raise RuntimeError("must not expose private information")
                    if outcome is not None:
                        send(outcome)
                    return mode != "arm_refused"

                @contextmanager
                def focus(*_):
                    yield lambda: not (mode == "focus_lost" and history)

                script.exports_sync.requesttitlewindowentry.side_effect = request
                dev.resume.side_effect = resume
                with patch.object(inline, "tap_owned_client") as tap, patch.object(inline, "tap_owned_escape") as esc, \
                        patch.object(inline, "foreground_owned_client", return_value=91), \
                        patch.object(inline.accessibility, "watch_focus", side_effect=focus), \
                        patch.object(inline.accessibility, "snapshot") as uia:
                    got = inline._owned(dev, exe.parent, exe, .05, ProcessLookupError,
                                        title_window_entry=not locator, title_window_locator=locator)
                self.assertEqual(got, expected)
                self.assertEqual(history, [] if mode in (
                    "no_ready", "bad_ready", "wrong_ready", "premature", "retired_before_arm") else [91])
                self.assertEqual(script.exports_sync.install.call_args.args[-1],
                                 "title_window_locator" if locator else "title_window_entry")
                script.exports_sync.accessibilityphase.assert_not_called()
                tap.assert_not_called()
                esc.assert_not_called()
                uia.assert_not_called()
                dev.kill.assert_called_once_with(123)
                session.detach.assert_called_once()

    def test_passive_title_accessibility_host_never_clicks_and_closes(self):
        exe = Path("fixture") / "yosuga.exe"
        for mode, expected in (
                ("pair", ({"status": "candidate_pair", "controls": ["config", "continue"]}, None)),
                ("no_supported_pair", ({"status": "unavailable", "reason": "no_supported_pair"}, None)),
                ("provider_changed", ({"status": "unavailable", "reason": "provider_changed"}, None)),
                ("focus_lost", (None, "inline_title_accessibility_focus_unavailable")),
                ("focus_cleanup", (None, "inline_title_accessibility_focus_unavailable")),
                ("scope_lost", (None, "inline_title_accessibility_scope_unavailable")),
                ("premature", (None, "inline_title_accessibility_scope_unavailable")),
                ("unsealed", (None, "inline_title_accessibility_scope_timeout"))):
            with self.subTest(mode=mode):
                dev = Mock()
                dev.spawn.return_value = 123
                session = dev.attach.return_value
                session.is_detached = False
                script = session.create_script.return_value
                script.exports_sync.install.return_value = True
                history = []

                def emit(name):
                    script.on.call_args.args[1]({"type": "send", "payload": "title_accessibility_" + name}, None)

                def request(stage):
                    history.append(stage)
                    if stage != 2 or mode != "unsealed":
                        emit("before" if stage == 1 else "after")
                    return True

                def resume(_):
                    emit("ready")
                    if mode == "premature":
                        emit("before")

                def snapshot(*_):
                    history.append("census")
                    if mode == "scope_lost":
                        emit("scope_lost")
                    return mode if mode in ("no_supported_pair", "provider_changed") else "pair"

                @contextmanager
                def guard(*_):
                    yield lambda: not (mode == "focus_lost" and "census" in history)
                    if mode == "focus_cleanup":
                        raise OSError("private diagnostic")

                script.exports_sync.accessibilityphase.side_effect = request
                dev.resume.side_effect = resume
                with patch.object(inline, "tap_owned_client") as tap, patch.object(inline, "tap_owned_escape") as escape, \
                        patch.object(inline, "foreground_owned_client", return_value=91), \
                        patch.object(inline.accessibility, "watch_focus", side_effect=guard), \
                        patch.object(inline.accessibility, "snapshot", side_effect=snapshot):
                    got = inline._owned(dev, exe.parent, exe, .05, ProcessLookupError, title_accessibility=True)
                self.assertEqual(got, expected)
                tap.assert_not_called()
                escape.assert_not_called()
                dev.kill.assert_called_once_with(123)
                session.detach.assert_called_once()
                if mode in ("pair", "no_supported_pair", "provider_changed"):
                    self.assertEqual(history, [1, "census", 2])

    def test_passive_title_diagnostics_require_owned_cleanup_and_provider_close(self):
        for entry, locator in ((False, False), (True, False), (False, True)):
            for cleanup, provider_close in ((True, True), (True, False), (False, True)):
                with self.subTest(entry=entry, locator=locator, cleanup=cleanup, provider_close=provider_close):
                    frida = Mock(__version__=inline.FRIDA_VERSION, ProcessNotFoundError=ProcessLookupError)
                    observed = ({"status": "review_candidate", "entry": "installed_instance_candidate" if locator else "same_entry",
                                 "scope": "single_poll_lifetime_unverified"} if entry or locator else
                                {"status": "candidate_pair", "controls": ["config", "continue"]})

                    def _owned(*_, title_accessibility, title_window_entry, title_window_locator, progress, **_opts):
                        self.assertIs(title_accessibility, not (entry or locator))
                        self.assertIs(title_window_entry, entry)
                        self.assertIs(title_window_locator, locator)
                        if cleanup:
                            progress("cleanup_done")
                        return observed, None

                    if not provider_close:
                        frida.shutdown.side_effect = OSError("ignored private detail")
                    with patch.dict(sys.modules, {"frida": frida}), patch.object(inline.os, "name", "nt"), \
                            patch.object(inline, "_verify", return_value=("fixture", "yosuga.exe")), \
                            patch.object(inline, "_owned", side_effect=_owned):
                        result = inline.observe("fixture", title_accessibility=not (entry or locator),
                                                title_window_entry=entry, title_window_locator=locator, close_provider=True)
                    self.assertEqual(frida.shutdown.call_count, int(cleanup))
                    if not cleanup:
                        self.assertEqual(result, (None, "inline_cleanup_unavailable"))
                    elif not provider_close:
                        self.assertEqual(result, (None, "inline_provider_close_unavailable"))
                    else:
                        self.assertEqual(result, (observed, None))

    @unittest.skipUnless(os.name == "nt", "Windows PowerShell/UIAutomation contract")
    def test_accessibility_worker_script_parses_on_hosted_windows(self):
        # Parse the exact embedded worker without asking any process for UI data.
        payload = base64.b64encode(inline.accessibility._PROBE.encode("utf-8")).decode("ascii")
        powershell = Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe"
        script = (
            "$ErrorActionPreference='Stop'; Add-Type -AssemblyName UIAutomationClient;"
            "Add-Type -AssemblyName UIAutomationTypes;"
            f"$src=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('{payload}'));"
            "$tokens=$null; $errors=$null;"
            "[void][System.Management.Automation.Language.Parser]::ParseInput($src,[ref]$tokens,[ref]$errors);"
            "if($errors.Count -ne 0){exit 2}; exit 0"
        )
        proc = subprocess.run(
            [str(powershell), "-NoLogo", "-NoProfile", "-NonInteractive", "-Command", script],
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30)
        self.assertEqual(proc.returncode, 0, "expected PowerShell UIAutomation and a syntactically valid passive worker")

    def test_accessibility_worker_reports_only_fixed_scoped_results(self):
        worker = inline.accessibility
        for reply, result in ((b"pair\r\n", "pair"), (b"provider_changed", "provider_changed"),
                              (b"facility private string", "provider_unavailable"),
                              (b"pair\x00", "provider_unavailable"), (b"x"*200, "provider_unavailable")):
            with self.subTest(result=result), patch.object(worker, "foreground_owned_client", return_value=91), \
                    patch.dict(worker.os.environ, {"SystemRoot": r"C:\Windows"}), \
                    patch.object(worker.subprocess, "run", return_value=Mock(returncode=0, stdout=reply)) as run:
                self.assertEqual(worker.snapshot(123, 91, 10), result)
                self.assertEqual(run.call_args.kwargs["timeout"], 8)
                self.assertEqual(run.call_args.kwargs["stderr"], worker.subprocess.DEVNULL)
        with patch.object(worker, "foreground_owned_client", return_value=92), patch.object(worker.subprocess, "run") as run:
            self.assertEqual(worker.snapshot(123, 91, 10), "owner_unavailable")
            run.assert_not_called()
        with patch.object(worker, "foreground_owned_client", return_value=91), \
                patch.dict(worker.os.environ, {"SystemRoot": r"C:\Windows"}), \
                patch.object(worker.subprocess, "run", side_effect=worker.subprocess.TimeoutExpired("owned", 8)):
            self.assertEqual(worker.snapshot(123, 91, 10), "provider_timeout")

    def test_passive_title_command_diagnostic_has_no_input_side_effect(self):
        exe = Path("fixture") / "yosuga.exe"
        candidate = {"marker": "title_command_seen", "control": "continue"}
        def next_poll(*, scene=None, reason=None):
            row = {"status": "observed", "scene": scene} if scene else {"status": "unverified", "reason": reason}
            return {"title": inline.TITLE, "command_seen": "continue", "next_poll": row}, None

        modal = {"marker": "title_command_next_poll", "scene": "config"}
        for sequence, expected in (
            (["title", candidate], next_poll(reason="inline_title_command_next_unobserved")),
            (["title", candidate, modal], next_poll(scene="config")),
            (["title", candidate, "title_command_next_busy"], next_poll(reason="inline_title_command_next_busy")),
            (["title", candidate, "title_command_next_scope_lost"],
             next_poll(reason="inline_title_command_next_scope_lost")),
            (["title", candidate, dict(modal, scene="title")],
             next_poll(reason="inline_title_command_next_message_unavailable")),
            (["title", candidate, dict(modal, native_address=1)],
             next_poll(reason="inline_title_command_next_message_unavailable")),
            (["title", candidate, candidate, modal], next_poll(reason="inline_title_command_next_message_unavailable")),
            (["title", modal, candidate], (None, "inline_title_command_message_unavailable")),
            ([candidate, "title"], (None, "inline_title_command_message_unavailable")),
            (["title", dict(candidate, control="unknown")], (None, "inline_title_command_message_unavailable")),
            (["title", dict(candidate, coordinate=[1, 2])], (None, "inline_title_command_message_unavailable")),
            (["title", "title_command_prebaseline"], (None, "inline_title_command_prebaseline")),
            (["title", "title_command_other"], (None, "inline_title_command_other")),
            (["title"], (None, "inline_title_command_unobserved")),
        ):
            with self.subTest(sequence=sequence):
                dev = Mock()
                dev.spawn.return_value = 123
                session = dev.attach.return_value
                session.is_detached = False
                script = session.create_script.return_value
                script.exports_sync.install.return_value = True

                def resume(_):
                    for value in sequence:
                        script.on.call_args.args[1]({"type": "send", "payload": value}, None)

                dev.resume.side_effect = resume
                with patch.object(inline, "tap_owned_client") as tap, patch.object(inline, "tap_owned_escape") as escape:
                    actual = inline._owned(dev, exe.parent, exe, 0, ProcessLookupError, title_command=True)
                self.assertEqual(actual, expected)
                tap.assert_not_called()
                escape.assert_not_called()
                dev.kill.assert_called_once_with(123)
                session.detach.assert_called_once()
                script.exports_sync.install.assert_called_once_with(str(exe),
                    json.loads(inline.RULES.read_text())[:1], "title_command")

        dev = Mock()
        self.assertEqual(inline._owned(dev, exe.parent, exe, 0, ProcessLookupError,
                                       route="config", title_command=True),
                         (None, "inline_profile_unavailable"))
        dev.spawn.assert_not_called()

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


    def test_provider_shutdown_requires_owned_cleanup_and_preserves_normal_exit(self):
        for case in ("clean", "refused_close", "dirty", "old_route", "first_dialogue_library"):
            with self.subTest(case=case):
                phases = []
                frida = Mock(__version__=inline.FRIDA_VERSION, ProcessNotFoundError=ProcessLookupError)

                def owned(*_, progress, **_options):
                    if case in ("clean", "refused_close"):
                        progress("cleanup_done")
                    return ["fixture receipt"], None

                def shutdown():
                    self.assertEqual(phases, ["cleanup_done", "provider_close_begin"])
                    if case == "refused_close":
                        raise OSError("private provider path")

                frida.shutdown.side_effect = shutdown
                with patch.dict(sys.modules, {"frida": frida}), patch.object(inline.os, "name", "nt"), \
                        patch.object(inline, "_verify", return_value=("fixture", "yosuga.exe")), \
                        patch.object(inline, "_owned", side_effect=owned):
                    result = inline.observe("fixture", route="new_game" if case == "old_route" else "first_dialogue",
                                            progress=phases.append,
                                            close_provider=case != "first_dialogue_library")
                if case == "refused_close":
                    self.assertEqual(result, (None, "inline_provider_close_unavailable"))
                    self.assertEqual(phases[-1], "provider_close_begin")
                elif case == "dirty":
                    self.assertEqual(result, (None, "inline_cleanup_unavailable"))
                else:
                    self.assertEqual(result, (["fixture receipt"], None))
                self.assertEqual(frida.shutdown.call_count, int(case in ("clean", "refused_close")))
                if case == "clean":
                    self.assertEqual(phases[-1], "provider_closed")

    def test_first_dialogue_uses_same_only_start_click(self):
        probes = {
            "owner_missing": "inline_dialogue_owner_missing",
            "no_active_text": "inline_dialogue_no_active_text",
            "first_complete": "inline_dialogue_first_complete",
            "armed": "inline_dialogue_pending_timeout",
            "first_ready": "inline_dialogue_first_ready",
            "first_latch_empty": "inline_dialogue_first_latch_empty",
            "first_latch_empty_after_authored_calls": "inline_dialogue_first_latch_empty_after_authored_calls",
            "first_latch_empty_input_empty": "inline_dialogue_first_latch_empty_input_empty",
            "first_latch_empty_authored_input_empty": "inline_dialogue_first_latch_empty_authored_input_empty",
            "first_latch_empty_input_present": "inline_dialogue_first_latch_empty_input_present",
            "first_latch_empty_authored_input_present": "inline_dialogue_first_latch_empty_authored_input_present",
            "first_latch_pending": "inline_dialogue_first_latch_pending",
            "first_latch_overshoot": "inline_dialogue_first_latch_overshoot",
            "source_retired": "inline_dialogue_source_retired",
            "owner_retired": "inline_dialogue_owner_retired",
            "total_retired": "inline_dialogue_total_retired",
            "regression_retired": "inline_dialogue_regression_retired",
            "overshoot_retired": "inline_dialogue_overshoot_retired",
            "early_latch_retired": "inline_dialogue_early_latch_retired",
        }
        self.assertEqual(inline.DIALOGUE_WITNESS_REASONS,
                         frozenset((*probes.values(), "inline_dialogue_poll_absent")))
        for phase in ("correct", "premature", "reordered", "title_missing", "start_missing",
                      "missing", "unknown_probe", "extra_probe_field", *probes):
            with self.subTest(phase=phase):
                path = Path("fixture") / "yosuga.exe"
                dev = Mock()
                clock = [0]
                budget_reads = []
                class RecordingQueue(inline.Queue):
                    def get(self, *, timeout):
                        budget_reads.append(timeout)
                        return super().get(block=False)
                def spawn(*_, **_options):
                    clock[0] += 6
                    return 123
                dev.spawn.side_effect = spawn
                session = dev.attach.return_value
                session.is_detached = False
                script = session.create_script.return_value
                script.exports_sync.install.return_value = True
                def emit(marker):
                    script.on.call_args.args[1]({"type": "send", "payload": marker}, None)
                def resume(_):
                    if phase != "title_missing":
                        emit("title")
                    if phase == "premature":
                        emit("new_game")
                def tap(pid, *, size, point, before_press):
                    self.assertEqual((pid, size, point), (123, (800, 600), (401, 336)))
                    if not before_press():
                        return "native_input_unexpected_prior_event"
                    if phase == "reordered":
                        emit("dialogue_ready")
                    if phase != "start_missing":
                        emit("new_game")
                    if phase == "correct":
                        emit({"dialogue_probe": "armed"})
                        emit("dialogue_ready")
                    if phase in probes:
                        if phase.endswith("_retired"):
                            emit({"dialogue_probe": "armed"})
                        emit({"dialogue_probe": phase})
                    elif phase == "unknown_probe":
                        emit({"dialogue_probe": "not_a_native_label"})
                    elif phase == "extra_probe_field":
                        emit({"dialogue_probe": "armed", "private": "unused"})
                    return None
                dev.resume.side_effect = resume
                phases = []
                with patch.object(inline, "tap_owned_client", side_effect=tap) as click, \
                        patch.object(inline, "tap_owned_escape") as escape, \
                        patch.object(inline, "Queue", RecordingQueue), \
                        patch.object(inline, "monotonic", lambda: clock[0]):
                    rows, reason = inline._owned(dev, path.parent, path, 9, ProcessLookupError,
                                                 route="first_dialogue", progress=phases.append)
                baseline = list(inline.DIALOGUE_PHASES[1:8])
                observed = {"correct": ["title_seen", "start_clicked", "start_seen", "dialogue_seen"],
                            "premature": ["title_seen"], "reordered": ["title_seen", "start_clicked"],
                            "title_missing": [], "start_missing": ["title_seen", "start_clicked"],
                            }.get(phase, ["title_seen", "start_clicked", "start_seen"])
                self.assertEqual(phases, baseline + observed + ["cleanup_begin", "child_stopped", "cleanup_done"])
                self.assertTrue(budget_reads)
                self.assertEqual(set(budget_reads), {3})
                if phase == "title_missing":
                    click.assert_not_called()
                else:
                    click.assert_called_once()
                escape.assert_not_called()
                if phase == "correct":
                    self.assertIsNone(reason)
                    self.assertEqual([(r["event"], r["fields"]) for r in rows],
                                     [("scene.ready", {"scene": "title"}),
                                      ("scene.entered", {"scene": "00_Z000"}),
                                      ("dialogue.ready", {"scene": "00_Z000", "wait": "first_user_advance"})])
                else:
                    self.assertIsNone(rows)
                    self.assertEqual(reason, {"premature": "native_input_unexpected_prior_event",
                                              "reordered": "inline_message_unavailable",
                                              "title_missing": "inline_dialogue_title_timeout",
                                              "start_missing": "inline_dialogue_start_timeout",
                                              "missing": "inline_dialogue_poll_absent",
                                              "unknown_probe": "inline_message_unavailable",
                                              "extra_probe_field": "inline_message_unavailable",
                                              **probes}[phase])
                rules = script.exports_sync.install.call_args.args[1]
                self.assertEqual([rule["marker"] for rule in rules], ["title", "new_game", "dialogue_ready"])


    def test_dialogue_probe_does_not_apply_to_other_routes(self):
        exe = Path("fixture") / "yosuga.exe"
        dev = Mock()
        dev.spawn.return_value = 123
        session = dev.attach.return_value
        session.is_detached = False
        script = session.create_script.return_value
        script.exports_sync.install.return_value = True

        def emit(marker):
            script.on.call_args.args[1]({"type": "send", "payload": marker}, None)

        def tap(_pid, *, size, point, before_press):
            self.assertTrue(before_press())
            emit({"dialogue_probe": "armed"})
            emit("new_game")
            return None

        dev.resume.side_effect = lambda _: emit("title")
        with patch.object(inline, "tap_owned_client", side_effect=tap):
            result = inline._owned(dev, exe.parent, exe, 1, ProcessLookupError, route="new_game")
        self.assertEqual(result, (None, "inline_message_unavailable"))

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
        for mode in ("normal", "focus_lost", "arm_refused", "moved_before_press", "wrong_dimensions",
                     "held_escape", "held_shift", "late_ctrl", "guarded_normal"):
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

                held = {0x1b} if mode == "held_escape" else {0x10} if mode == "held_shift" else set()
                api.GetAsyncKeyState.side_effect = lambda key: -32768 if key in held else 0

                def arm():
                    if mode == "moved_before_press":
                        api.GetForegroundWindow.return_value = 17
                    if mode == "late_ctrl":
                        held.add(0x11)
                    return mode != "arm_refused"

                def wait(_seconds):
                    if mode == "focus_lost":
                        api.GetForegroundWindow.return_value = 17

                api.GetWindowThreadProcessId.side_effect = owner
                api.GetClientRect.side_effect = rect
                api.SendInput.side_effect = send
                guarded = mode in ("held_escape", "held_shift", "late_ctrl", "guarded_normal")
                self.assertEqual(tap_owned_escape(123, window=91, before_press=arm, api=api, wait=wait,
                                                  check_unheld=guarded), {
                    "normal": None, "guarded_normal": None, "focus_lost": "native_input_up_unverified",
                    "held_escape": "native_input_key_held_refused", "held_shift": "native_input_key_held_refused",
                    "late_ctrl": "native_input_key_held_refused",
                    "arm_refused": "native_input_unexpected_prior_event",
                    "moved_before_press": "native_input_foreground_refused",
                    "wrong_dimensions": "native_input_foreground_refused",
                }[mode])
                self.assertEqual(seen, [0, 2] if mode in ("normal", "focus_lost", "guarded_normal") else [])

    def test_story_key_requires_exact_ordinary_pair_and_unheld_state(self):
        for key, code in (("enter", 0x0d), ("space", 0x20)):
            for held in (None, code, 0x11):
                api = Mock()
                api.GetForegroundWindow.return_value = 91
                api.IsWindowVisible.return_value = 1
                api.GetAsyncKeyState.side_effect = lambda vk: -32768 if vk == held else 0
                seen = []

                def owner(_window, result):
                    result._obj.value = 123
                    return 1

                def rect(_window, result):
                    result._obj.right, result._obj.bottom = 800, 600
                    return 1

                def send(count, event, size):
                    physical = C.cast(event, C.POINTER(_KeyInput)).contents
                    self.assertEqual((count, size, physical.payload.key.vk),
                                     (1, C.sizeof(_KeyInput), code))
                    seen.append(physical.payload.key.flags)
                    return 1

                api.GetWindowThreadProcessId.side_effect = owner
                api.GetClientRect.side_effect = rect
                api.SendInput.side_effect = send
                result = tap_owned_story_key(123, window=91, key=key, before_press=lambda: True,
                                             api=api, wait=lambda _: None)
                self.assertEqual(result, None if held is None else "native_input_key_held_refused")
                self.assertEqual(seen, [0, 2] if held is None else [])
        api = Mock()
        self.assertEqual(tap_owned_story_key(123, window=91, key="escape", before_press=lambda: True, api=api),
                         "native_input_key_refused")
        api.SendInput.assert_not_called()

    def test_discovered_numeric_navigation_key_uses_exact_normal_input_pair(self):
        for key, code in (("vk_51", 0x51), ("vk_5a", 0x5a), ("vk_28", 0x28)):
            self.assertEqual(navigation_virtual_key(key), code)
            for held in (None, code, 0x10, 0x11, 0x12, 0x5b):
                with self.subTest(key=key, held=held):
                    api = Mock()
                    api.GetForegroundWindow.return_value = 91
                    api.IsWindowVisible.return_value = 1
                    api.GetAsyncKeyState.side_effect = lambda vk: -32768 if vk == held else 0
                    sent = []

                    def owner(_window, result):
                        result._obj.value = 123
                        return 1

                    def rect(_window, result):
                        result._obj.right, result._obj.bottom = 800, 600
                        return 1

                    def send(count, event, size):
                        edge = C.cast(event, C.POINTER(_KeyInput)).contents
                        self.assertEqual((count, size, edge.type, edge.payload.key.vk),
                                         (1, C.sizeof(_KeyInput), 1, code))
                        sent.append(edge.payload.key.flags)
                        return 1

                    api.GetWindowThreadProcessId.side_effect = owner
                    api.GetClientRect.side_effect = rect
                    api.SendInput.side_effect = send
                    result = tap_owned_navigation_key(123, window=91, key=key, before_press=lambda: True,
                                                       api=api, wait=lambda _: None)
                    self.assertEqual(result, None if held is None else "native_input_key_held_refused")
                    self.assertEqual(sent, [0, 2] if held is None else [])
        for key in ("vk_10", "vk_12", "vk_5b", "vk_51+shift", "vk_1b", "vk_5A", "vk_00", "q", None):
            api = Mock()
            self.assertIsNone(navigation_virtual_key(key))
            self.assertEqual(tap_owned_navigation_key(123, window=91, key=key,
                                                       before_press=lambda: True, api=api),
                             "native_input_key_refused")
            api.SendInput.assert_not_called()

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
