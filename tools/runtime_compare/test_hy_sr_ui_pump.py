import json
import shutil
import struct
import subprocess
import unittest
from unittest.mock import Mock, patch

import capture_hy_inline as capture
from native import hy_sr_ui_pump as pump

BASE, PUMP, WRAPPER, TITLE_RETURN = 0x400000, 0x4167E4, 0x41F123, 0x41FED0
STACK, OWNER, HYP, TITLE, ROOT, PANEL, START, MENU = range(0x700000, 0x708000, 0x1000)
FRAME = STACK + 0x34
HYP_GLOBAL, OWNER_GLOBAL, TITLE_GLOBAL = 0x58155C, 0x583954, 0x58A080
PAYLOAD = {"schema": 1, "event": pump.RAW_EVENT, "fields": {"surface": "title", "start_ready": True}}

# Exercise the production callback against generated Gum register/memory doubles.
_FIXTURE = r"""
const fs = require('fs'), vm = require('vm');
const sample = JSON.parse(fs.readFileSync(0, 'utf8'));
const cells = new Map(), out = {sites:[], messages:[]};
let tear, hook;
function load(rows) {
    for (const [at, bytes] of rows) bytes.forEach((b, i) => cells.set(at+i, b));
}
function ptr(at) {
    function read(n) {
        if (tear && tear.at === at && --tear.n === 0) load(tear.rows);
        const bytes = Array.from({length:n}, (_,i)=>cells.get(at+i));
        if (bytes.some(b=>b===undefined)) throw Error('private error sentinel');
        return Buffer.from(bytes);
    }
    return {toUInt32:()=>at, readU8:()=>read(1).readUInt8(),
        readU32:()=>read(4).readUInt32LE(), readByteArray:read};
}
const path = 'C:\\Fixtures\\SR.exe';
const scope = {ptr, send: p=>out.messages.push(p), rpc:{},
    Interceptor:{attach(at, callbacks){out.sites.push(at.toUInt32()); hook=callbacks; return {};},flush(){}},
    Process:{platform:sample.platform,arch:sample.arch,
             mainModule:{base:ptr(0x400000),size:sample.size,path}}};
load(sample.init);
vm.runInNewContext(fs.readFileSync(process.argv[1], 'utf8'), scope);
const executable = sample.wrongPath ? 'C:\\Other\\SR.exe' : '\\\\?\\'+path;
out.ready = sample.passive ? scope.rpc.exports.install(executable, sample.navigation ?? null, false, false, true)
    : scope.rpc.exports.install(executable);
if (out.ready) for (const call of sample.calls) {
    load(call.rows);
    tear = call.tear;
    const invocation = {returnAddress:ptr(call.caller), context:
        Object.fromEntries(Object.entries(call.context).map(([reg, at])=>[reg, ptr(at)])),
        threadId:call.thread};
    hook.onEnter.call(invocation);
    load(call.between || []);
    if (call.reenter) hook.onEnter.call({...invocation, returnAddress:ptr(call.caller+3)});
    if (!call.unclosed) hook.onLeave.call(invocation);
}
out.progress = scope.rpc.exports.progress();
if (sample.passive) out.census = scope.rpc.exports.titleCensusProgress();
console.log(JSON.stringify(out));
"""


def u32(value):
    return list(struct.pack("<I", value))


def memory():
    return [
        (PUMP, list(bytes.fromhex("558bec83c4d8535657"))),
        (WRAPPER - 5, list(bytes.fromhex("e8c176ffff"))),
        (TITLE_RETURN - 5, list(bytes.fromhex("e810f2ffff"))),
        (FRAME + 4, u32(TITLE_RETURN)), (FRAME - 0x28, u32(OWNER)),
        (0x5DC740, u32(HYP_GLOBAL)), (HYP_GLOBAL, u32(HYP)),
        (0x5DC744, u32(OWNER_GLOBAL)), (OWNER_GLOBAL, u32(OWNER)), (OWNER, u32(0x584824)),
        (0x5DC75C, u32(TITLE_GLOBAL)), (TITLE_GLOBAL, u32(TITLE)),
        (OWNER + 0x0C, [0]), (OWNER + 0x34, [0]), (OWNER + 0x39, [0]),
        (HYP + 0x4D8, u32(ROOT)), (TITLE, u32(0x58A4E4)), (TITLE + 0xA4, [1]),
        (TITLE + 0x50, u32(PANEL)), (TITLE + 0x54, u32(MENU)),
        (TITLE + 0x58, u32(START)), (TITLE + 0xAC, u32(START)),
        (PANEL, u32(0x5C9D20)), (PANEL + 0x24, [1, 1]), (PANEL + 0x2C, u32(ROOT)),
        (MENU, u32(0x5C9D20)), (MENU + 0x24, [1, 1]), (MENU + 0x2C, u32(PANEL)),
        (START, u32(0x5C9E94)), (START + 0x24, [1, 1]), (START + 0x2C, u32(MENU)),
    ]


