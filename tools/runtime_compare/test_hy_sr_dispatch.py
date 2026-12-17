import json
import shutil
import struct
import subprocess
import unittest

from native import hy_sr_dispatch as hy

BASE, SNAP, DISPATCH, CALLER = 0x400000, 0x5DFFF4, 0x424B14, 0x424A6D
AVG, SUB, PANEL, TEXT, WAIT, VM, MES, MBACK, MTEXT, MWAIT = range(0x700000, 0x70A000, 0x1000)
_FIXTURE = r"""
const fs = require('fs'), vm = require('vm');
const sample = JSON.parse(fs.readFileSync(0, 'utf8'));
const memory = new Map(), out = {sites: [], messages: []};
function load(rows) {
    for (const [address, bytes] of rows) bytes.forEach((b,i) => memory.set(address+i,b));
}
load(sample.init);
function ptr(address) {
    function read(n) {
        const result = Array.from({length:n},(_,i)=>memory.get(address+i));
        if (result.some(b=>b===undefined)) throw Error('unreadable');
        return Buffer.from(result);
    }
    return {readU8:()=>read(1).readUInt8(),readU32:()=>read(4).readUInt32LE(),
        readS32:()=>read(4).readInt32LE(),readByteArray:read,toUInt32:()=>address};
}
let hook;
const path = 'C:\\Fixture\\SR.exe';
const scope = {
    ptr, send: event => out.messages.push(event), rpc: {},
    Interceptor: {attach(site,reducer) { hook = reducer; out.sites.push(site.toUInt32()); return {}; },
                  flush() {}},
    Process: {platform:'windows',arch:sample.arch,mainModule:{base:ptr(0x400000),size:sample.size,path}}
};
vm.runInNewContext(fs.readFileSync(process.argv[1],'utf8'),scope);
out.ready = scope.rpc.exports.install(sample.wrongPath ? 'C:\\Other\\SR.exe' : path);
if (out.ready) for (const call of sample.calls) {
    load(call.before);
    const state = {returnAddress:ptr(call.caller), context:{eax:ptr(call.receiver)}};
    hook.onEnter.call(state);
    load(call.after);
    hook.onLeave.call(state);
}
console.log(JSON.stringify(out));
"""


def packed(*values):
    return list(struct.pack("<" + "I" * len(values), *values))


def memory(*, patched=False):
    return [
        (DISPATCH, list(bytes.fromhex("558bec83c4d0535657" if not patched else "cc8bec83c4d0535657"))),
        (0x587AB8, packed(AVG)), (AVG, packed(0x588204)), (AVG + 0x54, [1, 1]),
        (0x5FF65C, [1]), (0x5CD398, [0] * 16 + [254, 255, 255, 255] + [0] * 8 + [255, 255, 255, 31]),
        (AVG + 0x82, [0, 0, 0]), (0x5FD10C, packed(100)), (SUB + 0x1E8, packed(4, 27, 150)),
        (AVG + 0x68, packed(VM)), (AVG + 0x74, packed(SUB)),
        (SUB, packed(0x5875EC)), (SUB + 0xA8, packed(PANEL, TEXT)),
        (SUB + 0x50, packed(MBACK)), (SUB + 0x58, packed(MTEXT, MWAIT)), (SUB + 0x78, packed(MES)),
        (MES, packed(0x5C9D20)), (MBACK, packed(0x5C9D20)),
        (MTEXT, packed(0x5C9D20)), (MWAIT, packed(0x5C9E94)),
        (MBACK + 0x2C, packed(MES)), (MTEXT + 0x2C, packed(MBACK)),
        (MES + 0x24, [1, 1]), (MBACK + 0x24, [1, 1]),
        (MTEXT + 0x24, [1, 1]), (MWAIT + 0x24, [1, 1]),
        (SUB + 0xFC, packed(WAIT)), (SUB + 0x108, [1]), (SUB + 0x238, [1]),
        (PANEL, packed(0x5C9D20)), (TEXT, packed(0x5C9D20)), (WAIT, packed(0x5C9E94)),
        (TEXT + 0x2C, packed(PANEL)), (WAIT + 0x2C, packed(PANEL)),
        (PANEL + 0x24, [1, 1]), (TEXT + 0x24, [1, 1]), (WAIT + 0x24, [1, 1]),
        (VM + 0x64, [0]),
    ]


def state(alias, script, pc, *, kind=0, mode=1, yielded=False):
    crc = 0x306B85E3 if script == 1 else 0xD9D300C2
    return [
        (SNAP + 0x95C, list(alias.encode().ljust(16, b"\0"))),
        (SNAP + 0xDA4, list(struct.pack("<iIiBB", script, crc, pc, 0, 0))),
        (SNAP, [kind]), (AVG + 0x55, [mode]), (VM + 0x64, [int(yielded)]),
    ]


def invocation(*, alias="a01", script=1, pc=132, caller=CALLER, receiver=VM, tail=()):
    return dict(caller=caller, receiver=receiver, before=state(alias, script, pc),
                after=state(alias, script, pc + 2, kind=1, mode=3, yielded=True) + list(tail))


def run(*calls, patched=False, arch="ia32", size=0x251000, wrong_path=False):
    sample = dict(init=memory(patched=patched), arch=arch, size=size, calls=calls, wrongPath=wrong_path)
    p = subprocess.run(["node", "-e", _FIXTURE, str(hy.SCRIPT)], input=json.dumps(sample),
                       text=True, capture_output=True, check=True)
    return json.loads(p.stdout)


def host_row(payload, t_us=0):
    return hy.decode_message({"type": "send", "payload": payload}, None, t_us)


