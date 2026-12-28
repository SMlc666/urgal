"""Capture and compare a checked-in Entis route in one owned session."""
import argparse
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import zipfile

from adapters import entis_yosuga_native as native
from compare import (
    Refused, _discovery_view, _header, _mismatch, _state_key, compare, load_profile, read_trace,
    accepted_action, scene_state, explore, MAX_EXPLORE_EDGES, MAX_EXPLORE_DEPTH,
)
from owned_explorer_pipe import walk_owned_actions
from stage_entis_original import stage
from adapters.entis_port import (ENTIS_AUTHORED_ADAPTER, ENTIS_INPUT_ADAPTER, ENTIS_PORT_REFUSALS,
    ENTIS_SUCCESSOR_CATALOG_STATES, _ENTIS_INPUT_EVENTS, ENTIS_NAMED_MODAL_ADAPTER,
    _ENTIS_NAMED_PATH_GLYPH_EVENTS, ENTIS_GLYPH_DOMAINS, start_entis_authored_input_port,
    start_entis_authored_title_port,
)
from title_channel import TitlePortFailure
from native.windows_yosuga_inline import (DIALOGUE_EMPTY_LATCH_REASONS, DIALOGUE_PHASE_PREFIX,
                                          DIALOGUE_PHASES, DIALOGUE_WITNESS_REASONS)

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
ROUTE_PROFILES = {
    "title": "entis_yosuga_title_r1.json",
    "new_game": "entis_yosuga_new_game_r2.json",
    "first_dialogue": "entis_yosuga_first_dialogue_r1.template.json",
    "continue_load": "entis_yosuga_continue_load_r1.template.json",
    "config": "entis_yosuga_config_r1.template.json",
    "config_return": "entis_yosuga_config_return_r1.template.json",
}


RIGHT_TITLE_ROUTE = "port_title"
NATIVE_CONTROL_ROUTE = "original_led"
_PORT_TITLE_FAILURES = {
    "port_validate": "port_launch_unverified",
    "port_temp": "port_launch_unverified",
    "port_spawn": "port_launch_unverified",
    "port_offer": "port_offer_unverified",
    "port_offer_ready": "port_offer_unverified",
    "port_response": "port_response_unverified",
    "port_settlement": "port_ready_unverified",
    "port_close": "port_cleanup_unverified",
    "port_process_cleanup": "port_cleanup_unverified",
    "port_temp_cleanup": "port_cleanup_unverified",
}
_PORT_TITLE_TIMEOUTS = {"port_offer": "port_offer_timeout", "port_response": "port_response_timeout"}

NATIVE_RECEIPT_LIMIT = 8192
NATIVE_DIAGNOSTICS_LIMIT = 4096


def _read_native_output(file, limit):
    file.seek(0)
    data = file.read(limit + 1)
    return data if len(data) <= limit else None


def command(argv, timeout, *, env=None, capture=False, diagnostics=False, file_capture=False):
    if file_capture:
        # An inherited pipe write end can outlive the exact child. Private
        # regular files make the wait independent of EOF, with the same
        # owned PID and timeout. On Windows the TemporaryFile aliases use
        # delete-on-close handles; no log path or artifact is published.
        with tempfile.TemporaryFile() as stdout, tempfile.TemporaryFile() as stderr:
            try:
                result = subprocess.run(argv, cwd=ROOT, env=env, timeout=timeout, check=False,
                                        stdin=subprocess.DEVNULL, stdout=stdout, stderr=stderr)
            except subprocess.TimeoutExpired as error:
                error.stderr = _read_native_output(stderr, NATIVE_DIAGNOSTICS_LIMIT)
                raise
            result.stdout = _read_native_output(stdout, NATIVE_RECEIPT_LIMIT)
            result.stderr = _read_native_output(stderr, NATIVE_DIAGNOSTICS_LIMIT)
            return result
    return subprocess.run(argv, cwd=ROOT, env=env, timeout=timeout, check=False,
                          stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE if capture else subprocess.DEVNULL,
                          stderr=subprocess.PIPE if diagnostics else subprocess.DEVNULL)


