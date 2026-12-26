"""The existing owned Windows job drives two independent ordinary Siglus players.

Only the semantic input/settlement domain is currently comparable. No pixels,
audio, filenames, save contents, native addresses or decoder data are exported.
"""
from contextlib import ExitStack, contextmanager
import hashlib
import io
import json
import os
from pathlib import Path
import re
import shutil
import stat
from tempfile import TemporaryDirectory

from compare import EXPLORE_REASONS, Refused, explore, load_profile
from adapters.siglus_port import (SIGLUS_AUTHORED_ADAPTER, SIGLUS_SEMANTIC_EVENTS,
                                  start_siglus_authored_port)
from native.normal_launch_bridge import _physical, _read_only_image, _image_identity, _already_owned_job
from run_hy_paired_natural import GODOT_BINARIES, GODOT_CONSOLE

# Same bounded ordinary continuation as the existing owned adapters.
MAX_EDGES = 8
SCOPES = frozenset({'hard_decide', 'message_key_wait', 'native_selbtn', 'unobserved'})
_REASON = EXPLORE_REASONS | {
    'none', 'adapter_error', 'state_mismatch', 'action_view_changed', 'unsupported_action',
    'action_missing', 'ambiguous_action', 'action_catalog_incomplete', 'action_catalog_ambiguous',
    'action_catalog_unsupported', 'extra_enabled_actions', 'replay_changed', 'missing_event',
    'wrong_order', 'unexpected_event', 'wrong_payload', 'late_event', 'pair_workspace_space',
}
_ORIGINAL_PHASES = frozenset({'not_started', 'siglus_native_spawn', 'siglus_native_attach',
                              'siglus_native_installed', 'siglus_native_scope_ready',
                              'siglus_native_scope_unobserved', 'siglus_native_rpc_timeout', 'siglus_native_rpc_error'})
_PORT_PHASES = frozenset({'not_started', 'port_temp', 'port_spawn', 'port_offer', 'port_offer_ready',
                         'port_close', 'port_child_exit', 'port_process_cleanup', 'port_save_scope',
                         'port_temp_cleanup', 'port_response', 'port_settlement'})
_PAIR_REFUSALS = frozenset({'SIGLUS_PAIR_JOB_UNVERIFIED', 'SIGLUS_PAIR_IMAGE_UNVERIFIED',
                          'SIGLUS_PAIR_WORKER_UNAVAILABLE', 'SIGLUS_PAIR_CLEANUP_UNVERIFIED',
                          'SIGLUS_PAIR_WORKSPACE_SPACE'})
_RESULT = re.compile(r'semantic=(pass|diff|not_run) left=([a-z_]+) right=([a-z_]+) '
                     r'edges=([0-8]) closed=([0-8]) matched=([0-8]) differing=([0-8]) '
                     r'frontier=([0-9]{1,3}) first=([a-z_]+) '
                     r'(?:native_report=not_observed|native_scope=([a-z_]+) settled=([01]) enter=([01]) '
                     r'host_enter=([01]) candidates=([0-9]{1,2}) unmapped=([0-9]{1,3}) '
                     r'hover=([01]) gpu_submit=([01]) host_actions=([0-8])) '
                     r'original_phase=([a-z_]+) port_phase=([a-z_]+) visual=not_run audio=not_run')


def _reason(entry):
    value = (entry.get('first') or {}).get('kind', 'none')
    return value if value in _REASON else 'adapter_error'


def _summary(report, initial):
    # The comparator already returns normalized typed outcomes. Export only
    # bounded domain counts, not arbitrary child strings or route payloads.
    rows = report['results']
    edges = [row for row in rows if row['path']]
    statuses = [row.get('action_window_status', 'pass' if row['status'] == 'pass' else 'not_run')
                for row in edges]
    matched = statuses.count('pass')
    differing = statuses.count('diff')
    first = next((_reason(row) for row in edges if row['status'] == 'diff'), None)
    if first is None:
        first = next((_reason(row) for row in edges if row.get('action_window_status', row['status']) == 'not_run'), None)
    if first is None:
        first = _reason(rows[0]) if rows else 'adapter_error'
    value = (f"semantic={report['status']} left={initial['left']} right={initial['right']} "
             f"edges={len(edges)} closed={matched + differing} matched={matched} differing={differing} "
             f"frontier={len(report['frontier'])} first={first} native_report=not_observed "
             f"original_phase=not_started port_phase=not_started visual=not_run audio=not_run")
    if not valid_pair_result(value):
        raise Refused('explore_action_receipt')
    return value


