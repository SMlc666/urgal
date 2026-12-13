#!/usr/bin/env python3
"""Check consistency, not provenance, of one private SR VM JSONL capture."""
import argparse
import json
from pathlib import Path
import subprocess
import sys

import save_view
import sr_vm as vm

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
from joined_trace import MAX_BYTES, RUN, stamp

JOIN = ('scenario_exit', 'answer_call', 'answer_delivered')
SAVE = ('save_request', 'save_payload_call', 'save_write')
IDENTITY = ('run_id', 'target_pid', 'exe_sha256')
SCRIPT = ('script_id', 'script_checksum', 'song_operand', 'pc')
STACK = ('depth', 'top')


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def integer(value, low=0, high=0x7fffffff):
    return type(value) is int and low <= value <= high


def same(rows, keys):
    return all(all(row[k] == rows[0][k] and type(row[k]) is type(rows[0][k])
                   for k in keys) for row in rows[1:])


def bounded(path, limit):
    require(not path.is_symlink() and path.is_file(), 'expected regular file')
    with path.open('rb') as f:
        data = f.read(limit + 1)
    require(len(data) <= limit, 'file budget exceeded')
    return data


def unique(pairs):
    obj = dict(pairs)
    require(len(obj) == len(pairs), 'duplicate JSON field')
    return obj


def records(path, limit):
    lines = bounded(path, MAX_BYTES).splitlines()
    require(0 < len(lines) < limit and all(len(line) <= 8192 for line in lines),
            'empty or truncated capture, or record budget reached')
    rows = [json.loads(line, object_pairs_hook=unique) for line in lines]
    require(all(isinstance(row, dict) for row in rows), 'invalid record')
    return rows


def validate_vm(rows):
    first = rows[0]
    profile = first['profile']
    require(profile in ('story_join', 'chart_join', 'save'), 'unsupported profile')
    require(RUN.fullmatch(first['run_id']) and first['exe_sha256'] == vm.EXE_SHA256
            and integer(first['target_pid'], 1) and integer(first['thread_id'], 1)
            and same(rows, IDENTITY + ('profile', 'thread_id')), 'mixed or invalid run')
    sites = {f'0x{s:08x}': vm.SITES[s] for s in vm.PROFILES[profile]}
    sites.update({'0x00438199': 'save_write'} if profile == 'save'
                 else {'0x004358cc': 'answer_delivered'})
    last = 0
    for seq, r in enumerate(rows, 1):
        require(r['source'] == 'sr_vm' and integer(r['v'], 1, 1)
                and integer(r['seq'], seq, seq) and stamp(r) > last,
                'invalid VM source, sequence or time')
        last = stamp(r)
        event = sites[r['site']]
        require(r['event'] == event or (event == 'answer_delivered'
                and r['event'] == 'answer_join' and integer(r['kind'], 0, 3)),
                'inconsistent VM site')
        require(integer(r['kind'], 0, 255), 'invalid kind')
    return profile


def check_state(rows, kind=4):
    require(same(rows, SCRIPT), 'script/PC/song mismatch')
    for r in rows:
        require(integer(r['kind'], kind, kind) and integer(r['halted'], 0, 0)
                and integer(r['pending'], 0, 1) and integer(r['script_id'], 1)
                and integer(r['pc'], 1) and integer(r['song_operand'], 0 if kind == 4 else -0x80000000)
                and integer(r['script_checksum'], 1, 0xffffffff)
                and integer(r['depth'], 0, 256) and integer(r['gauge'], 0 if kind == 4 else -0x80000000)
                and (integer(r['top'], -0x80000000) if r['depth'] else r['top'] is None),
                'invalid VM state')


def handoff(rows, profile):
    # Non-rhythm joins (e.g. ordinary AVG updates) are not answer deliveries.
    relevant = [r for r in rows if r['kind'] == 4 or r['event'] not in ('stage_update', 'answer_join')]
    require(relevant, 'type-4 unobserved')
    first, last = relevant[0]['seq'], relevant[-1]['seq']
    window = rows[first-1:last]
    check_state(window)
    start = 'chart_open_return' if profile == 'chart_join' else 'stage_update'
    events = [r['event'] for r in window if r['event'] != 'stage_update']
    expected = ([start] if profile == 'chart_join' else []) + list(JOIN)
    require(events == expected, 'incomplete or duplicate chart handoff')
    observed_start = window[0]['event'] == start
    if profile == 'chart_join':
        require(integer(window[0]['return_byte'], 1, 1) and window[0]['gauge'] == 0,
                'chart open/reset not confirmed')
    outcome, call, pushed = [r for r in window if r['event'] in JOIN]
    require(outcome['scenario_path'] is True and pushed['seq'] == call['seq'] + 1
            and integer(pushed['call_seq'], call['seq'], call['seq']), 'unpaired scenario answer')
    before = window[:call['seq']-first+1]
    require(all(r['pending'] == 1 for r in before) and same(before, STACK)
            and all(r['pending'] == 0 for r in window[len(before):])
            and same(window[len(before):], STACK) and pushed['depth'] == call['depth'] + 1,
            'pending or stack transition mismatch')
    require(integer(call['answer_arg']) and call['answer_arg'] == pushed['top']
            and same(window[outcome['seq']-first:], ('gauge',))
            and pushed['top'] == outcome['gauge'], 'answer value mismatch')
    following = next((r for r in rows[last:] if r['event'] == 'stage_update'
                      and r['kind'] == 1 and integer(r['pending'], 0, 0)
                      and integer(r['halted'], 0, 0)
                      and same([r, pushed], SCRIPT[:2]) and integer(r['pc'], 1)
                      and r['pc'] != pushed['pc']), None)
    return dict(status='HANDOFF_CONSISTENT' if observed_start else 'RESULT_HANDOFF_ONLY',
                later_kind1_pc=following['pc'] if following else None,
                save='unobserved', chart_open='AL=1' if profile == 'chart_join'
                else 'unobserved', answer=pushed['top'], delivery_seq=pushed['seq'])


