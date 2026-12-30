import ast
from contextlib import ExitStack, redirect_stderr, redirect_stdout
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

from run_hy_paired_natural import (GODOT_CONSOLE, OPPORTUNITY_ENV, _Output, _child_phase, _cleanup_processes,
                                   _in_scratch, _opportunity_scope, _prepare, _run_pair, _verified_godot)
from hy_paired_evidence import PairEvidence

# Two real sibling stand-ins, separate lifetimes and protocol epochs. Only
# the public launcher fixes the command; tests inject stand-ins internally.
CHILD = r"""
import json
import os
from pathlib import Path
import sys
from time import monotonic, sleep
p, side, case = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
def wait(name):
    limit = monotonic() + 3
    while not (p / name).is_file():
        if monotonic() > limit: sys.exit(3)
        sleep(.005)
def out(name):
    print('HY_PAIR_WINDOW=' + name, flush=True)
def hold_stdout(mode, payload):
    if not mode.startswith('held_stdout'): return
    # An actual bounded, same-owned descendant keeps the pipe after the
    # worker exits, independently of the reader's scheduling.
    import subprocess
    if mode == 'held_stdout_timeout':
        tail_wait = ("import sys,time,pathlib\n"
                     "p=pathlib.Path(sys.argv[1]); until=time.monotonic()+8\n"
                     "while not (p / 'tail_release').exists() and time.monotonic()<until:\n"
                     " time.sleep(.01)\n"
                     "(p / 'tail_done').touch()\n")
        subprocess.Popen([sys.executable, '-B', '-c', tail_wait, str(p)])
    else:
        tail = (payload if mode == 'held_stdout_duplicate' else
                'HY_COMPOSITE_TRACE=observation:{' if mode == 'held_stdout_malformed' else '')
        subprocess.Popen([sys.executable, '-B', '-c',
            'import sys,time;time.sleep(.28);print(sys.argv[1],flush=True) if sys.argv[1] else None', tail])
wait('launch')
if os.name == 'nt':
    import ctypes as C
    from ctypes import wintypes as W
    api = C.WinDLL('kernel32', use_last_error=True)
    in_job = api.IsProcessInJob
    in_job.argtypes = [W.HANDLE, W.HANDLE, C.POINTER(W.BOOL)]
    in_job.restype = W.BOOL
    assigned = W.BOOL()
    job = W.HANDLE(int(os.environ['URGAL_HY_PAIR_JOB']))
    assert in_job(W.HANDLE(-1), job, C.byref(assigned)) and assigned.value
if case == 'hang_before_ready': sleep(40)
if case == 'exit_failure': sys.exit(5)
if case == 'private_failure':
    print('HY_PAIR_CHILD=wait_title', flush=True)
    print('HY_PAIR_CHILD=private secret error', flush=True)
    print('HY_RHYTHM_PORT=C:/private/file', flush=True)
    sys.exit(5)
if case == 'ui_install_refused':
    print('HY_PAIR_CHILD=closed', flush=True)
    print('HY_PAIR_CHILD=site_ui_pump_site_unavailable', flush=True)
    print('HY_PAIR_CHILD=site_ui_private_path_unavailable', flush=True)
    sys.exit(2)
if case == 'slow_ready': sleep(.10)
(p / (side + '.ready')).touch()
out('ready')
if case == 'admission_early':
    print('HY_PAIR_CHILD=keyed_admission:no_callback:offered:native_timeout:not_requested:not_reached', flush=True)
    print('HY_PAIR_CHILD=first_l_opportunity_unavailable', flush=True)
    sys.exit(2)
if case == 'selector_early':
    print('HY_PAIR_CHILD=selector_input_foreground_owner', flush=True)
    print('HY_PAIR_CHILD=free_play_selector_input_refused', flush=True)
    sys.exit(2)
wait('go')
assert all((p / (name + '.ready')).is_file() for name in ('original', 'godot'))
if case.startswith('admission:'):
    tokens = case.removeprefix('admission:').split(';')
    if 'late_record' in tokens:
        print('HY_PAIR_CHILD=closed', flush=True)
    for value in tokens:
        if value not in ('dispatch_refused', 'receipt_unverified', 'exit_one'):
            print('HY_PAIR_CHILD=keyed_admission:' + value, flush=True)
    print('HY_PAIR_CHILD=' + ('first_l_dispatch_refused' if 'dispatch_refused' in tokens else
                             'first_l_receipt_unverified' if 'receipt_unverified' in tokens else
                             'first_l_opportunity_unavailable'), flush=True)
    sys.exit(1 if 'exit_one' in tokens else 2)
if case.startswith('selector:'):
    chunks = case.split(';')
    reason = chunks[0].removeprefix('selector:')
    if 'canvas_opens' in chunks:
        out('open')
    if 'held_stdout' in chunks:
        import subprocess
        subprocess.Popen([sys.executable, '-c', 'import time;time.sleep(.25)'])
    print('HY_PAIR_CHILD=selector_input_' + reason, flush=True)
    for extra in chunks[1:]:
        print(('x' * 160000 if extra == 'overflow_selector' else 'HY_PAIR_CHILD=' + extra), flush=True)
    print('HY_PAIR_CHILD=closed', flush=True)
    print('HY_PAIR_CHILD=' + ('host_unavailable' if 'wrong_terminal' in chunks else
                            'free_play_selector_input_refused'), flush=True)
    sys.exit(2)
peer = 'godot' if side == 'original' else 'original'
if case == 'start_after_peer': wait(peer + '.host_closed')
out('open')
(p / (side + '.open')).touch()
if case != 'end_early': wait(peer + '.open')
if case == 'overflow':
    print('x' * 160000, flush=True)
    sleep(40)  # Require owned termination rather than a naturally exiting writer.
sleep(.06)
if case.startswith('great:peer_open_'):
    # The same already-owned peer has real open-window output but cannot
    # close before the independent original observational worker finishes.
    wait('original.observation_done')
    sleep(.35)
    if case == 'great:peer_open_refused':
        print('HY_RHYTHM_PORT_KEY=key_unobserved', flush=True)
        sys.exit(2)
    if case == 'great:peer_open_timeout':
        sleep(40)
if case.endswith(';phase_early'):
    print('HY_PAIR_CHILD=hit_phase:' + side + (':2:3' if side == 'original' else ':12500:0'), flush=True)
if case != 'observation:bounce;held_stdout_missing_close': out('closed')
(p / (side + '.closed')).touch()
if case == 'missing': sys.exit(0)
if case == 'late': sleep(40)
offset = 1000 if side == 'original' else 500000
def frame(i, t):
    return {'kind': 'frame', 't_us': t + offset, 'seq': i, 'note_dy': 0}
def anchor(name, t, **extra):
    return {'kind': 'anchor', 'name': name, 'action_id':'first_l', 't_us': t+offset, **extra}
rows = [frame(0, 0), anchor('judgment', 20000, score_delta=0), frame(1, 30000),
        frame(2, 60000), anchor('window_end', 61000)]
if case in ('flat', 'move', 'partial_return'):
    rows = rows[:2]
    rows += [frame(i, i * 30000) for i in range(1, 8)]
    rows += [anchor('window_end', 215000)]
    if case != 'flat': rows[2]['note_dy'] = 16
    if case == 'partial_return': del rows[6]['note_dy']
key_receipts = {'original':'buffered_edge', 'godot':'viewport_edge'}
observation = case.startswith('observation:')
keyed_case = observation or case.startswith('great:')
if keyed_case:
    kind, _, optics_marker = case.split(':', 1)[1].partition(';')
    coarse = observation and kind.startswith('coarse_')
    if coarse: kind = kind.removeprefix('coarse_')
    rows = [frame(0, 0), anchor('input_received', 15000), anchor('judgment', 20000, score_delta=35)]
    rows += [frame(i, i * 30000) for i in range(1, 8)]
    rows += [anchor('window_end', 215000)]
    if kind not in ('flat', 'short_flat', 'peer_open_flat'):
        for f, dy in zip(rows[3:8], [16, 12, 8, 4, 0]):
            f['note_dy'] = dy
    if kind == 'short_flat': rows = rows[:5] + [anchor('window_end', 70000)]
    if kind in ('zero', 'delayed_zero', 'peer_open_invalid'): rows[2]['score_delta'] = 0
    if kind == 'peer_open_unknown': del rows[3]['note_dy']
    if kind == 'no_input': del rows[1]
    if kind == 'wrong_action': rows[1]['action_id'] = 'later_l'
    if kind == 'early_receipt':
        print('HY_PAIR_FIRST_L_RECEIPT=' + key_receipts[side], flush=True)
if observation:
    rows[-1]['t_us'] = rows[-2]['t_us']
    if kind not in ('short_flat', 'bounce'):
        del rows[3 if kind == 'note_missing' else 0]['note_dy']
    if kind == 'tainted':
        rows[0]['raw_payload'] = 'test-only-private-field'
    if kind == 'wrong_source':
        side = peer
    if kind == 'wrong_score':
        rows[2]['score_delta'] = 0
    if kind == 'wrong_terminal_frame':
        rows[-1]['t_us'] += 1
    motion = 'bounce_observed' if kind in ('wrong_grade', 'bounce') else 'motion_unverified'
    if optics_marker in ('phase_good', 'phase_duplicate', 'phase_wrong', 'phase_overflow'):
        phase = ('hit_phase:godot:12500:0' if optics_marker == 'phase_wrong'
                 else 'hit_phase:original:5:3' if optics_marker == 'phase_overflow' else 'hit_phase:original:2:3')
        print('HY_PAIR_CHILD=' + phase, flush=True)
        if optics_marker == 'phase_duplicate': print('HY_PAIR_CHILD=' + phase, flush=True)
    if kind != 'missing_admission':
        dispatch = ':first_l_pair_unverified:returned_zero' if kind == 'bad_dispatch' else ':submitted:returned_full'
        suffix = ':coarse_bucket_unattributed' if coarse else ''
        print('HY_PAIR_CHILD=keyed_admission:delivered_fresh:offered:unattributed_great_' + motion + dispatch + suffix, flush=True)
    print('HY_PAIR_CHILD=closed', flush=True)
    payload = json.dumps({'schema':1,'profile':'hy_sr01_first_l','source':side,'surface':'final_game_canvas',
                          'clock':'monotonic_us','records':rows})
    if kind == 'truncated':
        sys.stdout.write('HY_COMPOSITE_TRACE=observation:' + payload[:len(payload)//2])
        sys.stdout.flush()
        sys.exit(2)
    prefix = 'HY_COMPOSITE_TRACE=optical-witness:'
    value = 'test-only-private-field' if optics_marker == 'malformed' else 'transparent_underlay_changed'
    if optics_marker == 'early':
        print(prefix + value, flush=True)
    print('HY_COMPOSITE_TRACE=observation:' + payload, flush=True)
    if optics_marker in ('good', 'duplicate', 'malformed'):
        print(prefix + value, flush=True)
    if optics_marker == 'duplicate':
        print(prefix + value, flush=True)
    if kind == 'duplicate':
        print('HY_COMPOSITE_TRACE=observation:' + payload, flush=True)
    if kind == 'strict_receipt':
        print('HY_PAIR_FIRST_L_RECEIPT=buffered_edge', flush=True)
    print('HY_PAIR_CHILD=' + ('first_l_opportunity_unavailable' if kind == 'wrong_phase' else
                             'first_l_receipt_unverified'), flush=True)
    hold_stdout(optics_marker, 'HY_COMPOSITE_TRACE=observation:' + payload)
    if kind in ('note_missing', 'bounce', 'wrong_grade', 'wrong_score', 'bad_dispatch'):
        (p / 'original.observation_done').touch()
    sys.exit(1 if kind == 'exit_one' else 2)
if keyed_case and kind.startswith('delayed_'):
    wait('original.observation_done')
    sleep(.30)  # Longer than the immediate failure cleanup allowance.
if case == 'malformed': rows = []
if case == 'foreign_source': side = peer
if case == 'early_opportunity':
    print('HY_PAIR_FIRST_L_OPPORTUNITY=delivered_fresh', flush=True)
print('HY_COMPOSITE_TRACE=' + json.dumps({
 'schema': 1, 'profile': 'hy_sr01_first_l', 'source': side, 'surface': 'final_game_canvas',
 'clock': 'monotonic_us', 'records': rows}), flush=True)
if case.startswith('opportunity:'):
    for value in case.removeprefix('opportunity:').split(';'):
        print('HY_PAIR_FIRST_L_OPPORTUNITY=' + value, flush=True)
if keyed_case and optics_marker == 'good':
    print('HY_COMPOSITE_TRACE=optical-witness:transparent_underlay_changed', flush=True)
if keyed_case and kind not in ('missing_receipt', 'early_receipt', 'delayed_no_receipt'):
    label = key_receipts[peer] if kind == 'wrong_side' else key_receipts[side]
    print('HY_PAIR_FIRST_L_RECEIPT=' + label, flush=True)
    if kind == 'duplicate_receipt':
        print('HY_PAIR_FIRST_L_RECEIPT=' + label, flush=True)
if keyed_case and optics_marker in ('phase_good', 'phase_duplicate', 'phase_wrong', 'phase_overflow'):
    phase = ('hit_phase:original:2:3' if optics_marker == 'phase_wrong'
             else 'hit_phase:godot:33334:0' if optics_marker == 'phase_overflow' else 'hit_phase:godot:12500:0')
    print('HY_PAIR_CHILD=' + phase, flush=True)
    if optics_marker == 'phase_duplicate': print('HY_PAIR_CHILD=' + phase, flush=True)
if keyed_case and kind == 'peer_open_conflicting_terminal':
    print('HY_RHYTHM_PORT_KEY=key_unobserved', flush=True)
if keyed_case: hold_stdout(optics_marker, 'HY_COMPOSITE_TRACE=duplicate')
if keyed_case and kind == 'peer_open_packet_hang':
    sleep(40)  # Valid-looking packet, but no independent EOF/normal exit.
if keyed_case and kind == 'peer_open_packet_refuse':
    sys.exit(2)
"""


