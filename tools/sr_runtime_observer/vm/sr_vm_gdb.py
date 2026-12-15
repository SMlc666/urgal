"""Source from GDB Python only *after* selecting the opt-in, paused SR test."""
import importlib.util
import json
import os
from pathlib import Path
import re
import time
import gdb

spec = importlib.util.spec_from_file_location('sr_vm_private', Path(__file__).with_name('sr_vm.py'))
vm = importlib.util.module_from_spec(spec)
spec.loader.exec_module(vm)

target = gdb.selected_inferior()
if not target.is_valid() or not target.pid or not target.threads():
    raise gdb.GdbError('select the already paused SR.exe test first')
if not all(t.is_stopped() for t in target.threads()):
    raise gdb.GdbError('all test threads must be stopped')
if not hasattr(gdb, 'BP_HARDWARE_BREAKPOINT'):
    raise gdb.GdbError('hardware breakpoints unavailable; no software fallback')


def read(addr, n):
    data = bytes(target.read_memory(addr, n))
    if len(data) != n:
        raise gdb.GdbError('short game-state read')
    return data


def reg(name):
    return int(gdb.selected_frame().read_register(name)) & 0xffffffff


timeline = vm.Timeline(os.environ['SR_VM_PROFILE'])
run_id = os.environ.get('SR_VM_RUN')
if run_id is not None or timeline.profile in ('story_join', 'chart_join'):
    if not re.fullmatch('[0-9a-f]{20}', run_id or ''):
        raise gdb.GdbError('set SR_VM_RUN to a fresh 20-digit lowercase hex run ID')
vm.verify_loaded(read, vm.verified_image(os.environ['SR_VM_EXE']))
log = Path(os.environ['SR_VM_LOG']).open('x', encoding='utf-8')
limit = 600 if timeline.profile == 'animation' else 2048
probes = []
last_stage = None


class Probe(gdb.Breakpoint):
    def __init__(self, addr):
        super().__init__(f'*0x{addr:x}', type=gdb.BP_HARDWARE_BREAKPOINT, internal=True)
        self.addr = addr

    def stop(self):
        if gdb.selected_inferior().num != target.num or reg('eip') != self.addr:
            return True
        try:
            global last_stage
            fields = vm.snapshot(read)
            if timeline.profile == 'story_join' and self.addr == 0x435a62:
                stage = (gdb.selected_thread().global_num, fields)
                if stage == last_stage:
                    return False
                last_stage = stage
            else:
                last_stage = None
            row = timeline.hit(self.addr, fields, reg('eax'), reg('edx'),
                               reg('ecx'), reg('esi'), gdb.selected_thread().global_num)
            row.update(target_pid=target.pid, host_monotonic_ns=time.monotonic_ns())
            if run_id is not None:
                row['run_id'] = run_id
            log.write(json.dumps(row, separators=(',', ':')) + '\n')
            log.flush()
            return timeline.seq >= limit
        except Exception as exc:
            gdb.write(f'SR observer stopped: {exc}\n')
            return True


try:
    for site in timeline.sites:
        probes.append(Probe(site))
except Exception:
    for probe in probes:
        probe.delete()
    log.close()
    raise
gdb.write('SR VM: hardware breakpoints requested, not yet proven active. Resume the test explicitly.\n')
