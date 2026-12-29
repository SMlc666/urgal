"""Asset-free controls for the actual paired owner glue (no original game)."""
from contextlib import contextmanager
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
from threading import Barrier
import unittest
from unittest.mock import patch

from compare import load_profile, Refused, scene_state
from adapters.siglus_port import (SIGLUS_AUTHORED_ADAPTER, SIGLUS_SEMANTIC_EVENTS,
                                  SIGLUS_RUNTIME_ACTIVITY_REFUSALS, start_siglus_authored_port)
from run_siglus_paired_owned import (_compare_pair, _copy_install, _tree_size, _summary, _native_report,
                                     pair_observed, valid_pair_result)
from run_siglus_inner_direct import _run_worker, run_pair
from owned_explorer_pipe import OwnedPort


def _profile():
    identity = {'adapter': SIGLUS_AUTHORED_ADAPTER, 'fingerprint': 'c' * 40}
    return load_profile(io.BytesIO(json.dumps({'schema': 1, 'id': 'siglus_pair_generated',
                                               'left': identity, 'right': identity,
                                               'events': SIGLUS_SEMANTIC_EVENTS,
                                               'route': [{'expect': 'scene.ready'}]}).encode('ascii')))


class PairControls(unittest.TestCase):
    def test_copy_is_independent_and_cleaned_on_refusal(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            source = root / 'input'
            source.mkdir()
            (source / 'generated.dat').write_bytes(b'generated data')
            size = _tree_size(source)
            a = b = None
            with self.assertRaisesRegex(Refused, 'explore_view'):
                with _copy_install(source, root, size) as a, _copy_install(source, root, size) as b:
                    self.assertNotEqual(a, b)
                    (a / 'generated.dat').write_bytes(b'first player save')
                    self.assertEqual((b / 'generated.dat').read_bytes(), b'generated data')
                    self.assertEqual((source / 'generated.dat').read_bytes(), b'generated data')
                    raise Refused('explore_view')
            self.assertFalse(a.exists())
            self.assertFalse(b.exists())
            self.assertEqual(list(root.iterdir()), [source])

    def test_insufficient_space_does_not_launch(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            source = root / 'input'
            source.mkdir()
            (source / 'generated.dat').write_bytes(b'x')
            with patch('run_siglus_paired_owned.shutil.disk_usage') as disk:
                disk.return_value.free = 1
                def reject(_):
                    self.fail('launched despite insufficient space')
                self.assertEqual(_compare_pair(_profile(), source, root, reject, reject),
                                 'SIGLUS_PAIR_WORKSPACE_SPACE')

    def test_independently_started_and_prepared_pair_with_unavailable_peer(self):
        # Generated lifecycle controls only. Neither barrier can complete if
        # the factory waits on a peer admission before starting the other.
        # Real independent production-process coverage is below.
        for startup_fault, readiness_fault, live_fault, cleanup_fault in (
                (None, None, None, None), (None, 'right', None, None),
                (None, 'left', None, None), (None, None, 'left', None),
                ('right', None, None, None), ('left', None, None, None),
                (None, None, None, 'right')):
            with self.subTest(startup=startup_fault, readiness=readiness_fault,
                              liveness=live_fault, cleanup=cleanup_fault), tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                source = root / 'source'
                source.mkdir()
                (source / 'generated.dat').write_bytes(b'generated data')
                profile = _profile()
                launching = Barrier(2, timeout=3)
                preparing = Barrier(1 if startup_fault else 2, timeout=3)
                events = []
                test = self

                class Player:
                    def __init__(self, side):
                        self.side = side
                        self.header = {'schema': 1, 'status': 'ready', **profile[side]}
                        self.actions = {}
                        self.ready = self.closed = False

                    def owned_live(self):
                        return not self.closed and self.side != live_fault

                    def prepare_ready(self):
                        events.append(('prepare', self.side))
                        preparing.wait()
                        if self.side == readiness_fault:
                            raise Refused('adapter_unavailable')
                        self.ready = True

                    def observe(self):
                        test.assertTrue(self.ready)
                        events.append(('observe', self.side))
                        state = 'hard_decide' if self.side == 'left' else 'message_key_wait'
                        return {'state': scene_state(state), 'enabled': [],
                                'terminal': False, 'catalog_complete': False}

                    def verify_retained_close(self):
                        if not self.closed:
                            raise Refused('explore_action_receipt')

                @contextmanager
                def factory(side, game):
                    events.append(('start', side))
                    test.assertEqual(len(list(root.glob('siglus-owned-copy-*'))), 2)
                    test.assertEqual((game / 'generated.dat').read_bytes(), b'generated data')
                    launching.wait()
                    if side == startup_fault:
                        raise Refused('adapter_unavailable')
                    player = Player(side)
                    try:
                        yield player
                    finally:
                        events.append(('close', side))
                        player.closed = True
                        if side == cleanup_fault:
                            raise Refused('adapter_unavailable')

                value = _compare_pair(profile, source, root, lambda game: factory('left', game),
                                      lambda game: factory('right', game))
                self.assertTrue(valid_pair_result(value), value)
                self.assertEqual(sorted(side for action, side in events if action == 'start'), ['left', 'right'])
                for side in ('left', 'right'):
                    if side != startup_fault:
                        self.assertIn(('prepare', side), events)
                        self.assertIn(('close', side), events)
                    if side in (startup_fault, readiness_fault):
                        self.assertNotIn(('observe', side), events)
                        self.assertIn(f'{side}=unobserved', value)
                    else:
                        self.assertIn(('observe', side), events)
                        state = 'hard_decide' if side == 'left' else 'message_key_wait'
                        self.assertIn(f'{side}={state}', value)
                self.assertEqual(list(root.iterdir()), [source])
                have_overlap = startup_fault is None and live_fault is None
                self.assertIn(f'both_owned_live={int(have_overlap)}', value)
                if any((startup_fault, readiness_fault, live_fault, cleanup_fault)):
                    self.assertIn('semantic=not_run', value)
                    self.assertFalse(pair_observed(value))
                    self.assertIn('edges=0 closed=0 matched=0 differing=0', value)
                else:
                    self.assertIn('semantic=diff', value)
                    self.assertTrue(pair_observed(value))

    def test_original_type20_poll_only_adds_finite_technical_evidence(self):
        reason = {"scope": "unobserved", "scope_settled": False, "enter_ready": False,
                  "host_enter_available": False, "hover_observed": False,
                  "gpu_composite_observed": True, "candidate_count": 0,
                  "unmapped_slot_count": 0, "host_actions": 0, "native_proc1": None,
                  "native_proc": {"type": 20, "origin": "unmapped", "generation_observed": False},
                  "native_proc20": "ordinary_decide_poll"}
        native = _native_report(reason)
        before = ("semantic=not_run left=unobserved right=unobserved edges=0 closed=0 "
                  "matched=0 differing=0 frontier=1 first=adapter_unavailable ")
        after = (" original_phase=siglus_native_scope_unobserved port_phase=port_offer_runtime_proc_progress "
                 "both_owned_live=1 visual=not_run audio=not_run")
        value = before + native + after
        self.assertTrue(valid_pair_result(value), value)
        self.assertFalse(pair_observed(value))
        self.assertIn("proc20_source=ordinary_decide_poll", value)
        for invalid in (value.replace("proc_type=20", "proc_type=19"),
                        value.replace("proc_origin=unmapped", "proc_origin=unwitnessed"),
                        value.replace("ordinary_decide_poll", "arbitrary_pointer"),
                        value.replace("ordinary_decide_poll", "ordinary_decide_poll=address")):
            self.assertFalse(valid_pair_result(invalid))
        with self.assertRaisesRegex(Refused, "^explore_action_receipt$"):
            _native_report({**reason, "native_proc20": {"address": 12}})

    def test_bounded_runtime_activity_is_never_a_closed_or_equal_pair(self):
        for phase in SIGLUS_RUNTIME_ACTIVITY_REFUSALS | {"port_offer_mwnd_unadmitted"}:
            value = ('semantic=not_run left=unobserved right=unobserved edges=0 closed=0 '
                     'matched=0 differing=0 frontier=1 first=adapter_unavailable '
                     'native_report=not_observed original_phase=not_started '
                     f'port_phase={phase} both_owned_live=1 visual=not_run audio=not_run')
            self.assertTrue(valid_pair_result(value), phase)
            self.assertFalse(pair_observed(value), phase)
            self.assertFalse(valid_pair_result(value.replace('semantic=not_run','semantic=pass')))
        self.assertFalse(valid_pair_result(value.replace(f'port_phase={phase}', 'port_phase=private_scene_content')))

    def test_closed_window_count_and_unknown_media(self):
        report = {'status': 'not_run', 'results': [
            {'path': (), 'status': 'not_run', 'first': {'kind': 'action_catalog_incomplete'}},
            {'path': ('advance_key',), 'status': 'not_run', 'action_window_status': 'pass',
             'first': {'kind': 'action_catalog_incomplete'}},
        ], 'frontier': []}
        value = _summary(report, {'left': 'hard_decide', 'right': 'hard_decide'}, both_owned_live=True)
        self.assertTrue(pair_observed(value))
        self.assertIn('semantic=not_run', value)
        self.assertIn('closed=1 matched=1 differing=0', value)
        self.assertTrue(value.endswith('visual=not_run audio=not_run'))
        for invalid in (value.replace('visual=not_run', 'visual=pass'), value.replace('closed=1', 'closed=2'),
                        value.replace('right=hard_decide', 'right=unobserved'), value.replace('both_owned_live=1', 'both_owned_live=0'), value.replace('first=action_catalog_incomplete', 'first=private_text')):
            self.assertFalse(valid_pair_result(invalid))

    def test_differing_catalog_without_closed_action_not_counted_as_closed(self):
        report = {'status': 'diff', 'results': [
            {'path': (), 'status': 'pass', 'first': None},
            {'path': ('advance_key',), 'status': 'diff', 'first': {'kind': 'ambiguous_action'}},
        ], 'frontier': []}
        value = _summary(report, {'left': 'hard_decide', 'right': 'hard_decide'}, both_owned_live=True)
        self.assertIn('closed=0 matched=0 differing=0', value)
        self.assertFalse(pair_observed(value))
        report['results'] = [{'path': (), 'status': 'diff', 'first': {'kind': 'state_mismatch'}}]
        value = _summary(report, {'left': 'hard_decide', 'right': 'native_selbtn'}, both_owned_live=True)
        self.assertTrue(pair_observed(value))
        self.assertIn('closed=0', value)

    def test_native_sidecar_is_explicit_independent_and_finite(self):
        report = {'scope': 'native_selbtn', 'scope_settled': True, 'enter_ready': False,
                  'host_enter_available': False, 'candidate_count': 3, 'unmapped_slot_count': 1,
                  'hover_observed': False, 'gpu_composite_observed': True, 'host_actions': 0,
                  'native_proc': {'type': 15, 'origin': 'known', 'generation_observed': True}, 'native_proc1': None}
        scalar = _native_report(report)
        self.assertEqual(scalar, 'native_scope=native_selbtn settled=1 enter=0 host_enter=0 candidates=3 '
                                'unmapped=1 hover=0 gpu_submit=1 host_actions=0 proc_type=15 proc_origin=known proc_gen=1 proc1_flow=none')
        value = ('semantic=not_run left=native_selbtn right=hard_decide edges=0 closed=0 matched=0 '
                 'differing=0 frontier=1 first=adapter_error ' + scalar + ' original_phase=siglus_native_scope_ready '
                 'port_phase=port_offer both_owned_live=1 visual=not_run audio=not_run')
        self.assertTrue(valid_pair_result(value))
        self.assertFalse(pair_observed(value))
        for bad in (value.replace('proc_type=15', 'proc_type=53'), value.replace('proc_type=15', 'proc_type=015'),
                    value.replace('proc_origin=known', 'proc_origin=title'),
                    value.replace('proc_origin=known', 'proc_origin=unmapped'),
                    value.replace('proc_type=15', 'proc_type=14')):
            self.assertFalse(valid_pair_result(bad))
        for bad_proc in ({'type': 14, 'origin': 'unmapped', 'generation_observed': True},
                         {'type': 53, 'origin': 'unmapped', 'generation_observed': False},
                         {'type': True, 'origin': 'known', 'generation_observed': False}):
            with self.assertRaises(Refused):
                _native_report({**report, 'native_proc': bad_proc})
        for proc, suffix in ((None, 'proc_type=unobserved proc_origin=unobserved proc_gen=0 proc1_flow=none'),
                             ({'type': 14, 'origin': 'unmapped', 'generation_observed': False},
                              'proc_type=14 proc_origin=unmapped proc_gen=0 proc1_flow=none')):
            scalar = _native_report({**report, 'scope': 'unobserved', 'scope_settled': False,
                                     'candidate_count': 0, 'unmapped_slot_count': 0, 'native_proc': proc})
            self.assertTrue(scalar.endswith(suffix))
            unknown_value = value.replace(value[value.index('native_scope='):value.index(' original_phase=')], scalar)
            self.assertTrue(valid_pair_result(unknown_value))
            self.assertFalse(pair_observed(unknown_value))
        source = {'load': 0x63a4be, 'branch': 0x63a4c7, 'handler': 0x63a4c9,
                  'site': 0x63a4ca, 'target': 0x650010, 'reason': 'call', 'hit': True}
        raw = {'type': 1, 'origin': 'unwitnessed', 'generation_observed': False}
        scalar = _native_report({**report, 'scope': 'unobserved', 'scope_settled': False,
                                 'candidate_count': 0, 'unmapped_slot_count': 0, 'native_proc': raw,
                                 'native_proc1': source})
        self.assertTrue(scalar.endswith('proc_type=1 proc_origin=unwitnessed proc_gen=0 '
                                        'proc1_flow=63a4be_63a4c7_63a4c9_63a4ca_650010_1_call'))
        flow_value = value.replace(value[value.index('native_scope='):value.index(' original_phase=')], scalar)
        self.assertTrue(valid_pair_result(flow_value))
        self.assertFalse(pair_observed(flow_value))
        for bad_flow in (flow_value.replace('63a4be', '63a46f'), flow_value.replace('650010', '1'),
                         flow_value.replace('_1_call', '_1_title'), flow_value.replace('proc_type=1 ', 'proc_type=14 ')):
            self.assertFalse(valid_pair_result(bad_flow))
        conflict = dict(load=0, branch=0, handler=0, site=0, target=0, reason='conflict', hit=False)
        scalar = _native_report({**report, 'scope': 'unobserved', 'scope_settled': False,
                                 'candidate_count': 0, 'unmapped_slot_count': 0, 'native_proc': raw,
                                 'native_proc1': conflict})
        self.assertTrue(scalar.endswith('proc1_flow=0_0_0_0_0_0_conflict'))
        conflicting = value.replace(value[value.index('native_scope='):value.index(' original_phase=')], scalar)
        self.assertTrue(valid_pair_result(conflicting))
        self.assertFalse(pair_observed(conflicting))
        for bad in (conflicting.replace('_0_conflict', '_1_conflict'),
                    conflicting.replace('proc1_flow=0_0_0_0_0_0_', 'proc1_flow=0_0_0_63a4b9_0_0_')):
            self.assertFalse(valid_pair_result(bad))
        # The first actual unsupported x86 instruction has a bounded
        # category instead of a raw disassembly; it never authorizes input.
        detail = 'opcode_mov_m0000_om1wb0s_i40n0z'
        first = dict(load=0, branch=0, handler=0, site=0x63a4b9, target=0, hit=False, reason=detail)
        report1 = {**report, 'scope': 'unobserved', 'scope_settled': False,
                   'candidate_count': 0, 'unmapped_slot_count': 0, 'native_proc': raw, 'native_proc1': first}
        scalar = _native_report(report1)
        self.assertTrue(scalar.endswith('proc1_flow=0_0_0_63a4b9_0_0_'+detail))
        first_value = value.replace(value[value.index('native_scope='):value.index(' original_phase=')], scalar)
        self.assertTrue(valid_pair_result(first_value))
        self.assertFalse(pair_observed(first_value))
        # A subsequent first unmodelled instruction remains within the
        # same approved scheduler and still provides no type or hit proof.
        later = {**first, 'site': 0x63a4c0}
        later_scalar = _native_report({**report1, 'native_proc1': later})
        later_value = value.replace(value[value.index('native_scope='):value.index(' original_phase=')], later_scalar)
        self.assertTrue(valid_pair_result(later_value))
        self.assertFalse(pair_observed(later_value))
        for changes in ({'site': 0x63a46f}, {'site': 0x63b657}, {'load': 0x63a4b9}, {'target': 0x650010},
                        {'handler': 0x63a4c9, 'branch': 0x63a4be, 'load': 0x63a4b9}, {'hit': True},
                        {'reason': 'opcode_mov_m0001_om1wb0s_i40n0z'}, # missing metadata cannot carry writes
                        {'reason': 'opcode_mov_m0000_om1wb0s_i40n0z_0x12345678'},
                        {'reason': 'opcode_mov_m0000_om3wb0s_i40n0z'}, # invalid width
                        {'reason': 'opcode_mov_m4000_om1wb0s_i40n0z'}, # invalid group
                        {'reason': 'opcode_mov 0x1234_m0000_om1wb0s_i40n0z'}):
            with self.assertRaises(Refused):
                _native_report({**report1, 'native_proc1': {**first, **changes}})
        for bad_detail in (first_value.replace(detail, 'opcode_mov_m0001_om1wb0s_i40n0z'),
                           first_value.replace('63a4b9_0_0_', '63b657_0_0_'),
                           first_value.replace('proc_type=1 ', 'proc_type=14 '),
                           first_value.replace('_0_'+detail, '_1_'+detail)):
            self.assertFalse(valid_pair_result(bad_detail))
        for reason in ('source_api', 'source_header', 'source_image', 'source_section',
                       'source_raw', 'source_pin', 'source_decode'):
            absent = dict(load=0, branch=0, handler=0, site=0, target=0, hit=False, reason=reason)
            scalar = _native_report({**report, 'scope': 'unobserved', 'scope_settled': False,
                                     'candidate_count': 0, 'unmapped_slot_count': 0, 'native_proc': raw,
                                     'native_proc1': absent})
            self.assertTrue(scalar.endswith(f'proc1_flow=0_0_0_0_0_0_{reason}'))
            absent_value = value.replace(value[value.index('native_scope='):value.index(' original_phase=')], scalar)
            self.assertTrue(valid_pair_result(absent_value))
            self.assertFalse(pair_observed(absent_value))
            self.assertFalse(valid_pair_result(absent_value.replace('proc1_flow=0_', 'proc1_flow=63a4be_')))
            self.assertFalse(valid_pair_result(absent_value.replace('_0_'+reason, '_1_'+reason)))
        for bad in ({**report, 'candidate_count': 17}, {**report, 'host_actions': True},
                    {**report, 'scope': 'unknown'}, {**report, 'raw': 'forbidden'},
                    {**report, 'scope': 'hard_decide'}, {**report, 'host_enter_available': True}):
            with self.assertRaises(Refused):
                _native_report(bad)

    def test_unknown_successor_requires_opt_in_exact_action_and_close_only(self):
        from unittest.mock import Mock
        packet = {'nonce': 'a' * 32, 'step': 1, 'kind': 'incomplete',
                  'accepted': 'advance_key', 'reason': 'successor_unobserved'}
        def port(value, enabled):
            p = OwnedPort.__new__(OwnedPort)
            p.nonce, p.history = 'a' * 32, ['advance_key']
            p._settlement_incomplete_close, p._close_only = enabled, False
            p.closed_refusals = None
            p._next = Mock(return_value=json.dumps(value).encode('ascii'))
            p._media_fields, p._action_window, p._acceptance_timings = lambda _: set(), None, None
            return p
        valid = port(packet, True)
        with self.assertRaisesRegex(Refused, '^explore_settlement$'):
            valid._ready_reply('advance_key')
        self.assertTrue(valid._close_only)
        for row, opt_in in ((packet, False), ({**packet, 'accepted': 'stale'}, True),
                            ({**packet, 'step': 0}, True), ({**packet, 'nonce': 'b' * 32}, True),
                            ({**packet, 'reason': 'unknown'}, True), ({**packet, 'state': {}}, True)):
            bad = port(row, opt_in)
            with self.assertRaisesRegex(Refused, '^explore_action_receipt$'):
                bad._ready_reply('advance_key')
            self.assertFalse(bad._close_only)

    def test_worker_reuses_job_before_go_and_refuses_cleanup(self):
        result = ('semantic=not_run left=hard_decide right=hard_decide edges=1 closed=1 '
                  'matched=1 differing=0 frontier=0 first=action_catalog_incomplete native_report=not_observed original_phase=not_started port_phase=not_started both_owned_live=1 visual=not_run audio=not_run')
        with patch('run_siglus_inner_direct.subprocess.Popen') as spawn:
            from unittest.mock import Mock
            job = Mock()
            job.handle = 17
            job.options.return_value = {}
            proc = spawn.return_value
            proc.pid, proc.returncode = 42, 0
            proc.poll.return_value = 0
            def exchange(payload, *, timeout):
                self.assertEqual(payload, b'go\n')
                job.add.assert_called_once_with(42)
                return result.encode('ascii') + b'\n', None
            proc.communicate.side_effect = exchange
            self.assertEqual(_run_worker(job, Path('fixture.exe'), 'f' * 64, 60, pair=('godot', 'project', 'scratch', 'c' * 40)), result)
            self.assertIn('--paired-worker', spawn.call_args.args[0])
            job.api.TerminateJobObject.return_value = False
            job.add.reset_mock()
            self.assertEqual(_run_worker(job, Path('fixture.exe'), 'f' * 64, 60, pair=('godot', 'project', 'scratch', 'c' * 40)),
                             'SIGLUS_PAIR_CLEANUP_UNVERIFIED')


@unittest.skipUnless(os.environ.get('URGAL_SIGLUS_EXPLORE_GODOT') and
                     os.environ.get('URGAL_SIGLUS_EXPLORE_FIXTURE_GEN'),
                     'requires existing generated production-core lane')
class GeneratedPair(unittest.TestCase):
    def test_actual_two_independent_normal_owned_players(self):
        godot = Path(os.environ['URGAL_SIGLUS_EXPLORE_GODOT'])
        generator = Path(os.environ['URGAL_SIGLUS_EXPLORE_FIXTURE_GEN'])
        profile = _profile()
        seen = []
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            source = root / 'source'
            subprocess.run([generator, '--engine', 'siglus_selbtn_authored_single', '--width', '320', '--height', '240', '--out', source],
                           check=True, stdout=subprocess.DEVNULL)
            def contents(game):
                import hashlib
                return {path.relative_to(game).as_posix(): hashlib.sha256(path.read_bytes()).hexdigest()
                        for path in game.rglob('*') if path.is_file()}
            baseline = contents(source)
            @contextmanager
            def player(game):
                with start_siglus_authored_port(godot, profile, game, port_tree='c' * 40, timeout=90, defer_ready=True) as port:
                    seen.append((game, port))
                    yield port
            value = _compare_pair(profile, source, root, player, player)
            self.assertEqual(contents(source), baseline)
            self.assertEqual(list(root.iterdir()), [source])
        self.assertTrue(pair_observed(value), value)
        self.assertIn('semantic=not_run left=native_selbtn right=native_selbtn', value)
        self.assertGreaterEqual(len(seen), 2)
        self.assertEqual(len({game for game, _ in seen}), len(seen))
        self.assertTrue(all(not game.exists() and port._closed and port.proc.returncode == 0 for game, port in seen))
        self.assertNotEqual(seen[0][1].proc.pid, seen[1][1].proc.pid)
        self.assertIn('visual=not_run audio=not_run', value)
        self.assertIn('both_owned_live=1', value)
        self.assertIn('closed=4 matched=4 differing=0', value)
        self.assertIn('first=explore_settlement', value)