class ConcurrentNaturalTests(unittest.TestCase):
    def pair(self, original="slow_ready", godot="normal", timeout=6, bad_exe=None,
             opportunity=False, keyed=False, observational=False, inspect_evidence=None):
        with tempfile.TemporaryDirectory() as tmp, ExitStack() as cleanup:
            root = Path(tmp).resolve()
            specs = {}
            # These stand-ins use only absolute gate/data paths. On Windows a
            # child's CWD handle can keep the fixture's temp tree undeletable.
            cwd = Path(sys.executable).resolve().parent
            for side, case in (("original", original), ("godot", godot)):
                exe = sys.executable if side != bad_exe else str(root / "missing-executable")
                observe_env = "URGAL_HY_PAIR_FIRST_L_OBSERVATION"
                env = {k:v for k,v in os.environ.items() if k not in (OPPORTUNITY_ENV, observe_env)}
                if side == "original" and observational:
                    env[observe_env] = "1"
                if side == "original" and opportunity:
                    env[OPPORTUNITY_ENV] = "1"
                specs[side] = ([exe, "-B", "-c", CHILD, str(root), side, case], cwd, env)
            evidence = PairEvidence(root / "private-evidence") if opportunity or inspect_evidence else None
            owned, popen = [], subprocess.Popen

            def reap_on_test_failure(proc):
                if proc.poll() is None:
                    proc.kill()
                    proc.wait(timeout=3)

            def launch(*args, **kwargs):
                proc = popen(*args, **kwargs)
                owned.append(proc)
                cleanup.callback(reap_on_test_failure, proc)
                return proc

            if "start_after_peer" in (original, godot):
                # The assertion concerns host *receipt* windows, not child
                # stdout emission order. Let the real reader acknowledge its
                # actual close timestamp before the other child can open.
                phase_impl = _Output._phase

                def received_phase(output, phase):
                    phase_impl(output, phase)
                    if phase == "capture_closed":
                        (root / (output.side + ".host_closed")).touch()

                cleanup.enter_context(patch.object(_Output, "_phase", received_phase))

            with patch("run_hy_paired_natural.subprocess.Popen", side_effect=launch):
                result = _run_pair(specs, root, timeout=timeout, evidence=evidence, keyed=keyed)
            # Check the coordinator's real process handles before the test's
            # emergency cleanup. Early termination needs no child-written PID.
            for proc in owned:
                self.assertIs(type(proc.returncode), int)
            if inspect_evidence is not None:
                evidence.finish(*result)
                inspect_evidence(evidence.root)
            return result

    def test_existing_install_requires_both_verified_executables(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp).resolve()
            console = p / GODOT_CONSOLE
            sibling = p / "Godot.exe"
            manifest = {path.name: (len(data), hashlib.sha256(data).hexdigest())
                        for path, data in ((console, b"console"), (sibling, b"engine"))}
            console.write_bytes(b"console")
            sibling.write_bytes(b"engine")
            with patch("run_hy_paired_natural.GODOT_BINARIES", manifest):
                self.assertTrue(_verified_godot(console))
                sibling.write_bytes(b"forged")
                self.assertFalse(_verified_godot(console))

    def test_true_overlap_and_missing_optical_coverage_not_parity(self):
        result, code = self.pair()
        self.assertGreater(result["host_receipt_overlap_us"], 10_000)
        self.assertEqual(result["scores"], {"original": 0, "godot": 0})
        self.assertEqual(result["status"], "natural_judgment_agrees_visual_unverified")
        self.assertEqual(code, 3)

    def test_paired_great_requires_both_typed_input_and_real_commits_with_bounce(self):
        result, code = self.pair("great:bounce", "great:bounce", keyed=True)
        self.assertEqual((result["status"], code), ("no_resolved_difference_observed", 0))
        self.assertEqual(result["scores"], {"original":35, "godot":35})
        self.assertEqual(result["key_receipts"], {"original":"buffered_edge", "godot":"viewport_edge"})
        self.assertEqual(result["motion"], {"original":"observed_excursion_return", "godot":"observed_excursion_return"})
        self.assertNotIn("t_us", result)
        for broken in ("zero", "no_input", "wrong_action", "missing_receipt",
                       "early_receipt", "wrong_side", "duplicate_receipt"):
            for side in ("original", "godot"):
                with self.subTest(side=side, case=broken):
                    cases = {s: "great:" + (broken if side == s else "bounce") for s in ("original", "godot")}
                    result, code = self.pair(**cases, keyed=True)
                    self.assertEqual((result["status"], code), ("not_run", 2))
                    self.assertNotIn("key_receipts", result)
        result, code = self.pair("great:bounce", "great:bounce")
        self.assertEqual((result["status"], code), ("not_run", 2))  # natural lane never treats scored input as miss

    def test_paired_great_keeps_existing_flat_followup_and_aligned_difference_rules(self):
        for left, right, expected, code in (
                ("flat", "flat", "inconclusive", 2), ("short_flat", "bounce", "inconclusive", 2),
                ("flat", "bounce", "observed_difference", 1)):
            with self.subTest(left=left, right=right):
                result, got_code = self.pair("great:" + left, "great:" + right, keyed=True)
                self.assertEqual((result["status"], got_code), (expected, code))
                self.assertEqual(result["scores"], {"original":35, "godot":35})
                if left == right == "flat":
                    self.assertEqual(result["visual_limits"], ["scored_bounce_unverified"])
                if left == "short_flat":
                    self.assertIn("flat_followup_short", result["issues"]["original"])

    def test_only_one_original_terminal_opportunity_is_disclosed_when_enabled(self):
        for enabled, original, godot, expected in (
            (False, "opportunity:delivered_fresh", "normal", None),
            (True, "opportunity:delivered_fresh", "normal", "delivered_fresh"),
            (True, "opportunity:cadence_noncomparable", "normal", "cadence_noncomparable"),
            (True, "opportunity:delivered_fresh;delivered_fresh", "normal", "refused"),
            (True, "opportunity:delivered_fresh;private_raw_text", "normal", "refused"),
            (True, "normal", "opportunity:delivered_fresh", "refused"),
            (True, "early_opportunity", "normal", "refused"),
            (True, "opportunity:delivered_fresh", "malformed", None),
        ):
            with self.subTest(enabled=enabled, original=original, godot=godot):
                result, code = self.pair(original, godot, opportunity=enabled)
                self.assertEqual(result.get("original_first_l_opportunity"), expected)
                self.assertNotIn("private_raw_text", repr(result))
                if godot != "malformed":
                    self.assertEqual((result["scores"], code), ({"original": 0, "godot": 0}, 3))

    def test_only_one_verified_original_keyed_failure_crumb_can_be_reported(self):
        value = "freshness_refused:offered:native_timeout:not_requested:not_reached"
        good = "admission:" + value
        for original, godot, keyed, expected in (
            (good, "normal", True, {"host":"freshness_refused", "source":"offered", "native":"native_timeout",
                                    "dispatch":"not_requested", "submission":"not_reached"}),
            ("admission:delivered_fresh:offered:context_unavailable:first_l_pair_unverified:returned_partial"
             ";dispatch_refused", "normal", True,
             {"host":"delivered_fresh", "source":"offered", "native":"context_unavailable",
              "dispatch":"first_l_pair_unverified", "submission":"returned_partial"}),
            (good, "normal", False, None),
            ("admission_early", "hang_before_ready", True, None),
            ("normal", good, True, None),
            (good + ";" + value, "normal", True, None),
            (good + ";late_record", "normal", True, None),
            ("admission:no_callback:offered:unobserved:not_requested:not_reached", "normal", True, None),
            ("admission:secret_raw_stamp:offered:native_timeout:not_requested:not_reached", "normal", True, None),
            ("admission:delivered_fresh:offered:context_unavailable:first_l_clock_refused:returned_full", "normal", True, None),
            ("admission:delivered_fresh:offered:context_unavailable:first_l_pair_unverified:secret_raw_stamp", "normal", True, None),
        ):
            with self.subTest(original=original, godot=godot, keyed=keyed):
                result, code = self.pair(original, godot, keyed=keyed)
                self.assertEqual(code, 2)
                self.assertEqual(result.get("original_key_admission"), expected)
                self.assertNotIn("secret_raw_stamp", repr(result))
                self.assertNotIn("scores", result)

    def test_opportunity_is_not_exported_on_failed_owned_cleanup(self):
        from run_hy_paired_natural import _after_cleanup
        result, code = _after_cleanup((
            {"status":"natural_judgment_agrees_visual_unverified", "scores":{"original":0,"godot":0},
             "original_first_l_opportunity":"delivered_fresh"}, 3), [{"phase":"job_close","cause":"invalid"}])
        self.assertEqual((result["status"],code), ("cleanup_unverified",2))
        self.assertEqual(result["observation"]["scores"], {"original":0,"godot":0})
        self.assertNotIn("original_first_l_opportunity", repr(result))

    def test_opportunity_is_only_for_the_existing_owner_main_exact_cache_profile(self):
        repo = "SMlc666/urgal"
        env = {"GITHUB_ACTIONS": "true", "GITHUB_EVENT_NAME":"workflow_dispatch", "GITHUB_REPOSITORY":repo,
               "GITHUB_REF":"refs/heads/main", "GITHUB_ACTOR":"SMlc666", "GITHUB_TRIGGERING_ACTOR":"SMlc666",
               "GITHUB_WORKFLOW_REF":repo + "/.github/workflows/native-runtime-profile.yml@refs/heads/main",
               "GAME_PROFILE":"hy-sr-paired-natural", "HY_RHYTHM_SOURCE":"cache"}
        self.assertTrue(_opportunity_scope(env))
        private = {**env, "HY_RHYTHM_SOURCE": "private-release"}
        self.assertFalse(_opportunity_scope(private))
        self.assertFalse(_opportunity_scope({**private, "URGAL_NATIVE_PRIVATE_BUNDLE_VERIFIED": "entis"}))
        self.assertTrue(_opportunity_scope({**private, "URGAL_NATIVE_PRIVATE_BUNDLE_VERIFIED": "hy"}))
        self.assertFalse(_opportunity_scope({**private, "URGAL_NATIVE_PRIVATE_BUNDLE_VERIFIED": "hy",
                                             "GITHUB_TRIGGERING_ACTOR": "foreign"}))
        for key in env:
            self.assertFalse(_opportunity_scope({**env, key:"foreign"}))
        for key in ("HY_OBSERVE_FIRST_KEY_WINDOW","HY_OBSERVE_TITLE_WGC","HY_OBSERVE_FINAL_CANVAS"):
            self.assertFalse(_opportunity_scope({**env, key:"true"}))

    def test_qualified_agreement_and_visual_difference_keep_existing_codes(self):
        agreement, code = self.pair("flat", "flat")
        self.assertEqual((agreement["status"], code), ("no_resolved_difference_observed", 0))
        difference, code = self.pair("move", "flat")
        self.assertEqual((difference["status"], code), ("observed_difference", 1))

    def test_original_missing_tail_reports_agreed_natural_score_without_visual_pass(self):
        result, code = self.pair("partial_return", "move")
        self.assertEqual((result["status"], code), ("natural_judgment_agrees_visual_unverified", 3))
        self.assertEqual(result["scores"], {"original": 0, "godot": 0})
        self.assertEqual(result["motion"]["original"], "observed_excursion_return")
        self.assertEqual(result["visual_limits"], ["visual_tail_unobserved"])

    def test_same_script_with_disjoint_observation_is_not_concurrent(self):
        result, code = self.pair("end_early", "start_after_peer")
        self.assertEqual(result["host_receipt_overlap_us"], 0)
        self.assertEqual(result["status"], "host_observation_overlap_unverified")
        self.assertEqual(code, 2)

    def test_failure_kills_other_owned_child_before_gate(self):
        self.assertEqual(self.pair("exit_failure", "hang_before_ready")[0]["reason"],
                         "original_child_failed")

    def test_ui_install_refusal_stays_typed_and_unknown_text_is_not_forwarded(self):
        with io.StringIO() as wire, redirect_stdout(wire):
            _child_phase("site_ui_pump_site_unavailable")
            _child_phase("site_ui_private_path_unavailable")
            self.assertEqual(wire.getvalue().splitlines(), ["HY_PAIR_CHILD=site_ui_pump_site_unavailable"])
        result, code = self.pair("ui_install_refused", "hang_before_ready")
        self.assertEqual((result["status"],result["reason"],code), ("not_run","original_child_failed",2))
        self.assertEqual(result["last_child_phase"]["original"], "site_ui_pump_site_unavailable")
        self.assertNotIn("scores", result)

    def test_late_packet_cannot_be_treated_as_zero(self):
        result, code = self.pair("normal", "late", timeout=4 if os.name == "nt" else .6)
        self.assertEqual((result["status"], result["reason"], code), ("not_run", "capture_timeout", 2))
        self.assertNotIn("scores", result)

    def test_missing_wrong_or_invalid_packet_fails_closed(self):
        for case in ("missing", "malformed", "foreign_source"):
            with self.subTest(case=case):
                result, code = self.pair("normal", case)
                self.assertEqual((result["status"], result["reason"], code), ("not_run", "godot_trace_unverified", 2))
                self.assertEqual(result["last_child_phase"]["godot"], "capture_closed")
                self.assertNotIn("scores", result)

    def test_output_overrun_fails_closed(self):
        # Neither generated worker can finish within the supervisor's
        # deadline; the output error must stop and reap both.
        result, code = self.pair("late", "overflow")
        self.assertEqual((result["status"], result["reason"], code), ("not_run", "godot_output_unverified", 2))
        self.assertNotIn("scores", result)


    def test_preparation_timeout_names_the_boundary_and_never_echoes_argv(self):
        with patch("run_hy_paired_natural.subprocess.run",
                   side_effect=subprocess.TimeoutExpired(["private argv"], 15)):
            result, code = _in_scratch(lambda run: _prepare(
                run, run, run, run, {}, lambda _: None))
        self.assertEqual((result, code), ({"status": "not_run", "reason": "godot_version_probe",
                                          "cause": "timeout"}, 2))

    def test_spawn_failure_is_not_a_missing_packet_or_timeout(self):
        result, code = self.pair(bad_exe="godot")
        self.assertEqual((result, code), ({"status": "not_run", "reason": "godot_spawn",
                                          "cause": "missing"}, 2))

    def test_child_diagnostic_keeps_only_fixed_stage_labels(self):
        result, code = self.pair("private_failure", "hang_before_ready")
        self.assertEqual((result, code), ({"status": "not_run", "reason": "original_child_failed",
                                          "last_child_phase": {"original": "wait_title"}}, 2))


    def test_unattributed_original_is_reported_only_as_observation_and_never_parity(self):
        wire = "admission:delivered_fresh:offered:unattributed_great_bounce_observed:submitted:returned_full"
        for enabled in (False, True):
            result, code = self.pair(wire, "great:bounce", keyed=True, observational=enabled)
            self.assertEqual((result["status"], code), ("not_run", 2))
            observed = result.get("original_key_admission")
            self.assertEqual(observed and observed["native"],
                             "unobserved" if enabled else None)  # Phase-only crumb is not a closed receipt.
            self.assertEqual(result.get("trial"), "first_l_observation" if enabled else None)
            self.assertNotIn("key_receipts", result)
            self.assertNotIn("scores", result)

    def test_ordinary_and_coarse_motion_need_the_same_closed_trace(self):
        for clock in ("", "coarse_"):
            for kind, expected, retained in (
                    ("bounce", "unattributed_great_bounce_observed", True),
                    ("wrong_grade", "unattributed_great_motion_unverified", False),
                    ("wrong_phase", "unobserved", False),
                    ("exit_one", "unobserved", False)):
                with self.subTest(clock=clock, kind=kind):
                    def evidence(root):
                        self.assertEqual((root / "traces" / "original.json").is_file(), retained)
                    result, code = self.pair("observation:" + clock + kind, "great:bounce", keyed=True,
                                             observational=True, inspect_evidence=evidence)
                    self.assertEqual((result["status"], code), ("not_run", 2))
                    admission = result["original_key_admission"]
                    self.assertEqual(admission["native"], expected)
                    self.assertEqual(admission.get("clock_relation"),
                                     "coarse_bucket_unattributed" if clock and expected != "unobserved" else None)
                    self.assertEqual(result.get("original_motion_issues"), [] if retained else None)
                    self.assertNotIn("scores", result)
                    self.assertNotIn("key_receipts", result)
        for suffix, expected in ((";receipt_unverified", "unattributed_great_motion_unverified"),
                                 (";receipt_unverified;exit_one", "unobserved")):
            wire = "admission:delivered_fresh:offered:unattributed_great_bounce_observed:submitted:returned_full" + suffix
            result, code = self.pair(wire, "great:bounce", keyed=True, observational=True)
            self.assertEqual((result["status"], code), ("not_run", 2))
            self.assertEqual(result["original_key_admission"]["native"], expected)
            self.assertNotIn("original_motion_issues", result)
            self.assertNotIn("scores", result)
            self.assertNotIn("key_receipts", result)

    def test_observation_receipt_stage_requires_scoped_failure_and_never_proves_a_receipt(self):
        core = "admission:delivered_fresh:unobserved:unobserved:submitted:returned_full:"
        stage = "judgment_join_refused"
        for wire, observed, want in (
            (core + stage + ";receipt_unverified", True, stage),
            (core + stage + ";receipt_unverified", False, None),
            (core + "judgment_join_release_unobserved;receipt_unverified", True,
             "judgment_join_release_unobserved"),
            (core + "judgment_join_release_unobserved;receipt_unverified", False, None),
            (core + stage, True, None),  # Not the receipt-unverified terminal.
            (core + "test-only-private-text;receipt_unverified", True, None),
            (core.replace("unobserved:unobserved", "offered:unattributed_great_bounce_observed")
             + stage + ";receipt_unverified", True, None),
            (core.replace("submitted:returned_full", "first_l_pair_unverified:returned_zero")
             + stage + ";receipt_unverified", True, None),
        ):
            with self.subTest(wire=wire, observed=observed):
                result, code = self.pair(wire, "great:bounce", keyed=True, observational=observed)
                self.assertEqual((result["status"], code), ("not_run", 2))
                self.assertEqual(result.get("original_key_admission", {}).get("receipt_stage"), want)
                self.assertNotIn("key_receipts", result)
                self.assertNotIn("original_motion_issues", result)
                self.assertNotIn("scores", result)
                self.assertNotIn("test-only-private-text", repr(result))

    def test_coarse_observation_requires_closed_owned_child_and_actual_motion_packet(self):
        for enabled in (True, False):
            retained = []
            def check(root):
                retained.append((root/"traces"/"original.json").exists())
            result, code = self.pair("observation:coarse_bounce","great:bounce",keyed=True,
                                     observational=enabled,inspect_evidence=check)
            self.assertEqual((result["status"],code),("not_run",2))
            self.assertEqual(retained,[enabled])
            admission=result.get("original_key_admission",{})
            self.assertEqual(admission.get("clock_relation"),"coarse_bucket_unattributed" if enabled else None)
            self.assertIs(admission.get("host_attributed"),False if enabled else None)
            self.assertEqual(result.get("original_motion_issues"),[] if enabled else None)
            self.assertNotIn("scores",result)
            self.assertNotIn("key_receipts",result)
        # A wrong/absent packet cannot certify motion; an abnormal worker
        # or wrong terminal cannot retain the coarse native observation.
        for kind in ("wrong_source","wrong_score","wrong_phase","exit_one","bad_dispatch"):
            result,code=self.pair("observation:coarse_"+kind,"great:bounce",keyed=True,observational=True)
            self.assertEqual((result["status"],code),("not_run",2))
            admission=result.get("original_key_admission",{})
            self.assertNotIn("original_motion_issues",result)
            self.assertNotIn("scores",result)
            self.assertNotIn("key_receipts",result)
            self.assertNotIn(admission.get("native"),("unattributed_great_bounce_observed",
                                                       "unattributed_great_flat_observed"))
            if kind in ("wrong_phase","exit_one","bad_dispatch"):
                self.assertNotIn("clock_relation",admission)
        wire="admission:delivered_fresh:offered:unattributed_great_bounce_observed:submitted:returned_full:coarse_bucket_unattributed;receipt_unverified"
        result,code=self.pair(wire,"great:bounce",keyed=True,observational=True)
        self.assertEqual((result["status"],code),("not_run",2))
        self.assertEqual(result["original_key_admission"]["native"],"unattributed_great_motion_unverified")
        self.assertIs(result["original_key_admission"]["host_attributed"],False)
        self.assertNotIn("original_motion_issues",result)
        self.assertNotIn("scores",result)
        self.assertNotIn("key_receipts",result)

    def test_clock_only_refusal_retains_base_envelope_never_a_hit(self):
        core = "admission:delivered_fresh:unobserved:unobserved:submitted:returned_full:"
        for stage in ("judgment_join_edge_tick_before_empty", "judgment_join_edge_tick_beyond_span",
                      "judgment_join_edge_tick_half_wrap", "judgment_join_edge_tick_unverified",
                      "judgment_join_consumed_copy_unverified"):
            for enabled in (True, False):
                result, code = self.pair(core + stage + ";receipt_unverified", "great:bounce",
                                         keyed=True, observational=enabled)
                self.assertEqual((result["status"], code), ("not_run", 2))
                got = result.get("original_key_admission", {}).get("base_score_envelope")
                expected = enabled and stage in ("judgment_join_edge_tick_before_empty",
                                                 "judgment_join_edge_tick_beyond_span",
                                                 "judgment_join_edge_tick_half_wrap")
                self.assertEqual(got, {"status":"join_unverified","tier":3,"score_before":0,"score_after":35}
                                 if expected else None)
                for key in ("scores", "key_receipts", "keyed_motion_observation", "original_motion_issues"):
                    self.assertNotIn(key, result)
        # A wrong host scope, missing terminal, or injected suffix can never
        # generate the fixed base score.
        for wire in (core.replace("delivered_fresh", "no_callback") + "judgment_join_edge_tick_before_empty;receipt_unverified",
                     core + "judgment_join_edge_tick_before_empty",
                     core + "judgment_join_edge_tick_before_empty:attacker;receipt_unverified",
                     core + "judgment_join_edge_tick_before_empty;receipt_unverified;exit_one"):
            result, code = self.pair(wire, "great:bounce", keyed=True, observational=True)
            self.assertEqual((result["status"], code), ("not_run", 2))
            self.assertNotIn("base_score_envelope", result.get("original_key_admission", {}))

    def test_original_observation_retains_only_validated_scalar_trace_and_fixed_issues(self):
        def check(kind, expected, enabled=True):
            def evidence(root):
                logs = root / "logs"
                original_log = (logs / "original.stdout").read_text()
                manifest = json.loads((logs / "manifest.json").read_text())
                self.assertNotIn("HY_COMPOSITE_TRACE", original_log)
                self.assertNotIn("t_us", original_log)
                self.assertNotIn("test-only-private-field", original_log)
                self.assertEqual(manifest["streams"]["original.stdout"]["trace_lines_routed"],
                                 2 if kind == "duplicate" else 1)
                original_trace = root / "traces" / "original.json"
                self.assertEqual(original_trace.exists(), expected is not None)
                if expected is not None:
                    packet = json.loads(original_trace.read_text())
                    self.assertEqual(packet["source"], "original")
                    self.assertEqual(next(r["score_delta"] for r in packet["records"]
                                          if r.get("name") == "judgment"), 35)
            result, code = self.pair("observation:" + kind, "great:bounce",
                                     keyed=True, observational=enabled, inspect_evidence=evidence)
            self.assertEqual((result["status"], code), ("not_run", 2))
            self.assertEqual(result.get("original_motion_issues"), expected)
            self.assertNotIn("t_us", repr(result))
            self.assertNotIn("test-only-private-field", repr(result))
            self.assertNotIn("key_receipts", result)
            self.assertNotIn("scores", result)
        for kind, expected in (
            ("baseline", ["baseline_note_unverified"]), ("note_missing", ["note_sample_unobserved"]),
            ("short_flat", ["flat_followup_short"]), ("tainted", None), ("wrong_source", None),
            ("wrong_grade", None), ("wrong_score", None), ("wrong_phase", None),
            ("wrong_terminal_frame", None), ("missing_admission", None), ("truncated", None),
            ("duplicate", None), ("strict_receipt", None),
        ):
            with self.subTest(kind=kind):
                check(kind, expected)
        check("baseline", None, enabled=False)
        with patch("run_hy_paired_natural.analyze", return_value={
                "motion":"inconclusive","issues":["test-only-private-field"]}):
            check("baseline", None)

        # A conventional +35 packet with strict receipts does not make an
        # observational original eligible for the ordinary paired comparator.
        result, code = self.pair("great:bounce", "great:bounce", keyed=True, observational=True)
        self.assertEqual((result["status"], code), ("not_run", 2))
        self.assertNotIn("key_receipts", result)

    def test_closed_godot_can_flush_verified_peer_after_original_observation_exit(self):
        for peer, present in (("delayed_valid", True), ("delayed_no_receipt", False),
                              ("delayed_zero", False)):
            with self.subTest(peer=peer):
                def evidence(root):
                    trace = root / "traces" / "godot.json"
                    self.assertEqual(trace.exists(), present)
                    if present:
                        packet = json.loads(trace.read_text())
                        self.assertEqual(packet["source"], "godot")
                        score = next(r["score_delta"] for r in packet["records"]
                                     if r.get("name") == "judgment")
                        self.assertEqual(score, 35)
                result, code = self.pair("observation:note_missing", "great:" + peer, keyed=True,
                                         observational=True, inspect_evidence=evidence)
                self.assertEqual((result["status"], result["reason"], code),
                                 ("not_run", "original_child_failed", 2))
                self.assertNotIn("scores", result)
                self.assertNotIn("key_receipts", result)

    def test_observed_original_waits_for_same_still_open_peer_within_pair_deadline(self):
        for source, issues in (("bounce", []), ("note_missing", ["note_sample_unobserved"])):
            with self.subTest(source=source):
                def evidence(root):
                    for side in ("original", "godot"):
                        packet=json.loads((root / "traces" / (side + ".json")).read_text())
                        self.assertEqual(packet["source"],side)
                        self.assertEqual(next(r["score_delta"] for r in packet["records"]
                                              if r.get("name")=="judgment"),35)
                    exits=json.loads((root / "logs" / "outcome.json").read_text())["process_exits"]
                    self.assertEqual(exits,{"original":{"before_cleanup":2,"after_cleanup":2},
                                            "godot":{"before_cleanup":0,"after_cleanup":0}})
                result,code=self.pair("observation:"+source,"great:peer_open_valid",keyed=True,
                                      observational=True,inspect_evidence=evidence)
                self.assertEqual((result["status"],result["reason"],code),("not_run","original_child_failed",2))
                self.assertEqual(result["godot_observation"],{"status":"observed_trace_only"})
                self.assertEqual(result["original_motion_issues"],issues)
                self.assertNotIn("scores",result)
                self.assertNotIn("key_receipts",result)

    def test_exited_observer_waits_for_natural_terminal_pipe_drain(self):
        for peer in ('great:bounce', 'great:peer_open_valid'):
            with self.subTest(peer=peer):
                def evidence(root):
                    exits=json.loads((root / 'logs' / 'outcome.json').read_text())['process_exits']
                    self.assertEqual(exits, {'original':{'before_cleanup':2,'after_cleanup':2},
                                             'godot':{'before_cleanup':0,'after_cleanup':0}})
                    self.assertTrue((root / 'traces' / 'original.json').is_file())
                    self.assertTrue((root / 'traces' / 'godot.json').is_file())
                result,code=self.pair('observation:bounce;held_stdout',peer,keyed=True,
                                      observational=True,inspect_evidence=evidence)
                self.assertEqual((result['status'],result['reason'],code),('not_run','original_child_failed',2))
                self.assertEqual(result['godot_observation'],{'status':'observed_trace_only'})
                self.assertEqual(result['keyed_motion_observation']['original_motion'],'observed_excursion_return')
                self.assertEqual(result['keyed_motion_observation']['godot_motion'],'observed_excursion_return')
                self.assertNotIn('scores',result)
                self.assertNotIn('key_receipts',result)

    def test_pending_terminal_cannot_admit_invalid_or_late_duplicate_original(self):
        for source in ('observation:wrong_score;held_stdout', 'observation:wrong_source;held_stdout',
                       'observation:wrong_terminal_frame;held_stdout', 'observation:bounce;held_stdout_missing_close',
                       'observation:bounce;held_stdout_duplicate', 'observation:bounce;held_stdout_malformed'):
            with self.subTest(source=source):
                def evidence(root):
                    self.assertFalse((root / 'traces' / 'original.json').is_file())
                    self.assertFalse((root / 'traces' / 'godot.json').is_file())
                result,code=self.pair(source,'great:peer_open_valid',keyed=True,
                                      observational=True,inspect_evidence=evidence)
                self.assertEqual((result['status'],code),('not_run',2))
                self.assertIn(result['reason'],('original_child_failed','original_output_unverified'))
                self.assertNotIn('godot_observation',result)
                self.assertNotIn('keyed_motion_observation',result)
                self.assertNotIn('scores',result)
                self.assertNotIn('key_receipts',result)

    def _release_generated_tail(self, root):
        # The non-Windows stand-in has no Win32-owned Job; release
        # its bounded generated descendant before deleting the tree.
        if os.name != 'nt':
            from time import monotonic, sleep
            gate=root.parent
            (gate / 'tail_release').touch()
            until=monotonic()+2
            while not (gate / 'tail_done').is_file() and monotonic()<until:
                sleep(.01)
            self.assertTrue((gate / 'tail_done').is_file())

    def test_pending_pipe_expires_at_same_pair_deadline_without_peer_certification(self):
        def evidence(root):
            try:
                exits=json.loads((root / 'logs' / 'outcome.json').read_text())['process_exits']
                self.assertIsNone(exits['godot']['before_cleanup'])
                self.assertNotEqual(exits['godot']['after_cleanup'],0)
                self.assertFalse((root / 'traces' / 'godot.json').is_file())
                self.assertFalse((root / 'traces' / 'original.json').is_file())
            finally:
                self._release_generated_tail(root)
        result,code=self.pair('observation:bounce;held_stdout_timeout','great:peer_open_timeout',
                              keyed=True,observational=True,timeout=4 if os.name=='nt' else 1.1,
                              inspect_evidence=evidence)
        self.assertEqual((result['status'],result['reason'],code),('not_run','original_child_failed',2))
        self.assertNotIn('godot_observation',result)
        self.assertNotIn('keyed_motion_observation',result)
        self.assertNotIn('original_motion_issues',result)
        self.assertNotIn(result.get('original_key_admission',{}).get('native'),
                         ('unattributed_great_bounce_observed','unattributed_great_flat_observed'))
        self.assertNotIn('scores',result)
        self.assertNotIn('key_receipts',result)

    def test_successful_peer_exit_with_stuck_pipe_is_not_an_independent_trace(self):
        def evidence(root):
            try:
                exits=json.loads((root / 'logs' / 'outcome.json').read_text())['process_exits']
                self.assertEqual(exits['godot'],{'before_cleanup':0,'after_cleanup':0})
                self.assertTrue((root / 'traces' / 'original.json').is_file())
                self.assertFalse((root / 'traces' / 'godot.json').is_file())
            finally:
                self._release_generated_tail(root)
        result,code=self.pair('observation:bounce','great:peer_open_valid;held_stdout_timeout',
                              keyed=True,observational=True,timeout=4 if os.name=='nt' else 1.2,
                              inspect_evidence=evidence)
        self.assertEqual((result['status'],result['reason'],code),('not_run','original_child_failed',2))
        self.assertEqual(result['godot_observation'],{'status':'not_run','reason':'capture_timeout'})
        self.assertNotIn('keyed_motion_observation',result)
        self.assertNotIn('key_receipts',result)

    def test_pending_pipe_does_not_upgrade_later_peer_refusal(self):
        result,code=self.pair('observation:bounce;held_stdout','great:peer_open_refused',keyed=True,
                              observational=True,inspect_evidence=lambda root: self.assertFalse(
                                  (root / 'traces' / 'godot.json').is_file()))
        self.assertEqual((result['status'],result['reason'],code),('not_run','original_child_failed',2))
        self.assertEqual(result['godot_observation'],{'status':'not_run','reason':'godot_child_failed'})
        self.assertNotIn('keyed_motion_observation',result)
        self.assertNotIn('key_receipts',result)

    def test_invalid_original_never_admits_wait_for_still_open_peer(self):
        for source in ("wrong_grade","wrong_score","bad_dispatch"):
            with self.subTest(source=source):
                def evidence(root):
                    self.assertFalse((root / "traces" / "original.json").exists())
                    self.assertFalse((root / "traces" / "godot.json").exists())
                    exits=json.loads((root / "logs" / "outcome.json").read_text())["process_exits"]
                    self.assertIsNone(exits["godot"]["before_cleanup"])
                    self.assertNotEqual(exits["godot"]["after_cleanup"],0)
                result,code=self.pair("observation:"+source,"great:peer_open_timeout",keyed=True,
                                      observational=True,inspect_evidence=evidence)
                self.assertEqual((result["status"],result["reason"],code),("not_run","original_child_failed",2))
                self.assertNotIn("godot_observation",result)
                self.assertNotIn("keyed_motion_observation", result)
                self.assertNotIn("scores",result)
                self.assertNotIn("key_receipts",result)

    def test_observed_original_does_not_certify_peer_refusal_timeout_or_forced_eof(self):
        for peer, reason, before in (("refused","godot_child_failed",2),
                ("invalid","godot_trace_unverified",0), ("conflicting_terminal","godot_trace_unverified",0),
                ("timeout","capture_timeout",None),
                ("packet_hang","capture_timeout",None), ("packet_refuse","godot_child_failed",2)):
            with self.subTest(peer=peer):
                def evidence(root):
                    self.assertTrue((root / "traces" / "original.json").exists())
                    self.assertFalse((root / "traces" / "godot.json").exists())
                    exits=json.loads((root / "logs" / "outcome.json").read_text())["process_exits"]
                    self.assertEqual(exits["godot"]["before_cleanup"],before)
                    if before is None:
                        self.assertNotEqual(exits["godot"]["after_cleanup"],0)
                result,code=self.pair("observation:bounce","great:peer_open_"+peer,keyed=True,
                                      observational=True,timeout=4 if os.name=="nt" else 1.4,inspect_evidence=evidence)
                self.assertEqual((result["status"],result["reason"],code),("not_run","original_child_failed",2))
                self.assertEqual(result["godot_observation"],{"status":"not_run","reason":reason})
                self.assertEqual(result["original_motion_issues"],[])
                self.assertNotIn("keyed_motion_observation", result)
                self.assertNotIn("scores",result)
                self.assertNotIn("key_receipts",result)

    def test_closed_keyed_peer_requires_actual_admitted_marker_order_and_eof(self):
        from types import SimpleNamespace
        from compare_hy_first_l_frames import TraceError
        from run_hy_paired_natural import _closed_godot_observation
        done=Mock();done.is_set.return_value=True
        actual=Mock(return_value="verified")
        peer=SimpleNamespace(done=done,eof=True,fault=False,phase="capture_closed",
                             events=[100,300,500],great_trace=actual)
        self.assertEqual(_closed_godot_observation(peer,200),"verified")
        actual.assert_called_once_with("godot")
        for changes,release in (({},None), ({},301), ({"events":[100,300,300]},200),
                                 ({"events":[100,300]},200), ({"eof":False},200), ({"fault":True},200),
                                 ({"phase":"godot_key_unobserved"},200)):
            with self.subTest(changes=changes,release=release),self.assertRaises(TraceError):
                _closed_godot_observation(SimpleNamespace(**{**vars(peer),**changes}),release)
        actual.assert_called_once_with("godot")
        done.is_set.return_value=False
        with self.assertRaises(TraceError):
            _closed_godot_observation(peer,200)

    def test_keyed_motion_summary_uses_only_two_independently_closed_traces(self):
        bounce, unknown, flat = "observed_excursion_return", "inconclusive", "observed_flat"
        overlap = "observation_brackets_overlap"
        for source, peer, a, b, displacement, bounds in (
                ("bounce", "valid", bounce, bounce, "aligned_samples_no_difference_observed", overlap),
                ("bounce", "flat", bounce, flat, "aligned_difference_observed", unknown),
                ("bounce", "unknown", bounce, unknown, unknown, unknown),
                ("note_missing", "valid", unknown, bounce, unknown, unknown)):
            with self.subTest(source=source, peer=peer):
                expected = {"status": "observed_trace_only", "original_motion": a, "godot_motion": b,
                            "displacement": displacement, "first_change": bounds, "return": bounds}

                def evidence(root):
                    recorded = json.loads((root / "logs" / "outcome.json").read_text())
                    self.assertEqual(recorded["result"]["keyed_motion_observation"], expected)
                    self.assertEqual(recorded["exit_code"], 2)

                result, code = self.pair("observation:" + source, "great:peer_open_" + peer, keyed=True,
                                         observational=True, inspect_evidence=evidence)
                self.assertEqual((result["status"], result["reason"], code),
                                 ("not_run", "original_child_failed", 2))
                self.assertEqual(result["keyed_motion_observation"], expected)
                for prohibited in ("scores", "key_receipts", "note_dy", "records", "t_us"):
                    self.assertNotIn(prohibited, json.dumps(result))

    def test_scoped_hit_phase_is_optional_only_after_independent_bounce_traces(self):
        original = {"delivered_ticks": 2, "post_perform_draw_state": 3, "row_paint": "unverified"}
        godot = {"visual_credit_us": 12500, "first_submit_ticks_after_hit": 0, "row_paint": "verified"}
        unknown = {"status": "unobserved"}
        for left, right, expected in (
                ("phase_good", "phase_good", {"original": original, "godot": godot}),
                ("phase_duplicate", "phase_good", {"original": unknown, "godot": godot}),
                ("phase_good", "phase_duplicate", {"original": original, "godot": unknown}),
                ("phase_wrong", "phase_wrong", None), ("phase_overflow", "phase_overflow", None),
                ("phase_early", "phase_good", {"original": unknown, "godot": godot}),
                ("phase_good", "phase_early", {"original": original, "godot": unknown})):
            with self.subTest(left=left,right=right):
                result, code = self.pair("observation:bounce;" + left, "great:peer_open_valid;" + right,
                                          keyed=True, observational=True, inspect_evidence=lambda _root: None)
                self.assertEqual((result["status"],code),("not_run",2))
                self.assertEqual(result.get("hit_phase_observation"), expected)
                self.assertNotIn("key_receipts",result)
                self.assertNotIn("scores",result)
        for peer in ("flat", "packet_hang", "packet_refuse"):
            result,code=self.pair("observation:bounce;phase_good", "great:peer_open_" + peer + ";phase_good",
                                  keyed=True,observational=True,timeout=4 if os.name=="nt" else 1.2,
                                  inspect_evidence=lambda _root: None)
            self.assertNotIn("hit_phase_observation",result)
            self.assertEqual((result["status"],code),("not_run",2))

    def test_keyed_motion_summary_is_absent_if_owned_cleanup_is_unverified(self):
        def fail_verification(job, procs, outputs):
            # Keep real subprocess cleanup; add a fixed failure receipt.
            return _cleanup_processes(job, procs, outputs) + [{"phase": "job_close", "cause": "system_error"}]

        with patch("run_hy_paired_natural._cleanup_processes", side_effect=fail_verification):
            result, code = self.pair("observation:bounce", "great:peer_open_valid", keyed=True,
                                     observational=True, inspect_evidence=lambda _root: None)
        self.assertEqual((result["status"], code), ("cleanup_unverified", 2))
        self.assertEqual(result["prior_failure"]["godot_observation"], {"status": "observed_trace_only"})
        self.assertNotIn("keyed_motion_observation", json.dumps(result))

    def test_keyed_optics_witness_is_opt_in_and_never_exported_without_admitted_missed_frame(self):
        def evidence(root):
            original_log = (root / "logs" / "original.stdout").read_text()
            self.assertNotIn("optical-witness", original_log)
            self.assertNotIn("test-only-private-field", original_log)
        for kind, enabled, expected in (
                ("note_missing;good", True, "transparent_underlay_changed"),
                ("note_missing;duplicate", True, None),
                ("note_missing;early", True, None),
                ("note_missing;malformed", True, None),
                ("note_missing;good", False, None),
                ("baseline;good", True, None),
                ("wrong_grade;good", True, None)):
            with self.subTest(kind=kind, enabled=enabled):
                result, code = self.pair("observation:" + kind, "great:bounce", keyed=True,
                                         observational=enabled, inspect_evidence=evidence)
                self.assertEqual((result["status"], code), ("not_run", 2))
                self.assertEqual(result.get("original_first_unknown_optics"), expected)
                self.assertNotIn("test-only-private-field", repr(result))
                self.assertNotIn("scores", result)
        for original, godot in (("great:bounce;good", "great:bounce"), ("great:bounce", "great:bounce;good")):
            with self.subTest(original=original, godot=godot):
                result, code = self.pair(original, godot, keyed=True)
                self.assertEqual((result["status"], code), ("not_run", 2))
                self.assertNotIn("original_first_unknown_optics", result)
                self.assertNotIn("scores", result)

    def test_original_observation_never_emits_strict_receipt_even_if_worker_returns_award(self):
        from run_hy_paired_natural import _original, ORIGINAL_GREAT
        with (patch("capture_hy_rhythm_natural.capture", return_value=(ORIGINAL_GREAT, None)) as capture,
              io.StringIO() as wire, redirect_stdout(wire)):
            self.assertEqual(_original(None, None, None, None, None, keyed=True, observational=True), 2)
            self.assertTrue(capture.call_args.kwargs["first_l_keyed_observation"])
            self.assertEqual(wire.getvalue(), "HY_PAIR_CHILD=first_l_receipt_unverified\n")

    def test_original_keyed_worker_and_coordinator_consume_deferred_crops_at_most_once(self):
        from unittest.mock import Mock
        from run_hy_paired_natural import _original, ORIGINAL_GREAT
        from test_hy_sr_canvas import ROI_PIXELS, anchor, message

        for keyed, observed in ((False, False), (True, False), (True, True)):
            with self.subTest(keyed=keyed, observed=observed):
                optics = Mock()
                optics.displacement.return_value = 0

                def generated(_game, _progress, *, canvas, **opts):
                    self.assertEqual(bool(opts.get("first_l_keyed")), keyed)
                    self.assertEqual(bool(opts.get("first_l_keyed_observation")), observed)
                    canvas.optics = optics
                    crop = message("frame", 10, layout="bgr24", seq=0)
                    crop["payload"]["pcm_cursor"] = 868000
                    canvas.accept(crop, b"\0"*ROI_PIXELS*3)
                    if keyed:
                        canvas.accept(anchor("input_received", 15), None)
                    canvas.accept(anchor("judgment", 20, score_delta=35 if keyed else 0), None)
                    canvas.accept(message("frame", 200020, seq=1), None)
                    canvas.accept(anchor("window_end", 200020), None)
                    self.assertEqual(optics.displacement.call_count, 0 if keyed else 1)
                    if keyed:  # Model post-native keyed capture before returning to _original.
                        self.assertEqual(canvas.packet()["records"][0]["note_dy"], 0)
                        self.assertEqual(canvas._pending_optics, [])
                    if observed:
                        opts["retain_observed_trace"](canvas.packet())
                        return None, "first_l_receipt_unverified"
                    self.assertNotIn("retain_observed_trace", opts)
                    return (ORIGINAL_GREAT if keyed else {"trigger":"timeout"}), None

                with (patch("capture_hy_rhythm_natural.capture", side_effect=generated),
                      io.StringIO() as wire, redirect_stdout(wire)):
                    code = _original(None, None, None, None, None, keyed=keyed, observational=observed)
                    text = wire.getvalue()
                self.assertEqual(code, 2 if observed else 0)
                self.assertEqual(optics.displacement.call_count, 1)
                self.assertEqual("HY_PAIR_FIRST_L_RECEIPT=" in text, keyed and not observed)
                self.assertEqual("HY_COMPOSITE_TRACE=observation:" in text, observed)
                self.assertNotIn("pcm_cursor", text)
                self.assertNotIn("bgr24", text)

    def test_original_optics_marker_is_opt_in_and_only_on_private_stderr(self):
        from run_hy_paired_natural import _original
        from test_hy_sr_canvas import anchor, message
        from test_hy_first_l_optics import models

        def generated(_game, _progress, *, canvas, **_):
            canvas.optics = models()
            canvas.accept(message("frame", 10, seq=0), None)
            canvas.accept(anchor("judgment", 20, score_delta=0), None)
            canvas.accept(message("frame", 200020, seq=1), None)
            canvas.accept(anchor("window_end", 200020), None)
            return {"trigger": "timeout"}, None

        def collect(enabled):
            out, err = io.StringIO(), io.StringIO()
            with (patch("capture_hy_rhythm_natural.capture", side_effect=generated),
                  redirect_stdout(out), redirect_stderr(err)):
                self.assertEqual(_original(None, None, None, None, None, optics_diagnostics=enabled), 0)
            return out.getvalue(), err.getvalue()

        out, err = collect(False)
        enabled_out, enabled_err = collect(True)
        self.assertEqual(enabled_out, out)
        self.assertEqual(err, "")
        self.assertEqual(enabled_err, 'HY_PAIR_ORIGINAL_OPTICS={"schema":1,"last_pre":"no_crop",'
                                    '"post_total":1,"post":{"no_crop":1}}\n')

    def test_worker_forwards_only_exact_probe_categories_and_no_payload_text(self):
        with io.StringIO() as wire, redirect_stdout(wire):
            for item in ("selector_input_foreground_owner", "selector_input_PII",
                         "selector_hover_evidence:point:target:exact",
                         "selector_hover_evidence:point:target:exact:C:/private", None):
                _child_phase(item)
            self.assertEqual(wire.getvalue().splitlines(), [
                "HY_PAIR_CHILD=selector_input_foreground_owner",
                "HY_PAIR_CHILD=selector_hover_evidence:point:target:exact",
            ])

    def test_selector_failure_keeps_distinct_native_phase_after_terminal_summary(self):
        for reason in ("foreground_owner", "client_geometry", "cursor_placement",
                       "hover_binding_unavailable", "same_window_recheck",
                       "mouse_down", "mouse_up_or_focus"):
            with self.subTest(reason=reason):
                result, code = self.pair("selector:" + reason, "normal")
                self.assertEqual(code, 2)
                self.assertEqual(result["reason"], "original_child_failed")
                self.assertEqual(result["last_child_phase"]["original"], "free_play_selector_input_refused")
                self.assertEqual(result["original_selector"], {"reason": reason})
                self.assertNotIn("scores", result)

    def test_selector_refusal_survives_early_render_or_inherited_pipe(self):
        for event in ("canvas_opens", "held_stdout"):
            with self.subTest(event=event):
                result, code = self.pair("selector:foreground_owner;" + event, "normal")
                self.assertEqual(code, 2)
                self.assertEqual(result["reason"], "original_child_failed")
                self.assertEqual(result["original_selector"], {"reason": "foreground_owner"})
                self.assertNotIn("scores", result)

    def test_selector_hover_witness_keeps_only_three_categorical_buckets(self):
        result, code = self.pair("selector:hover_not_target;"
                                 "selector_hover_evidence:point:selector_other:exact;"
                                 "selector_hover_evidence:point:target:exact:C:/private", "normal")
        self.assertEqual(code, 2)
        self.assertEqual(result["original_selector"], {
            "reason": "hover_not_target",
            "hover": {"cursor": "point", "route": "selector_other", "queue": "exact"},
        })
        self.assertNotIn("private", repr(result))

    def test_unlinked_ambiguous_or_wrong_side_selector_details_are_not_reported(self):
        for original, godot in (
                ("selector:foreground_owner;wrong_terminal", "normal"),
                ("selector:foreground_owner;selector_input_mouse_down", "normal"),
                ("selector:arbitrary-private-string", "normal"),
                ("selector:foreground_owner;overflow_selector", "normal"),
                ("normal", "selector:foreground_owner"),
                ("selector_early", "hang_before_ready")):
            with self.subTest(original=original, godot=godot):
                result, code = self.pair(original, godot)
                self.assertEqual(code, 2)
                self.assertNotIn("original_selector", result)
                self.assertNotIn("arbitrary-private", repr(result))
        result, code = self.pair("selector:mouse_down;"
                                 "selector_hover_evidence:point:target:exact", "normal")
        self.assertEqual(code, 2)
        self.assertEqual(result["original_selector"], {"reason": "mouse_down"})

    def test_cleanup_attempts_every_owned_child_after_failures(self):
        job, original, godot = Mock(), Mock(), Mock()
        job.close.side_effect = OSError("private job error")
        for proc in (original, godot):
            proc.poll.return_value = None
        original.kill.side_effect = PermissionError("private kill error")
        original.wait.side_effect = TimeoutError("private wait error")
        problems = _cleanup_processes(job, {"original": original, "godot": godot}, {})
        for proc in (original, godot):
            proc.kill.assert_called_once()
            proc.wait.assert_called_once_with(timeout=3)
            proc.stdout.close.assert_called_once()
        self.assertEqual(problems, [{"phase": "job_close", "cause": "system_error"},
                                    {"phase": "original_terminate", "cause": "access_denied"},
                                    {"phase": "original_wait", "cause": "timeout"}])

    def test_valid_comparison_survives_cleanup_only_as_separate_evidence(self):
        with tempfile.TemporaryDirectory() as root:
            fake_scratch = Mock(name=str(root))
            fake_scratch.name = root
            fake_scratch.cleanup.side_effect = PermissionError("private temp path")

            def close_failure(job, procs, outputs):
                self.assertEqual(_cleanup_processes(job, procs, outputs), [])
                return [{"phase": "job_close", "cause": "access_denied"}]

            with (patch("run_hy_paired_natural.tempfile.TemporaryDirectory", return_value=fake_scratch),
                  patch("run_hy_paired_natural._cleanup_processes", side_effect=close_failure)):
                # This helper still needs a real independent directory for its
                # two stand-ins; the mock applies only to stage scratch.
                from tempfile import mkdtemp
                import shutil
                child_root = Path(mkdtemp(dir=root))
                try:
                    specs = {side: ([sys.executable, "-B", "-c", CHILD, str(child_root), side, "flat"],
                                    child_root, os.environ.copy()) for side in ("original", "godot")}
                    result, code = _in_scratch(lambda _: _run_pair(specs, child_root, timeout=8))
                finally:
                    shutil.rmtree(child_root)
        self.assertEqual(code, 2)
        self.assertEqual(result["status"], "cleanup_unverified")
        self.assertEqual(result["observation"]["status"], "no_resolved_difference_observed")
        self.assertEqual(result["observation"]["scores"], {"original": 0, "godot": 0})
        self.assertEqual(result["cleanup"], [{"phase": "job_close", "cause": "access_denied"},
                                             {"phase": "scratch_cleanup", "cause": "access_denied"}])


