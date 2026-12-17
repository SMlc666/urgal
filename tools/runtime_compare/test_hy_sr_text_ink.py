"""Generated controls: no Frida process, original pixels, or game data."""
import json
from pathlib import Path
import shutil
import struct
import subprocess
import unittest


SCRIPT = Path(__file__).with_name("native") / "hy_sr_text_ink.js"
BLIT = 0x4D059C
AVG, SUB, NOVEL, NTEXT, MES, MBACK, MTEXT, DST, SRC, STACK = range(0x700000, 0x70A000, 0x1000)
DEST_DATA, SOURCE_DATA = 0x800000, 0x900000
LAYOUTS = {
    "message": (0x4315C4, 0x108, 0x200, MTEXT, MBACK),
    "novel": (0x43206B, 0x238, 0x5AC, NTEXT, NOVEL),
}
_FIXTURE = r"""
const fs = require('fs'), vm = require('vm');
const sample = JSON.parse(fs.readFileSync(0, 'utf8'));
const memory = new Map(), out = { sites: [], arms: [], notices: [], reads: [] };
function load(rows) {
    for (const [address, bytes] of rows) bytes.forEach((b,i) => memory.set(address + i, b));
}
load(sample.memory);
function ptr(address) {
    function read(size) {
        if (address >= 0x800000) out.reads.push([address, size]);
        const row = Array.from({length:size}, (_,i) => memory.get(address+i));
        if (row.some(byte => byte === undefined)) throw Error('unreadable');
        return Buffer.from(row);
    }
    return { toInt32:()=>address|0, toUInt32:()=>address>>>0,
        readU8:()=>read(1).readUInt8(), readU32:()=>read(4).readUInt32LE(),
        readS32:()=>read(4).readInt32LE(), readByteArray:read };
}
const path = 'C:\Fixture\SR.exe';
let hook;
const env = {
    ptr, send: event => out.notices.push(event), rpc: {},
    Process: { platform: 'windows', arch: sample.arch,
        mainModule: { base: ptr(0x400000), size: 0x251000, path } },
    Interceptor: { attach(site, callbacks) {
        out.sites.push(site.toUInt32()); hook = callbacks; return {};
    }, flush() {} }
};
vm.runInNewContext(fs.readFileSync(process.argv[1], 'utf8'), env);
const api = env.rpc.exports;
out.ready = api.install(sample.foreign ? 'C:\Other\SR.exe' : path);
if (out.ready) for (const op of sample.ops) {
    load(op.before ?? []);
    if (op.arm) {
        out.arms.push(api.arm(op.arm));
    } else if (op.disarm) {
        api.disarm();
    } else {
        const context = {};
        for (const [key, value] of Object.entries(op.context)) context[key] = ptr(value);
        const local = { context, returnAddress: ptr(op.caller) };
        hook.onEnter.call(local);
        load(op.after);
        if (op.cancelInside) api.disarm();
        hook.onLeave.call(local, ptr(op.retval));
    }
}
console.log(JSON.stringify(out));
"""


def i32(*values):
    return list(struct.pack("<" + "i" * len(values), *values))


def panel(addr, parent=0, bitmap=0):
    return [(addr, i32(0x5C9D20)), (addr + 0x24, [1, 1]),
            (addr + 0x2C, i32(parent)), (addr + 0x60, i32(bitmap))]


def memory(*, patched=False):
    return [
        (BLIT, list(bytes.fromhex("558bec83c4c8535657" if not patched else "cc8bec83c4c8535657"))),
        (0x4315BF, list(bytes.fromhex("e8d8ef0900"))),
        (0x432066, list(bytes.fromhex("e831e50900"))),
        (0x587AB8, i32(AVG)), (AVG, i32(0x588204)), (AVG + 0x54, [1, 3]),
        (AVG + 0x74, i32(SUB)), (SUB, i32(0x5875EC)),
        (SUB + 0xA8, i32(NOVEL, NTEXT)), (SUB + 0x78, i32(MES)),
        (SUB + 0x50, i32(MBACK)), (SUB + 0x58, i32(MTEXT)),
        (SUB + 0x200, i32(SRC)), (SUB + 0x5AC, i32(SRC)),
        (SUB + 0x108, [1]), (SUB + 0x238, [1]),
        (DST + 0x34, [1]), (DST + 0x38, i32(520, 384, DEST_DATA, 528)),
        (SRC + 0x34, [1]), (SRC + 0x38, i32(520, 20, SOURCE_DATA, 528)),
    ] + panel(NOVEL) + panel(NTEXT, NOVEL, DST) + panel(MES) + panel(MBACK, MES) + panel(MTEXT, MBACK, DST)