def call(*rows, caller=WRAPPER, tear=None, **registers):
    return dict(caller=caller, rows=rows, tear=tear,
                context=dict({"esp": STACK, "ebp": FRAME, "eax": HYP, "ebx": OWNER, "edx": OWNER},
                             **registers))


def run(*calls, rows=(), **settings):
    spec = dict(dict(init=memory() + list(rows), calls=calls, platform="windows", arch="ia32",
                     size=0x251000, wrongPath=False), **settings)
    p = subprocess.run(["node", "-e", _FIXTURE, str(pump.SCRIPT)], input=json.dumps(spec),
                       text=True, capture_output=True, check=True)
    return json.loads(p.stdout)


class HyUIPumpWireTests(unittest.TestCase):
    def test_wire(self):
        self.assertEqual(pump.decode_message({"type": "send", "payload": PAYLOAD}, None, 47),
                         dict(event=pump.RAW_EVENT, t_us=47, fields=PAYLOAD["fields"]))

    def test_only_positive_typed_payload_and_no_raw_fields(self):
        for fields in (dict(PAYLOAD["fields"], start_ready=1), dict(PAYLOAD["fields"], start_ready=False),
                       dict(PAYLOAD["fields"], surface="story"), dict(PAYLOAD["fields"], owner=OWNER)):
            with self.subTest(fields=fields), self.assertRaises(pump.DispatchUnavailable):
                pump.decode_message({"type": "send", "payload": dict(PAYLOAD, fields=fields)}, None, 0)
        for received, data, clock in ((PAYLOAD, b"", 0), (PAYLOAD, None, True),
                                      (dict(PAYLOAD, schema=True), None, 0)):
            with self.assertRaises(pump.DispatchUnavailable):
                pump.decode_message({"type": "send", "payload": received}, data, clock)
        with self.assertRaisesRegex(pump.DispatchUnavailable, "^inline_context_unavailable$"):
            pump.decode_message({"type": "send", "payload": "context_unavailable"}, None, 0)