WORKFLOW = (Path(__file__).resolve().parents[2] / ".github/workflows/native-runtime-profile.yml").read_text()
AUTH = {"event_name": "workflow_dispatch", "repository": "SMlc666/urgal", "ref": "refs/heads/main",
        "actor": "SMlc666", "triggering_actor": "SMlc666", "repository_owner": "SMlc666"}
INPUTS = {"profile": "hy-sr-paired-natural", "hy_rhythm_source": "cache",
          **{key: False for key in ("hy_observe_first_key_window", "hy_observe_title_wgc",
             "hy_observe_final_canvas", "hy_observe_first_l_opportunity", "hy_paired_first_l_great",
             "hy_paired_first_l_observation", "entis_compare_continue",
             "entis_compare_new_game",
             "entis_return_from_config", "entis_measure_bgm", "entis_title_accessibility",
             "entis_title_window_entry", "entis_title_window_locator")},
          "entis_config_source": "drive", "hy_sealed_logs_run_id": 0,
          "hy_sealed_inspect_traces": False, "hy_sealed_keyed_trace": False,
          "owned_acceptance_timing": False, "owned_extended_continuation": False, "hy_port_rhythm_entry": False}


def gh(source, **state):
    """Small interpreter for the boolean expression subset at this gate."""
    source = re.sub(r"!(?!=)", " not ", source.replace("&&", " and ").replace("||", " or "))
    source = source.replace(".cache-hit", ".cache_hit").replace(".cache-matched-key", ".cache_matched_key")
    tree = ast.parse(" ".join(source.split()), mode="eval")

    def visit(node):
        if isinstance(node, ast.Constant):
            return node.value
        if isinstance(node, ast.Name) and node.id in state:
            return state[node.id]
        if isinstance(node, ast.Attribute):
            return visit(node.value).get(node.attr)  # Missing contexts are false/empty in this subset.
        if isinstance(node, ast.UnaryOp) and isinstance(node.op, ast.Not):
            return not visit(node.operand)
        if isinstance(node, ast.BoolOp):
            for part in node.values:
                value = visit(part)
                if isinstance(node.op, ast.And) and not value or isinstance(node.op, ast.Or) and value:
                    return value
            return value
        if isinstance(node, ast.Compare) and len(node.ops) == 1:
            eq = visit(node.left) == visit(node.comparators[0])
            if isinstance(node.ops[0], ast.Eq):
                return eq
            if isinstance(node.ops[0], ast.NotEq):
                return not eq
        if (isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and node.func.id == "cancelled"
                and not (node.args or node.keywords)):
            return state.get("cancelled", False)
        raise AssertionError(ast.dump(node))

    return visit(tree.body)


def _job_yaml(workflow, job):
    # This test reads direct job properties in the repository's fixed YAML
    # indentation; never search the rest of the workflow for an expression.
    lines = workflow.splitlines()
    starts = [i for i, line in enumerate(lines) if line == f"  {job}:"]
    assert len(starts) == 1, f"expected one job: {job}"
    body = []
    for line in lines[starts[0] + 1:]:
        if line.strip() and not line.startswith("    "):
            break
        body.append(line)
    return "\n".join(body)


def _job_if(workflow, job):
    lines = _job_yaml(workflow, job).splitlines()
    fields = [i for i, line in enumerate(lines) if line.startswith("    if:")]
    assert len(fields) == 1, f"expected one direct if for {job}"
    index = fields[0]
    expr = lines[index].split(":", 1)[1].strip()
    if expr in (">", ">-", ">+", "|", "|-", "|+"):
        chunks = []
        for line in lines[index + 1:]:
            if line.strip() and not line.startswith("      "):
                break
            if line.strip():
                chunks.append(line.strip())
        expr = " ".join(chunks)
    if expr.startswith("${{"):
        assert expr.endswith("}}"), f"unclosed job expression for {job}"
        expr = expr[3:-2].strip()
    assert expr and "${{" not in expr and "}}" not in expr, f"invalid job expression for {job}"
    return expr