def valid_pair_result(value):
    if type(value) is not str:
        return False
    if value in _PAIR_REFUSALS:
        return True
    match = _RESULT.fullmatch(value)
    if match is None:
        return False
    status, left, right, edges, closed, matched, differing, frontier, first, native, settled, enter, host_enter, candidates, unmapped, hover, _, _, original_phase, port_phase = match.groups()
    edges, closed, matched, differing = map(int, (edges, closed, matched, differing))
    return (left in SCOPES and right in SCOPES and first in _REASON and
            closed == matched + differing <= edges <= MAX_EDGES and
            (not closed or left != 'unobserved' and right != 'unobserved') and
            (status != 'pass' or first == 'none' and closed == edges and int(frontier) == 0
             and left != 'unobserved' and right != 'unobserved') and (not differing or status == 'diff') and
            original_phase in _ORIGINAL_PHASES and port_phase in _PORT_PHASES and
            (native is None or native in SCOPES and int(candidates) <= 16 and int(unmapped) <= 256
             and (native != 'unobserved' or settled == '0') and (host_enter == '0' or enter == '1')
             and (native == 'native_selbtn' or candidates == '0' and unmapped == '0' and hover == '0')))


def pair_observed(value):
    """A completed observation is not a parity claim; incomplete catalogs stay not_run."""
    if not valid_pair_result(value):
        return False
    match = _RESULT.fullmatch(value)
    # Both root scopes actually witnessed, plus an independently closed action
    # or a proven differing initial semantic state.
    return bool(match and match[2] != 'unobserved' and match[3] != 'unobserved' and
                (int(match[5]) > 0 or match[1] == 'diff' and match[9] == 'state_mismatch' and
                 int(match[4]) == 0 and match[2] != match[3]))


def _native_report(row):
    flags = ('scope_settled', 'enter_ready', 'host_enter_available', 'hover_observed', 'gpu_composite_observed')
    integers = {'candidate_count': 16, 'unmapped_slot_count': 256, 'host_actions': MAX_EDGES}
    if (type(row) is not dict or row.keys() != {'scope', *flags, *integers} or type(row['scope']) is not str or row['scope'] not in SCOPES or
            any(type(row[key]) is not bool for key in flags) or
            any(type(row[key]) is not int or not 0 <= row[key] <= limit for key, limit in integers.items()) or
            row['scope'] == 'unobserved' and row['scope_settled'] or
            row['host_enter_available'] and not row['enter_ready'] or
            row['scope'] != 'native_selbtn' and (row['candidate_count'] or row['unmapped_slot_count'] or row['hover_observed'])):
        raise Refused('explore_action_receipt')
    return (f"native_scope={row['scope']} settled={int(row['scope_settled'])} enter={int(row['enter_ready'])} "
            f"host_enter={int(row['host_enter_available'])} candidates={row['candidate_count']} "
            f"unmapped={row['unmapped_slot_count']} hover={int(row['hover_observed'])} "
            f"gpu_submit={int(row['gpu_composite_observed'])} host_actions={row['host_actions']}")


def _tree_size(root):
    total = 0
    for directory, subdirs, files in os.walk(root, followlinks=False):
        for name in (*subdirs, *files):
            info = (Path(directory) / name).lstat()
            if (stat.S_ISLNK(info.st_mode) or getattr(info, 'st_file_attributes', 0) & 0x400 or
                    not (stat.S_ISDIR(info.st_mode) if name in subdirs else stat.S_ISREG(info.st_mode))):
                raise Refused('adapter_unavailable')
            if name in files:
                total += info.st_size
    return total


@contextmanager
def _copy_install(source, scratch, size, *, relative=Path("data")):
    # No hard links: an ordinary compatibility loader or original save may
    # legitimately write into its installation. Never open either player's
    # mutable copy as the peer's input, including on a prefix replay.
    if shutil.disk_usage(scratch).free < size + (64 << 20):
        raise Refused('pair_workspace_space')
    with TemporaryDirectory(prefix='siglus-owned-copy-', dir=scratch) as temp:
        target = Path(temp) / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copytree(source, target)
        yield target


def _compare_pair(profile, source, scratch, left, right, *, relative=Path("data")):
    size = _tree_size(source)
    if shutil.disk_usage(scratch).free < size * 2 + (128 << 20):
        return 'SIGLUS_PAIR_WORKSPACE_SPACE'
    initial = dict.fromkeys(('left', 'right'), 'unobserved')
    started = set()

    @contextmanager
    def start(side, factory):
        with _copy_install(source, scratch, size, relative=relative) as game:
            with factory(game) as session:
                if side not in started:
                    scene = session.observe()['state']['fields']['scene']
                    if scene not in SCOPES or scene == 'unobserved':
                        raise Refused('explore_view')
                    initial[side] = scene
                    started.add(side)
                yield session

    # Right may take longer to open an ordinary installation; park its actual
    # wait first so the original is not drifting during normal initialization.
    # The existing explorer still takes every action and successor from left.
    report = explore(profile, lambda: start('left', left), lambda: start('right', right),
                     max_edges=MAX_EDGES, max_depth=MAX_EDGES, continuous=True,
                     prepare_right_first=True, report_extra_actions=True, prune_unpaired_actions=True)
    return _summary(report, initial)