@unittest.skipUnless(shutil.which("node"), "Node required for generated Gum fixture")
class HyUIPumpHookTests(unittest.TestCase):
    def test_one_shared_pump_hook_and_one_admission_despite_idle_repetitions(self):
        self.assertEqual(run(*([call()] * 30)), dict(ready=True, sites=[PUMP], messages=[PAYLOAD], progress="ready"))

    def test_wrong_build_platform_path_or_landmark(self):
        for settings in (dict(arch="x64"), dict(platform="linux"), dict(wrongPath=True), dict(size=0),
                         dict(rows=[(PUMP, [0xCC])]), dict(rows=[(WRAPPER - 5, [0xCC])])):
            with self.subTest(settings=settings):
                self.assertEqual(run(call(), **settings), dict(ready=False, sites=[], messages=[], progress="no_pump"))

    def test_common_pump_other_contexts_and_bad_owner_never_admit(self):
        for bad in (call(caller=WRAPPER - 3), call(edx=ROOT), call(ebx=ROOT), call(eax=ROOT),
                    call(edx=1, ebx=1),
                    call((0x5DC740, u32(OWNER))), call((OWNER_GLOBAL, u32(ROOT))),
                    call((OWNER, u32(0x584800))), call((OWNER + 0x0C, [1])),
                    call((OWNER + 0x34, [1])), call((OWNER + 0x39, [1]))):
            with self.subTest(call=bad):
                self.assertEqual(run(bad)["messages"], [])

    def test_progress_is_bounded_monotone_and_never_admits_on_partial_proof(self):
        arguments = [
            (), (call(caller=WRAPPER - 5),), (call(edx=ROOT),),
            (call((OWNER_GLOBAL, u32(ROOT))),),
            (call((TITLE + 0xA4, [0])),), (call((PANEL + 0x24, [0])),),
            (call((MENU + 0x25, [0])),), (call((START + 0x25, [0])),),
            (call(tear=dict(at=HYP_GLOBAL, n=2, rows=[(OWNER + 0x34, [1])])),),
            (call(),),
        ]
        stages = (
            "no_pump", "pump_seen", "common_wait", "wait_context",
            "owner_verified", "title_verified", "panel_verified", "menu_verified", "start_verified", "ready",
        )
        self.assertEqual(pump.PROGRESS, frozenset(stages))
        for calls, stage in zip(arguments, stages, strict=True):
            with self.subTest(stage=stage):
                observed = run(*calls)
                self.assertEqual(observed["progress"], stage)
                self.assertEqual(observed["messages"], [PAYLOAD] if stage == "ready" else [])
        self.assertEqual(run(call((START + 0x25, [0])), call(caller=WRAPPER - 5))["progress"],
                         "menu_verified")

    def test_active_surface_follows_state_not_parent_frame(self):
        def frame(*state):
            return call((FRAME + 4, u32(0x41FF2C)), (FRAME - 0x28, u32(ROOT)), *state,
                        ebp=0, esp=0)
        self.assertEqual(run(frame())["messages"], [PAYLOAD])
        # A stale title object behind a different active surface may still be
        # allocated. Detached or hidden components must not authorize a click.
        for state in ((PANEL + 0x2C, u32(0)), (PANEL + 0x25, [0]), (OWNER + 0x39, [1])):
            with self.subTest(state=state):
                self.assertEqual(run(frame(state))["messages"], [])

    def test_title_uses_the_authored_nested_parent_chain(self):
        self.assertEqual(run(call())["messages"], [PAYLOAD])
        for state in ((START + 0x2C, u32(PANEL)), (MENU + 0x2C, u32(ROOT)),
                      (TITLE + 0x54, u32(PANEL)), (MENU + 0x24, [0])):
            with self.subTest(state=state):
                self.assertEqual(run(call(state))["messages"], [])

    def test_fake_or_unavailable_start_is_not_ready(self):
        for bad in ((START, u32(0x5C9D20)), (TITLE + 0xA4, [0]), (TITLE + 0xAC, u32(ROOT)),
                    (START + 0x24, [0]), (START + 0x25, [0]), (PANEL + 0x25, [0]),
                    (START + 0x2C, u32(ROOT)), (PANEL + 0x2C, u32(OWNER)),
                    (0x5DC75C, u32(OWNER))):
            with self.subTest(row=bad):
                self.assertEqual(run(call(bad))["messages"], [])

    def test_torn_readiness_snapshot_does_not_admit_then_valid_wait_can_emit(self):
        for broken in ((OWNER_GLOBAL, u32(ROOT)), (OWNER + 0x34, [1]),
                       (START + 0x25, [0]), (TITLE + 0x58, u32(ROOT))):
            # Tear at the beginning of the second sample, after the first fully passed.
            unstable = call(tear=dict(at=HYP_GLOBAL, n=2, rows=[broken]))
            with self.subTest(broken=broken):
                self.assertEqual(run(unstable)["messages"], [])
                self.assertEqual(run(unstable, call(*memory()), call())["messages"], [PAYLOAD])

    def test_read_fault_emits_fixed_unavailable_only_once_no_raw_error(self):
        bad = call((TITLE_GLOBAL, u32(ROOT)))
        self.assertEqual(run(bad, bad, call(*memory()))["messages"], ["context_unavailable"])


FREE, ALT_FREE, RANK, ROOT_MEMBERS, PANEL_MEMBERS, MENU_MEMBERS = range(0x709000, 0x70F000, 0x1000)
CENSUS_PAYLOAD = {"schema": 1, "event": pump.CENSUS_EVENT,
                  "fields": {"surface": "title", "controls": ["start", "free_play"]}}
CANDIDATES = {"status": "candidate_pair", "controls": ["start", "free_play"]}


def component(p, type_, parent, bounds, callback=None, children=None):
    rows = [(p, u32(type_)), (p + 0x24, [1, 1, 0, 1]), (p + 0x2C, u32(parent)),
            (p + 0x54, u32(0))]
    rows.extend((p + 0x68 + i * 4, u32(v)) for i, v in enumerate(bounds))
    if callback is not None:
        rows += [(p + 0xB0, u32(callback)), (p + 0xB4, u32(TITLE)), (p + 0x148, [1])]
    if children is not None:
        begin, *ids = children
        rows += [(p + 0x34, u32(begin)), (p + 0x38, u32(begin + 4 * len(ids)))]
        rows.extend((begin + 4 * i, u32(v)) for i, v in enumerate(ids))
    return rows