class ProtectedPairedRouteTests(unittest.TestCase):
    def gate(self, job, *, auth=None, settings=None, relay="success", entis_cache="skipped", cancelled=False):
        expr = _job_if(WORKFLOW, job)
        return gh(expr, github={**AUTH, **(auth or {})}, inputs={**INPUTS, **(settings or {})},
                  needs={"hy_cache_relay": {"result": relay}, "entis_cache_seed": {"result": entis_cache}},
                  cancelled=cancelled)

    def test_job_if_is_a_bounded_direct_property(self):
        expected = "github.event_name == 'pull_request' && !inputs.hy_port_continuous"
        for scalar in (
            "    if: " + expected,
            "    if: ${{ " + expected + " }}",
            "    if: >-\n      ${{ github.event_name == 'pull_request' &&\n      !inputs.hy_port_continuous }}",
            "    if: |-\n      github.event_name == 'pull_request' &&\n      !inputs.hy_port_continuous",
        ):
            with self.subTest(scalar=scalar):
                workflow = (
                    "jobs:\n  before:\n    if: ${{ steps.before.outputs.gate }}\n"
                    "  selected:\n    runs-on: ubuntu-24.04\n" + scalar +
                    "\n    outputs:\n      key: ${{ steps.seed.outputs.key }}\n"
                    "    steps:\n      - name: generated\n        if: ${{ steps.other.outputs.gate }}\n"
                    "  after:\n    if: ${{ steps.after.outputs.gate }}\n"
                )
                self.assertEqual(_job_if(workflow, "selected"), expected)
                self.assertTrue(gh(_job_if(workflow, "selected"), github={"event_name": "pull_request"},
                                   inputs={"hy_port_continuous": False}))
                self.assertFalse(gh(_job_if(workflow, "selected"), github={"event_name": "pull_request"},
                                    inputs={"hy_port_continuous": True}))
        for invalid in (
            "jobs:\n  selected:\n    steps:\n      - if: ${{ steps.seed.outputs.key }}\n"
            "  after:\n    if: ${{ steps.after.outputs.gate }}\n",
            "jobs:\n  selected:\n    if: github.event_name\n    if: inputs.profile\n",
            "jobs:\n  selected:\n    if: >-\n      ${{ github.event_name\n"
            "    outputs:\n      key: ${{ steps.seed.outputs.key }}\n",
        ):
            with self.subTest(invalid=invalid), self.assertRaises(AssertionError):
                _job_if(invalid, "selected")

    def test_generated_canary_uses_the_executed_seed_key_on_contract_retry(self):
        seed = _job_yaml(WORKFLOW, "cache_canary_seed")
        contract = _job_yaml(WORKFLOW, "contract")
        key_step = seed.split("      - name: Record the exact key for this seed execution\n", 1)[1]
        key_step, save = key_step.split("      - uses: actions/cache/save@", 1)
        self.assertIn("        id: canary_key\n", key_step)
        producer, = re.findall(r"""(?m)^        run: printf '([^'\n]+)' "\$GITHUB_RUN_ID" "\$GITHUB_RUN_ATTEMPT" >> "\$GITHUB_OUTPUT"$""", key_step)
        self.assertEqual(producer, r"key=urgal-native-hy-portable-canary-v1-%s-%s\n")
        output_expr, = re.findall(r"(?m)^      cache_key: \$\{\{ (.+) }}$", seed)
        save_expr, = re.findall(r"(?m)^          key: \$\{\{ (.+) }}$", save)

        guard, restore = contract.split("      - name: Restore an exact generated Ubuntu cache entry\n", 1)
        restore, verify = restore.split("      - name: Verify generated GPG authentication and pin negatives on Windows\n", 1)
        restore_expr, = re.findall(r"(?m)^          key: \$\{\{ (.+) }}$", restore)
        guard_expr, = re.findall(r"(?m)^          CACHE_CANARY_KEY: \$\{\{ (.+) }}$", guard)
        exact_expr, = re.findall(r"(?m)^          CACHE_EXACT: \$\{\{ (.+) }}$", verify)
        for block in (save, restore):
            self.assertIn("          path: .urgal-native-hy-cache/generated.gpg\n", block)
            self.assertIn("          enableCrossOsArchive: true", block)
            self.assertNotIn("restore-keys:", block)
        self.assertIn("          fail-on-cache-miss: true\n", restore)
        self.assertIn("if ($env:CACHE_EXACT -cne 'true')", verify)
        self.assertIn("native_hy_cache.py canary-verify .urgal-native-hy-cache/generated.gpg", verify)

        prefix, suffix = re.findall(
            r"(?m)^          \$keyPattern = '([^']+)' \+ \[regex\]::Escape\(\$env:GITHUB_RUN_ID\) \+ '([^']+)'$", guard)[0]
        self.assertIn("[string]::IsNullOrEmpty($env:CACHE_CANARY_KEY) -or "
                      "$env:CACHE_CANARY_KEY -cnotmatch $keyPattern", guard)
        self.assertIn("Write-Output 'HY_CACHE_CANARY=INVALID_SEED_KEY'; exit 2", guard)
        run_id = "51572695444"
        pattern = re.compile((prefix + re.escape(run_id) + suffix).replace(r"\z", r"\Z"))
        key_for = lambda attempt: (producer % (run_id, str(attempt))).removeprefix("key=").removesuffix(r"\n")
        for seed_attempt, current_attempt in ((1, 1), (1, 2), (2, 2)):
            with self.subTest(seed_attempt=seed_attempt, current_attempt=current_attempt):
                produced = key_for(seed_attempt)
                saved = {"canary_key": {"outputs": {"key": produced}}}
                self.assertEqual(gh(save_expr, steps=saved), produced)
                seed_output = gh(output_expr, steps=saved)
                self.assertEqual(seed_output, produced)
                context = {"needs": {"cache_canary_seed": {"outputs": {"cache_key": seed_output}}},
                           "github": {"run_id": run_id, "run_attempt": current_attempt}}
                self.assertEqual(gh(guard_expr, **context), produced)
                self.assertEqual(gh(restore_expr, **context), produced)
                self.assertIsNotNone(pattern.fullmatch(produced))
                self.assertTrue(gh(exact_expr, **context, steps={"canary": {"outputs": {
                    "cache_hit": "true", "cache_matched_key": produced}}}))
                other = key_for(seed_attempt + 1)
                self.assertFalse(gh(exact_expr, **context, steps={"canary": {"outputs": {
                    "cache_hit": "true", "cache_matched_key": other}}}))
                self.assertFalse(gh(exact_expr, **context, steps={"canary": {"outputs": {
                    "cache_hit": "false", "cache_matched_key": produced}}}))
                if seed_attempt != current_attempt:
                    self.assertNotEqual(gh(restore_expr, **context), key_for(current_attempt))
        for malformed in ("", key_for(0), key_for(1) + "\n", key_for(1).upper(),
                          key_for(1).replace(run_id, "51572695445"), "real-private-cache"):
            self.assertIsNone(pattern.fullmatch(malformed), malformed)
        self.assertFalse(gh(exact_expr, needs={"cache_canary_seed": {"outputs": {"cache_key": ""}}},
                            steps={"canary": {"outputs": {"cache_hit": "true", "cache_matched_key": ""}}}))

    def test_hy_release_static_is_only_owned_exact_title_cache(self):
        setting = {"profile": "hy-sr-title-census", "hy_title_release_static": True}
        option = WORKFLOW.split("      hy_title_release_static:", 1)[1].split(
            "      hy_observe_first_key_window:", 1)[0]
        self.assertEqual(option.splitlines()[-2:], ["        type: boolean", "        default: false"])
        poison = [{key: True} for key, value in INPUTS.items() if value is False]
        poison += [{"hy_rhythm_source": value} for value in ("third", "primary", "alternate")]
        poison += [{"entis_config_source": "cache"}, {"hy_sealed_logs_run_id": 42},
                   {"profile": "entis-yosuga-config"}, {"profile": "hy-sr-title-explore"},
                   {"profile": "hy-sr-paired-natural"}, {"profile": "hy-sr-inspect-sealed-logs"}]
        for job in ("hy_cache_relay", "capture"):
            self.assertTrue(self.gate(job, settings=setting))
            for bad in poison:
                with self.subTest(job=job, bad=bad):
                    self.assertFalse(self.gate(job, settings={**setting, **bad}))
            for bad in ({"event_name": "pull_request"}, {"ref": "refs/heads/side"},
                        {"repository": "fork/urgal"}, {"actor": "other"}, {"triggering_actor": "other"}):
                self.assertFalse(self.gate(job, settings=setting, auth=bad))
        self.assertFalse(self.gate("capture", settings=setting, relay="failure"))
        self.assertFalse(self.gate("entis_cache_seed", settings={**setting, "profile": "entis-yosuga-config",
                                                               "entis_config_source": "cache"}))
        self.assertFalse(self.gate("read_sealed_hy_logs", settings={**setting, "profile": "hy-sr-inspect-sealed-logs"}))

    def test_hy_release_static_branch_runs_before_live_provider_and_prints_fixed_status(self):
        preflight = WORKFLOW.split("      - name: Provision and preflight the Windows render endpoint", 1)[1]
        preflight_if = preflight.splitlines()[1].split("if: ", 1)[1]
        self.assertFalse(gh(preflight_if, inputs={**INPUTS, "profile": "hy-sr-title-census",
                                                  "hy_title_release_static": True}))
        self.assertTrue(gh(preflight_if, inputs={**INPUTS, "profile": "hy-sr-title-census"}))
        branch = WORKFLOW.split("            if ($hyTitleReleaseStatic) {", 1)[1].split(
            "            if (!$hyPortSmoke)", 1)[0]
        self.assertIn("inspect_hy_release_static.py", branch)
        self.assertIn("[IO.FileShare]::Read", branch)
        self.assertIn("local_front_and_count_before_call|unverified", branch)
        self.assertNotIn("Write-Output $rows", branch)
        self.assertNotIn("capture_hy_inline", branch)
        self.assertIn("receipt_unverified", branch)
        self.assertTrue(branch.rstrip().endswith("exit 2\n            }"))

    def test_only_owner_main_exact_cache_without_conflicting_modes(self):
        for job in ("hy_cache_relay", "capture"):
            with self.subTest(job=job):
                self.assertTrue(self.gate(job))
                for auth in ({"event_name": "pull_request"}, {"ref": "refs/heads/draft"},
                             {"repository": "fork/urgal"}, {"actor": "someone"},
                             {"triggering_actor": "someone"}):
                    self.assertFalse(self.gate(job, auth=auth), auth)
                for settings in ({"hy_rhythm_source": "third"}, {"hy_rhythm_source": "alternate"},
                                 {"hy_rhythm_source": "primary"}, {"hy_observe_title_wgc": True},
                                 {"hy_observe_final_canvas": True}, {"hy_observe_first_key_window": True}):
                    self.assertFalse(self.gate(job, settings=settings), settings)
        self.assertFalse(self.gate("capture", relay="failure"))
        self.assertFalse(self.gate("capture", relay="skipped"))
        self.assertFalse(self.gate("capture", cancelled=True))

    def test_private_release_explicit_normal_profiles_never_use_cache_or_drive(self):
        hy = {"hy_rhythm_source": "private-release", "hy_paired_first_l_great": True,
              "hy_paired_first_l_observation": True}
        entis = {"profile": "entis-yosuga-first-dialogue", "hy_rhythm_source": "third",
                 "entis_config_source": "private-release"}
        catalog = {"profile": "hy-sr-title-explore", "hy_rhythm_source": "private-release"}
        for selected in (catalog, hy, {**hy, "profile": "hy-sr-rhythm-natural",
                              "hy_paired_first_l_great": False, "hy_paired_first_l_observation": False},
                         entis, {**entis, "profile": "entis-yosuga-config"}):
            with self.subTest(selected=selected):
                self.assertTrue(self.gate("capture", settings=selected, relay="skipped", entis_cache="skipped"))
                for job in ("hy_cache_relay", "entis_cache_seed", "read_sealed_hy_logs"):
                    self.assertFalse(self.gate(job, settings=selected))
                for auth in ({"event_name":"pull_request"}, {"actor":"someone"}, {"triggering_actor":"someone"},
                             {"repository":"fork/urgal"}, {"ref":"refs/heads/branch"}):
                    self.assertFalse(self.gate("capture", settings=selected, auth=auth))
                for bad in ({"hy_rhythm_source":"private-release","entis_config_source":"private-release"},
                            {"hy_observe_first_key_window":True}, {"entis_title_window_entry":True},
                            {"entis_title_accessibility":True}, {"hy_port_continuous":True},
                            {"entis_port_continuous":True}, {"entis_compare_continue":True},
                            {"hy_title_release_static":True}, {"hy_sealed_logs_run_id":42}):
                    self.assertFalse(self.gate("capture",settings={**selected,**bad}),bad)
        for profile in ("hy-sr-title-census","hy-sr-title-explore","hy-sr-port-authored-smoke","hy-sr",
                        "entis-yosuga-title-static","entis-yosuga-port-title","hy-sr-inspect-sealed-logs"):
            for base in (hy,entis):
                self.assertFalse(self.gate("capture",settings={**base,"profile":profile}))
        self.assertFalse(self.gate("capture", relay="failure"))  # no new fallback for cache source
        locator = {**entis, "profile": "entis-yosuga-config", "entis_title_window_locator": True}
        self.assertTrue(self.gate("capture", settings=locator, relay="skipped", entis_cache="skipped"))
        self.assertFalse(self.gate("entis_cache_seed",settings=locator))
        for bad in ({"entis_title_window_entry": True},{"entis_title_accessibility": True},
                    {"entis_compare_new_game": True},{"entis_port_continuous": True},
                    {"hy_observe_first_key_window": True},{"hy_paired_first_l_great": True},
                    {"profile":"entis-yosuga-first-dialogue"},{"profile":"hy-sr-paired-natural"}):
            self.assertFalse(self.gate("capture",settings={**locator,**bad}))
        self.assertFalse(self.gate("capture",settings={**hy,"entis_title_window_locator":True}))
        self.assertFalse(self.gate("capture",settings=locator,auth={"actor":"other"}))

        def condition(name):
            step = WORKFLOW.split(f"- name: {name}\n", 1)[1].split("\n      - ", 1)[0]
            expr, = re.findall(r"(?m)^        if: (.+)$", step)
            return expr

        def env(name):
            return WORKFLOW.split(f"          {name}: " + "$" + "{{ ",1)[1].split(" }}",1)[0]

        names = ("ENTIS_DRIVE_ID", "HY_DRIVE_ID", "HY_PRIMARY_DRIVE_ID", "HY_ALTERNATE_DRIVE_ID",
                 "SR_OPENING_EVIDENCE_PASSPHRASE")
        secrets = {name:"unused" for name in ("ENTIS_YOSUGA_TEST_FILE_ID","SR_OPENING_THIRD_DRIVE_FILE_ID",
                    "SR_OPENING_DRIVE_FILE_ID","SR_OPENING_ALTERNATE_DRIVE_FILE_ID","SR_OPENING_EVIDENCE_PASSPHRASE")}
        secrets.update(URGAL_PRIVATE_ASSETS_HY_MANIFEST_SHA256="hy-manifest",
                       URGAL_PRIVATE_ASSETS_ENTIS_MANIFEST_SHA256="entis-manifest")
        for selected, pin in ((hy,"hy-manifest"),(catalog,"hy-manifest"),(entis,"entis-manifest")):
            inputs = {**INPUTS, **selected}
            for name in names:
                # The passphrase occurs in earlier cache-only steps. Check
                # the actual launch-step environment, never the seal step.
                if name == "SR_OPENING_EVIDENCE_PASSPHRASE":
                    text = WORKFLOW.split("- name: Run the selected owned game profile",1)[1]
                    expr = text.split("          "+name+": "+"$"+"{{ ",1)[1].split(" }}",1)[0]
                else:
                    expr = env(name)
                self.assertEqual(gh(expr,inputs=inputs,secrets=secrets),"",name)
            self.assertEqual(gh(env("URGAL_PRIVATE_ASSETS_MANIFEST_SHA256"),inputs=inputs,secrets=secrets),pin)
            for name in ("Restore the exact portable ciphertext","Restore the exact portable Entis ciphertext",
                         "Refuse a missing or non-exact cache before running the game",
                         "Refuse a missing or non-exact Entis cache before running the game"):
                self.assertFalse(gh(condition(name), inputs=inputs),name)
            self.assertTrue(gh(condition("Stage the selected private Release exact ZIP"),inputs=inputs))
        self.assertFalse(gh(condition("Stage the selected private Release exact ZIP"),inputs=INPUTS))
        self.assertEqual(gh(env("URGAL_PRIVATE_ASSETS_MANIFEST_SHA256"), inputs={**INPUTS,**hy},
                            secrets={**secrets,"URGAL_PRIVATE_ASSETS_HY_MANIFEST_SHA256":""}),"")
        prep = WORKFLOW.split("- name: Stage the selected private Release exact ZIP",1)[1].split(
            "- name: Provision and preflight the Windows render endpoint",1)[0]
        self.assertIn("secrets.PRIVATE_ASSETS_TOKEN",prep)
        self.assertIn("secrets.URGAL_PRIVATE_ASSETS_PASSWORD",prep)
        self.assertIn("private_release_assets.py native-profile",prep)
        launch = WORKFLOW.split("- name: Run the selected owned game profile",1)[1].split(
            "- name: Remove the staged private Release ZIP and decoder",1)[0]
        for private_secret in ("PRIVATE_ASSETS_TOKEN","URGAL_PRIVATE_ASSETS_PASSWORD","URGAL_PRIVATE_ASSETS_MANIFEST_SHA256"):
            self.assertNotIn(private_secret,launch)
        self.assertIn("steps.private_payload.outcome == 'success'",launch)
        self.assertIn("$env:PRIVATE_RELEASE_READY -cne 'true'",launch)
        separate = launch.split("            if ($privateRelease) {\n              # The separate trusted stage",1)[1].split(
            "            } elseif ($entisFromCache)",1)[0]
        self.assertIn('Move-Item -LiteralPath $payload -Destination $zip',separate)
        self.assertNotIn("curl.exe",separate)
        self.assertLess(launch.index('tools/runtime_compare/$stage'),launch.index(
            "$env:URGAL_NATIVE_PRIVATE_BUNDLE_VERIFIED = if ($privateHy)"))
        cleanup = WORKFLOW.split("- name: Remove the staged private Release ZIP and decoder",1)[1].split(
            "- name: Seal paired diagnostic categories after capture",1)[0]
        self.assertIn("always()",cleanup)
        self.assertIn("urgal-private-assets-verified-v1",cleanup)
        self.assertIn("PRIVATE_PROFILE_CLEANUP_UNVERIFIED",cleanup)
        locator_guard = launch.split("$privateLocator =",1)[1].split("if ($entisPortTitle",1)[0]
        for required in ("$entisTitleWindowLocator -and !$entisTitleWindowEntry",
                         "$env:PRIVATE_RELEASE_READY -ceq 'true'",
                         "$env:ENTIS_TITLE_WINDOW_ENTRY_CACHE_EXACT -cne 'true') -and !$privateLocator"):
            self.assertIn(required, locator_guard)
        locator_branch = launch.split("            if ($entisWindowMetadata) {",1)[1].split(
            "            if ($entisTitleAccessibility)",1)[0]
        self.assertIn("$env:URGAL_NATIVE_PRIVATE_BUNDLE_VERIFIED -cne 'entis'",locator_branch)
        self.assertIn("capture_entis_inline.py",locator_branch)
        self.assertIn("Remove-Item -LiteralPath $run -Recurse -Force", launch)
        seal = WORKFLOW.split("- name: Seal paired diagnostic categories after capture",1)[1].split(
            "  read_sealed_hy_logs:",1)[0]
        self.assertIn("secrets.SR_OPENING_EVIDENCE_PASSPHRASE",seal)
        self.assertIn("hy_paired_evidence.py",seal)
        self.assertIn("/logs.zip.gpg",seal)
        self.assertIn("/traces.zip.gpg",seal)
        self.assertNotIn("payload.zip",seal)
        self.assertNotIn("upload-artifact",launch)

    def test_dispatch_canary_is_default_off_and_reuses_only_the_cache_pair(self):
        option = WORKFLOW.split("      hy_observe_first_l_opportunity:", 1)[1].split("      entis_config_source:", 1)[0]
        self.assertEqual(option.splitlines()[-2:], ["        type: boolean", "        default: false"])
        enabled = {"hy_observe_first_l_opportunity": True}
        self.assertTrue(self.gate("capture", settings=enabled))
        self.assertFalse(self.gate("capture", settings={**enabled, "hy_rhythm_source":"third"}))
        self.assertFalse(self.gate("capture", settings={**enabled, "profile":"hy-sr-rhythm-natural"}))
        self.assertFalse(self.gate("capture", settings={**enabled, "hy_observe_first_key_window":True}))
        self.assertFalse(self.gate("capture", settings=enabled, relay="failure"))

    def test_great_is_default_off_and_cannot_mix_with_natural_canary_or_other_profiles(self):
        option = WORKFLOW.split("      hy_paired_first_l_great:", 1)[1].split(
            "      hy_paired_first_l_observation:", 1)[0]
        self.assertEqual(option.splitlines()[-2:], ["        type: boolean", "        default: false"])
        enabled = {"hy_paired_first_l_great": True}
        for job in ("capture", "hy_cache_relay"):
            self.assertTrue(self.gate(job, settings=enabled))
            for bad in ({"hy_observe_first_l_opportunity": True}, {"hy_observe_title_wgc": True},
                        {"hy_observe_first_key_window": True}, {"hy_observe_final_canvas": True},
                        {"hy_rhythm_source": "third"}, {"profile": "hy-sr-rhythm-natural"}):
                self.assertFalse(self.gate(job, settings={**enabled, **bad}))
            for bad in ({"event_name":"pull_request"}, {"actor":"someone"}, {"triggering_actor":"someone"},
                        {"repository":"someone/urgal"}, {"ref":"refs/heads/branch"}):
                self.assertFalse(self.gate(job, auth=bad, settings=enabled))
        self.assertFalse(self.gate("capture", settings=enabled, relay="skipped"))

    def test_original_observation_is_explicit_and_only_in_the_protected_keyed_pair(self):
        option = WORKFLOW.split("      hy_paired_first_l_observation:", 1)[1].split(
            "      hy_observe_first_l_opportunity:", 1)[0]
        self.assertEqual(option.splitlines()[-2:], ["        type: boolean", "        default: false"])
        diagnostic = {"hy_paired_first_l_observation": True}
        enabled = {**diagnostic, "hy_paired_first_l_great": True}
        for job in ("capture", "hy_cache_relay"):
            self.assertFalse(self.gate(job, settings=diagnostic))
            self.assertTrue(self.gate(job, settings=enabled))
            self.assertFalse(self.gate(job, auth={"ref":"refs/heads/not-main"}, settings=enabled))
            self.assertFalse(self.gate(job, settings={**enabled, "hy_observe_first_l_opportunity": True}))
            self.assertFalse(self.gate(job, settings={**enabled, "hy_rhythm_source": "third"}))

    def test_existing_standalone_modes_still_admit_normal_inputs(self):
        base = {"profile": "hy-sr-rhythm-natural"}
        for extra in ({}, {"hy_observe_final_canvas": True}, {"hy_observe_title_wgc": True},
                      {"hy_observe_first_key_window": True}):
            self.assertTrue(self.gate("capture", settings={**base, **extra}))
            self.assertTrue(self.gate("hy_cache_relay", settings={**base, **extra}))
        direct = {**base, "hy_rhythm_source": "third"}
        self.assertTrue(self.gate("capture", settings=direct, relay="skipped"))
        self.assertFalse(self.gate("hy_cache_relay", settings=direct))

    def test_entis_title_census_is_default_off_and_requires_owned_exact_cache(self):
        declaration = WORKFLOW.split("      entis_title_accessibility:", 1)[1].split(
            "      entis_measure_bgm:", 1)[0]
        self.assertEqual(declaration.splitlines()[-2:], ["        type: boolean", "        default: false"])
        config = {"profile": "entis-yosuga-config", "entis_config_source": "cache",
                  "entis_title_accessibility": True}
        for job in ("entis_cache_seed", "capture"):
            self.assertTrue(self.gate(job, settings=config, entis_cache="success"), job)
            for bad in ({"entis_config_source": "drive"}, {"entis_config_source": "warm-cache"},
                        {"entis_config_source": "warm-draft"}, {"profile": "hy-sr-paired-natural"},
                        {"profile": "entis-yosuga-first-dialogue"}, {"entis_compare_continue": True},
                        {"entis_compare_new_game": True}, {"entis_return_from_config": True},
                        {"entis_measure_bgm": True}):
                self.assertFalse(self.gate(job, settings={**config, **bad}, entis_cache="success"), (job, bad))
            for auth in ({"event_name": "pull_request"}, {"actor": "other"}, {"triggering_actor": "other"},
                         {"ref": "refs/heads/other"}, {"repository": "fork/urgal"}):
                self.assertFalse(self.gate(job, settings=config, auth=auth, entis_cache="success"), (job, auth))
        self.assertFalse(self.gate("capture", settings=config, entis_cache="failure"))
        self.assertFalse(self.gate("capture", settings=config, entis_cache="skipped"))
        self.assertFalse(self.gate("capture", settings=config, entis_cache="success", cancelled=True))
        drive = WORKFLOW.split("          ENTIS_DRIVE_ID: ${{ ", 1)[1].split(" }}", 1)[0]
        self.assertEqual(gh(drive, inputs={**INPUTS, **config}, secrets={}), "")
        script = WORKFLOW.split("            if ($entisTitleAccessibility) {", 1)[1]
        self.assertIn('capture_entis_inline.py "$game" --title-accessibility', script.split("}", 1)[0])
        self.assertIn("exit $LASTEXITCODE", script.split("}", 1)[0])

    def test_entis_window_entry_is_only_explicit_owned_main_exact_cache(self):
        for option in ("entis_title_window_entry", "entis_title_window_locator"):
            with self.subTest(option=option):
                declaration = WORKFLOW.split("      " + option + ":", 1)[1]
                self.assertEqual(declaration.splitlines()[2:4], ["        type: boolean", "        default: false"])
                self._check_entis_window_scope(option)

    def _check_entis_window_scope(self, option):
        selected = {"profile": "entis-yosuga-config", "entis_config_source": "cache",
                    "hy_rhythm_source": "third", option: True}
        conflicts = [{key: True} for key, default in INPUTS.items() if default is False and key != option]
        conflicts += [{"entis_config_source": mode} for mode in ("drive", "warm-cache", "warm-draft")]
        conflicts += [{"hy_rhythm_source": mode} for mode in ("cache", "primary", "alternate")]
        conflicts += [{"hy_sealed_logs_run_id": 1}, {"profile": "entis-yosuga"},
                      {"profile": "entis-yosuga-title-static"}, {"profile": "hy-sr-paired-natural"}]
        auth_failures = ({"event_name": "pull_request"}, {"repository": "other/urgal"},
                         {"ref": "refs/heads/other"}, {"actor": "other"}, {"triggering_actor": "other"})
        for job in ("entis_cache_seed", "capture"):
            self.assertTrue(self.gate(job, settings=selected, entis_cache="success", relay="skipped"))
            for conflict in conflicts:
                self.assertFalse(self.gate(job, settings={**selected, **conflict}, entis_cache="success"),
                                 (job, conflict))
            for auth in auth_failures:
                self.assertFalse(self.gate(job, settings=selected, auth=auth, entis_cache="success"), (job, auth))
        for status in ("failure", "cancelled", "skipped"):
            self.assertFalse(self.gate("capture", settings=selected, entis_cache=status))
        self.assertFalse(self.gate("capture", settings=selected, entis_cache="success", cancelled=True))
        for job, profile in (("hy_cache_relay", "hy-sr-paired-natural"),
                             ("read_sealed_hy_logs", "hy-sr-inspect-sealed-logs")):
            self.assertTrue(self.gate(job, settings={"profile": profile}))
            self.assertFalse(self.gate(job, settings={"profile": profile, option: True}))

    def test_entis_window_entry_only_restores_and_validates_scalar_receipts(self):
        selected = {**INPUTS, "profile": "entis-yosuga-config", "entis_config_source": "cache",
                    "hy_rhythm_source": "third", "entis_title_window_entry": True}
        steps = {"portable": {"outputs": {"cache_hit": "false", "cache_matched_key": "wrong"}},
                 "keys": {"outputs": {"portable": "pinned"}}}

        def condition(name):
            return WORKFLOW.split(f"- name: {name}\n        if: ", 1)[1].splitlines()[0]

        def env(name):
            return WORKFLOW.split(f"          {name}: ${{{{ ", 1)[1].split(" }}", 1)[0]

        for name in ("Warm the Entis cache explicitly from the alternate ZIP",
                     "Import only the exact draft ciphertext on cache miss",
                     "Save only authenticated portable Entis ciphertext", "Verify the saved cache through an exact lookup",
                     "Provision and preflight the Windows render endpoint"):
            self.assertFalse(gh(condition(name), inputs=selected, steps=steps), name)
        self.assertTrue(gh(condition("Restore the exact portable Entis ciphertext"), inputs=selected))
        self.assertTrue(gh(condition("Refuse a missing or non-exact Entis cache before running the game"),
                           inputs=selected))
        fake = {secret: "must-not-be-provided" for secret in
                ("ENTIS_YOSUGA_TEST_FILE_ID", "SR_OPENING_THIRD_DRIVE_FILE_ID",
                 "SR_OPENING_DRIVE_FILE_ID", "SR_OPENING_ALTERNATE_DRIVE_FILE_ID")}
        for name in ("ENTIS_DRIVE_ID", "HY_DRIVE_ID", "HY_PRIMARY_DRIVE_ID", "HY_ALTERNATE_DRIVE_ID"):
            self.assertEqual(gh(env(name), inputs=selected, secrets=fake), "")
        # The unused old Hy Drive env value is unchanged when not opting in.
        self.assertEqual(gh(env("HY_DRIVE_ID"), inputs={**selected, "entis_title_window_entry": False}, secrets=fake),
                         fake["SR_OPENING_THIRD_DRIVE_FILE_ID"])
        for hit, got, expected, valid in (("true", "pinned", "pinned", True),
                                         ("true", "wrong", "pinned", False), ("false", "pinned", "pinned", False),
                                         ("true", "", "", False)):
            self.assertEqual(gh(env("ENTIS_TITLE_WINDOW_ENTRY_CACHE_EXACT"), inputs=selected,
                                needs={"entis_cache_seed": {"outputs": {"portable_key": expected}}},
                                steps={"entis_cache": {"outputs": {"cache_hit": hit, "cache_matched_key": got}}}),
                             valid)

        guard = WORKFLOW.split("          if ($entisWindowMetadata -and", 1)[1].split("          if ($entisTitleStatic", 1)[0]
        for required in ("$env:ENTIS_TITLE_WINDOW_ENTRY_CACHE_EXACT -cne 'true'",
                         "![string]::IsNullOrEmpty($env:ENTIS_DRIVE_ID)", "![string]::IsNullOrEmpty($env:HY_DRIVE_ID)"):
            self.assertIn(required, guard)
        self.assertIn("-and !$entisTitleStatic -and !$entisWindowMetadata", WORKFLOW)
        branch = WORKFLOW.split("            if ($entisWindowMetadata) {", 1)[1].split(
            "            if ($entisTitleAccessibility) {", 1)[0]
        self.assertIn("if ($entisTitleWindowLocator) { '--title-window-locator' } else { '--title-window-entry' }", branch)
        self.assertIn('capture_entis_inline.py "$game" $entrySwitch 2>$null', branch)
        self.assertIn("$entryResult.Count -eq 1", branch)
        self.assertNotIn("Write-Output $entryResult", branch)
        for forbidden in ("--route", "upload-artifact", "curl.exe", "godot.exe", "GITHUB_OUTPUT"):
            self.assertNotIn(forbidden, branch)
        # Exact receipt grammar, not permissive JSON decoding or raw stdout.
        positive = branch.split("$candidate = '", 1)[1].split("'\n", 1)[0].replace("(?<entry>", "(?P<entry>")
        negative = branch.split("$unavailable = '", 1)[1].split("'\n", 1)[0].replace("(?<reason>", "(?P<reason>")
        literal = '{"status":"review_candidate","entry":"same_entry","scope":"single_poll_lifetime_unverified"}'
        refusal = '{"status":"unavailable","reason":"scope_mismatch"}'
        self.assertEqual(re.fullmatch(positive, literal).group("entry"), "same_entry")
        self.assertEqual(re.fullmatch(negative, refusal).group("reason"), "scope_mismatch")
        for suffix in ("ready_unavailable", "arm_unavailable", "close_unavailable", "marker_invalid",
                       "context_retired", "command_retired"):
            reason = "inline_title_window_entry_" + suffix
            self.assertEqual(re.fullmatch(negative, refusal.replace("scope_mismatch", reason)).group("reason"), reason)
        self.assertIsNone(re.fullmatch(negative, refusal.replace("scope_mismatch",
                                                                "inline_title_accessibility_scope_unavailable")))
        for untrusted in (literal[:-1] + ',"rva":123}', literal[:-1] + ',"entry":"same_entry"}',
                          literal + "\n" + literal, refusal[:-1] + ',"reason":"scope_mismatch"}',
                          '{"status":"unavailable","reason":"private/path"}'):
            self.assertIsNone(re.fullmatch(positive, untrusted), untrusted)
            self.assertIsNone(re.fullmatch(negative, untrusted), untrusted)

        locator = {**selected, "entis_title_window_entry": False, "entis_title_window_locator": True}
        for name in ("Warm the Entis cache explicitly from the alternate ZIP",
                     "Import only the exact draft ciphertext on cache miss",
                     "Save only authenticated portable Entis ciphertext", "Verify the saved cache through an exact lookup",
                     "Provision and preflight the Windows render endpoint"):
            self.assertFalse(gh(condition(name), inputs=locator, steps=steps), name)
        self.assertTrue(gh(condition("Restore the exact portable Entis ciphertext"), inputs=locator))
        self.assertTrue(gh(condition("Refuse a missing or non-exact Entis cache before running the game"),
                           inputs=locator))
        self.assertFalse(gh(env("ENTIS_TITLE_WINDOW_ENTRY_CACHE_EXACT"), inputs=locator,
                            needs={"entis_cache_seed": {"outputs": {"portable_key": "pinned"}}},
                            steps={"entis_cache": {"outputs": {"cache_hit": "true", "cache_matched_key": "other"}}}))
        for name in ("ENTIS_DRIVE_ID", "HY_DRIVE_ID", "HY_PRIMARY_DRIVE_ID", "HY_ALTERNATE_DRIVE_ID"):
            self.assertEqual(gh(env(name), inputs=locator, secrets=fake), "")
        locator_branch = branch.split("if ($entisTitleWindowLocator) {\n", 1)[1].split("\n                }", 1)[0]
        def replace_constants(pattern, variable):
            line = next(row for row in locator_branch.splitlines() if row.lstrip().startswith(f"${variable} = "))
            for old, new in re.findall(r"\.Replace\('([^']*)', '([^']*)'\)", line):
                pattern = pattern.replace(old, new)
            return pattern
        locator_positive = replace_constants(positive, "candidate").replace("(?<execution>", "(?P<execution>")
        locator_negative = replace_constants(negative, "unavailable")
        locator_literal = literal.replace("same_entry", "installed_instance_candidate")
        self.assertIsNone(re.fullmatch(locator_positive, locator_literal))  # old metadata alone isn't execution
        for execution in ("executed", "unverified"):
            self.assertEqual(re.fullmatch(locator_positive, locator_literal[:-1] +
                                          ',"execution":"' + execution + '"}').group("execution"), execution)
        for untrusted in (locator_literal[:-1] + ',"execution":"unknown"}',
                          locator_literal[:-1] + ',"execution":"executed","address":4194304}',
                          locator_literal[:-1] + ',"execution":"executed","execution":"unverified"}'):
            self.assertIsNone(re.fullmatch(locator_positive, untrusted))
        for old in ("same_entry", "class_only", "instance_only", "distinct_entries"):
            self.assertIsNone(re.fullmatch(locator_positive, literal.replace("same_entry", old)))
        for reason in ("creator_not_distinct", "no_installed_game_entry_candidate", "window_changed"):
            self.assertIsNotNone(re.fullmatch(locator_negative, refusal.replace("scope_mismatch", reason)))
        self.assertIsNone(re.fullmatch(locator_negative, refusal))
        self.assertIsNone(re.fullmatch(locator_positive, literal[:-1] + ',"address":4194304}'))

    def test_entis_static_requires_owner_main_lookup_and_no_other_modes(self):
        config = {"profile": "entis-yosuga-title-static", "entis_config_source": "cache",
                  "hy_rhythm_source": "third"}
        self.assertIn("entis-yosuga-first-dialogue, entis-yosuga-title-static,", WORKFLOW)
        for job in ("entis_cache_seed", "capture"):
            self.assertTrue(self.gate(job, settings=config, entis_cache="success"))
            bad = [{"entis_config_source": source} for source in ("drive", "warm-cache", "warm-draft")]
            bad += [{"hy_rhythm_source": source} for source in ("cache", "primary", "alternate")]
            bad += [{"hy_sealed_logs_run_id": 1}]
            bad += [{flag: True} for flag, default in INPUTS.items() if default is False]
            for conflict in bad:
                self.assertFalse(self.gate(job, settings={**config, **conflict}, entis_cache="success"),
                                 (job, conflict))
            for auth in ({"event_name": "pull_request"}, {"repository": "fork/urgal"},
                         {"ref": "refs/heads/draft"}, {"actor": "other"}, {"triggering_actor": "other"}):
                self.assertFalse(self.gate(job, settings=config, auth=auth, entis_cache="success"), (job, auth))
        for status in ("failure", "skipped", "cancelled"):
            self.assertFalse(self.gate("capture", settings=config, entis_cache=status))
        self.assertFalse(self.gate("capture", settings=config, entis_cache="success", cancelled=True))
        for off in ("hy_cache_relay", "contract", "read_sealed_hy_logs"):
            self.assertFalse(self.gate(off, settings=config, entis_cache="success"))

    def test_entis_static_cannot_warm_or_get_drive_and_exits_before_inline(self):
        config = {**INPUTS, "profile": "entis-yosuga-title-static",
                  "entis_config_source": "cache", "hy_rhythm_source": "third"}
        steps = {"portable": {"outputs": {"cache_hit": "false", "cache_matched_key": "wrong"}},
                 "keys": {"outputs": {"portable": "pinned"}}}

        def condition(name):
            return WORKFLOW.split(f"- name: {name}\n        if: ", 1)[1].splitlines()[0]

        for name in ("Warm the Entis cache explicitly from the alternate ZIP",
                     "Import only the exact draft ciphertext on cache miss",
                     "Save only authenticated portable Entis ciphertext", "Verify the saved cache through an exact lookup"):
            self.assertFalse(gh(condition(name), inputs=config, steps=steps), name)
        self.assertTrue(gh(condition("Restore the exact portable Entis ciphertext"), inputs=config))
        self.assertTrue(gh(condition("Refuse a missing or non-exact Entis cache before running the game"),
                           inputs=config))
        self.assertFalse(gh(condition("Provision and preflight the Windows render endpoint"), inputs=config))
        fake = {name: "must-not-be-provided-to-static" for name in
                ("ENTIS_YOSUGA_TEST_FILE_ID", "SR_OPENING_THIRD_DRIVE_FILE_ID",
                 "SR_OPENING_DRIVE_FILE_ID", "SR_OPENING_ALTERNATE_DRIVE_FILE_ID")}
        for name in ("ENTIS_DRIVE_ID", "HY_DRIVE_ID", "HY_PRIMARY_DRIVE_ID", "HY_ALTERNATE_DRIVE_ID"):
            expr = WORKFLOW.split(f"          {name}: ${{{{ ", 1)[1].split(" }}", 1)[0]
            self.assertEqual(gh(expr, inputs=config, secrets=fake), "")
        self.assertIn("$pairedConfig = ($firstDialogue -or $env:GAME_PROFILE -ceq 'entis-yosuga-config')"
                      " -and !$measureBgm -and !$entisTitleAccessibility -and !$entisTitleStatic", WORKFLOW)
        after_stage = WORKFLOW.split('tools/runtime_compare/$stage', 1)[1]
        static_branch = after_stage.split("            if ($entisTitleStatic) {", 1)[1].split(
            "            if (!$hyPortSmoke) {", 1)[0]
        self.assertIn("[IO.FileAccess]::Read, [IO.FileShare]::Read", static_branch)
        self.assertIn('inspect_entis_title_static.py "$game" 2>$null', static_branch)
        self.assertIn("$source.Dispose()", static_branch)
        self.assertIn("exit $staticExit", static_branch)
        self.assertNotIn("capture_entis_inline.py", static_branch)
        self.assertNotIn("upload-artifact", static_branch)
        self.assertIn("if ($entisTitleStatic) { $entisStageOptions += '--native-static-only' }", WORKFLOW)

    def test_entis_port_title_is_an_explicit_owned_cache_only_profile(self):
        config = {"profile": "entis-yosuga-port-title", "entis_config_source": "cache",
                  "hy_rhythm_source": "third"}
        self.assertIn("entis-yosuga-title-static, entis-yosuga-port-title,", WORKFLOW)
        for job in ("entis_cache_seed", "capture"):
            self.assertTrue(self.gate(job, settings=config, entis_cache="success", relay="skipped"))
            conflicts = [{flag: True} for flag, default in INPUTS.items() if default is False]
            conflicts += [{"entis_config_source": source} for source in ("drive", "warm-cache", "warm-draft")]
            conflicts += [{"hy_rhythm_source": source} for source in ("cache", "primary", "alternate")]
            conflicts += [{"hy_sealed_logs_run_id": 1}]
            for conflict in conflicts:
                self.assertFalse(self.gate(job, settings={**config, **conflict}, entis_cache="success"),
                                 (job, conflict))
            for auth in ({"event_name": "pull_request"}, {"event_name": "pull_request_target"},
                         {"repository": "fork/urgal"}, {"ref": "refs/heads/draft"},
                         {"actor": "other"}, {"triggering_actor": "other"}):
                self.assertFalse(self.gate(job, settings=config, auth=auth, entis_cache="success"), (job, auth))
        for status in ("failure", "skipped", "cancelled"):
            self.assertFalse(self.gate("capture", settings=config, entis_cache=status))
        self.assertFalse(self.gate("capture", settings=config, entis_cache="success", cancelled=True))
        for off in ("hy_cache_relay", "contract", "read_sealed_hy_logs"):
            self.assertFalse(self.gate(off, settings=config, entis_cache="success"))

    def test_entis_port_title_reuses_only_exact_cache_and_exits_before_original(self):
        config = {**INPUTS, "profile": "entis-yosuga-port-title",
                  "entis_config_source": "cache", "hy_rhythm_source": "third"}
        steps = {"portable": {"outputs": {"cache_hit": "false", "cache_matched_key": "wrong"}},
                 "keys": {"outputs": {"portable": "pinned"}}}

        def condition(name):
            return WORKFLOW.split(f"- name: {name}\n        if: ", 1)[1].splitlines()[0]

        def env(name):
            return WORKFLOW.split(f"          {name}: $" + "{{ ", 1)[1].split(" }}", 1)[0]

        for name in ("Warm the Entis cache explicitly from the alternate ZIP",
                     "Import only the exact draft ciphertext on cache miss",
                     "Save only authenticated portable Entis ciphertext",
                     "Verify the saved cache through an exact lookup", "Provision and preflight the Windows render endpoint"):
            self.assertFalse(gh(condition(name), inputs=config, steps=steps), name)
        capture_steps = WORKFLOW.split("\n  capture:\n", 1)[1]
        for name in ("Select bundled Windows cache tools", "Restore the exact portable Entis ciphertext",
                     "Refuse a missing or non-exact Entis cache before running the game"):
            expr = capture_steps.split(f"- name: {name}\n        if: ", 1)[1].splitlines()[0]
            self.assertTrue(gh(expr, inputs=config), name)
        fake = {secret: "must-not-be-provided" for secret in
                ("ENTIS_YOSUGA_TEST_FILE_ID", "SR_OPENING_THIRD_DRIVE_FILE_ID",
                 "SR_OPENING_DRIVE_FILE_ID", "SR_OPENING_ALTERNATE_DRIVE_FILE_ID")}
        fake["SR_OPENING_EVIDENCE_PASSPHRASE"] = "same-exact-cache-only"
        for name in ("ENTIS_DRIVE_ID", "HY_DRIVE_ID", "HY_PRIMARY_DRIVE_ID", "HY_ALTERNATE_DRIVE_ID"):
            for source in ("drive", "cache"):
                self.assertEqual(gh(env(name), inputs={**config, "entis_config_source": source}, secrets=fake), "")
        self.assertEqual(gh(env("SR_OPENING_EVIDENCE_PASSPHRASE"), inputs=config, secrets=fake),
                         fake["SR_OPENING_EVIDENCE_PASSPHRASE"])
        for hit, got, expected, valid in (("true", "pinned", "pinned", True),
                                         ("true", "wrong", "pinned", False), ("false", "pinned", "pinned", False),
                                         ("true", "", "", False)):
            self.assertEqual(gh(env("ENTIS_PORT_TITLE_CACHE_EXACT"), inputs=config,
                                needs={"entis_cache_seed": {"outputs": {"portable_key": expected}}},
                                steps={"entis_cache": {"outputs": {"cache_hit": hit, "cache_matched_key": got}}}),
                             valid)

        after_stage = WORKFLOW.split('tools/runtime_compare/$stage', 1)[1]
        branch = after_stage.split("            if ($entisPortTitle) {", 1)[1].split(
            "            if ($entisTitleStatic) {", 1)[0]
        self.assertIn('compare_entis_owned.py "$game" "$godot" "$run" --route port_title --windows-codec "$codec" 2>$null',
                      branch)
        self.assertIn("$portRows.Count -eq 1", branch)
        self.assertIn("$portExit -eq 3", branch)
        self.assertNotIn("Write-Output", branch)  # Nothing is emitted until the outer private cleanup.
        for forbidden in ("capture_entis_inline", "pip", "curl.exe", "upload-artifact", "GITHUB_OUTPUT",
                          "Install-NativeInlineProvider"):
            self.assertNotIn(forbidden, branch)
        self.assertIn("'ENTIS_PORT_TITLE={\"comparison\":\"not_run\",\"original\":\"not_run\"", branch)
        self.assertIn("exit 2", branch)
        original_install = "            if (!$hyPortSmoke) {\n              Install-NativeInlineProvider"
        self.assertLess(after_stage.index("--route port_title"), after_stage.index(original_install))
        self.assertIn("exit 0", branch)  # The port-only positive receipt returns before the original provider.
        provider = WORKFLOW.split("          function Install-NativeInlineProvider {", 1)[1].split(
            "          $run = Join-Path", 1)[0]
        pinned = "-r tools/runtime_compare/native/windows_inline_requirements.txt"
        self.assertIn("--isolated install --disable-pip-version-check --no-deps --only-binary=:all: "
                      "--require-hashes --index-url https://pypi.org/simple " + pinned, provider)
        self.assertEqual(WORKFLOW.count(pinned), 1)
        self.assertIn("NATIVE_PROFILE=INLINE_PROVIDER_UNAVAILABLE", provider)
        self.assertIn("exit 2", provider)
        self.assertLess(WORKFLOW.index("ENTIS_PORT_TITLE=PRIVATE_CLEANUP_UNVERIFIED"),
                        WORKFLOW.index("Write-Output $entisPortReceipt"))

    def test_entis_original_led_admits_only_private_source_and_installs_provider_on_its_own_branch(self):
        config = {"profile": "entis-yosuga-original-led", "entis_config_source": "private-release",
                  "hy_rhythm_source": "third"}
        self.assertTrue(self.gate("capture", settings=config, relay="skipped", entis_cache="skipped"))
        expanded = {**config, "owned_extended_continuation": True}
        self.assertTrue(self.gate("capture", settings=expanded, relay="skipped", entis_cache="skipped"))
        bool_flags = re.findall(r"(?m)^      (\w+):\n        description:[^\n]+\n"
                                r"        type: boolean\n        default: false$", WORKFLOW)
        conflicts = [{flag: True} for flag in bool_flags if flag != "owned_extended_continuation"]
        conflicts += [{"entis_config_source": source} for source in ("drive", "cache", "warm-cache", "warm-draft")]
        conflicts += [{"hy_rhythm_source": source} for source in ("primary", "alternate", "cache", "private-release")]
        conflicts += [{"hy_sealed_logs_run_id": 1}]
        for scope in (config, expanded):
            for bad in conflicts:
                self.assertFalse(self.gate("capture", settings={**scope, **bad}), (scope, bad))
        for auth in ({"event_name": "pull_request"}, {"event_name": "pull_request_target"},
                     {"actor": "other"}, {"triggering_actor": "other"}, {"repository": "fork/urgal"},
                     {"ref": "refs/heads/other"}):
            for scope in (config, expanded):
                self.assertFalse(self.gate("capture", settings=scope, auth=auth), (scope, auth))
        for job in ("hy_cache_relay", "entis_cache_seed", "read_sealed_hy_logs"):
            for scope in (config, expanded):
                self.assertFalse(self.gate(job, settings=scope), (scope, job))
        launch = WORKFLOW.split("- name: Run the selected owned game profile", 1)[1]
        branch = launch.split("            if ($entisOriginalLed) {", 1)[1].split(
            "            if ($entisPortContinuous) {", 1)[0]
        command = 'compare_entis_owned.py "$zip" "$godot" "$run" --route original_led --windows-codec "$codec"'
        self.assertIn(command, branch)
        self.assertIn("if ($entisLiveExpanded) { $entisExploreOptions += '--owned-extended-continuation' }", branch)
        self.assertIn('@entisExploreOptions 2>$null', branch)
        self.assertLess(branch.index("Install-NativeInlineProvider"), branch.index(command))
        self.assertIn("$env:URGAL_NATIVE_PRIVATE_BUNDLE_VERIFIED = 'entis'", branch)
        self.assertIn("exit $LASTEXITCODE", branch)
        self.assertNotIn("curl.exe", branch)
        self.assertLess(launch.index(command), launch.index('tools/runtime_compare/$stage'))

    def test_hy_port_continuous_is_only_owned_port_smoke_exact_cache(self):
        config = {"profile": "hy-sr-port-authored-smoke", "hy_rhythm_source": "cache",
                  "entis_config_source": "drive", "hy_port_continuous": True}
        option = WORKFLOW.split("      hy_port_continuous:\n", 1)[1].split("      entis_port_continuous:", 1)[0]
        self.assertEqual(option.splitlines()[-2:], ["        type: boolean", "        default: false"])
        bool_flags = re.findall(r"(?m)^      (\w+):\n        description:[^\n]+\n"
                                r"        type: boolean\n        default: false$", WORKFLOW)
        conflicts = [{flag: True} for flag in bool_flags if flag not in
                     {"hy_port_continuous", "owned_acceptance_timing", "owned_extended_continuation", "hy_port_rhythm_entry"}]
        conflicts += [{"entis_config_source": value} for value in ("cache", "warm-cache", "warm-draft")]
        conflicts += [{"hy_rhythm_source": value} for value in ("third", "primary", "alternate")]
        conflicts += [{"hy_sealed_logs_run_id": 1}]
        for job in ("hy_cache_relay", "capture"):
            self.assertTrue(self.gate(job, settings=config))
            for denied in conflicts:
                self.assertFalse(self.gate(job, settings={**config, **denied}), (job, denied))
            for auth in ({"event_name": "pull_request"}, {"event_name": "pull_request_target"},
                         {"repository": "fork/urgal"}, {"ref": "refs/heads/side"},
                         {"actor": "other"}, {"triggering_actor": "other"}):
                self.assertFalse(self.gate(job, settings=config, auth=auth), (job, auth))
        for relay in ("failure", "skipped", "cancelled"):
            self.assertFalse(self.gate("capture", settings=config, relay=relay))
        self.assertFalse(self.gate("capture", settings=config, cancelled=True))
        profiles = re.search(r"(?m)^        options: \[(entis-yosuga, [^\n]+)\]$", WORKFLOW)[1].split(", ")
        for job in ("entis_cache_seed", "capture", "hy_cache_relay", "contract",
                    "read_sealed_hy_logs", "cache_canary_seed"):
            for profile in profiles:
                if profile == config["profile"] and job in ("hy_cache_relay", "capture"):
                    continue
                self.assertFalse(self.gate(job, settings={**config, "profile": profile}),
                                 (job, profile))
        self.assertTrue(self.gate("capture", settings={**config, "hy_port_continuous": False,
                                                       "hy_rhythm_source": "third"}))

    def test_hy_rhythm_entry_only_uses_existing_owner_exact_cache_lane(self):
        settings = {"hy_port_rhythm_entry": True, "hy_port_continuous": True,
                    "profile": "hy-sr-port-authored-smoke", "hy_rhythm_source": "cache", "entis_config_source": "drive"}
        inputs = WORKFLOW.split("    inputs:\n", 1)[1].split("\npermissions:", 1)[0]
        entries = re.findall(r"(?m)^      (\w+):$", inputs)
        self.assertEqual(len(entries), len(set(entries)))
        self.assertLessEqual(len(entries), 25)
        self.assertRegex(inputs, r"(?m)^      hy_port_rhythm_entry:\n        description:[^\n]+\n"
                                 r"        type: boolean\n        default: false$")
        flags = re.findall(r"(?m)^      (\w+):\n        description:[^\n]+\n"
                           r"        type: boolean\n        default: false$", inputs)
        profiles = re.search(r"(?m)^        options: \[(entis-yosuga, [^\n]+)\]$", inputs)[1].split(", ")
        rejected = [{flag: True} for flag in flags if flag not in settings]
        rejected += [{"profile": other} for other in profiles if other != settings["profile"]]
        rejected += [{"hy_port_continuous": False}, {"hy_sealed_logs_run_id": 9}]
        rejected += [{"hy_rhythm_source": phase} for phase in ("third", "primary", "alternate")]
        rejected += [{"entis_config_source": phase} for phase in ("cache", "warm-cache", "warm-draft")]
        for job in ("capture", "hy_cache_relay", "entis_cache_seed", "contract", "cache_canary_seed", "read_sealed_hy_logs"):
            self.assertEqual(bool(self.gate(job, settings=settings)), job in ("capture", "hy_cache_relay"))
            for option in rejected:
                self.assertFalse(self.gate(job, settings={**settings, **option}), (job, option))
            for auth in ({"event_name": "pull_request"}, {"ref": "refs/heads/other"}, {"repository": "fork/urgal"},
                         {"actor": "other"}, {"triggering_actor": "other"}):
                self.assertFalse(self.gate(job, settings=settings, auth=auth), (job, auth))
        self.assertFalse(self.gate("capture", settings=settings, relay="skipped"))
        self.assertFalse(self.gate("capture", settings=settings, relay="failure"))
        self.assertFalse(self.gate("capture", settings=settings, cancelled=True))
        self.assertIn("if ($hyPortRhythmEntry) { $ownedOptions += '--owned-rhythm-entry' }", WORKFLOW)

    def test_owned_timing_is_only_the_two_existing_continuous_cache_scopes(self):
        option = WORKFLOW.split("      owned_acceptance_timing:\n", 1)[1].split("permissions:", 1)[0]
        self.assertEqual(option.splitlines()[-2:], ["        type: boolean", "        default: false"])
        jobs = ("capture", "hy_cache_relay", "entis_cache_seed", "contract", "cache_canary_seed",
                "read_sealed_hy_logs")
        profiles = re.search(r"(?m)^        options: \[(entis-yosuga, [^\n]+)\]$", WORKFLOW)[1].split(", ")
        flags = re.findall(r"(?m)^      (\w+):\n        description:[^\n]+\n"
                           r"        type: boolean\n        default: false$", WORKFLOW)
        for gate, continuous, profile, hy_source, entis_source in (
                ("hy_cache_relay", "hy_port_continuous", "hy-sr-port-authored-smoke", "cache", "drive"),
                ("entis_cache_seed", "entis_port_continuous", "entis-yosuga-port-title", "third", "cache")):
            good = {"owned_acceptance_timing": True, continuous: True, "profile": profile,
                    "hy_rhythm_source": hy_source, "entis_config_source": entis_source}
            rejected = [{continuous: False}, {"hy_sealed_logs_run_id": 7}]
            rejected += [{flag: True} for flag in flags if flag not in {continuous, "owned_acceptance_timing"}]
            rejected += [{"profile": other} for other in profiles if other != profile]
            rejected += [{"hy_rhythm_source": other} for other in ("third", "primary", "alternate", "cache")
                         if other != hy_source]
            rejected += [{"entis_config_source": other} for other in ("drive", "warm-draft", "warm-cache", "cache")
                         if other != entis_source]
            for job in jobs:
                self.assertEqual(bool(self.gate(job, settings=good, entis_cache="success")), job in (gate, "capture"))
                for settings in rejected:
                    self.assertFalse(self.gate(job, settings={**good, **settings}, entis_cache="success"),
                                     (job, settings))
                for auth in ({"event_name": "pull_request"}, {"repository": "fork/urgal"},
                             {"ref": "refs/heads/other"}, {"actor": "other"}, {"triggering_actor": "other"}):
                    self.assertFalse(self.gate(job, settings=good, auth=auth, entis_cache="success"), (job, auth))
            self.assertFalse(self.gate("capture", settings=good, relay="failure", entis_cache="failure"))
            self.assertFalse(self.gate("capture", settings=good, entis_cache="success", cancelled=True))

    def test_owned_extended_budget_stays_in_the_exact_story_cache_lanes(self):
        option = WORKFLOW.split("      owned_extended_continuation:\n", 1)[1].split(
            "      owned_acceptance_timing:", 1)[0]
        self.assertEqual(option.splitlines()[-2:], ["        type: boolean", "        default: false"])
        jobs = ("capture", "hy_cache_relay", "entis_cache_seed", "contract", "cache_canary_seed",
                "read_sealed_hy_logs")
        for gate, continuous, profile, hy_source, entis_source in (
                ("hy_cache_relay", "hy_port_continuous", "hy-sr-port-authored-smoke", "cache", "drive"),
                ("entis_cache_seed", "entis_port_continuous", "entis-yosuga-port-title", "third", "cache")):
            good = {"owned_extended_continuation": True, continuous: True, "profile": profile,
                    "hy_rhythm_source": hy_source, "entis_config_source": entis_source}
            for job in jobs:
                self.assertEqual(bool(self.gate(job, settings=good, entis_cache="success")), job in (gate, "capture"))
                for bad in ({continuous: False}, {"owned_acceptance_timing": True},
                            {"profile": "hy-sr-title-explore"}, {"profile": "entis-yosuga-config"},
                            {"hy_rhythm_source": "primary"}, {"entis_config_source": "warm-cache"}):
                    self.assertFalse(self.gate(job, settings={**good, **bad}, entis_cache="success"), (job, bad))
                for auth in ({"event_name": "pull_request"}, {"repository": "fork/urgal"},
                             {"ref": "refs/heads/other"}, {"actor": "other"}, {"triggering_actor": "other"}):
                    self.assertFalse(self.gate(job, settings=good, auth=auth, entis_cache="success"), (job, auth))

    @unittest.skipUnless(shutil.which("pwsh"), "requires PowerShell for the runner's exact scalar parser")
    def test_owned_timing_projection_accepts_only_canonical_safe_samples(self):
        start = WORKFLOW.index("          function Read-OwnedAcceptanceTiming")
        end = WORKFLOW.index("\n          $id = ''", start)
        parser = WORKFLOW[start:end]
        head = '{"first":{"kind":"original_not_run"},"original":"not_run","right":{'
        tail = '"catalog_complete":false,"frontier":"actions_unverified","status":"observed","verified_steps":2},"status":"not_run"}'
        observed = '{"action":"back","duration_us":60000000,"status":"observed"}'
        unobserved = '{"action":"back","status":"unobserved"}'
        array = f"[{observed},{unobserved}]"
        row = f'{head}"acceptance_timing":{array},{tail}'
        cases = [{"engine": "hy", "rows": [row], "expected": {
            "Line": head + tail, "Steps": 2,
            "Suffix": ',"timing_boundary":"hy_viewport_release_to_cpu_ready","acceptance_timing":' + array + '}'
        }}]
        cases += [{"engine": "entis", "rows": [row], "expected": None},
                  {"engine": "hy", "rows": [row, row], "expected": None}]
        cases += [{"engine": "hy", "rows": [bad], "expected": None} for bad in (
            head + tail, row.replace("60000000", "60000001"), row.replace("60000000", "06000000"),
            row.replace("60000000", '"60000000"'), row.replace("60000000", "true"),
            row.replace('"duration_us":60000000', '"duration_us":1,"duration_us":2'),
            row.replace('"duration_us":60000000', '"input_path":"private/path"'),
            row.replace(observed, ",".join([observed] * 8)), row + "\n",
        )]
        walls = dict.fromkeys(("opening_media", "panel_transition", "script_timer",
                               "stage_transition", "text_reveal", "wait_arrive", "wait_depart", "wait_prepare"), 0)
        walls.update(script_timer=50000000)
        phase = {"status": "observed", "dispatch_us": 260, "first_avg_cpu_us": 200,
                 "first_non_title_cpu_us": 110, "max_callback_gap_us": 200000,
                 "preparation": {"begin_us": 1, "end_us": 80}, "same_phase_wall_us": walls,
                 "skipped_process_pairs": 1, "unattributed_wall_us": 10000000}

        def stage(value):
            return json.dumps({"action": "start", "status": "observed", "duration_us": 60000000,
                               "start_phases": value}, sort_keys=True, separators=(",", ":"))

        def valid_stage(value, prefix=(observed,)):
            return "[" + ",".join((*prefix, stage(value))) + "]"

        for value in (phase, {**phase, "preparation": None}, {"status": "unobserved"}):
            stages = valid_stage(value)
            cases.append({"engine": "hy", "rows": [f'{head}"acceptance_timing":{stages},{tail}'],
                          "expected": {"Line": head + tail, "Steps": 2,
                                       "Suffix": ',"timing_boundary":"hy_viewport_release_to_cpu_ready","acceptance_timing":' + stages + '}'}})
        large = valid_stage(phase, (observed,) * 7)
        large_tail = tail.replace('"verified_steps":2', '"verified_steps":8')
        cases.append({"engine": "hy", "rows": [f'{head}"acceptance_timing":{large},{large_tail}'],
                      "expected": {"Line": head + large_tail, "Steps": 8,
                                   "Suffix": ',"timing_boundary":"hy_viewport_release_to_cpu_ready","acceptance_timing":' + large + '}'}})
        base_stage = stage(phase)
        for engine, bad in [
            ("entis", base_stage),
            ("hy", base_stage.replace('"action":"start"', '"action":"exit"')),
            ("hy", base_stage + "," + observed),
            ("hy", base_stage + "," + base_stage),
            ("hy", observed.replace('"action":"back"', '"action":"start"') + "," + base_stage),
            ("hy", stage({**phase, "unattributed_wall_us": 10000001})),
            ("hy", stage({**phase, "first_non_title_cpu_us": 201})),
            ("hy", stage({**phase, "dispatch_us": True})),
            ("hy", stage({**phase, "max_callback_gap_us": 60000001})),
            ("hy", stage({**phase, "preparation": {"begin_us": 7, "end_us": 6}})),
            ("hy", stage({**phase, "preparation": {"begin_us": 0, "end_us": 60000001}})),
            ("hy", stage({**phase, "skipped_process_pairs": 1000001})),
            ("hy", stage({**phase, "same_phase_wall_us": {**walls, "source_path": 0}})),
            ("hy", base_stage.replace('"dispatch_us":260', '"dispatch_us":0260')),
            ("hy", base_stage.replace('"dispatch_us":260', '"dispatch_us":"260"')),
        ]:
            cases.append({"engine": engine, "rows": [f'{head}"acceptance_timing":[{bad}],{tail}'], "expected": None})
        with tempfile.TemporaryDirectory(prefix="owned-timing-ps-fixture-") as tmp:
            data = Path(tmp, "cases.json")
            data.write_text(json.dumps(cases), encoding="utf-8")
            script = Path(tmp, "fixture.ps1")
            script.write_text("param([string]$Cases)\n$ErrorActionPreference='Stop'\n" + parser + """
$fixtures = Get-Content -LiteralPath $Cases -Raw | ConvertFrom-Json -AsHashtable
$actual = foreach ($fixture in $fixtures) {
  $result = Read-OwnedAcceptanceTiming $fixture.engine $fixture.rows
  @{ result = $result }
}
ConvertTo-Json -InputObject @($actual) -Depth 5 -Compress
""", encoding="utf-8")
            checked = subprocess.run([shutil.which("pwsh"), "-NoProfile", "-NonInteractive", "-File",
                                      str(script), str(data)], capture_output=True, text=True, timeout=15)
        self.assertEqual(checked.returncode, 0, checked.stderr)
        self.assertEqual(json.loads(checked.stdout), [{"result": case["expected"]} for case in cases])

    def test_hy_port_continuous_no_new_source_no_stock_and_cleanup_before_receipt(self):
        config = {**INPUTS, "profile": "hy-sr-port-authored-smoke", "hy_rhythm_source": "cache",
                  "entis_config_source": "drive", "hy_port_continuous": True}
        portable = {"portable": {"outputs": {"cache_hit": "true", "cache_matched_key": "wrong"}},
                    "keys": {"outputs": {"portable": "pinned"}}}

        def condition(name):
            return WORKFLOW.split(f"- name: {name}\n        if: ", 1)[1].splitlines()[0]

        def env(name):
            return WORKFLOW.split(f"          {name}: $" + "{{ ", 1)[1].split(" }}", 1)[0]

        self.assertTrue(gh(condition("Require existing portable ciphertext for port-only smoke"),
                           inputs=config, steps=portable))
        for name in ("Restore the existing encrypted Linux cache exactly",
                     "Authenticate and copy only the existing ciphertext", "Save only portable ciphertext",
                     "Provision and preflight the Windows render endpoint"):
            self.assertFalse(gh(condition(name), inputs=config, steps=portable), name)
        fake = {secret: "must-not-be-provided" for secret in
                ("ENTIS_YOSUGA_TEST_FILE_ID", "SR_OPENING_THIRD_DRIVE_FILE_ID",
                 "SR_OPENING_DRIVE_FILE_ID", "SR_OPENING_ALTERNATE_DRIVE_FILE_ID")}
        for name in ("ENTIS_DRIVE_ID", "HY_DRIVE_ID", "HY_PRIMARY_DRIVE_ID", "HY_ALTERNATE_DRIVE_ID"):
            self.assertEqual(gh(env(name), inputs=config, secrets=fake), "")
        for hit, got, expected, valid in (("true", "pinned", "pinned", True),
                                         ("true", "wrong", "pinned", False), ("false", "pinned", "pinned", False),
                                         ("true", "", "", False)):
            self.assertEqual(gh(env("HY_PORT_CONTINUOUS_CACHE_EXACT"), inputs=config,
                                needs={"hy_cache_relay": {"outputs": {"portable_key": expected}}},
                                steps={"hy_cache": {"outputs": {"cache_hit": hit, "cache_matched_key": got}}}),
                             valid)

        before, branch = WORKFLOW.split("              if ($hyPortContinuous) {\n", 1)
        branch, after = branch.split("              if ($hyPortSmoke) {\n", 1)
        self.assertLess(before.index("$env:HY_PORT_CONTINUOUS_CACHE_EXACT -cne 'true'"),
                        before.index("native_hy_cache.py restore"))
        self.assertIn("$fromCache = $hyTitleCensus -or $hyTitleExplore -or $hyPortSmoke", before)
        self.assertIn("if (!$hyPortSmoke) {", before)
        self.assertIn('tools/runtime_compare/$stage', before)
        self.assertIn('run_hy_port_authored_smoke.py "$game" "$godot" "$run" "$codec" --continuous-pointer @ownedOptions 2>$null',
                      branch)
        self.assertTrue(branch.rstrip().endswith("exit 2\n              }"))
        for forbidden in ("capture_hy_inline", "pip", "curl.exe", "Remove-Item", "Write-Output",
                          "upload-artifact", "GITHUB_OUTPUT"):
            self.assertNotIn(forbidden, branch)
        self.assertIn('run_hy_port_authored_smoke.py "$game" "$godot" "$run" "$codec"\n', after)
        self.assertLess(after.index("Remove-Item -LiteralPath $run -Recurse -Force"),
                        after.index("Write-Output $hyPortReceipt"))
        self.assertLess(after.index('"frontier":"private_cleanup_unverified"'),
                        after.index("Write-Output $hyPortReceipt"))

    @unittest.skipUnless(shutil.which("pwsh"), "requires PowerShell for the actual dialogue receipt gate")
    def test_hy_dialogue_timing_requires_ordered_closed_story_samples(self):
        start = WORKFLOW.index("          function Read-HyDialogueTiming")
        end = WORKFLOW.index("\n          $id = ''", start)
        parser = WORKFLOW[start:end]
        start = WORKFLOW.index("                $dialogueReceipt = $null", end)
        end = WORKFLOW.index("                  $hyPortReceipt = ", start)
        gate = WORKFLOW[start:end] + "return $true\n}\nreturn $false"
        sample = {"consume_us": 0, "emit_us": 2, "first_text_state_cpu_us": 5,
                  "ready_us": 60000000, "status": "observed"}
        unknown = {"status": "unobserved"}

        def encode(samples=None, story=2, steps=8):
            right = {"catalog_complete": False, "frontier": "action_limit", "status": "observed",
                     "verified_steps": steps}
            if story is not None:
                right["verified_story_advances"] = story
            if samples is not None:
                right["dialogue_timing"] = samples
            return json.dumps({"first": {"kind": "original_not_run"}, "original": "not_run",
                               "right": right, "status": "not_run"}, sort_keys=True, separators=(",", ":"))

        good = encode([sample, unknown])
        cases = [{"rows": [good], "timed": False, "code": 3, "expected": True},
                 {"rows": [encode([unknown], 1)], "timed": False, "code": 3, "expected": True},
                 {"rows": [encode([sample] * 7, 7)], "timed": False, "code": 3, "expected": True},
                 {"rows": [encode(None, None)], "timed": False, "code": 3, "expected": True}]
        for bad in (encode([sample], 2), encode([sample, unknown], None), encode(None),
                    encode([], 2), encode([sample] * 8, 8), encode([sample, unknown], 2, 2),
                    encode([{**sample, "ready_us": 60000001}, unknown]),
                    encode([{**sample, "consume_us": 3}, unknown]),
                    encode([{**sample, "emit_us": 6}, unknown]),
                    encode([{**sample, "first_text_state_cpu_us": 60000001}, unknown]),
                    encode([{**sample, "ready_us": 0}, unknown]),
                    encode([{**sample, "consume_us": True}, unknown]),
                    encode([{**sample, "source": "private/path"}, unknown]),
                    encode([{**unknown, "ready_us": 100}, unknown]),
                    good.replace('"emit_us":2', '"emit_us":02'),
                    good.replace('"emit_us":2', '"emit_us":"2"'),
                    good.replace('"emit_us":2', '"emit_us":2,"emit_us":3'),
                    good + "\n"):
            cases.append({"rows": [bad], "timed": False, "code": 3, "expected": False})
        detail = {"authored_text_us": 2, "compose_us": 1, "dispatch_return_us": 3, "logical_first_us": 3,
                  "reveal_delay_units": 30000, "status": "observed", "texture_update_call_us": 1,
                  "voice_calls": 1, "voice_streams": 1, "voice_us": 2}
        with_detail = {**sample, "detail": detail}
        for valid in (encode([with_detail, unknown]), encode([with_detail] * 7, 7),
                      encode([{**sample, "detail": unknown}, with_detail])):
            cases.append({"rows": [valid], "timed": False, "code": 3, "expected": True})
        for invalid in ({**detail, "authored_text_us": 3}, {**detail, "logical_first_us": 1},
                        {**detail, "logical_first_us": 6}, {**detail, "dispatch_return_us": 60000001},
                        {**detail, "compose_us": 2}, {**detail, "texture_update_call_us": 2},
                        {**detail, "voice_us": 3}, {**detail, "voice_calls": 0},
                        {**detail, "voice_calls": 33}, {**detail, "voice_streams": 2}, {**detail, "reveal_delay_units": 30001},
                        {**detail, "voice_us": False}, {**detail, "source": "private/path"},
                        {**unknown, "voice_us": 0}):
            cases.append({"rows": [encode([{**sample, "detail": invalid}, unknown])],
                          "timed": False, "code": 3, "expected": False})
        waits = {"max_callback_gap_us": 1, "panel_transition_us": 0, "script_timer_us": 1,
                 "skipped_pairs": 0, "stage_transition_us": 0, "status": "observed", "unattributed_us": 1}
        for extra in (waits, unknown):
            extended = {**sample, "detail": {**detail, "pre_text_wait": extra}}
            cases.append({"rows": [encode([extended] * 7, 7)], "timed": False, "code": 3, "expected": True})
        for invalid_wait in ({**waits, "script_timer_us": 2}, {**waits, "unattributed_us": 0},
                             {**waits, "panel_transition_us": True}, {**waits, "max_callback_gap_us": 3},
                             {**waits, "skipped_pairs": 1000001}, {**waits, "source": "private"},
                             {**unknown, "unattributed_us": 2}):
            bad = {**sample, "detail": {**detail, "pre_text_wait": invalid_wait}}
            cases.append({"rows": [encode([bad, unknown])], "timed": False, "code": 3, "expected": False})
        cases += [{"rows": [good], "timed": True, "code": 3, "expected": False},
                  {"rows": [good], "timed": False, "code": 2, "expected": False},
                  {"rows": [good, good], "timed": False, "code": 3, "expected": False}]
        for candidate, limit, valid in (
                (encode([extended] * 15, 15, 16), 16, True),
                (encode([extended] * 15, 15, 16), 8, False),
                (encode([extended] * 16, 16, 17), 16, False),
                (encode([extended] * 15, 15, 16).replace('"verified_steps":16', '"verified_steps":016'), 16, False),
                (encode([extended] * 8, 8, 16), 16, True),
                (encode([extended] * 7, 7, 8), 16, False)):
            cases.append({"rows": [candidate], "timed": False, "code": 3, "limit": limit, "expected": valid})
        with tempfile.TemporaryDirectory(prefix="hy-dialogue-timing-fixture-") as tmp:
            data = Path(tmp, "cases.json")
            data.write_text(json.dumps(cases), encoding="utf-8")
            script = Path(tmp, "fixture.ps1")
            script.write_text("param([string]$Cases)\n$ErrorActionPreference='Stop'\n" + parser +
                              "\nfunction Test-Receipt($portRows, $ownedAcceptanceTiming, $portExit, $ownedActionLimit) {\n"
                              "$timedReceipt = $null\n" + gate + "\n}\n" + """
$fixtures = Get-Content -LiteralPath $Cases -Raw | ConvertFrom-Json -AsHashtable
$actual = foreach ($fixture in $fixtures) {
  $limit = if ($fixture.ContainsKey('limit')) { [int]$fixture.limit } else { 8 }
  @{ result = (Test-Receipt $fixture.rows $fixture.timed $fixture.code $limit) }
}
ConvertTo-Json -InputObject @($actual) -Depth 5 -Compress
""", encoding="utf-8")
            checked = subprocess.run([shutil.which("pwsh"), "-NoProfile", "-NonInteractive", "-File",
                                      str(script), str(data)], capture_output=True, text=True, timeout=15)
        self.assertEqual(checked.returncode, 0, checked.stderr)
        self.assertEqual(json.loads(checked.stdout), [{"result": case["expected"]} for case in cases])

    @unittest.skipUnless(shutil.which("pwsh"), "requires actual PowerShell rhythm receipt gate")
    def test_hy_rhythm_receipt_requires_verified_nonterminal_untimed_enter(self):
        begin = WORKFLOW.index("          function Read-OwnedAcceptanceTiming")
        end = WORKFLOW.index("\n          $id = ''", begin)
        parsers = WORKFLOW[begin:end]
        branch = WORKFLOW.split("              if ($hyPortContinuous) {\n", 1)[1].split(
            "              if ($hyPortSmoke) {\n", 1)[0]
        gate = branch[branch.index("                $timedReceipt = $null"):].rsplit("\n              }", 1)[0]
        gate = gate.replace("exit 0", "return @{code=0; line=$hyPortReceipt}").replace(
            "exit 2", "return @{code=2; line=$hyPortReceipt}")
        right = {"catalog_complete": False, "frontier": "actions_unverified", "status": "observed", "verified_steps": 2}

        def encode(**extra):
            return json.dumps({"first": {"kind": "original_not_run"}, "original": "not_run",
                               "right": {**right, **extra}, "status": "not_run"}, sort_keys=True, separators=(",", ":"))

        from adapters.hy_port import _HY_RHYTHM_WINDOW_FIELDS, _HY_RHYTHM_WINDOW_REFUSALS

        observed = {"status": "observed", "note_motion": "bounced", "treble": "animated",
                    "upper_art": "matched_samples", "software_mix": "nonquiet", "key_voice": "started"}
        ready = {"rhythm_ready": True, "rhythm_window": observed}
        good = encode(**ready)
        default = encode()
        cases = [([good], 3, True, False, 8, True, True),
                 ([default], 3, False, False, 8, True, True),
                 ([encode(verified_steps=16, frontier="action_limit")], 3, False, False, 16, True, True),
                 ([good], 3, False, False, 8, False, False),
                 ([good], 3, True, False, 16, False, False),
                 ([good], 3, True, True, 8, False, False),
                 ([good], 2, True, False, 8, False, False),
                 ([good, good], 3, True, False, 8, False, False),
                 ([default], 3, True, False, 8, False, False),
                 ([encode(rhythm_ready=True)], 3, True, False, 8, False, False)]
        for field, vocab in _HY_RHYTHM_WINDOW_FIELDS.items():
            for value in vocab | {"unverified"}:
                sample = {**observed, field: value}
                cases.append(([encode(rhythm_ready=True, rhythm_window=sample)], 3, True, False, 8, True,
                              sample["note_motion"] != "unverified"))
        for reason in _HY_RHYTHM_WINDOW_REFUSALS:
            row = encode(rhythm_ready=True, rhythm_window={"status": "not_run", "reason": reason})
            cases.append(([row], 3, True, False, 8, True, False))
        for extra in ({"rhythm_ready": False}, {"rhythm_ready": "true"}, {"rhythm_ready": 1},
                      {"verified_steps": 1}, {"verified_steps": 9}, {"verified_steps": 2.0},
                      {"frontier": "action_limit", "verified_steps": 8}, {"terminal": True},
                      {"catalog_complete": True}, {"selection": "SR01"}, {"verified_story_advances": 1},
                      {"dialogue_timing": [{"status": "unobserved"}], "verified_story_advances": 1},
                      {"rhythm_window": {}}, {"rhythm_window": {**observed, "software_mix": 3}},
                      {"rhythm_window": {**observed, "raw": "private"}},
                      {"rhythm_window": {"status": "not_run", "reason": "external_label"}},
                      {"rhythm_window": {"status": "not_run", "reason": "candidate_stale", "raw": 1}}):
            cases.append(([encode(**{**ready, **extra})], 3, True, False, 8, False, False))
        cases += [([bad], 3, True, False, 8, False, False) for bad in (
            good + "\n", good.replace("true", 'true,"rhythm_ready":true'),
            good.replace('"key_voice":"started"', '"key_voice":"started","key_voice":"unverified"'),
            good.replace('"original":"not_run"', '"original":"pass"'))]
        with tempfile.TemporaryDirectory(prefix="hy-rhythm-entry-ps-fixture-") as tmp:
            data = Path(tmp, "cases.json")
            data.write_text(json.dumps([dict(rows=rows, code=code, rhythm=rhythm, timed=timed, limit=limit)
                                        for rows, code, rhythm, timed, limit, _, _ in cases]), encoding="utf-8")
            script = Path(tmp, "fixture.ps1")
            script.write_text("param([string]$Cases)\n$ErrorActionPreference='Stop'\n" + parsers +
                              "\nfunction Read-Receipt($portRows,$portExit,$hyPortRhythmEntry,$ownedAcceptanceTiming,$ownedActionLimit){\n" +
                              gate + "\n}\n" + """
$fixtures = Get-Content -LiteralPath $Cases -Raw | ConvertFrom-Json -AsHashtable
$actual = foreach ($case in $fixtures) {
  Read-Receipt $case.rows $case.code $case.rhythm $case.timed $case.limit
}
ConvertTo-Json -InputObject @($actual) -Compress
""", encoding="utf-8")
            checked = subprocess.run([shutil.which("pwsh"), "-NoProfile", "-NonInteractive", "-File",
                                      str(script), str(data)], capture_output=True, text=True, timeout=15)
        self.assertEqual(checked.returncode, 0, checked.stderr)
        actual = json.loads(checked.stdout)
        self.assertEqual(len(actual), len(cases))
        for index, ((rows, _, rhythm, _, _, valid, success), output) in enumerate(zip(cases, actual)):
            with self.subTest(case=index):
                self.assertEqual(output["code"], 0 if success else 2)
                prefix, sep, raw = output["line"].partition("=")
                self.assertEqual((prefix, sep), ("HY_PORT_CONTINUOUS", "="))
                receipt = json.loads(raw)
                self.assertEqual((receipt["comparison"], receipt["original"], receipt["catalog_complete"]),
                                 ("not_run", "not_run", False))
                self.assertEqual(receipt["right"], "observed" if valid else "incomplete")
                self.assertEqual(receipt.get("rhythm_ready"), True if valid and rhythm else None)
                expected_window = json.loads(rows[0])["right"]["rhythm_window"] if valid and rhythm else None
                if expected_window and expected_window.get("note_motion") == "unverified":
                    expected_window["reason"] = "note_motion_unverified"
                self.assertEqual(receipt.get("rhythm_window"), expected_window)
                self.assertNotIn("selection", receipt)
                if not valid:
                    self.assertNotIn("verified_steps", receipt)

    def test_hy_port_continuous_accepts_only_closed_scalar_receipt_shape(self):
        source, = re.findall(r"(?m)^ +\$hyContinuousSeen = '([^'\n]+)'$", WORKFLOW)
        seen = re.compile(source.replace("(?<", "(?P<").replace(r"\z", r"\Z"))
        self.assertIn("$portExit -eq 3 -and $portRows[0] -cmatch $hyContinuousSeen", WORKFLOW)
        self.assertIn("[int]$Matches.steps -le $ownedActionLimit -and", WORKFLOW)
        self.assertIn("($Matches.frontier -ceq 'actions_unverified' -or [int]$Matches.steps -eq $ownedActionLimit)", WORKFLOW)

        def encode(steps=8, frontier="action_limit", story=None):
            return json.dumps({"status": "not_run", "original": "not_run", "first": {"kind": "original_not_run"},
                               "right": {"status": "observed", "catalog_complete": False,
                                         "frontier": frontier, "verified_steps": steps,
                                         **({"verified_story_advances": story} if story is not None else {})}},
                              sort_keys=True, separators=(",", ":"))

        def accepted(rows, code, timed=False):
            if code != 3 or len(rows) != 1 or not isinstance(rows[0], str) or len(rows[0]) > 256:
                return False
            match = seen.fullmatch(rows[0])
            return bool(match and int(match["steps"]) <= 8
                        and (match["frontier"] == "actions_unverified" or match["steps"] == "8")
                        and (match["story"] is None or not timed and int(match["story"]) < int(match["steps"])))

        for frontier in ("action_limit", "actions_unverified"):
            for steps in range(-1, 10):
                valid = 0 <= steps <= 8 and (frontier == "actions_unverified" or steps == 8)
                self.assertEqual(accepted([encode(steps, frontier)], 3), valid)
        self.assertIn("!$Matches.ContainsKey('story') -or (!$ownedAcceptanceTiming", WORKFLOW)
        for steps in range(9):
            for story in (0,1,2,4,7,8,9,True,1.0,"1"):
                for timed in (False, True):
                    valid = type(story) is int and 1 <= story <= 7 and story < steps and not timed
                    self.assertEqual(accepted([encode(steps, "actions_unverified", story)], 3, timed), valid)
        line = encode()
        for bad in (encode(8.0), encode(True), encode("8"), encode(frontier="private/path"),
                    line.replace("false", "true"), line.replace('"original":"not_run"', '"original":"pass"'),
                    line.replace('"verified_steps":8', '"verified_steps":08'), line + "\n",
                    line[:-1] + ',"path":"private"}', line[:-1] + ',"status":"not_run"}'):
            self.assertFalse(accepted([bad], 3), bad)
        for rows, code in (([line], 0), ([line], 2), ([line, line], 3), ([], 3), ([3], 3)):
            self.assertFalse(accepted(rows, code))
        failures = re.findall(r"""'HY_PORT_CONTINUOUS=(\{"comparison":"not_run","original":"not_run","right":"incomplete".*?\})'""",
                              WORKFLOW)
        self.assertEqual(len(failures), 2)
        self.assertTrue(all("verified_steps" not in row for row in failures))

    def test_hy_port_diagnostic_uses_only_a_single_allowlisted_closed_failure_receipt(self):
        from run_hy_port_authored_smoke import _POINTER_PHASES

        source, = re.findall(r"(?m)^ +\$hyContinuousRefused = '([^'\n]+)'$", WORKFLOW)
        refused = re.compile(source.replace("(?<", "(?P<").replace(r"\z", r"\Z"))
        self.assertIn("$portExit -eq 2 -and $portRows[0] -cmatch $hyContinuousRefused", WORKFLOW)
        self.assertIn("$phase = 'public_receipt'", WORKFLOW)
        self.assertIn('"phase":"private_cleanup"', WORKFLOW)

        def encode(phase):
            return json.dumps({"status": "not_run", "first": {"kind": "port_pointer_unverified", "phase": phase}},
                              sort_keys=True, separators=(",", ":"))

        def phase(rows, code):
            if code == 2 and len(rows) == 1 and isinstance(rows[0], str) and len(rows[0]) <= 256:
                match = refused.fullmatch(rows[0])
                if match:
                    return match["phase"]
            return "public_receipt"

        for value in _POINTER_PHASES:
            self.assertEqual(phase([encode(value)], 2), value)
        good = encode("port_dispatch")
        for rows, code in (([good, good], 2), ([good], 3), ([good], 1), ([], 2),
                           ([encode("private/raw")], 2), ([encode("port_other")], 2),
                           ([encode("private_cleanup")], 2), ([encode("port_cleanup")], 2),
                           ([encode("port_" + "x" * 500)], 2),
                           ([good.replace('"status":"not_run"', '"status":"pass"')], 2),
                           ([good[:-1] + ',"verified_steps":2}'], 2), ([good + "\n"], 2)):
            self.assertEqual(phase(rows, code), "public_receipt")

    def test_entis_port_continuous_is_default_off_and_not_a_general_profile_flag(self):
        config = {"profile": "entis-yosuga-port-title", "entis_config_source": "cache",
                  "hy_rhythm_source": "third", "entis_port_continuous": True}
        option = WORKFLOW.split("      entis_port_continuous:\n", 1)[1].split(
            "      owned_acceptance_timing:", 1)[0]
        self.assertEqual(option.splitlines()[-2:], ["        type: boolean", "        default: false"])
        bool_flags = re.findall(r"(?m)^      (\w+):\n        description:[^\n]+\n"
                                r"        type: boolean\n        default: false$", WORKFLOW)
        conflicts = [{flag: True} for flag in bool_flags if flag not in
                     {"entis_port_continuous", "owned_acceptance_timing", "owned_extended_continuation"}]
        conflicts += [{"entis_config_source": value} for value in ("drive", "warm-cache", "warm-draft")]
        conflicts += [{"hy_rhythm_source": value} for value in ("cache", "primary", "alternate")]
        conflicts += [{"hy_sealed_logs_run_id": 1}]
        for job in ("entis_cache_seed", "capture"):
            self.assertTrue(self.gate(job, settings=config, entis_cache="success", relay="skipped"))
            for denied in conflicts:
                self.assertFalse(self.gate(job, settings={**config, **denied}, entis_cache="success"), (job, denied))
            for auth in ({"event_name": "pull_request"}, {"event_name": "pull_request_target"},
                         {"repository": "fork/urgal"}, {"ref": "refs/heads/side"},
                         {"actor": "other"}, {"triggering_actor": "other"}):
                self.assertFalse(self.gate(job, settings=config, auth=auth, entis_cache="success"), (job, auth))
        for outcome in ("failure", "skipped", "cancelled"):
            self.assertFalse(self.gate("capture", settings=config, entis_cache=outcome))
        self.assertFalse(self.gate("capture", settings=config, entis_cache="success", cancelled=True))
        profiles = re.search(r"(?m)^        options: \[(entis-yosuga, [^\n]+)\]$", WORKFLOW)[1].split(", ")
        for job in ("entis_cache_seed", "capture", "hy_cache_relay", "contract",
                    "read_sealed_hy_logs", "cache_canary_seed"):
            for profile in profiles:
                if profile == config["profile"] and job in ("entis_cache_seed", "capture"):
                    continue
                for entis_source, hy_source in (("cache", "third"), ("warm-cache", "cache"),
                                                ("warm-draft", "primary"), ("drive", "alternate")):
                    self.assertFalse(self.gate(job, settings={**config, "profile": profile,
                                                              "entis_config_source": entis_source,
                                                              "hy_rhythm_source": hy_source},
                                               entis_cache="success"), (job, profile, entis_source, hy_source))

    def test_entis_port_continuous_uses_the_restored_zip_once_and_returns_before_legacy_stage(self):
        auth, launch = WORKFLOW.split("            if ($entisPortContinuous) {\n", 1)
        branch, legacy = launch.split("            $entisStageOptions = @()\n", 1)
        self.assertIn("$entisPortContinuous -and !$entisPortTitle", auth)
        self.assertLess(auth.index("$env:ENTIS_PORT_TITLE_CACHE_EXACT -cne 'true'"),
                        auth.index('native_entis_cache.py restore'))
        self.assertIn('native_entis_cache.py restore ".urgal-native-entis-cache/yosuga-original.zip.gpg" "$zip"',
                      auth)
        restored = auth.split('native_entis_cache.py restore', 1)[1].split("} elseif ($fromCache)", 1)[0]
        self.assertIn("if ($cacheExit -ne 0) { exit 2 }", restored)
        self.assertIn("Remove-Item Env:SR_OPENING_EVIDENCE_PASSPHRASE", restored)
        self.assertIn('compare_entis_owned.py "$zip" "$godot" "$run" --route port_title --port-continuous'
                      ' --windows-codec "$codec" @ownedOptions 2>$null', branch)
        self.assertEqual(WORKFLOW.count("--port-continuous"), 1)
        for forbidden in ("capture_entis_inline", "curl.exe", "stage_entis_original", "Remove-Item", "Write-Output",
                          "upload-artifact", "GITHUB_OUTPUT"):
            self.assertNotIn(forbidden, branch)
        self.assertTrue(branch.rstrip().endswith("exit 2\n            }"))
        self.assertIn('Remove-Item -LiteralPath $zip', legacy)
        self.assertIn('compare_entis_owned.py "$game" "$godot" "$run" --route port_title --windows-codec "$codec"',
                      legacy)
        self.assertLess(legacy.index("Remove-Item -LiteralPath $run -Recurse -Force"),
                        legacy.index("Write-Output $entisPortReceipt"))
        self.assertLess(legacy.index('"frontier":"private_cleanup_unverified"'),
                        legacy.index("Write-Output $entisPortReceipt"))

    @unittest.skipUnless(shutil.which("pwsh"), "requires actual PowerShell receipt gate")
    def test_entis_story_count_gate_at_exact_runner_boundary(self):
        start = WORKFLOW.index("              $continuousSeen = ")
        end = WORKFLOW.index("                  $entisPortReceipt = ", start)
        gate = WORKFLOW[start:end] + "return $true\n}\n}\nreturn $false"
        def row(steps=8, new_game=1, story=2, frontier="action_limit", reason=None):
            right = {"catalog_complete": False, "frontier": frontier, "max_modal_depth": 2,
                     "status": "observed", "verified_steps": steps}
            if new_game is not None:
                right["verified_new_game"] = new_game
            if story is not None:
                right["verified_story_advances"] = story
            if reason is not None:
                right["story_frontier"] = reason
            return json.dumps({"first": {"kind": "original_not_run"}, "original": "not_run",
                               "right": right, "status": "not_run"}, sort_keys=True, separators=(",", ":"))
        good = row()
        cases = [{"rows": [good], "timed": False, "code": 3, "expected": True}]
        cases += [{"rows": [value], "timed": False, "code": 3, "expected": True} for value in (
            row(1, 1, None, "actions_unverified"), row(8, 1, 7),
            row(5, 1, 1, "actions_unverified"), row(6, None, None, "actions_unverified"),
            row(5, 1, None, "actions_unverified", "platform_filter_missing"),
            row(8, 1, 7, "actions_unverified", "keyboard_mapping_unsupported"))]
        cases += [{"rows": [bad], "timed": False, "code": 3, "expected": False} for bad in (
            row(8, None, 2), row(8, 1, 8), row(8, 1, 0), row(2, 1, 2, "actions_unverified"),
            row(7, 1, 1), row(0, 1, None, "actions_unverified"), row(8, 1, True),
            row(8, 1, "2"), row(8, 1, 2, "action_limit", "no_keyboard_mapping"),
            row(5, None, None, "actions_unverified", "receiver_unbound"),
            row(5, 1, None, "actions_unverified", "private/path"),
            row(5, 1, None, "actions_unverified", "advance_available"), good.replace('"verified_story_advances":2', '"verified_story_advances":02'),
            good.replace('"verified_story_advances":2', '"verified_story_advances":2,"raw":"private"'), good + "\n")]
        cases += [{"rows": [good], "timed": True, "code": 3, "expected": False},
                  {"rows": [good], "timed": False, "code": 2, "expected": False},
                  {"rows": [good, good], "timed": False, "code": 3, "expected": False}]
        for candidate, limit, valid in (
                (row(16, 1, 15), 16, True), (row(16, 1, 15), 8, False),
                (row(17, 1, 16), 16, False), (row(8, 1, 7), 16, False),
                (row(16, 1, 16), 16, False), (row(16, None, 15), 16, False),
                (row(12, 1, 9, "actions_unverified", "receiver_unbound"), 16, True),
                (row(16, 1, 15).replace('"verified_steps":16', '"verified_steps":016'), 16, False)):
            cases.append({"rows": [candidate], "timed": False, "code": 3, "limit": limit, "expected": valid})
        with tempfile.TemporaryDirectory(prefix="entis-story-count-fixture-") as tmp:
            data = Path(tmp, "cases.json")
            data.write_text(json.dumps(cases), encoding="utf-8")
            script = Path(tmp, "fixture.ps1")
            script.write_text("param([string]$Cases)\n$ErrorActionPreference='Stop'\n"
                              "function Test-Receipt($portRows,$ownedAcceptanceTiming,$portExit,$ownedActionLimit) {\n"
                              "$timedReceipt = @{ Steps = 8 }\n" + gate + "\n}\n" + """
$fixtures = Get-Content -LiteralPath $Cases -Raw | ConvertFrom-Json -AsHashtable
$actual = foreach ($fixture in $fixtures) {
  $limit = if ($fixture.ContainsKey('limit')) { [int]$fixture.limit } else { 8 }
  @{ result = (Test-Receipt $fixture.rows $fixture.timed $fixture.code $limit) }
}
ConvertTo-Json -InputObject @($actual) -Depth 5 -Compress
""", encoding="utf-8")
            checked = subprocess.run([shutil.which("pwsh"), "-NoProfile", "-NonInteractive", "-File",
                                      str(script), str(data)], capture_output=True, text=True, timeout=15)
        self.assertEqual(checked.returncode, 0, checked.stderr)
        self.assertEqual(json.loads(checked.stdout), [{"result": c["expected"]} for c in cases])

    def test_entis_port_continuous_admits_only_closed_scalar_receipts(self):
        from compare import MAX_EXPLORE_DEPTH

        source, = re.findall(r"(?m)^ +\$continuousSeen = '([^'\n]+)'$", WORKFLOW)
        seen = re.compile(source.replace("(?<", "(?P<").replace(r"\z", r"\Z"))
        self.assertIn("$portRows.Count -eq 1 -and $portRows[0] -is [string] -and $portRows[0].Length -le 320",
                      WORKFLOW)
        self.assertIn("$portExit -eq 3 -and $portRows[0] -cmatch $continuousSeen", WORKFLOW)
        self.assertIn("[int]$Matches.steps -le $ownedActionLimit -and", WORKFLOW)
        self.assertIn("($Matches.frontier -ceq 'actions_unverified' -or [int]$Matches.steps -eq $ownedActionLimit)", WORKFLOW)
        self.assertIn("($Matches.steps -cne '0' -or $Matches.depth -ceq '0')", WORKFLOW)

        def encode(steps=MAX_EXPLORE_DEPTH, depth=2, frontier="action_limit", new_game=None, story=None):
            return json.dumps({"status": "not_run", "original": "not_run", "first": {"kind": "original_not_run"},
                               "right": {"status": "observed", "catalog_complete": False,
                                         "frontier": frontier, "verified_steps": steps, "max_modal_depth": depth,
                                         **({"verified_new_game": new_game} if new_game is not None else {}),
                                         **({"verified_story_advances": story} if story is not None else {})}},
                              sort_keys=True, separators=(",", ":"))

        def accepted(rows, code, timed=False):
            if code != 3 or len(rows) != 1 or not isinstance(rows[0], str) or len(rows[0]) > 320:
                return False
            match = seen.fullmatch(rows[0])
            return bool(match and int(match["steps"]) <= 8
                        and (match["frontier"] == "actions_unverified" or match["steps"] == "8")
                        and (match["steps"] != "0" or match["depth"] == "0")
                        and (match["new_game"] is None or not timed and int(match["steps"]) >= 1)
                        and (match["story"] is None or match["new_game"] == "1" and int(match["story"]) < int(match["steps"])))

        for frontier in ("action_limit", "actions_unverified"):
            for steps in range(-1, MAX_EXPLORE_DEPTH + 2):
                for depth in range(-1, 66):
                    valid = (0 <= steps <= MAX_EXPLORE_DEPTH and 0 <= depth <= 64
                             and (frontier == "actions_unverified" or steps == MAX_EXPLORE_DEPTH)
                             and (steps != 0 or depth == 0))
                    self.assertEqual(accepted([encode(steps, depth, frontier)], 3), valid, (steps, depth, frontier))
        self.assertIn("!$Matches.ContainsKey('new_game') -or (!$ownedAcceptanceTiming", WORKFLOW)
        for steps in (0, 1, 6, 8):
            for new_game in (0, 1, 2, True, 1.0, "1"):
                for timed in (False, True):
                    valid = type(new_game) is int and new_game == 1 and steps >= 1 and not timed
                    self.assertEqual(accepted([encode(steps, 0, "actions_unverified", new_game)], 3, timed), valid)
                    self.assertEqual(accepted([encode(steps, 0, "action_limit", new_game)], 3, timed),
                                     valid and steps == 8)
        self.assertIn("!$Matches.ContainsKey('story') -or ($Matches.ContainsKey('new_game')", WORKFLOW)
        for steps in range(9):
            for new_game in (None, 1):
                for story in (0, 1, 2, 7, 8, True, 1.0, "1"):
                    for timed in (False, True):
                        valid = (new_game == 1 and type(story) is int and 1 <= story <= 7
                                 and story < steps and not timed)
                        self.assertEqual(accepted([encode(steps, 0, "actions_unverified", new_game, story)], 3, timed), valid)
        natural = encode()
        for bad in (encode(8.0), encode(True), encode("8"), encode(frontier="private/path"),
                    natural.replace("false", "true"), natural.replace('"original":"not_run"', '"original":"pass"'),
                    natural.replace('"verified_steps":8', '"verified_steps":08'), natural + "\n",
                    natural[:-1] + ',"path":"private"}', natural[:-1] + ',"status":"not_run"}',
                    natural[:-1] + ',"raw":"' + "x" * 300 + '"}'):
            self.assertFalse(accepted([bad], 3), bad)
        for rows, code in (([natural], 0), ([natural], 2), ([natural, natural], 3), ([], 3), ([3], 3)):
            self.assertFalse(accepted(rows, code))
        refusal_rows = re.findall(r"""'ENTIS_PORT_CONTINUOUS=(\{"comparison":"not_run","original":"not_run","right":"incomplete".*?\})'""",
                                  WORKFLOW)
        self.assertEqual(len(refusal_rows), 2)
        for row in refusal_rows:
            self.assertNotRegex(row, r"verified_steps|max_modal_depth")

    def test_entis_port_title_admits_only_finite_right_receipt_formats(self):
        branch = WORKFLOW.split('tools/runtime_compare/$stage', 1)[1].split(
            "            if ($entisPortTitle) {", 1)[1].split("            if ($entisTitleStatic) {", 1)[0]
        def expression(name):
            pattern = branch.split("$" + name + " = '", 1)[1].split("'\n", 1)[0]
            pattern = re.sub(r"\(\?<(\w+)>", r"(?P<\1>", pattern)
            return re.compile(pattern.replace(r"\k<action>", r"(?P=action)").replace(r"\z", r"\Z"))
        seen, refused = expression("seen"), expression("refused")

        def accepted(rows, code):
            if len(rows) != 1 or len(rows[0]) > 256:
                return False
            match = seen.fullmatch(rows[0]) if code == 3 else None
            return bool(match and (match["action"] == "config" or not match["other"]))

        def encode(action, offered, scene):
            return json.dumps({"first": {"kind": "original_not_run"}, "original": "not_run",
                               "right": {"accepted": action, "enabled": offered, "scene": scene,
                                         "status": "observed"}, "status": "not_run"},
                              sort_keys=True, separators=(",", ":"))

        literal = encode("config", ["config", "continue"], "config")
        for good in (literal, encode("config", ["config"], "load"), encode("continue", ["continue"], "load")):
            self.assertTrue(accepted([good], 3))
        for bad in (encode("continue", ["config", "continue"], "load"),
                    encode("continue", ["continue", "continue"], "load"),
                    encode("config", ["config", "config"], "config"),
                    encode("config", [], "config"), encode("config", ["config"], "private/path"),
                    literal + "\n", literal[:-1] + ',"raw":"private"}',
                    literal[:-1] + ',"original":"not_run"}',
                    literal.replace('"not_run"', '"pass"')):
            self.assertFalse(accepted([bad], 3), bad)
        for rows, code in (([literal], 0), ([literal], 2), ([literal, literal], 3), ([], 3)):
            self.assertFalse(accepted(rows, code))
        from compare_entis_owned import _PORT_TITLE_FAILURES, _PORT_TITLE_TIMEOUTS
        from adapters.entis_port import ENTIS_PORT_REFUSALS
        reasons = ENTIS_PORT_REFUSALS | frozenset(_PORT_TITLE_FAILURES.values()) | frozenset(
            _PORT_TITLE_TIMEOUTS.values()) | {
                "profile_unavailable", "unexpected_port_codec", "entis_codec_unavailable", "unverified_port_tree",
                "unsupported_game_build", "port_inputs_unavailable", "port_prepare_failed", "port_prepare_timeout",
                "port_import_failed", "port_import_timeout", "capture_unavailable",
            }
        self.assertEqual(set(refused.pattern.split("(?P<reason>", 1)[1].split(")", 1)[0].split("|")), reasons)
        for reason in sorted(reasons):
            refusal = json.dumps({"first": {"kind": reason}, "status": "not_run"}, separators=(",", ":"))
            self.assertEqual(refused.fullmatch(refusal)["reason"], reason)
            self.assertFalse(accepted([refusal], 2))
            self.assertIsNone(refused.fullmatch(refusal.replace('"},"status"', '","raw":"private"},"status"')))
        self.assertIsNone(refused.fullmatch('{"first":{"kind":"private/path"},"status":"not_run"}'))

    def test_hy_title_census_requires_owned_existing_cache_without_other_modifiers(self):
        config = {"profile": "hy-sr-title-census"}
        self.assertIn("        options: [entis-yosuga, entis-yosuga-config,", WORKFLOW)
        for job in ("hy_cache_relay", "capture"):
            self.assertTrue(self.gate(job, settings=config))
            for source in ("third", "alternate", "primary"):
                self.assertFalse(self.gate(job, settings={**config, "hy_rhythm_source": source}))
            for source in ("cache", "warm-cache", "warm-draft"):
                self.assertFalse(self.gate(job, settings={**config, "entis_config_source": source}))
            self.assertFalse(self.gate(job, settings={**config, "hy_sealed_logs_run_id": 1}))
            for flag, default in INPUTS.items():
                if default is False:
                    self.assertFalse(self.gate(job, settings={**config, flag: True}), (job, flag))
            for bad in ({"event_name": "pull_request"}, {"repository": "fork/urgal"},
                        {"ref": "refs/heads/draft"}, {"actor": "other"}, {"triggering_actor": "other"}):
                self.assertFalse(self.gate(job, settings=config, auth=bad), (job, bad))
        self.assertFalse(self.gate("capture", settings=config, relay="failure"))
        self.assertFalse(self.gate("capture", settings=config, relay="skipped"))
        self.assertFalse(self.gate("capture", settings=config, cancelled=True))
        self.assertFalse(self.gate("entis_cache_seed", settings=config))

    def test_hy_title_census_rejects_partial_hit_without_relay_or_drive_and_exits_early(self):
        config = {**INPUTS, "profile": "hy-sr-title-census"}
        steps = {"portable": {"outputs": {"cache_hit": "false", "cache_matched_key": "wrong"}},
                 "keys": {"outputs": {"portable": "pinned"}}}

        def step_condition(name):
            return WORKFLOW.split(f"- name: {name}\n        if: ", 1)[1].splitlines()[0]

        for name in ("Restore the existing encrypted Linux cache exactly",
                     "Authenticate and copy only the existing ciphertext", "Save only portable ciphertext"):
            self.assertFalse(gh(step_condition(name), inputs=config, steps=steps), name)
        guard = step_condition("Require existing exact portable ciphertext for title census")
        self.assertTrue(gh(guard, inputs=config, steps=steps))
        steps["portable"]["outputs"]["cache_hit"] = "true"
        self.assertTrue(gh(guard, inputs=config, steps=steps))
        steps["portable"]["outputs"]["cache_matched_key"] = "pinned"
        self.assertFalse(gh(guard, inputs=config, steps=steps))

        secret_names = ("ENTIS_YOSUGA_TEST_FILE_ID", "SR_OPENING_THIRD_DRIVE_FILE_ID",
                        "SR_OPENING_DRIVE_FILE_ID", "SR_OPENING_ALTERNATE_DRIVE_FILE_ID")
        fake = {key: "not-available-to-census" for key in secret_names}
        for name in ("ENTIS_DRIVE_ID", "HY_DRIVE_ID", "HY_PRIMARY_DRIVE_ID", "HY_ALTERNATE_DRIVE_ID"):
            expr = WORKFLOW.split("          " + name + ": ${{ ", 1)[1].split(" }}", 1)[0]
            self.assertEqual(gh(expr, inputs=config, secrets=fake), "")
        self.assertTrue(gh(step_condition("Restore the exact portable ciphertext"), inputs=config))
        self.assertTrue(gh(step_condition("Refuse a missing or non-exact cache before running the game"), inputs=config))
        # The existing boot-only DirectSound prerequisite is after the
        # exact-cache receipt, not a new synthesis/capture backend.
        self.assertTrue(gh(step_condition("Provision and preflight the Windows render endpoint"), inputs=config))
        self.assertLess(WORKFLOW.index("- name: Refuse a missing or non-exact cache before running the game"),
                        WORKFLOW.index("- name: Provision and preflight the Windows render endpoint"))
        self.assertEqual(WORKFLOW.count('capture_hy_inline.py "$game" --title-census'), 1)
        script = WORKFLOW.split("            if ($hyTitleCensus) {", 1)[1]
        self.assertIn('capture_hy_inline.py "$game" --title-census', script.split("}", 1)[0])
        self.assertIn("exit $LASTEXITCODE", script.split("}", 1)[0])
        self.assertLess(WORKFLOW.index('tools/runtime_compare/$stage'),
                        WORKFLOW.index('capture_hy_inline.py "$game" --title-census'))
        self.assertNotIn("godotZip", WORKFLOW.split('capture_hy_inline.py "$game" --title-census', 1)[0])

    def test_authored_title_explorer_uses_same_restricted_existing_cache_as_title_census(self):
        config = {**INPUTS, "profile": "hy-sr-title-explore"}
        for job in ("hy_cache_relay", "capture"):
            self.assertTrue(self.gate(job, settings=config))
            for source in ("primary", "alternate", "third"):
                self.assertFalse(self.gate(job, settings={**config, "hy_rhythm_source": source}))
            for flag, value in INPUTS.items():
                if value is False:
                    self.assertFalse(self.gate(job, settings={**config, flag: True}), (job, flag))
            for auth in ({"event_name": "pull_request"}, {"repository": "elsewhere/urgal"},
                         {"actor": "other"}, {"triggering_actor": "other"}, {"ref": "refs/heads/draft"}):
                self.assertFalse(self.gate(job, settings=config, auth=auth), (job, auth))
        self.assertFalse(self.gate("capture", settings=config, relay="failure"))
        self.assertFalse(self.gate("capture", settings=config, relay="skipped"))
        self.assertFalse(self.gate("capture", settings=config, cancelled=True))
        self.assertFalse(self.gate("entis_cache_seed", settings=config))
        steps = {"portable": {"outputs": {"cache_hit": "true", "cache_matched_key": "wrong"}},
                 "keys": {"outputs": {"portable": "pinned"}}}
        for name in ("Restore the existing encrypted Linux cache exactly",
                     "Authenticate and copy only the existing ciphertext", "Save only portable ciphertext"):
            expr = WORKFLOW.split(f"- name: {name}\n        if: ", 1)[1].splitlines()[0]
            self.assertFalse(gh(expr, inputs=config, steps=steps), name)
            steps["portable"]["outputs"]["cache_hit"] = "false"
            self.assertFalse(gh(expr, inputs=config, steps=steps), name)
            steps["portable"]["outputs"]["cache_hit"] = "true"
        gate = WORKFLOW.split("- name: Require existing exact portable ciphertext for title census\n        if: ", 1)[1]
        self.assertTrue(gh(gate.splitlines()[0], inputs=config, steps=steps))
        for name in ("ENTIS_DRIVE_ID", "HY_DRIVE_ID", "HY_PRIMARY_DRIVE_ID", "HY_ALTERNATE_DRIVE_ID"):
            expr = WORKFLOW.split("          " + name + ": ${{ ", 1)[1].split(" }}", 1)[0]
            self.assertEqual(gh(expr, inputs=config, secrets={}), "")
        run = 'hy_title_explore.py "$game" "$godot" "$run" "$codec"'
        self.assertEqual(WORKFLOW.count(run), 2)
        specific = WORKFLOW.split("              if ($hyTitleExplore) {", 1)[1]
        branch = specific.split("              if ($hyPortContinuous)", 1)[0]
        live, legacy = branch.split("                }\n                $references =", 1)
        self.assertIn("if ($privateHy) {", live)
        self.assertIn("$hyExploreOptions = @('--control-identities', '--dismiss-startup-opening')", live)
        self.assertIn("if ($hyLiveExpanded) {\n                    $hyExploreOptions[0] = '--control-identities-audio'\n                    $hyExploreOptions += @('--control-drags', '--expanded-exploration', '--logical-motion', '--control-audio-roles', '--control-bgm-current')\n                  }", live)
        self.assertEqual(WORKFLOW.count("--control-identities-audio"), 1)
        self.assertEqual(WORKFLOW.count("--control-drags"), 1)
        self.assertEqual(WORKFLOW.count("--logical-motion"), 1)
        self.assertEqual(WORKFLOW.count("--control-audio-roles"), 1)
        self.assertEqual(WORKFLOW.count("--control-bgm-current"), 1)
        self.assertNotIn("--control-identities-audio", legacy)
        self.assertNotIn("--control-drags", legacy)
        self.assertNotIn("--logical-motion", legacy)
        self.assertNotIn("--control-audio-roles", legacy)
        self.assertNotIn("--control-bgm-current", legacy)
        self.assertIn(run + " @hyExploreOptions\n", live)
        self.assertEqual(WORKFLOW.count("--dismiss-startup-opening"), 1)
        self.assertNotIn("--control-catalog", live)
        self.assertNotIn("--natural-reference-reader", live)
        self.assertNotIn("urgal_hy_first_l_refs", live)
        self.assertIn("exit $LASTEXITCODE", live)
        self.assertIn(run + ' --natural-reference-reader "$references"', legacy)
        self.assertNotIn("--control-catalog", legacy)
        self.assertNotIn("--control-identities", legacy)
        self.assertNotIn("--dismiss-startup-opening", legacy)
        self.assertIn("Join-Path $build 'Release/urgal_hy_first_l_refs.dll'", legacy)
        self.assertIn("if ($hyPairedNatural -or ($hyTitleExplore -and !$privateHy)) {", WORKFLOW)
        self.assertIn("exit $titleExploreExit", legacy)
        self.assertIn("no parity verdict.", legacy)
        # Only the new live control catalog can use the exact private Release;
        # old census and unrelated title measurement/cache lanes remain closed.
        private = {**config, "hy_rhythm_source": "private-release"}
        self.assertTrue(self.gate("capture", settings=private, relay="skipped", entis_cache="skipped"))
        self.assertFalse(self.gate("hy_cache_relay", settings=private))
        self.assertFalse(self.gate("capture", settings={**private, "profile": "hy-sr-title-census"}, relay="skipped"))
        for flag, value in INPUTS.items():
            if value is False and flag != "owned_extended_continuation":
                self.assertFalse(self.gate("capture", settings={**private, flag: True}), flag)
        expanded = {**private, "owned_extended_continuation": True}
        self.assertTrue(self.gate("capture", settings=expanded, relay="skipped", entis_cache="skipped"))
        for job in ("hy_cache_relay", "entis_cache_seed", "read_sealed_hy_logs", "contract", "cache_canary_seed"):
            self.assertFalse(self.gate(job, settings=expanded), job)
        for flag, value in INPUTS.items():
            if value is False and flag != "owned_extended_continuation":
                self.assertFalse(self.gate("capture", settings={**expanded, flag: True}), flag)
        for auth in ({"event_name": "pull_request"}, {"repository": "fork/urgal"},
                     {"ref": "refs/heads/side"}, {"actor": "other"}, {"triggering_actor": "other"}):
            self.assertFalse(self.gate("capture", settings=expanded, auth=auth), auth)
        for source in ("cache", "third", "alternate", "primary"):
            self.assertFalse(self.gate("capture", settings={**expanded, "hy_rhythm_source": source}))
        for profile_name in ("hy-sr-rhythm-natural", "hy-sr-paired-natural", "hy-sr-title-census",
                             "hy-sr-port-authored-smoke", "entis-yosuga-config", "entis-yosuga-original-led"):
            self.assertFalse(self.gate("capture", settings={**expanded, "profile": profile_name}))


    def test_prior_public_frontier_run_id_is_only_expanded_owner_private_hy(self):
        source={"profile":"hy-sr-title-explore", "hy_rhythm_source":"private-release",
                "entis_config_source":"drive", "owned_extended_continuation":True,
                "hy_sealed_logs_run_id":12345}
        good={**INPUTS,**source}
        self.assertTrue(self.gate("capture",settings=good,relay="skipped",entis_cache="skipped"))
        for job in ("hy_cache_relay","entis_cache_seed","read_sealed_hy_logs","contract","cache_canary_seed"):
            self.assertFalse(self.gate(job,settings=good),job)
        for bad in ({"owned_extended_continuation":False},{"hy_rhythm_source":"cache"},
                    {"entis_config_source":"private-release"},{"profile":"hy-sr-rhythm-natural"},
                    {"profile":"entis-yosuga-original-led"},{"hy_sealed_inspect_traces":True},
                    {"hy_sealed_keyed_trace":True},{"owned_acceptance_timing":True}):
            self.assertFalse(self.gate("capture",settings={**good,**bad}),bad)
        for auth in ({"event_name":"pull_request"},{"repository":"elsewhere/urgal"},
                     {"ref":"refs/heads/other"},{"actor":"other"},{"triggering_actor":"other"}):
            self.assertFalse(self.gate("capture",settings=good,auth=auth),auth)
        capture=_job_yaml(WORKFLOW,"capture")
        self.assertIn("    permissions:\n      contents: read\n      actions: read",capture)
        step=capture.split("- name: Select prior public paired frontier hints",1)[1].split(
            "- name: Select bundled Windows cache tools",1)[0]
        expr=step.split("if: ",1)[1].splitlines()[0]
        self.assertTrue(gh(expr,inputs=good))
        self.assertFalse(gh(expr,inputs={**good,"hy_sealed_logs_run_id":0}))
        self.assertFalse(gh(expr,inputs={**good,"owned_extended_continuation":False}))
        self.assertIn("GH_TOKEN: ${{ github.token }}",step)
        self.assertNotIn("secrets.",step)
        self.assertIn("frontier_hints.py",step)
        self.assertEqual(capture.count("--frontier-hints"),1)
        self.assertIn("$hyExploreOptions += @('--frontier-hints', $env:HY_FRONTIER_HINTS)",capture)
        self.assertLess(capture.index("Select prior public paired frontier hints"),
                        capture.index("Stage the selected private Release exact ZIP"))
        # No 26th workflow_dispatch property and no change to the sealed reader.
        inputs=WORKFLOW.split("    inputs:\n",1)[1].split("permissions:",1)[0]
        self.assertEqual(len(re.findall(r"^      [a-z_]+:",inputs,re.M)),25)

    def test_pair_cannot_fallback_or_get_drive_secret(self):
        steps = {"portable": {"outputs": {"cache_hit": "false", "cache_matched_key": "wrong"}},
                 "keys": {"outputs": {"portable": "pinned"}}}
        names = ("Restore the existing encrypted Linux cache exactly",
                 "Authenticate and copy only the existing ciphertext", "Save only portable ciphertext")
        for name in names:
            expr = WORKFLOW.split(f"- name: {name}\n        if: ", 1)[1].splitlines()[0]
            self.assertFalse(gh(expr, inputs=INPUTS, steps=steps))
            self.assertTrue(gh(expr, inputs={**INPUTS, "profile": "hy-sr-rhythm-natural"}, steps=steps))
        guard = WORKFLOW.split("- name: Require existing exact portable ciphertext for paired natural miss\n        if: ", 1)[1].splitlines()[0]
        self.assertTrue(gh(guard, inputs=INPUTS, steps=steps))
        for key, val in (("cache_hit", "true"), ("cache_matched_key", "pinned")):
            steps["portable"]["outputs"][key] = val
            self.assertEqual(gh(guard, inputs=INPUTS, steps=steps), key == "cache_hit")
        for env in ("ENTIS_DRIVE_ID", "HY_DRIVE_ID", "HY_PRIMARY_DRIVE_ID", "HY_ALTERNATE_DRIVE_ID"):
            expr = WORKFLOW.split(f"          {env}: ${{{{ ", 1)[1].split(" }}", 1)[0]
            self.assertEqual(gh(expr, inputs=INPUTS, secrets={}), "")
        self.assertEqual(WORKFLOW.count("tools/runtime_compare/run_hy_paired_natural.py"), 1)
        self.assertIn("exit $pairedExit", WORKFLOW)
        self.assertIn("no parity verdict. This is a completed diagnostic, not a timeout.", WORKFLOW)
        self.assertNotIn("continue-on-error:", WORKFLOW)


if __name__ == "__main__":
    unittest.main()