@unittest.skipUnless(shutil.which("node"), "Node required for generated Gum fixture")
class HyDispatchTests(unittest.TestCase):
    def test_two_distinct_scripts_and_three_pcs_use_same_production_hook(self):
        r = run(invocation(), invocation(pc=172), invocation(alias="B02_intro", script=8, pc=718,
                tail=[(WAIT + 0x25, [0]), (AVG + 0x55, [2])]))
        self.assertTrue(r["ready"])
        self.assertEqual(r["sites"], [DISPATCH])
        rows = [host_row(p, t * 10) for t, p in enumerate(r["messages"])]
        self.assertEqual(len(rows), 3)
        self.assertEqual([(x["fields"]["before_alias"], x["fields"]["after_pc"]) for x in rows],
                         [("a01", 134), ("a01", 174), ("B02_intro", 720)])
        self.assertEqual([x["event"] for x in rows], [hy.RAW_EVENT] * 3)
        self.assertEqual([x["t_us"] for x in rows], [0, 10, 20])
        self.assertIs(rows[0]["fields"]["novel_wait_visible"], True)
        self.assertIs(rows[2]["fields"]["novel_controls_known"], True)
        self.assertIs(rows[2]["fields"]["novel_wait_visible"], False)
        self.assertEqual(rows[2]["fields"]["avg_mode"], 2)
        # Raw stream never leaks receiver, pointers, bytes, or free-form data.
        self.assertEqual(rows[0]["fields"].keys(), hy.FIELD_TYPES.keys())

    def test_barriers_only_not_a_hot_opcode_stream(self):
        simple = invocation(pc=82)
        simple["after"] = state("a01", 1, 84)  # ordinary completion, not a yield
        timer = invocation(pc=1050)
        timer["after"] = state("a01", 1, 1052, mode=2, yielded=True)  # kind can remain zero
        r = run(simple, invocation(), simple, timer, invocation(pc=1200))
        self.assertEqual([host_row(p)["fields"]["after_pc"] for p in r["messages"]], [134, 1052, 1202])
        self.assertEqual(host_row(r["messages"][1])["fields"]["after_kind"], 0)

    def test_regular_dialogue_is_reported_from_the_same_vm_site(self):
        stable = invocation(pc=172, tail=[(WAIT + 0x25, [0])])
        broken_parent = invocation(pc=172, tail=[(MTEXT + 0x2C, packed(PANEL))])
        r = run(stable, broken_parent)
        self.assertEqual(r["sites"], [DISPATCH])
        a, b = [host_row(p)["fields"] for p in r["messages"]]
        self.assertEqual((a["message_controls_known"], a["message_text_visible"],
                          a["message_wait_visible"], a["novel_wait_visible"]), (True, True, True, False))
        self.assertEqual((b["message_controls_known"], b["message_wait_visible"]), (False, False))
        self.assertEqual((a["message_cell_delay_units"], a["user_delay_percent"],
                          a["message_skip_at_observation"]), (150, 100, False))
        self.assertEqual((a["message_added_cells"], b["message_added_cells"]), (23, -1))
        self.assertEqual(b["message_cell_delay_units"], -1)
        instant = host_row(run(invocation(pc=172, tail=[(SUB + 0x1F0, packed(0))]))["messages"][0])
        self.assertEqual(instant["fields"]["message_cell_delay_units"], 0)

    def test_locale_receipt_validates_flag_and_whole_table_independently(self):
        disabled = invocation(tail=[(0x5FF65C, [0])])
        other_table = invocation(tail=[(0x5FF65C, [1]), (0x5CD398 + 31, [0x3f])])
        result = run(invocation(), disabled, other_table)
        fields = [host_row(p)["fields"] for p in result["messages"]]
        self.assertEqual([(f["dbcs_enabled"], f["cp932_lead_table"]) for f in fields],
                         [(True, True), (False, True), (True, False)])

    def test_wrong_site_context_and_process_create_no_evidence(self):
        for settings in (dict(patched=True), dict(arch="x64"), dict(size=0x260000), dict(wrong_path=True)):
            self.assertEqual(run(invocation(), **settings), dict(ready=False, sites=[], messages=[]))
        compact = run(invocation(caller=0x4262E7), invocation(receiver=AVG),
                      invocation(tail=[(AVG + 0x68, packed(VM + 4))]))
        self.assertEqual(compact["messages"], [])

    def test_known_hidden_instead_of_unknown_controls_and_one_sanitized_fault(self):
        result = run(invocation(tail=[(WAIT + 0x2C, packed(SUB))]))
        fields = host_row(result["messages"][0])["fields"]
        self.assertEqual((fields["novel_controls_known"], fields["novel_wait_visible"]), (False, False))
        bad = invocation(alias="bad\nlabel")
        self.assertEqual(run(bad, invocation())["messages"], ["context_unavailable"])
        with self.assertRaisesRegex(hy.DispatchUnavailable, "inline_context_unavailable"):
            host_row("context_unavailable")

    def test_host_rejects_wrong_types_fields_or_raw_data(self):
        good = run(invocation())["messages"][0]
        malformed = [dict(good, schema=True), dict(good, event="dialogue.waiting")]
        for key, value in (("after_pc", True), ("before_crc", -1), ("novel_finished", 1),
                           ("before_alias", "a01\nPRIVATE"), ("prv_data", "DO_NOT_EXPORT")):
            malformed.append(dict(good, fields={**good["fields"], key: value}))
        for payload in malformed:
            with self.assertRaises(hy.DispatchUnavailable) as exc:
                host_row(payload)
            self.assertNotIn("PRIVATE", str(exc.exception))
        with self.assertRaisesRegex(hy.DispatchUnavailable, "inline_message_unavailable"):
            hy.decode_message({"type": "send", "payload": good}, b"raw", 0)
        with self.assertRaisesRegex(hy.DispatchUnavailable, "inline_state_unavailable"):
            host_row(good, False)
