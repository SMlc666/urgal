"""Private SR.exe VM timeline: snapshot decoding and strict site semantics.
No process attachment, state mutation, game data, dialogue, or inferred chart results.
"""
from hashlib import sha256
from pathlib import Path
import struct

EXE_SHA256 = '2acc9a82f7b766919f6416f69665be12a43723286696c76fc9cb13be8b64337f'
IMAGE = 0x400000
SNAP = 0x5dfff4
SIZE = 0xe888
# Each profile fits the four execution breakpoint slots of a 32-bit x86 CPU.
PROFILES = {
    'opening': (0x442ea8, 0x420744, 0x435453, 0x424abd),
    'loading': (0x43544e, 0x4241c8, 0x42420f, 0x435453),
    'animation': (0x435a62, 0x435a6e, 0x435aaa, 0x435ab6),
    'chart': (0x426cce, 0x421d33, 0x421d67, 0x421ea2),
    'result': (0x421e82, 0x421e98, 0x421e9c, 0x4358c7),
    'handoff': (0x4358c7, 0x4358cc, 0x424a4c, 0x424abd),
    'save': (0x438194, 0x409ac3, 0x438199, 0x420d9b),
    'story_join': (0x435a62, 0x421ea2, 0x4358c7, 0x4358cc),
    'chart_join': (0x421d67, 0x421ea2, 0x4358c7, 0x4358cc),
    'transfer': (0x426cce, 0x421d33, 0x4358c7, 0x4358cc),
}
# Events are observations *before* the named instruction. For assignments
# prefer fall-through sites; the fallback-zero branch is explicitly pre-write.
SITES = {
    0x442ea8: 'start_callback', 0x420744: 'a01_request',
    0x43544e: 'scene_request', 0x4241c8: 'alias_lookup',
    0x42420f: 'script_loader_return', 0x435453: 'scene_return',
    0x424abd: 'vm_batch_end', 0x435a62: 'stage_update',
    0x435a6e: 'message_update', 0x435aaa: 'menu_update', 0x435ab6: 'map_update',
    0x426cce: 'rhythm_pending', 0x421d33: 'rhythm_reset',
    0x421d67: 'chart_open_return', 0x421ea2: 'scenario_exit',
    0x421e82: 'gauge_copied', 0x421e98: 'gauge_override_59',
    0x421e9c: 'gauge_zero_intent', 0x4358c7: 'answer_call',
    0x4358cc: 'answer_join', 0x424a4c: 'dispatch_reset',
    0x438194: 'save_request', 0x409ac3: 'save_payload_call',
    0x438199: 'save_return', 0x420d9b: 'disk_read_return',
}


def verified_image(path):
    path = Path(path)
    if path.name.lower() != 'sr.exe' or path.stat().st_size > 3_000_000:
        raise ValueError('expected the pinned SR.exe')
    image = path.read_bytes()
    if sha256(image).hexdigest() != EXE_SHA256:
        raise ValueError('SR.exe release mismatch')
    return image


def verify_loaded(read, image):
    # Compare the entire pinned .text at the preferred base, not merely the
    # local reference file. Do not guess relocated addresses or accept patches.
    if read(IMAGE, 0x200) != image[:0x200]:
        raise ValueError('unexpected live PE header or base')
    for pos in range(0, 0x17b400, 4096):
        n = min(4096, 0x17b400 - pos)
        if read(0x401000 + pos, n) != image[0x600 + pos:0x600 + pos + n]:
            raise ValueError('live SR.exe code mismatch; no observations armed')


def snapshot(read):
    """Read only the allow-listed fields from snapshot A; no full process dump."""
    def value(off):
        return int.from_bytes(read(SNAP + off, 4), 'little', signed=True)
    def byte(off):
        return read(SNAP + off, 1)[0]
    depth = value(0xda0)
    return dict(kind=byte(0), script_id=value(0xda4), pc=value(0xdac),
                halted=byte(0xdb0), pending=byte(0xdb1), depth=depth,
                top=value(0x99c + 4 * (depth - 1)) if 0 < depth <= 256 else None,
                song_operand=value(0xe880), gauge=value(0xe884),
                a01=read(SNAP + 0x95c, 4) == b'a01\x00',
                script_checksum=value(0xda8) & 0xffffffff)


def snapshot_from_bytes(data):
    if len(data) != SIZE:
        raise ValueError('bad snapshot length')
    return snapshot(lambda addr, n: data[addr - SNAP:addr - SNAP + n])


class Timeline:
    def __init__(self, profile):
        self.sites = PROFILES[profile]
        self.profile = profile
        self.seq = 0
        self.request = None
        self.answer = None
        self.opened = None

    def hit(self, site, fields, eax=0, edx=0, ecx=0, esi=0, thread_id=0):
        if site not in self.sites:
            raise ValueError('unexpected site')
        self.seq += 1
        row = dict(v=1, source='sr_vm', profile=self.profile, seq=self.seq, thread_id=thread_id,
                   exe_sha256=EXE_SHA256, site=f'0x{site:08x}', event=SITES[site],
                   **fields)
        if site in (0x42420f, 0x435453, 0x421d67, 0x438199, 0x420d9b):
            row['return_byte'] = eax & 255
        if site == 0x4241c8:
            row['alias_index'] = struct.unpack('<i', struct.pack('<I', esi & 0xffffffff))[0]
        if site == 0x435453:
            loaded = (row['return_byte'] == 1 and row['script_id'] == 1 and row['a01']
                           and row['script_checksum'] == 0x306b85e3 and not row['halted'])
            self.opened = thread_id if loaded else None
            if loaded:
                row.update(event='scene_loaded', alias='a01')
        if (site == 0x424abd and self.opened == thread_id and row['script_id'] == 1 and row['a01']
                and row['pc'] == 0x86 and row['kind'] == 1 and not row['halted']
                and not row['pending'] and row['script_checksum'] == 0x306b85e3):
            row['event'] = 'first_wait'
            self.opened = None
        if self.profile == 'animation':
            row.update(logical_ticks=edx, advance_flag=ecx & 255)
        if site == 0x421ea2:
            row['scenario_path'] = esi == 0
        if site == 0x4358c7:
            row['answer_arg'] = edx
            self.answer = row if (row['kind'] == 4 and row['pending'] == 1 and
                                  row['gauge'] == edx and 0 <= row['depth'] < 256) else None
        if site == 0x4358cc:
            prev, self.answer = self.answer, None
            if (prev and row['kind'] == 4 and not row['pending'] and
                    row['depth'] == prev['depth'] + 1 and row['top'] == prev['gauge']
                    and all(prev[k] == row[k] for k in ('pc', 'script_id', 'script_checksum', 'song_operand', 'gauge', 'thread_id'))):
                row.update(event='answer_delivered', call_seq=prev['seq'])
        if site == 0x438194:
            self.request = None
            if 0 <= eax < 100 and edx == SNAP and ecx == SNAP + SIZE:
                row['slot'] = eax
                self.request = row
        if site == 0x409ac3 and self.request is not None and self.request['thread_id'] == thread_id:
            row['compressed_bytes'] = ecx
            self.request = dict(self.request, compressed_bytes=ecx)
        if site == 0x438199:
            prev, self.request = self.request, None
            if prev and prev['thread_id'] == thread_id and 0 < prev.get('compressed_bytes', 0) <= SIZE * 8 and row['return_byte'] == 1:
                row.update(event='save_write', request_seq=prev['seq'], slot=prev['slot'],
                           compressed_bytes=prev['compressed_bytes'], disk_verified=False)
        return row