_DIALOGUE_REASONS = frozenset("""
    unsupported_native_build native_host_unavailable inline_dependency_unavailable
    inline_host_unavailable inline_cleanup_unavailable inline_site_unavailable inline_provider_close_unavailable
    inline_profile_unavailable inline_child_detached inline_context_unavailable
    inline_message_unavailable inline_dialogue_title_timeout inline_dialogue_start_timeout
    inline_dialogue_wait_timeout native_input_down_refused native_input_foreground_refused
    native_input_geometry_refused native_input_move_refused native_input_point_refused
    native_input_target_refused native_input_unexpected_prior_event native_input_up_unverified
""".encode("ascii").split()) | frozenset(reason.encode("ascii") for reason in DIALOGUE_WITNESS_REASONS)


def dialogue_diagnostics(stderr):
    """Recognize bounded complete breadcrumb lines without returning raw logs."""
    if not isinstance(stderr, bytes) or len(stderr) > NATIVE_DIAGNOSTICS_LIMIT:
        return None, None, ""
    layout = {(DIALOGUE_PHASE_PREFIX + phase).encode("ascii"): i
              for i, phase in enumerate(DIALOGUE_PHASES)}
    cleanup = DIALOGUE_PHASES.index("cleanup_begin")
    reason = b""
    current = -1
    observed = None
    valid = True
    # A killed subprocess can end in the middle of its last line.
    for raw in stderr.split(b"\n")[:-1]:
        line = raw.removesuffix(b"\r")
        index = layout.get(line)
        if index is None:
            # Ignore later phase markers when preserving a fixed failure code.
            reason = line
            continue
        if index == current + 1 or (index == cleanup and 2 <= current < cleanup):
            current = index
            if DIALOGUE_PHASES[current] in ("title_seen", "start_seen", "dialogue_seen"):
                observed = DIALOGUE_PHASES[current]
        else:
            valid = False
    if reason not in _DIALOGUE_REASONS:
        reason = b""
    if not valid or current < 0:
        return None, None, reason.decode("ascii")
    return DIALOGUE_PHASES[current], observed, reason.decode("ascii")


_FIRST_DIALOGUE_RUN_SCOPE = {
    "GITHUB_ACTIONS": "true", "GITHUB_EVENT_NAME": "workflow_dispatch",
    "GITHUB_REPOSITORY": "SMlc666/urgal", "GITHUB_REPOSITORY_OWNER": "SMlc666",
    "GITHUB_ACTOR": "SMlc666", "GITHUB_TRIGGERING_ACTOR": "SMlc666",
    "GITHUB_REF": "refs/heads/main",
    "GITHUB_WORKFLOW_REF": "SMlc666/urgal/.github/workflows/native-runtime-profile.yml@refs/heads/main",
    "GAME_PROFILE": "entis-yosuga-first-dialogue", "ENTIS_CONFIG_SOURCE": "cache",
}


_NATIVE_CONTROL_SCOPE = {
    **_FIRST_DIALOGUE_RUN_SCOPE,
    "GAME_PROFILE": "entis-yosuga-original-led", "ENTIS_CONFIG_SOURCE": "private-release",
    "HY_RHYTHM_SOURCE": "third", "PRIVATE_RELEASE_READY": "true",
    "URGAL_NATIVE_PRIVATE_BUNDLE_VERIFIED": "entis",
}
_NATIVE_CONTROL_OFF = (
    "ENTIS_COMPARE_CONTINUE", "ENTIS_COMPARE_NEW_GAME", "ENTIS_TITLE_ACCESSIBILITY",
    "ENTIS_TITLE_WINDOW_ENTRY", "ENTIS_TITLE_WINDOW_LOCATOR", "ENTIS_PORT_CONTINUOUS",
    "ENTIS_MEASURE_BGM", "ENTIS_RETURN_FROM_CONFIG", "HY_PORT_CONTINUOUS",
    "HY_PORT_RHYTHM_ENTRY", "HY_TITLE_RELEASE_STATIC", "HY_OBSERVE_FIRST_KEY_WINDOW",
    "HY_OBSERVE_TITLE_WGC", "HY_OBSERVE_FINAL_CANVAS", "HY_PAIRED_FIRST_L_GREAT",
    "HY_PAIRED_FIRST_L_OBSERVATION", "HY_OBSERVE_FIRST_L_OPPORTUNITY",
    "OWNED_ACCEPTANCE_TIMING", "OWNED_EXTENDED_CONTINUATION",
)