def _held_godot(stack, godot):
    if godot.name != GODOT_CONSOLE:
        raise OSError('unqualified image')
    for name, (size, pin) in GODOT_BINARIES.items():
        path = _physical(godot.parent / name)
        image = stack.enter_context(_read_only_image(path))
        identity = _image_identity(path, image)
        if path.stat().st_size != size or hashlib.file_digest(image, 'sha256').hexdigest() != pin:
            raise OSError('unqualified image')
        if _image_identity(path, image) != identity:
            raise OSError('unqualified image')


def run_pair_worker(target, pin, job, pair):
    """Called only after the existing parent assigns this worker to its Job."""
    if not _already_owned_job(job):
        return 'SIGLUS_PAIR_JOB_UNVERIFIED'
    try:
        godot, project, scratch, tree = pair
        target = _physical(target)
        godot, project, scratch = _physical(Path(godot)), _physical(Path(project), directory=True), _physical(Path(scratch), directory=True)
        if target.parent.name.casefold() != 'data' or not target.is_relative_to(scratch) or not re.fullmatch(r'[0-9a-f]{40}', tree):
            return 'SIGLUS_PAIR_IMAGE_UNVERIFIED'
        with ExitStack() as images:
            _held_godot(images, godot)
            stock = images.enter_context(_read_only_image(target))
            identity = _image_identity(target, stock)
            if hashlib.file_digest(stock, 'sha256').hexdigest() != pin or _image_identity(target, stock) != identity:
                return 'SIGLUS_PAIR_IMAGE_UNVERIFIED'
            # Original adapter owns stock fingerprint admission, process identity,
            # semantic hooks and true host input. Never import a profile from game data.
            from native.windows_siglus_spss import (SIGLUS_ORIGINAL_IDENTITY, SIGLUS_ORIGINAL_EVENTS,
                                                    start_siglus_original)
            if SIGLUS_ORIGINAL_EVENTS != SIGLUS_SEMANTIC_EVENTS:
                return 'SIGLUS_PAIR_IMAGE_UNVERIFIED'
            profile = load_profile(io.BytesIO(json.dumps({
                'schema': 1, 'id': 'siglus_original_led',
                'left': SIGLUS_ORIGINAL_IDENTITY,
                'right': {'adapter': SIGLUS_AUTHORED_ADAPTER, 'fingerprint': tree},
                'events': SIGLUS_SEMANTIC_EVENTS, 'route': [{'expect': 'scene.ready'}],
            }).encode('ascii')))
            if profile['left']['fingerprint'] != 'sha256:' + pin:
                return 'SIGLUS_PAIR_IMAGE_UNVERIFIED'
            if not _already_owned_job(job):
                return 'SIGLUS_PAIR_JOB_UNVERIFIED'
            reports = []
            phases = {'original': 'not_started', 'port': 'not_started'}
            def progress(side, phase):
                # Use existing bounded factory progress tokens, never OS error
                # strings or engine output. They expose the first launch barrier
                # even if the native source never acquired a usable scope.
                allowed = _ORIGINAL_PHASES if side == 'original' else _PORT_PHASES
                if phase in allowed:
                    phases[side] = phase
            def native_report(row):
                # Original factory emits this only after its own normal cleanup;
                # record the last closed original session, not a fabricated zero.
                reports.append(_native_report(row))
            value = _compare_pair(profile, target.parent, scratch,
                                 lambda game: start_siglus_original(profile, game / target.name, pin, job=job,
                                                                     progress=lambda phase: progress('original', phase),
                                                                     report_native=native_report),
                                 lambda game: start_siglus_authored_port(godot, profile, game, port_tree=tree,
                                                                         project=project, timeout=90,
                                                                         progress=lambda phase: progress('port', phase)),
                                 relative=target.parent.relative_to(scratch / "install"))
            if value not in _PAIR_REFUSALS:
                if reports:
                    value = value.replace('native_report=not_observed', reports[-1])
                value = value.replace('original_phase=not_started port_phase=not_started',
                                      f"original_phase={phases['original']} port_phase={phases['port']}")
            if not valid_pair_result(value):
                return 'SIGLUS_PAIR_WORKER_UNAVAILABLE'
            return value
    except (OSError, Refused, ValueError, ImportError):
        return 'SIGLUS_PAIR_WORKER_UNAVAILABLE'