def persistence(rows, slot, decoder, io):
    require(slot, 'physical file required')
    require(tuple(r['event'] for r in rows) in (SAVE, SAVE + ('disk_read_return',)),
            'incomplete or duplicate save')
    request, payload, returned = rows[:3]
    kind = request['kind']
    require(kind in (1, 4), 'unsupported save kind')
    check_state(rows[:3], kind)
    require(same(rows[:3], STACK + ('pending', 'gauge')) and request['pending'] == int(kind == 4)
            and integer(returned['request_seq'], 1, 1) and returned['disk_verified'] is False
            and integer(returned['return_byte'], 1, 1)
            and integer(request['slot'], 0, 99) and same([request, returned], ('slot',))
            and integer(payload['compressed_bytes'], 5, 8 * vm.SIZE)
            and same([payload, returned], ('compressed_bytes',)), 'save/read linkage mismatch')
    require(slot.name.lower() == f"sr{request['slot']:02d}.sav", 'wrong physical slot')
    data = bounded(slot, save_view.MAX_NATIVE)
    decoded = save_view.inspect_slot(data, decoder)
    decoded['slot'] = request['slot']
    require(save_view.match_save(returned, decoded), 'slot content mismatch')
    if not io:
        return dict(status='FILE_METADATA_ONLY', slot_kind=kind, slot=request['slot'],
                    write_read_link='unobserved', handoff='unobserved')
    require(len(rows) == 4, 'disk read return missing')
    reload = rows[3]
    check_state(rows, kind)
    require(same(rows, STACK + ('pending', 'gauge')) and integer(reload['return_byte'], 1, 1),
            'disk read mismatch')
    witnesses = records(io, 3)
    require(tuple(r['event'] for r in witnesses) == ('write_complete', 'read_complete')
            and same([request] + witnesses, IDENTITY + ('slot',)), 'mixed I/O or slot')
    write, read = witnesses
    require(stamp(payload) < stamp(write) < stamp(returned) < stamp(read) < stamp(reload)
            and write['fresh'] is True, 'stale or out-of-order slot')
    for r in witnesses:
        require(r['source'] == 'sr_file_io' and r['sha256'] == decoded['sha256']
                and integer(r['bytes'], len(data), len(data)), 'I/O bytes mismatch')
    return dict(status='PENDING_SLOT_IO_CONSISTENT' if kind == 4 else 'ORDINARY_SLOT_IO_CONSISTENT',
                slot=request['slot'], slot_kind=kind, handoff='unobserved',
                type4_save='consistent' if kind == 4 else 'unobserved')


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('capture', type=Path)
    ap.add_argument('--slot', type=Path)
    ap.add_argument('--io', type=Path)
    ap.add_argument('--decoder', type=Path, default=Path(__file__).with_name('sr_range'))
    args = ap.parse_args()
    report = dict(provenance='not_authenticated', save_reachability='undetermined',
                  rhythm_completion='unproven')
    try:
        rows = records(args.capture, 2048)
        profile = validate_vm(rows)
        if profile == 'save':
            result = persistence(rows, args.slot, args.decoder, args.io)
        else:
            require(not args.slot and not args.io, 'do not mix profiles')
            result = handoff(rows, profile)
        print(json.dumps(dict(report, **result, profile=profile), sort_keys=True))
        return 2 if result['status'] in ('FILE_METADATA_ONLY', 'RESULT_HANDOFF_ONLY') else 0
    except (OSError, KeyError, TypeError, RecursionError, ValueError, subprocess.TimeoutExpired) as exc:
        reason = str(exc) if type(exc) is ValueError else 'invalid or unavailable evidence'
        print(json.dumps(dict(report, status='UNVERIFIED', reason=reason), sort_keys=True))
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