def _native_controls_allowed(env, platform, *, expanded=False):
    return (type(expanded) is bool and platform == "nt"
            and all(env.get(k) == v for k, v in _NATIVE_CONTROL_SCOPE.items())
            and all(env.get(k) == ("true" if expanded and k == "OWNED_EXTENDED_CONTINUATION" else "false")
                    for k in _NATIVE_CONTROL_OFF)
            and all(not env.get(k) for k in ("ENTIS_DRIVE_ID", "HY_DRIVE_ID",
                    "HY_PRIMARY_DRIVE_ID", "HY_ALTERNATE_DRIVE_ID",
                    "SR_OPENING_EVIDENCE_PASSPHRASE", "URGAL_PRIVATE_ASSETS_TOKEN",
                    "URGAL_PRIVATE_ASSETS_PASSWORD")))


def _isolated_dialogue_port_allowed(original, outcome, env):
    # Only the owner's exact-source route may continue after a finished,
    # specifically scoped negative; never retry the original. An opted-in
    # private bundle must have passed the ordinary exact ZIP stager.
    scope = dict(_FIRST_DIALOGUE_RUN_SCOPE)
    if (env.get("ENTIS_CONFIG_SOURCE") == "private-release"
            and env.get("URGAL_NATIVE_PRIVATE_BUNDLE_VERIFIED") == "entis"):
        scope["ENTIS_CONFIG_SOURCE"] = "private-release"
    if (original.returncode != 2 or outcome.get("status") != "not_run"
            or any(env.get(k) != v for k, v in scope.items())):
        return False
    first = outcome.get("first") or {}
    reason = first.get("native_reason")
    if (first.get("kind") != "adapter_unavailable" or first.get("side") != "left"
            or first.get("native_phase") != "result_flushed" or first.get("native_observed") != "start_seen"
            or reason not in DIALOGUE_EMPTY_LATCH_REASONS):
        return False
    # The breadcrumb reader is intentionally tolerant for historic reports.
    # Acting on this receipt requires full ordered cleanup and one final
    # reason with no extra, incomplete, duplicate, or contradictory log lines.
    phases = [DIALOGUE_PHASE_PREFIX + phase for phase in DIALOGUE_PHASES[:-1] if phase != "dialogue_seen"]
    seal = ("\n".join([*phases, reason, DIALOGUE_PHASE_PREFIX + "result_flushed"]) + "\n").encode("ascii")
    return type(original.stderr) is bytes and original.stderr.replace(b"\r\n", b"\n") == seal


def _verified_port_dialogue(profile, stream):
    try:
        events = read_trace(profile, "right", stream)
    except (OSError, Refused):
        return False
    return len(events) == len(profile["route"]) and all(
        _mismatch(profile, events, i) is None for i in range(len(events)))


def _port_first_page_cpu(stdout):
    prefix = b"ENTIS_PORT_FIRST_PAGE_CPU="
    if type(stdout) is not bytes or len(stdout) > NATIVE_RECEIPT_LIMIT:
        return "unverified"
    *rows, tail = stdout.split(b"\n")
    if tail.startswith(prefix):
        return "unverified"
    markers = [row.removesuffix(b"\r")[len(prefix):] for row in rows if row.startswith(prefix)]
    if len(markers) != 1 or markers[0] not in (b"ink_present", b"no_ink"):
        return "unverified"
    return markers[0].decode("ascii")


def _port_env(run):
    env = os.environ | {"URGAL_SR_DIR": "", "KOGADO_SR_DIR": "", "YOSUGA_GAME_DIR": ""}
    for name in ("HOME", "USERPROFILE", "APPDATA", "LOCALAPPDATA", "XDG_CONFIG_HOME",
                 "XDG_DATA_HOME", "XDG_CACHE_HOME"):
        location = run / name.lower()
        location.mkdir()
        env[name] = str(location)
    return env


def _not_run(reason):
    return {"status": "not_run", "first": {"kind": reason}}, 2


def _title_channel_failure(phase, error):
    reason = _PORT_TITLE_FAILURES[phase]
    if reason != "port_cleanup_unverified" and isinstance(error, TitlePortFailure) and len(error.args) == 1:
        child_reason = error.args[0]
        if type(child_reason) is str and child_reason in ENTIS_PORT_REFUSALS:
            reason = child_reason
        elif child_reason == "channel_timeout":
            reason = _PORT_TITLE_TIMEOUTS.get(phase, reason)
    return _not_run(reason)


