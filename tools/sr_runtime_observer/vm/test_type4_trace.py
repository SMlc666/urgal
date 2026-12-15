"""Synthetic consistency tests only. No game or live capture is used."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

import sr_vm as vm
from test_sr_vm import fake

RUN = 'ea' * 10


def hit(tl, site, state, **kwargs):
    row = tl.hit(site, vm.snapshot_from_bytes(state), thread_id=2, **kwargs)
    return dict(row, run_id=RUN, target_pid=37, host_monotonic_ns=100 * tl.seq)


def chart(profile='chart_join', value=59):
    t = vm.Timeline(profile)
    pending = fake(4, 1, value, 7314)
    start = (hit(t, 0x421d67, fake(4, 1, 0, 7314), eax=1) if profile == 'chart_join'
             else hit(t, 0x435a62, fake(4, 1, 39, 7314)))
    return [start, hit(t, 0x421ea2, pending), hit(t, 0x4358c7, pending, edx=value),
            hit(t, 0x4358cc, fake(4, 0, value, 7314, 1, value))]


class CaptureTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)

    def cli(self, rows, code=1, slot=None, io=None):
        def log(name, data):
            path = self.root / name
            path.write_text(''.join(json.dumps(r) + '\n' for r in data))
            return str(path)
        cmd = [sys.executable, '-B', str(Path(__file__).with_name('type4_trace.py')), log('trace', rows)]
        if slot:
            cmd.extend(['--slot', str(slot), '--decoder', os.environ['SR_VM_RANGE']])
        if io:
            cmd.extend(['--io', log('io', io)])
        proc = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
        self.assertEqual(proc.returncode, code, proc)
        out = json.loads(proc.stdout)
        self.assertEqual('not_authenticated', out['provenance'])
        self.assertEqual('undetermined', out['save_reachability'])
        self.assertEqual('unproven', out['rhythm_completion'])
        return out

    def test_chart(self):
        for value in (0, 39, 59):
            report = self.cli(chart(value=value), 0)
            self.assertEqual(('HANDOFF_CONSISTENT', value, 'AL=1'),
                             (report['status'], report['answer'], report['chart_open']))
        rows = chart('story_join')
        rows.append(dict(rows[0], seq=5, host_monotonic_ns=500, kind=1, pc=7400, pending=0))
        out = self.cli(rows, 0)
        self.assertEqual(('unobserved', 7400, 'unobserved'),
                         (out['chart_open'], out['later_kind1_pc'], out['save']))

    def test_story_no_pending_stage_before_exit(self):
        rows = chart('story_join')
        rows[0].update(kind=1, pending=0, site='0x004358cc', event='answer_join')
        self.assertEqual('RESULT_HANDOFF_ONLY', self.cli(rows, 2)['status'])

    def test_bad_chart(self):
        for i, changes in [(0, dict(return_byte=0)), (0, dict(gauge=59)), (0, dict(kind=1)),
                (1, dict(scenario_path=False)), (1, dict(thread_id=7)), (1, dict(target_pid=8)),
                (1, dict(run_id='bb'*10)), (1, dict(exe_sha256='aa'*32)), (1, dict(seq=1)),
                (1, dict(host_monotonic_ns=100)), (1, dict(pc=7316)), (2, dict(script_id=2)),
                (2, dict(script_checksum=1)), (2, dict(answer_arg=0)), (2, dict(song_operand=1)),
                (3, dict(pending=1)), (3, dict(depth=True)), (3, dict(top=0)), (3, dict(call_seq=2)),
                (3, dict(site='0x004358c7'))]:
            with self.subTest(change=changes):
                rows = chart()
                rows[i].update(changes)
                self.cli(rows)
        rows = chart()
        self.cli(rows[:3])
        self.cli(rows + [dict(rows[-1], seq=5, host_monotonic_ns=500)])
        self.cli([])
        self.cli([rows[0]] * 2048)
        self.cli([dict(rows[0], padding='a'*8192)])

    def slot(self, kind):
        a = fake(kind, int(kind == 4), 59, 7314)
        payload = subprocess.run([os.environ['SR_VM_FIXTURE']], input=a + fake(),
                                 capture_output=True, check=True, timeout=5).stdout
        path = self.root / 'SR07.sav'
        data = b'SR10' + payload
        path.write_bytes(data)
        t = vm.Timeline('save')
        rows = [hit(t, 0x438194, a, eax=7, edx=vm.SNAP, ecx=vm.SNAP+vm.SIZE),
                hit(t, 0x409ac3, a, ecx=len(payload)), hit(t, 0x438199, a, eax=1),
                hit(t, 0x420d9b, a, eax=1)]
        write = dict(source='sr_file_io', event='write_complete', host_monotonic_ns=250,
                     target_pid=37, exe_sha256=vm.EXE_SHA256, run_id=RUN, slot=7, fresh=True,
                     bytes=len(data), sha256=hashlib.sha256(data).hexdigest())
        return rows, path, [write, dict(write, event='read_complete', host_monotonic_ns=350)]

    @unittest.skipUnless(os.getenv('SR_VM_FIXTURE') and os.getenv('SR_VM_RANGE'), 'run test_vm.sh')
    def test_slot_io(self):
        for kind, status in [(1, 'ORDINARY_SLOT_IO_CONSISTENT'), (4, 'PENDING_SLOT_IO_CONSISTENT')]:
            rows, slot, io = self.slot(kind)
            report = self.cli(rows, 0, slot, io)
            self.assertEqual((status, kind), (report['status'], report['slot_kind']))
            if kind == 1:
                self.assertEqual('unobserved', report['type4_save'])
            self.assertEqual('FILE_METADATA_ONLY', self.cli(rows[:3], 2, slot)['status'])
        for change in [dict(slot=6), dict(target_pid=2), dict(sha256='00'*32),
                       dict(run_id='be'*10), dict(bytes=1), dict(host_monotonic_ns=401)]:
            self.cli(rows, 1, slot, [io[0], dict(io[1], **change)])
        self.cli(rows, 1, slot, [dict(io[0], fresh=False), io[1]])
        self.cli(rows[:3], 1, slot, io)
        self.cli(rows[:3] + [dict(rows[3], return_byte=0)], 1, slot, io)
        self.cli(rows, 1, slot.rename(self.root / 'SR08.sav'), io)
        self.slot(1)
        self.cli(rows, 1, slot, io)


if __name__ == '__main__':
    unittest.main()