def attempt(style, *, caller=None, width=20, height=20, x=0, y=24, src=SRC, dest=DST,
            old=None, new=1, ret=1, owner=SUB, before=(), after=(), cancel_inside=False):
    tag, field, _, _, _ = LAYOUTS[style]
    row_address = DEST_DATA + y * 528 + x
    init = [(AVG + 0x55, [5]), (SUB + field, [4]),
            (STACK, i32(tag, height, width, 0, x, src))]
    # Allocate only the small generated test rectangle, never a source pixel.
    init += [(row_address + row * 528, [0] * 20) for row in range(20)]
    if old is not None:
        init += [(row_address, [old])]
    return dict(caller=tag if caller is None else caller,
                context=dict(eax=dest, ebx=owner, ecx=y, edx=x, esp=STACK), retval=ret,
                before=init + list(before), after=[(row_address, [new]), *after], cancelInside=cancel_inside)


def run(*ops, patched=False, arch="ia32", foreign=False, overlay=()):
    sample = dict(memory=memory(patched=patched) + list(overlay), ops=ops, foreign=foreign, arch=arch)
    result = subprocess.run(
        ["node", "-e", _FIXTURE, str(SCRIPT)], input=json.dumps(sample),
        capture_output=True, text=True, check=True,
    )
    return json.loads(result.stdout)


def event(style):
    return {"schema": 1, "event": "hy.text.mask_ink", "fields": {"style": style}}


@unittest.skipUnless(shutil.which("node"), "Node required for generated Gum fixture")
class TextMaskInkTests(unittest.TestCase):
    def test_one_hook_for_both_roles_and_one_notice_per_arm(self):
        for style in LAYOUTS:
            with self.subTest(style=style):
                got = run({"arm": style}, {"arm": style}, attempt(style, new=0),
                          attempt(style, ret=0x10001), attempt(style, new=9))
                self.assertTrue(got["ready"])
                self.assertEqual(got["sites"], [BLIT])
                self.assertEqual(got["arms"], [True, False])
                self.assertEqual(got["notices"], [event(style)])

    def test_earlier_unresolved_owned_copy_refuses_later_ink_as_first(self):
        for earlier in (
            {"old": 1}, {"old": 1, "new": 2}, {"old": 1, "new": 0},
            {"width": 521}, {"ret": 0},
            {"after": [(NTEXT + 0x25, [0])]},
            {"before": [(DST + 0x44, i32(19))]},
        ):
            with self.subTest(earlier=earlier):
                first = attempt("novel", **earlier)
                # Restore any deliberate structural fault before a clean later copy.
                later = attempt("novel", before=[(NTEXT + 0x25, [1]), (DST + 0x44, i32(528))])
                got = run({"arm": "novel"}, first, later)
                self.assertEqual(got["notices"], [])

    def test_unarmed_wrong_site_owner_geometry_and_source_do_not_read_pixels(self):
        probes = [
            {}, {"caller": 0x430EC3}, {"caller": 0x4315C4}, {"owner": SUB + 4},
            {"dest": SRC}, {"src": DST}, {"height": 21}, {"width": 0}, {"width": 521},
            {"width": 19}, {"x": -20}, {"x": 520}, {"y": 23}, {"y": 384},
            {"before": [(DST + 0x44, i32(19))]},
            {"before": [(SRC + 0x40, i32(DEST_DATA))]},
            {"before": [(STACK + 12, i32(1))]},
            {"before": [(NTEXT + 0x2C, i32(MES))]},
            {"before": [(AVG + 0x55, [8])]},
            {"before": [(NOVEL + 0x25, [0])]},
        ]
        for i, case in enumerate(probes):
            with self.subTest(case=case):
                prefix = [] if i == 0 else [{"arm": "novel"}]
                got = run(*prefix, attempt("novel", **case))
                self.assertEqual((got["notices"], got["reads"]), ([], []))

    def test_changed_holder_or_snapshot_or_disarm_refuses(self):
        for kwargs in (
            {"cancel_inside": True},
            {"after": [(NTEXT + 0x60, i32(SRC))]},
            {"after": [(DST + 0x40, i32(DEST_DATA + 4))]},
            {"after": [(AVG + 0x54, [0])]},
        ):
            with self.subTest(kwargs=kwargs):
                got = run({"arm": "novel"}, attempt("novel", **kwargs))
                self.assertEqual(got["notices"], [])
                self.assertEqual(len(got["reads"]), 20)

    def test_arm_refuses_wrong_role_state_or_unowned_build(self):
        got = run({"arm": "unknown"}, {"arm": ["novel"]},
                  {"arm": "novel", "before": [(AVG + 0x55, [5])]},
                  {"arm": "message", "before": [(AVG + 0x55, [3]), (MBACK + 0x2C, i32(NOVEL))]})
        self.assertEqual(got["arms"], [False, False, False, False])
        for kwargs in ({"patched": True}, {"foreign": True}, {"arch": "x64"},
                       {"overlay": [(0x432066, [0])]}):
            with self.subTest(kwargs=kwargs):
                got = run({"arm": "novel"}, **kwargs)
                self.assertFalse(got["ready"])
                self.assertEqual(got["sites"], [])