def _import_owned_port(godot, run):
    try:
        env = _port_env(run)
        imported = command([str(godot), "--headless", "--audio-driver", "Dummy", "--path", str(ROOT),
                            "--editor", "--import", "--quit"], 115, env=env)
    except subprocess.TimeoutExpired:
        return _not_run("port_import_timeout")
    except (OSError, ValueError, subprocess.SubprocessError):
        return _not_run("port_import_failed")
    if imported.returncode:
        return _not_run("port_import_failed")
    return None


def _port_title_only(game, godot, run, tree):
    profile = {
        "id": "entis_yosuga_title_channel_r1",
        "right": {"adapter": ENTIS_AUTHORED_ADAPTER, "fingerprint": tree},
        "events": {"scene.ready": {"fields": {"scene": "str"}},
                   "action.accepted": {"fields": {"name": "str"}}},
    }
    failure = _import_owned_port(godot, run)
    if failure is not None:
        return failure
    phase = "port_validate"

    def progress(step):
        nonlocal phase
        if step in _PORT_TITLE_FAILURES:
            phase = step

    try:
        with start_entis_authored_title_port(godot, profile, game, port_tree=tree, progress=progress) as port:
            state, offers, terminal = _discovery_view(profile, port)
            if (_header(profile, "right", port.header) != "ready" or terminal
                    or state != _state_key(scene_state("title")) or len(set(offers)) != len(offers)):
                raise Refused("explore_view")
            # Choose from the actual freshly declared projection, never a fixed route.
            action = offers[0]
            callback = port.actions.get(action)
            if not callable(callback):
                return _not_run("port_action_unverified")
            progress("port_response")
            with callback() as stream:
                rows = read_trace(profile, "right", stream)
            progress("port_settlement")
            after, _, terminal = _discovery_view(profile, port)
            if (len(rows) != 2 or rows[0] != accepted_action(action) or not terminal
                    or _state_key(rows[-1]) != after):
                raise Refused("explore_settlement")
            successor = port.successor_catalog
    except Exception as error:
        # Only this optional right diagnostic summarizes errors by stage.
        # Never forward exception text, stderr, paths, or child-supplied values.
        return _title_channel_failure(phase, error)
    right = {"status": "observed", "enabled": list(offers), "accepted": rows[0]["fields"]["name"],
             "scene": rows[-1]["fields"]["scene"]}
    if type(successor) is str and successor in ENTIS_SUCCESSOR_CATALOG_STATES:
        right["successor_catalog"] = successor
    return {"status": "not_run", "first": {"kind": "original_not_run"}, "original": "not_run", "right": right}, 3


def _walk_owned_input(profile, port, progress, *, story_successor=False):
    def allowed(fields):
        scene, depth = fields["scene"], fields["modal_depth"]
        if scene == "title" and depth == 0:
            return {"config", "continue", "new_game"} if story_successor else {"config", "continue"}
        if story_successor and scene == "story_wait" and depth == 0:
            return {"advance"}
        if scene == "front_modal" and 1 <= depth <= 64:
            return {"cancel_request"}
        raise Refused("explore_view")

    states, frontier = walk_owned_actions(profile, port, {"scene": "title", "modal_depth": 0}, allowed, progress)
    result = {"status": "observed", "catalog_complete": False, "verified_steps": len(states) - 1,
              "max_modal_depth": max(state["modal_depth"] for state in states), "frontier": frontier}
    if story_successor:
        count = port.history.count("new_game")
        reached = states[-1] == {"scene": "story_wait", "modal_depth": 0}
        if count not in (0, 1) or len(port.history) != len(states) - 1 or bool(count) != reached:
            raise Refused("explore_settlement")
        advances = port.history.count("advance")
        if count:
            start = port.history.index("new_game")
            story = {"scene": "story_wait", "modal_depth": 0}
            if states[start] != {"scene": "title", "modal_depth": 0} \
                    or not all(state == story for state in states[start + 1:]) \
                    or port.history[start + 1:] != ["advance"] * advances:
                raise Refused("explore_settlement")
            result["verified_new_game"] = count
            if advances:
                result["verified_story_advances"] = advances
        elif advances:
            raise Refused("explore_settlement")
    return result


