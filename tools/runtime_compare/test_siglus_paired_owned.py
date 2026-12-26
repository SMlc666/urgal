"""Asset-free controls for the actual paired owner glue (no original game)."""
from contextlib import contextmanager
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from compare import load_profile, Refused
from adapters.siglus_port import (SIGLUS_AUTHORED_ADAPTER, SIGLUS_SEMANTIC_EVENTS,
                                  start_siglus_authored_port)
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

    def test_closed_window_count_and_unknown_media(self):
        report = {'status': 'not_run', 'results': [
            {'path': (), 'status': 'not_run', 'first': {'kind': 'action_catalog_incomplete'}},
            {'path': ('advance_key',), 'status': 'not_run', 'action_window_status': 'pass',
             'first': {'kind': 'action_catalog_incomplete'}},
        ], 'frontier': []}
        value = _summary(report, {'left': 'hard_decide', 'right': 'hard_decide'})
        self.assertTrue(pair_observed(value))
        self.assertIn('semantic=not_run', value)
        self.assertIn('closed=1 matched=1 differing=0', value)
        self.assertTrue(value.endswith('visual=not_run audio=not_run'))
        for invalid in (value.replace('visual=not_run', 'visual=pass'), value.replace('closed=1', 'closed=2'),
                        value.replace('right=hard_decide', 'right=unobserved'), value.replace('first=action_catalog_incomplete', 'first=private_text')):
            self.assertFalse(valid_pair_result(invalid))

    def test_differing_catalog_without_closed_action_not_counted_as_closed(self):
        report = {'status': 'diff', 'results': [
            {'path': (), 'status': 'pass', 'first': None},
            {'path': ('advance_key',), 'status': 'diff', 'first': {'kind': 'ambiguous_action'}},
        ], 'frontier': []}
        value = _summary(report, {'left': 'hard_decide', 'right': 'hard_decide'})
        self.assertIn('closed=0 matched=0 differing=0', value)
        self.assertFalse(pair_observed(value))
        report['results'] = [{'path': (), 'status': 'diff', 'first': {'kind': 'state_mismatch'}}]
        value = _summary(report, {'left': 'hard_decide', 'right': 'native_selbtn'})
        self.assertTrue(pair_observed(value))
        self.assertIn('closed=0', value)

    def test_native_sidecar_is_explicit_independent_and_finite(self):
        report = {'scope': 'native_selbtn', 'scope_settled': True, 'enter_ready': False,
                  'host_enter_available': False, 'candidate_count': 3, 'unmapped_slot_count': 1,
                  'hover_observed': False, 'gpu_composite_observed': True, 'host_actions': 0}
        scalar = _native_report(report)
        self.assertEqual(scalar, 'native_scope=native_selbtn settled=1 enter=0 host_enter=0 candidates=3 '
                                'unmapped=1 hover=0 gpu_submit=1 host_actions=0')
        value = ('semantic=not_run left=native_selbtn right=hard_decide edges=0 closed=0 matched=0 '
                 'differing=0 frontier=1 first=adapter_error ' + scalar + ' original_phase=siglus_native_scope_ready '
                 'port_phase=port_offer visual=not_run audio=not_run')
        self.assertTrue(valid_pair_result(value))
        self.assertFalse(pair_observed(value))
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
                  'matched=1 differing=0 frontier=0 first=action_catalog_incomplete native_report=not_observed original_phase=not_started port_phase=not_started visual=not_run audio=not_run')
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
                with start_siglus_authored_port(godot, profile, game, port_tree='c' * 40) as port:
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
        self.assertIn('closed=4 matched=4 differing=0', value)
        self.assertIn('first=explore_settlement', value)