def census_memory():
    panel, button = 0x5C9D20, 0x5C9E94
    return [(HYP, u32(0x58369C)), (HYP + 0x2D8, [2]), (HYP + 0x388, u32(0)),
            (TITLE + 0x68, u32(FREE)), (OWNER + 8, u32(17))] \
        + component(ROOT, panel, 0, (0, 0, 640, 480), children=(ROOT_MEMBERS, PANEL)) \
        + component(PANEL, panel, ROOT, (0, 0, 640, 480), children=(PANEL_MEMBERS, MENU)) \
        + component(MENU, panel, PANEL, (20, 20, 300, 300),
                    children=(MENU_MEMBERS, START, FREE, RANK)) \
        + component(START, button, MENU, (15, 16, 70, 30), callback=0x442EA8) \
        + component(FREE, button, MENU, (15, 116, 70, 30), callback=0x443070) \
        + component(ALT_FREE, button, MENU, (15, 116, 70, 30), callback=0x443070) \
        + component(RANK, button, MENU, (15, 156, 70, 30), callback=0x4430D8)


def census_call(*rows, thread=17, between=(), reenter=False, unclosed=False, **scope):
    return dict(call(*rows, **scope), thread=thread, between=between, reenter=reenter, unclosed=unclosed)


def census(*calls, rows=(), **settings):
    return run(*calls, passive=True, rows=census_memory() + list(rows), **settings)


class HyTitleCensusHostTests(unittest.TestCase):
    def test_separate_bounded_wire(self):
        self.assertEqual(pump.decode_title_census({"type": "send", "payload": CENSUS_PAYLOAD}, None, 6),
                         CANDIDATES)
        for controls in ([], ["start"], ["start", "start"], ["free_play", "start"],
                         ["start", "free_play", "config"], ["start", FREE]):
            payload = dict(CENSUS_PAYLOAD, fields=dict(CENSUS_PAYLOAD["fields"], controls=controls))
            with self.subTest(controls=controls), self.assertRaises(pump.DispatchUnavailable):
                pump.decode_title_census({"type": "send", "payload": payload}, None, 6)
        for payload, data, t in ((CENSUS_PAYLOAD, b"A", 0), (PAYLOAD, None, 6),
                                 (CENSUS_PAYLOAD, None, True),
                                 (dict(CENSUS_PAYLOAD, fields=dict(CENSUS_PAYLOAD["fields"], owner=OWNER)), None, 0)):
            with self.subTest(payload=payload), self.assertRaises(pump.DispatchUnavailable):
                pump.decode_title_census({"type": "send", "payload": payload}, data, t)
        with self.assertRaises(pump.DispatchUnavailable):
            pump.decode_message({"type": "send", "payload": CENSUS_PAYLOAD}, None, 6)

    @patch.object(capture, "tap_owned_client", side_effect=AssertionError("unexpected input"))
    @patch.object(capture, "observe_owned_window", return_value="foreground_expected")
    def test_passive_entry_only_loads_ui_and_cleans_up(self, window, tap):
        device, exe = Mock(), "SR.exe"
        device.spawn.return_value = 78211
        session = device.attach.return_value
        session.is_detached = False
        script = session.create_script.return_value
        script.exports_sync.install.return_value = True
        device.resume.side_effect = lambda pid: script.on.call_args.args[1](
            {"type": "send", "payload": CENSUS_PAYLOAD}, None)
        self.assertEqual(capture.observe(device, ".", exe, None, (), title_census=True),
                         (CANDIDATES, None))
        self.assertEqual(session.create_script.call_count, 1)
        script.exports_sync.install.assert_called_once_with(exe, None, False, False, True)
        window.assert_called_once_with(78211, size=(640, 480))
        tap.assert_not_called()
        device.kill.assert_called_once_with(78211)
        session.detach.assert_called_once()
        device.reset_mock()
        window.return_value = "background_expected"
        self.assertEqual(capture.observe(device, ".", exe, None, (), title_census=True),
                         (None, "inline_title_census_window_unverified"))
        tap.assert_not_called()
        self.assertEqual(capture.observe(device, ".", exe, {}, (), title_census=True),
                         (None, "inline_title_census_scope"))