def _port_input_only(game, godot, run, tree, *, acceptance_timing=False, extended_continuation=False):
    if type(extended_continuation) is not bool or extended_continuation and acceptance_timing:
        return _not_run("profile_unavailable")
    failure = _import_owned_port(godot, run)
    if failure is not None:
        return failure
    profile = {"right": {"adapter": ENTIS_INPUT_ADAPTER, "fingerprint": tree}, "events": _ENTIS_INPUT_EVENTS}
    phase = "port_validate"

    def progress(step):
        nonlocal phase
        if step in _PORT_TITLE_FAILURES:
            phase = step

    try:
        with start_entis_authored_input_port(godot, profile, game, port_tree=tree, progress=progress,
                                             acceptance_timing=acceptance_timing, extended_continuation=extended_continuation,
                                             **({"story_successor": True} if not acceptance_timing else {})) as port:
            right = _walk_owned_input(profile, port, progress, story_successor=not acceptance_timing)
        if acceptance_timing:
            right["acceptance_timing"] = port.acceptance_timings
        else:
            reason = port.closed_catalog_reason
            if right.get("verified_new_game") == 1 and right["frontier"] == "actions_unverified":
                right["story_frontier"] = reason
    except Exception as error:
        result, code = _title_channel_failure(phase, error)
        # Do not release an observed prefix on an unsealed response or close.
        return dict(result, original="not_run", right={"status": "incomplete", "catalog_complete": False}), code
    return {"status": "not_run", "first": {"kind": "original_not_run"}, "original": "not_run", "right": right}, 3


def _native_control_explore(game, godot, run, tree, *, max_edges=7, expanded=False):
    # This profile has no prescribed action route. Shared explore() chooses
    # only the independent original's currently eligible semantic bindings.
    from native.windows_entis_controls import IDENTITY, NATIVE_CONTROL_PHASES, start_entis_original_controls

    if type(expanded) is not bool:
        return _not_run("native_control_scope_unverified")
    # Reuse the common explorer's bounded fair traversal. The default
    # original-led contract remains byte-for-byte the same budget.
    # Expanded mode stops starting work at the same 20-minute budget
    # already used by the private Hy original-led job.
    budget = {"max_edges": MAX_EXPLORE_EDGES, "max_depth": MAX_EXPLORE_DEPTH,
              "fair_branches": True, "time_budget_seconds": 20 * 60} if expanded else {
              "max_edges": max_edges, "max_depth": 3}
    failure = _import_owned_port(godot, run)
    if failure is not None:
        return failure
    profile = load_profile(io.BytesIO(json.dumps({
        "schema": 1, "id": "entis_yosuga_original_led",
        "left": IDENTITY,
        "right": {"adapter": ENTIS_NAMED_MODAL_ADAPTER, "fingerprint": tree},
        "events": _ENTIS_NAMED_PATH_GLYPH_EVENTS, "route": [{"expect": "scene.ready"}],
    }).encode("ascii")))
    catalog_samples, left_lifecycle = [], []

    def start_left():
        phases = []
        left_lifecycle.append(phases)

        def progress(phase):
            # Only fixed lifecycle stages from this exact adapter. No
            # exception text, addresses, process data, or additional probes.
            if type(phase) is str and phase in NATIVE_CONTROL_PHASES and len(phases) < 32 and (not phases or phases[-1] != phase):
                phases.append(phase)

        return start_entis_original_controls(profile, game, progress=progress,
                                             report_catalog=catalog_samples.extend)

    result = explore(profile, start_left,
                     lambda: start_entis_authored_input_port(godot, profile, game,
                                                              port_tree=tree, named_modal=True),
                     **budget, prepare_right_first=True,
                     report_extra_actions=True, optional_event_domains=ENTIS_GLYPH_DOMAINS)
    # Keep the same existing scalar evidence, not a new capture layer.
    # Expanded runs retain up to one owned session per bounded edge + root,
    # with catalog samples for the independently observed depth.
    sessions = MAX_EXPLORE_EDGES + 1 if expanded else 8
    samples = sessions * (MAX_EXPLORE_DEPTH + 1) if expanded else 24
    result["left_catalog"] = {"catalog_complete": False, "samples": catalog_samples[:samples]}
    result["left_lifecycle"] = [list(phases) for phases in left_lifecycle[:sessions]]
    return result, {"pass": 0, "diff": 1, "not_run": 3}[result["status"]]


