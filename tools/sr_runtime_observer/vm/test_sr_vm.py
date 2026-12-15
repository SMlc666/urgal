import hashlib
import os
from pathlib import Path
import struct
import subprocess
import tempfile
import unittest

import save_view
import sr_vm as v


def fake(kind=1, pending=0, gauge=0, pc=134, depth=0, top=0):
    a = bytearray(v.SIZE)
    a[0] = kind
    a[0xdb1] = pending
    a[0x95c:0x960] = b'a01\x00'
    for off, x in [(0xda0, depth), (0xda4, 1), (0xda8, 0x306b85e3),
                   (0xdac, pc), (0xe880, 217), (0xe884, gauge)]:
        struct.pack_into('<i', a, off, x)
    if 0 < depth <= 256:
        struct.pack_into('<i', a, 0x99c + 4 * (depth - 1), top)
    return a


class TraceTests(unittest.TestCase):
    def test_profiles_fit_x86(self):
        self.assertEqual(set(v.SITES), {x for p in v.PROFILES.values() for x in p})
        for profile in v.PROFILES.values():
            self.assertEqual(4, len(set(profile)))

    def test_image(self):
        if not os.getenv('SR_VM_EXE'):
            self.skipTest('private image absent')
        image = v.verified_image(os.environ['SR_VM_EXE'])
        def image_read(addr, n):
            start = addr - v.IMAGE if addr == v.IMAGE else addr - 0x401000 + 0x600
            return image[start:start+n]
        v.verify_loaded(image_read, image)
        with self.assertRaises(ValueError):
            v.verify_loaded(lambda addr, n: bytes(n), image)
        with self.assertRaises(ValueError):
            v.verify_loaded(lambda addr, n: image_read(addr,n) if addr != 0x402000 else bytes(n), image)

    def test_first_wait(self):
        tl = v.Timeline('opening')
        data = v.snapshot_from_bytes(fake())
        self.assertEqual('start_callback', tl.hit(0x442ea8, data)['event'])
        self.assertEqual('a01_request', tl.hit(0x420744, data)['event'])
        self.assertEqual('scene_return', tl.hit(0x435453, data, eax=0)['event'])
        self.assertEqual('vm_batch_end', tl.hit(0x424abd, data)['event'])
        self.assertEqual('scene_loaded', tl.hit(0x435453, data, eax=1)['event'])
        for variant in (dict(pc=132), dict(pending=1), dict(kind=4), dict(a01=False),
                        dict(script_checksum=0), dict(halted=1)):
            self.assertEqual('vm_batch_end', tl.hit(0x424abd, {**data, **variant})['event'])
        self.assertEqual('first_wait', tl.hit(0x424abd, data)['event'])
        self.assertEqual('vm_batch_end', tl.hit(0x424abd, data)['event'])

    def test_rhythm(self):
        for value in (0, 39, 59):
            tl = v.Timeline('transfer')
            pending = v.snapshot_from_bytes(fake(4, 1, value, 7314))
            after = v.snapshot_from_bytes(fake(4, 0, value, 7314, 1, value))
            self.assertEqual('rhythm_pending', tl.hit(0x426cce, pending)['event'])
            self.assertEqual('answer_call', tl.hit(0x4358c7, pending, edx=value)['event'])
            self.assertEqual('answer_delivered', tl.hit(0x4358cc, after)['event'])
            self.assertEqual('answer_join', tl.hit(0x4358cc, after)['event'])
            tl.hit(0x4358c7, pending, edx=value)
            self.assertEqual('answer_join', tl.hit(0x4358cc, {**after, 'top': value+1})['event'])
            tl.hit(0x4358c7, pending, edx=value, thread_id=1)
            self.assertEqual('answer_join', tl.hit(0x4358cc, after, thread_id=2)['event'])

    def test_save(self):
        data = v.snapshot_from_bytes(fake())
        tl = v.Timeline('save')
        self.assertEqual('save_return', tl.hit(0x438199, data, eax=1)['event'])
        tl.hit(0x438194, data, eax=7, edx=v.SNAP, ecx=v.SNAP+v.SIZE)
        tl.hit(0x409ac3, data, ecx=38)
        self.assertEqual('save_return', tl.hit(0x438199, data, eax=0)['event'])
        tl.hit(0x438194, data, eax=7, edx=v.SNAP, ecx=v.SNAP+v.SIZE)
        tl.hit(0x409ac3, data, ecx=38)
        row = tl.hit(0x438199, data, eax=1)
        self.assertEqual(('save_write', 7, False), (row['event'], row['slot'], row['disk_verified']))

    def test_bad_depth_never_reads_out_of_bounds(self):
        for d in (0, 257, -1):
            self.assertIsNone(v.snapshot_from_bytes(fake(depth=d))['top'])

    def test_fixed_identity(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / 'SR.exe'
            path.write_bytes(b'not a game')
            with self.assertRaises(ValueError):
                v.verified_image(path)

    def test_codec(self):
        if not os.getenv('SR_VM_RANGE') or not os.getenv('SR_VM_FIXTURE'):
            self.skipTest('pass locally built decoder and test fixture')
        decoder = os.environ['SR_VM_RANGE']
        for gauge in (0, 59):
            raw = bytes(fake(4, 1, gauge, 7314) + fake(1, 0, 0, 82))
            payload = subprocess.run([os.environ['SR_VM_FIXTURE']], input=raw, capture_output=True, check=True).stdout
            native = b'SR10' + payload
            row = save_view.inspect_slot(native, decoder)
            self.assertEqual((4, 7314, gauge, 1), (row['a']['kind'],row['a']['pc'], row['a']['gauge'], row['b']['kind']))
            self.assertEqual('unproven', row['rhythm_completion'])
            row['slot'] = 7
            event = dict(source='sr_vm', profile='save', event='save_write', return_byte=1,
                         slot=7, compressed_bytes=len(payload), **row['a'])
            self.assertTrue(save_view.match_save(event, row))
            self.assertFalse(save_view.match_save({**event, 'slot': 6}, row))
            self.assertFalse(save_view.match_save({**event, 'pending': 0}, row))
            frame = struct.pack('<4sIII', b'URHY', 1, len(native), 4) + native + b'test'
            frame += hashlib.sha256(frame).digest()
            self.assertEqual('URHY-v1', save_view.inspect_slot(frame, decoder)['container'])
            self.assertFalse(save_view.match_save(event, {**row, 'container':'URHY-v1'}))
            for bad in (native[:-1], native + b'X', native[:6] + b'X' + native[7:], frame[:-1], b''):
                with self.assertRaises(ValueError):
                    save_view.inspect_slot(bad, decoder)


if __name__ == '__main__':
    unittest.main()