@unittest.skipUnless(shutil.which("node"), "Node required for generated Gum fixture")
class HyTitleCensusHookTests(unittest.TestCase):
    def test_one_bracketed_pair_independent_of_authored_coordinates(self):
        for rows in ((), ((FREE + 0x68, u32(201)), (FREE + 0x6C, u32(133))),
                     ((RANK, u32(0x5CAEB0)), (RANK + 0x25, [0]))):
            with self.subTest(rows=rows):
                observed = census(census_call(*rows), census_call())
                self.assertEqual(observed["sites"], [PUMP])
                self.assertEqual(observed["messages"], [CENSUS_PAYLOAD])
                self.assertEqual(observed["census"], "candidate_pair")

    def test_never_authorizes_an_action_and_modes_cannot_mix(self):
        self.assertEqual(census(census_call(unclosed=True))["messages"], [])
        self.assertEqual(census(census_call(), navigation="SR01")["ready"], False)
        self.assertEqual(census(census_call(caller=WRAPPER + 1))["messages"], [])

    def test_wrong_or_unavailable_current_controls_look_like_no_pair(self):
        negatives = (
            (census_call(thread=18), "title_scope"),
            (census_call((HYP + 0x388, u32(1))), "input_not_idle"),
            (census_call((HYP + 0x2D8, [1])), "input_not_idle"),
            (census_call((TITLE + 0x68, u32(START))), "component_alias"),
            (census_call((FREE + 0x24, [0])), "component_inactive"),
            (census_call((FREE + 0x25, [0])), "component_inactive"),
            (census_call((START + 0x25, [0])), "title_scope"),
            (census_call((FREE + 0x27, [0])), "component_inactive"),
            (census_call((MENU + 0x54, u32(START))), "component_inactive"),
            (census_call((FREE + 0xB0, u32(0x4430D8))), "button_binding"),
            (census_call((FREE + 0xB4, u32(ROOT))), "button_binding"),
            (census_call((FREE + 0x148, [0])), "button_binding"),
            (census_call((FREE + 0x2C, u32(PANEL))), "component_binding"),
            (census_call((FREE + 0x6C, u32(430))), "geometry_unverified"),
            (census_call((FREE + 0x6C, u32(25))), "potential_overlap"),
            (census_call((RANK + 0x6C, u32(120))), "potential_overlap"),
            (census_call((RANK, u32(0x5CAEB0))), "sibling_unverified"),
            (census_call((MENU + 0x38, u32(MENU_MEMBERS + 8)),
                         (MENU_MEMBERS + 4, u32(RANK))), "missing_membership"),
            (census_call((MENU_MEMBERS + 4, u32(ALT_FREE))), "missing_membership"),
            (census_call((MENU_MEMBERS + 8, u32(FREE))), "child_vector_unverified"),
            (census_call((PANEL + 0x38, u32(PANEL_MEMBERS))), "missing_membership"),
            (census_call((ROOT + 0x38, u32(ROOT_MEMBERS + 260))), "child_vector_unverified"),
        )
        for stimulus, reason in negatives:
            with self.subTest(reason=reason, stimulus=stimulus):
                observed = census(stimulus)
                self.assertEqual(observed["messages"], [])
                self.assertEqual(observed["census"], reason)

    def test_bracket_rejects_new_generation_even_with_identical_screen_geometry(self):
        swapped = ((TITLE + 0x68, u32(ALT_FREE)), (MENU_MEMBERS + 4, u32(ALT_FREE)))
        with_swap = census(census_call(between=swapped))
        self.assertEqual(with_swap["messages"], [])
        self.assertEqual(with_swap["census"], "generation_changed")
        self.assertEqual(census(census_call(between=swapped), census_call())["messages"],
                         [CENSUS_PAYLOAD])  # independently stable new generation
        for stimulus in (census_call(between=((FREE + 0x6C, u32(119)),)),
                         census_call(between=((HYP + 0x388, u32(1)),)),
                         census_call(between=((OWNER + 0x34, [1]),)),
                         census_call(reenter=True)):
            self.assertEqual(census(stimulus)["messages"], [])

    def test_read_error_is_bounded_and_never_raw(self):
        # Aligned but unbacked vector slots: guard at the source read.
        bad = census(census_call((MENU + 0x34, u32(0x710000)), (MENU + 0x38, u32(0x710008))))
        self.assertEqual(bad["messages"], [])
        self.assertEqual(bad["census"], "read_unavailable")