def compare_owned(game, godot, run, *, route="title", windows_codec=None, prior_original_trace=None,
                  port_continuous=False, acceptance_timing=False, extended_continuation=False):
    right_title = route == RIGHT_TITLE_ROUTE
    native_controls = route == NATIVE_CONTROL_ROUTE
    if ((route not in ROUTE_PROFILES and not right_title and not native_controls) or (right_title and prior_original_trace is not None)
            or (native_controls and prior_original_trace is not None)
            or (port_continuous and not right_title) or (acceptance_timing and not port_continuous)
            or type(extended_continuation) is not bool
            or (extended_continuation and (acceptance_timing or not (port_continuous or native_controls)))):
        return {"status": "not_run", "first": {"kind": "profile_unavailable"}}, 2
    needs_codec = route != "title"
    if windows_codec is not None and (not needs_codec or os.name != "nt"):
        return {"status": "not_run", "first": {"kind": "unexpected_port_codec"}}, 2
    if needs_codec and os.name == "nt" and windows_codec is None:
        return {"status": "not_run", "first": {"kind": "entis_codec_unavailable"}}, 2
    if native_controls and not _native_controls_allowed(os.environ, os.name, expanded=extended_continuation):
        return _not_run("native_control_scope_unverified")
    if not port_continuous and not native_controls:
        return _compare_staged(game, godot, run, route=route, windows_codec=windows_codec,
                               prior_original_trace=prior_original_trace)
    # The input filter has no separate loose-file pin. Stage it from the
    # authenticated whole archive, with all existing member checks, and
    # destroy the disposable stage before returning any right-only receipt.
    try:
        with tempfile.TemporaryDirectory(prefix="entis-input-stage-", dir=run) as private:
            staged_game = Path(private) / "game"
            try:
                stage(game, staged_game, include_input_filter=True)
            except (OSError, ValueError, zipfile.BadZipFile):
                return _not_run("port_stage_unverified")
            result = _compare_staged(staged_game, godot, run, route=route, windows_codec=windows_codec,
                                     prior_original_trace=None, port_continuous=port_continuous, acceptance_timing=acceptance_timing,
                                     extended_continuation=extended_continuation)
    except OSError:
        return _not_run("port_cleanup_unverified")
    return result


