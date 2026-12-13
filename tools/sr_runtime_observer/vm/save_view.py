"""Offline numeric-only inspector for private test captures; never a slot importer."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import struct
import subprocess

if __package__:
    from .sr_vm import SIZE
else:
    from sr_vm import SIZE

MAX_NATIVE = 4 + 8 * SIZE
MAX_STATE = 16 * 1024 * 1024
MAX_SLOT = 16 + MAX_NATIVE + MAX_STATE + 32


def inspect_slot(data, decoder):
    if len(data) > MAX_SLOT:
        raise ValueError('oversized checkpoint')
    if data.startswith(b'URHY'):
        if len(data) < 48:
            raise ValueError('short URHY header')
        version, n, s = struct.unpack_from('<III', data, 4)
        if (version != 1 or not (0 < s <= MAX_STATE) or not (9 <= n <= MAX_NATIVE)
                or len(data) != 16 + n + s + 32 or sha256(data[:-32]).digest() != data[-32:]):
            raise ValueError('inconsistent URHY envelope')
        slot = data[16:16+n]
        container = 'URHY-v1'
    else:
        slot = data
        container = 'SR10'
    if not slot.startswith(b'SR10') or not (9 <= len(slot) <= MAX_NATIVE):
        raise ValueError('not a numbered SR10 save')
    result = subprocess.run([str(Path(decoder).resolve())], input=slot, capture_output=True, timeout=5)
    if result.returncode:
        raise ValueError(f'not a canonical SR10 range stream (stage {result.returncode})')
    parsed = json.loads(result.stdout)
    return dict(v=1, source='sr_disk', event='slot_decoded', container=container,
                sha256=sha256(data).hexdigest(), compressed_bytes=len(slot) - 4,
                rhythm_completion='unproven' if parsed['a']['kind'] == 4 else 'not_type4',
                **parsed)


def match_save(event, capture):
    """Correlate an observed return and file, not evidence of successful reload."""
    keys = ('kind', 'pending', 'script_id', 'script_checksum', 'pc', 'depth', 'top',
            'song_operand', 'gauge', 'halted')
    return (event.get('source') == 'sr_vm' and event.get('event') == 'save_write'
            and event.get('return_byte') == 1 and event.get('profile') == 'save'
            and event.get('slot') == capture.get('slot') and type(capture.get('slot')) is int
            and capture['container'] == 'SR10' and capture['compressed_bytes'] == event['compressed_bytes']
            and all(event[k] == capture['a'][k] for k in keys))


if __name__ == '__main__':
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('slot', type=Path)
    ap.add_argument('--decoder', type=Path, default=Path(__file__).with_name('sr_range'))
    args = ap.parse_args()
    try:
        with args.slot.open('rb') as f:
            row = inspect_slot(f.read(MAX_SLOT + 1), args.decoder)
        name = args.slot.name.lower()
        if len(name) == 8 and name.startswith('sr') and name[2:4].isascii() and name[2:4].isdigit() and name.endswith('.sav'):
            row['slot'] = int(name[2:4])
        print(json.dumps(row, separators=(',', ':')))
    except (ValueError, OSError, subprocess.TimeoutExpired) as exc:
        ap.error(str(exc))