def _compare_staged(game, godot, run, *, route, windows_codec, prior_original_trace, port_continuous=False,
                    acceptance_timing=False, extended_continuation=False):
    right_title = route == RIGHT_TITLE_ROUTE
    native_controls = route == NATIVE_CONTROL_ROUTE
    # Preserve historical timeout behavior for other profiles. First
    # dialogue and right-only Title label timeouts at their own subprocess
    # boundary without surfacing TimeoutExpired argv, output, or stderr.
    def attempt(argv, timeout, **kwargs):
        try:
            return command(argv, timeout, **kwargs)
        except subprocess.TimeoutExpired as error:
            if route not in ("first_dialogue", RIGHT_TITLE_ROUTE):
                raise
            return error

    needs_codec = route != "title"
    if not right_title and not native_controls:
        profile_path = HERE / "profiles" / ROUTE_PROFILES[route]
        with profile_path.open("rb") as f:
            profile = load_profile(f)
    phase_failure = "unverified_port_tree"
    try:
        candidate = command(["git", "rev-parse", "HEAD^{tree}"], 10, capture=True)
        tree = candidate.stdout.strip().decode("ascii", errors="replace")
        if candidate.returncode or not re.fullmatch(r"[0-9a-f]{40}", tree):
            return _not_run(phase_failure)
        clean = command(["git", "diff", "--quiet", "HEAD", "--"], 10)
        if clean.returncode:
            return _not_run(phase_failure)
        if not right_title and not native_controls:
            profile["right"]["fingerprint"] = tree
        phase_failure = "unsupported_game_build"
        for relative, expected in (("yosuga.exe", native.EXE_SHA256),
                                   ("system/yosuga.csx", native.CSX_SHA256)):
            with (game / relative).open("rb") as f:
                if hashlib.file_digest(f, "sha256").hexdigest() != expected:
                    return _not_run(phase_failure)
        phase_failure = "port_prepare_failed"
        prepare = [sys.executable, str(ROOT / "tools/prepare_entis_player.py")]
        if needs_codec:
            prepare += ["--windows-codec", str(windows_codec)] if os.name == "nt" else ["--linux-codec"]
        prepared = attempt(prepare, 55)
    except (OSError, ValueError, subprocess.SubprocessError):
        if not right_title:
            raise
        return _not_run(phase_failure)
    if isinstance(prepared, subprocess.TimeoutExpired):
        return {"status": "not_run", "first": {"kind": "port_prepare_timeout"}}, 2
    if prepared.returncode:
        return {"status": "not_run", "first": {"kind": "port_prepare_failed"}}, 2
    if native_controls:
        return _native_control_explore(game, godot, run, tree, expanded=extended_continuation)
    if right_title:
        if port_continuous:
            return _port_input_only(game, godot, run, tree, acceptance_timing=acceptance_timing,
                                    extended_continuation=extended_continuation)
        return _port_title_only(game, godot, run, tree)
    trace_dir = run / "port"
    isolated_port = None
    trace_dir.mkdir()
    # The original executable and Godot port start on this exact authored
    # fixture. The original trace contains no memory bytes or game assets.
    if prior_original_trace is None:
        original = attempt([sys.executable, "-B", str(HERE / "capture_entis_inline.py"),
                            str(game), "--route", route], 115, capture=True, diagnostics=True,
                           file_capture=route == "first_dialogue")
        if isinstance(original, subprocess.TimeoutExpired):
            phase, observed, _ = dialogue_diagnostics(original.stderr)
            first = {"kind": "native_capture_timeout", "native_phase": phase or "unobserved"}
            if observed is not None:
                first["native_observed"] = observed
            return {"status": "not_run", "first": first}, 2
        source_trace = original.stdout
        if source_trace is None:
            return {"status": "not_run", "first": {"kind": "native_trace_too_large"}}, 2
        if route == "first_dialogue" and not original.returncode:
            phase, observed, diagnostic = dialogue_diagnostics(original.stderr)
            if phase != "result_flushed" or observed != "dialogue_seen" or diagnostic:
                first = {"kind": "native_receipt_unsealed", "native_phase": phase or "unobserved"}
                if observed is not None:
                    first["native_observed"] = observed
                return {"status": "not_run", "first": first}, 2
    else:
        # Used to cross-check an existing authenticated native receipt on Linux.
        with prior_original_trace.open("rb") as f:
            source_trace = f.read(NATIVE_RECEIPT_LIMIT + 1)
        if len(source_trace) > NATIVE_RECEIPT_LIMIT:
            return {"status": "not_run", "first": {"kind": "native_trace_too_large"}}, 2
        original = None
    if original is not None and original.returncode:
        outcome = compare(profile, io.BytesIO(source_trace), io.BytesIO())
        if route == "first_dialogue":
            phase, observed, diagnostic = dialogue_diagnostics(original.stderr)
            if phase is not None and outcome["first"]:
                outcome["first"]["native_phase"] = phase
                if observed is not None:
                    outcome["first"]["native_observed"] = observed
        else:
            diagnostic = original.stderr.decode("ascii", errors="replace").strip()
        if outcome["first"] and re.fullmatch(r"(?:native|inline|unsupported)_[a-z0-9_]{1,60}", diagnostic):
            outcome["first"]["native_reason"] = diagnostic
        if (route != "first_dialogue" or os.name != "nt"
                or not _isolated_dialogue_port_allowed(original, outcome, os.environ)):
            return outcome, 2
        isolated_port = outcome

    def port_failure(kind):
        if isolated_port is not None:
            isolated_port["port_dialogue"] = kind
            return isolated_port, 2
        return {"status": "not_run", "first": {"kind": kind}}, 2

    env = _port_env(run)
    base = [str(godot), "--headless", "--audio-driver", "Dummy", "--path", str(ROOT)]
    imported = attempt(base + ["--editor", "--import", "--quit"], 115, env=env)
    if isinstance(imported, subprocess.TimeoutExpired):
        return port_failure("port_import_timeout")
    if imported.returncode:
        return port_failure("port_import_failed")
    env |= {"URGAL_RUNTIME_TRACE_DIR": trace_dir.as_posix(), "URGAL_RUNTIME_TRACE_BUILD": tree}
    if needs_codec:
        env["URGAL_RUNTIME_TRACE_EVENTS"] = {
            "new_game": "scene.ready,scene.entered",
            "first_dialogue": "scene.ready,scene.entered,dialogue.ready",
            "continue_load": "scene.ready",
            "config": "scene.ready",
            "config_return": "scene.ready,scene.reentered",
        }[route]
        # The driver owns the launch and one viewport press/release. A raw
        # positional path prevents Launcher._ready from booting a second game.
        args = ["--script", "res://tools/runtime_compare/drivers/entis_config.gd", "--", str(game)]
        if route == "config_return":
            args.append("--return")
        elif route == "new_game":
            args.append("--new-game")
        elif route == "first_dialogue":
            args.append("--first-dialogue")
        elif route == "continue_load":
            args.append("--continue")
    else:
        args = ["--quit-after", "4500", "--", f"--game-dir={game}"]
    port = attempt(base + ["--max-fps", "90"] + args, 105 if route == "config_return" else 85,
                   env=env, **({"file_capture": True} if route == "first_dialogue" else {}))
    if isinstance(port, subprocess.TimeoutExpired):
        return port_failure("port_trace_timeout")
    if port.returncode or not (trace_dir / "runtime.jsonl").is_file():
        return port_failure("port_trace_unavailable")
    if isolated_port is not None:
        try:
            with (trace_dir / "runtime.jsonl").open("rb") as right:
                verified = _verified_port_dialogue(profile, right)
        except OSError:
            verified = False
        if not verified:
            return port_failure("port_trace_unverified")
        isolated_port["port_dialogue"] = "logical_wait_observed"
        isolated_port["port_first_page_cpu"] = _port_first_page_cpu(port.stdout)
        return isolated_port, 2
    with (trace_dir / "runtime.jsonl").open("rb") as right:
        outcome = compare(profile, io.BytesIO(source_trace), right)
    outcome["original"] = "provided_receipt" if prior_original_trace is not None else "owned_windows_inline"
    outcome["port_tree"] = tree
    if route == "first_dialogue" and outcome["status"] == "pass":
        outcome["port_first_page_cpu"] = _port_first_page_cpu(port.stdout)
    return outcome, {"pass": 0, "diff": 1, "not_run": 2}[outcome["status"]]


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("game", type=Path)
    cli.add_argument("godot", type=Path)
    cli.add_argument("run", type=Path)
    cli.add_argument("--route", choices=(*ROUTE_PROFILES, RIGHT_TITLE_ROUTE, NATIVE_CONTROL_ROUTE), default="title")
    cli.add_argument("--port-continuous", action="store_true",
                     help="opt-in owned port_title probe; supply the pinned source ZIP instead of a staged game")
    cli.add_argument("--owned-acceptance-timing", action="store_true",
                     help="report engine-local acceptance-to-ready durations in continuous port_title mode")
    cli.add_argument("--owned-extended-continuation", action="store_true",
                     help="allow sixteen port-only story actions or bounded fair private original-led exploration")
    cli.add_argument("--windows-codec", type=Path)
    cli.add_argument("--prior-original-trace", type=Path)
    a = cli.parse_args()
    if a.owned_acceptance_timing and not (a.port_continuous and a.route == RIGHT_TITLE_ROUTE):
        cli.error("--owned-acceptance-timing requires --route port_title --port-continuous")
    if a.owned_extended_continuation and (a.owned_acceptance_timing or
            not (a.route == NATIVE_CONTROL_ROUTE and not a.port_continuous or
                 a.route == RIGHT_TITLE_ROUTE and a.port_continuous)):
        cli.error("--owned-extended-continuation requires original_led or port_title --port-continuous without --owned-acceptance-timing")
    failure = "port_inputs_unavailable" if a.route == RIGHT_TITLE_ROUTE else "capture_unavailable"
    try:
        # Preserve the source archive's own symlink check in the pinned stager.
        game = a.game.absolute() if a.port_continuous or a.route == NATIVE_CONTROL_ROUTE else a.game.resolve(strict=True)
        resolved = game, a.godot.resolve(strict=True), a.run.resolve(strict=True)
        failure = "capture_unavailable"
        summary, rc = compare_owned(*resolved, route=a.route, windows_codec=a.windows_codec,
                                    prior_original_trace=a.prior_original_trace, port_continuous=a.port_continuous,
                                    acceptance_timing=a.owned_acceptance_timing,
                                    extended_continuation=a.owned_extended_continuation)
    except (OSError, ValueError, subprocess.TimeoutExpired):
        summary, rc = _not_run(failure)
    print(json.dumps(summary, sort_keys=True, separators=(",", ":")))
    return rc


if __name__ == "__main__":
    sys.exit(main())
