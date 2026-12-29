"""Observe the launch-owned Hy Windows child or play one verified route."""
import argparse
from contextlib import ExitStack, contextmanager
import hashlib
import io
import json
import os
from pathlib import Path
from queue import Empty, Full, Queue
import struct
import stat
import tempfile
import sys
from threading import Event
from time import monotonic, monotonic_ns
from types import SimpleNamespace

from bind_hy_letter_profile import bind_port_tree, VOICED_FLAG, VOICED_PROFILE, VOICED_STOPS
from compare import load_profile, normalize_state
from native import hy_sr_dispatch as vm, hy_sr_ui_pump as ui
from native import hy_sr_codepage as cp
from native.hy_sr_text_ink import TextInk
from native.hy_sr_title_pointer import SUPPORTED_ACTIONS, run_title_action
from native.windows_game_input import observe_owned_window, tap_owned_client

VERSION = "17.25.2"
# The pinned original waits for the ~189-second SROP.mpg before loading
# the title. The post-click VM wait keeps its own previous 100-second budget.
TITLE_TIMEOUT, WAIT_TIMEOUT = 230, 100
CAPTURE_TIMEOUT = TITLE_TIMEOUT + WAIT_TIMEOUT + 25
STAGED_CONFIG = "cf0c30e5bd81828a4197b6ce6371b03b733e3ac8bb71888b9509c64c5c9645d9"


def verified_game(game, *, adapted=False):
    game = Path(game).resolve(strict=True)
    for name, expected in (("SR.exe", vm.EXE_SHA256), ("SR.ini", STAGED_CONFIG)):
        path = game / name
        if path.resolve(strict=True) != path or not path.is_file():
            raise ValueError("unsupported_native_build")
        with path.open("rb") as stream:
            if hashlib.file_digest(stream, "sha256").hexdigest() != expected:
                raise ValueError("unsupported_native_build")
    if not cp.verify_manifest(game, adapted):
        raise ValueError("unverified_original_manifest")
    return game, game / "SR.exe"


class NativeLaunchRefused(RuntimeError):
    """Fixed failure from the owned child bootstrap, not a child log."""


class ColdReplayIni:
    """Restore ONLY the exact staged SR.ini between closed cold pairs.

    Construct inside the existing owned RUNNER_TEMP/run/game scope. Native
    setting changes remain real throughout a pair. The next independently
    launched pair receives the same original staging pin, not a synthetic
    or relaxed config. No save, EXE, manifest or resource is changed.
    """
    def __init__(self, game, run):
        temp = Path(os.environ["RUNNER_TEMP"]).resolve(strict=True)
        self.run, self.game = Path(run), Path(game)
        if self.run.parent != temp or self.game != self.run / "game":
            raise NativeLaunchRefused("scope_unverified")
        self.ini = self.game / "SR.ini"
        self._dirs = tuple(self._directory(p) for p in (self.run, self.game))
        self._retired = self._active = False
        self._code_reviewed = False
        self._exe_stamp = None
        self._verify_exe()
        self._baseline, _ = self._read_ini()
        if hashlib.sha256(self._baseline).hexdigest() != STAGED_CONFIG:
            raise NativeLaunchRefused("unsupported_native_build")

    @staticmethod
    def _plain(path, kind):
        info = path.lstat()
        if (stat.S_IFMT(info.st_mode) != kind or not info.st_ino
                or getattr(info, "st_file_attributes", 0) & 0x400
                or path.resolve(strict=True) != path
                or kind == stat.S_IFREG and info.st_nlink != 1):
            raise NativeLaunchRefused("scope_unverified")
        return info

    @classmethod
    def _directory(cls, path):
        info = cls._plain(path, stat.S_IFDIR)
        return info.st_dev, info.st_ino

    @staticmethod
    def _stamp(info):
        return info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns

    def _check_dirs(self):
        if tuple(self._directory(p) for p in (self.run, self.game)) != self._dirs:
            raise NativeLaunchRefused("scope_unverified")

    def _verify_exe(self):
        self._check_dirs()
        exe = self.game / "SR.exe"
        stamp = self._stamp(self._plain(exe, stat.S_IFREG))
        if self._exe_stamp is not None and stamp != self._exe_stamp:
            raise NativeLaunchRefused("scope_unverified")
        with exe.open("rb") as stream:
            if self._stamp(os.fstat(stream.fileno())) != stamp:
                raise NativeLaunchRefused("scope_unverified")
            digest = hashlib.file_digest(stream, "sha256").hexdigest()
            if self._stamp(os.fstat(stream.fileno())) != stamp:
                raise NativeLaunchRefused("scope_unverified")
        if (self._stamp(self._plain(exe, stat.S_IFREG)) != stamp
                or digest != vm.EXE_SHA256 or not cp.verify_manifest(self.game, False)):
            raise NativeLaunchRefused("unsupported_native_build")
        self._exe_stamp = stamp

    def _read_ini(self):
        self._check_dirs()
        info = self._plain(self.ini, stat.S_IFREG)
        stamp = self._stamp(info)
        if info.st_size > 4096:
            raise NativeLaunchRefused("scope_unverified")
        with self.ini.open("rb") as stream:
            if self._stamp(os.fstat(stream.fileno())) != stamp:
                raise NativeLaunchRefused("scope_unverified")
            content = stream.read(4097)
            if self._stamp(os.fstat(stream.fileno())) != stamp:
                raise NativeLaunchRefused("scope_unverified")
        if len(content) != info.st_size or self._stamp(self._plain(self.ini, stat.S_IFREG)) != stamp:
            raise NativeLaunchRefused("scope_unverified")
        return content, stamp

    def review_musicu_paint_code(self):
        # Only the already authenticated stage before any pair has opened.
        # No resource extraction, file change or new launch. The code
        # reader reopens that exact regular executable and checks its stamp.
        unavailable = {"status": "unavailable"}
        if self._retired or self._active or self._code_reviewed or self._exe_stamp is None:
            return unavailable
        self._code_reviewed = True
        try:
            from inspect_hy_metadata_static import inspect_rhythm_paint_code, rhythm_paint_decoder
            self._check_dirs()
            exe = self.game / "SR.exe"
            stamp = self._stamp(self._plain(exe, stat.S_IFREG))
            if stamp != self._exe_stamp:
                return unavailable
            with exe.open("rb") as stream:
                if self._stamp(os.fstat(stream.fileno())) != stamp:
                    return unavailable
                result = inspect_rhythm_paint_code(stream, stamp[2], rhythm_paint_decoder(exe))
                if self._stamp(os.fstat(stream.fileno())) != stamp:
                    return unavailable
            self._check_dirs()
            return result if self._stamp(self._plain(exe, stat.S_IFREG)) == stamp else unavailable
        except Exception:
            # This optional source review is not the live admission gate.
            return unavailable

    def ready(self):
        if self._retired or self._active:
            raise NativeLaunchRefused("scope_unverified")
        try:
            self._verify_exe()
            if self._read_ini()[0] != self._baseline:
                raise NativeLaunchRefused("unsupported_native_build")
        except (OSError, NativeLaunchRefused):
            self._retired = True
            raise

    def begin(self):
        self.ready()
        self._active = True

    def finish(self, closed):
        if not self._active or self._retired:
            raise NativeLaunchRefused("scope_unverified")
        self._active = False
        if closed is not True:
            self._retired = True
            return "not_closed"
        try:
            self._verify_exe()
            current, stamp = self._read_ini()
            if current == self._baseline:
                return "unchanged"
            # Atomic replacement on the same owned directory; treat a
            # disappearing/relinked/replaced input as a refusal, not a
            # reason to create a different game config. The stock may
            # itself have atomically replaced its regular INI during play.
            self._check_dirs()
            fd, temp_name = tempfile.mkstemp(prefix=".urgal-cold-ini-", dir=self.game)
            temp = Path(temp_name)
            try:
                with os.fdopen(fd, "wb") as stream:
                    stream.write(self._baseline)
                    stream.flush()
                    os.fsync(stream.fileno())
                self._check_dirs()
                if self._stamp(self._plain(self.ini, stat.S_IFREG)) != stamp:
                    raise NativeLaunchRefused("scope_unverified")
                os.replace(temp, self.ini)
            finally:
                temp.unlink(missing_ok=True)
            self._verify_exe()
            if self._read_ini()[0] != self._baseline:
                raise NativeLaunchRefused("unsupported_native_build")
            return "restored"
        except (OSError, NativeLaunchRefused):
            self._retired = True
            raise


@contextmanager
def owned_hy_child(device, cwd, exe, already_exited, *, progress, ui_only=False,
                   pointer_title=False, title_census=False, adapted=False, voiced=False, natural=None,
                   control_catalog=False, opening_skip=False, control_drag=False, audio_starts=False, logical_motion=False, audio_roles=False, audio_bgm_current=False):
    """Reuse the same verified launch and cleanup in both Hy adapters."""
    if natural is not None and (not ui_only or not pointer_title or title_census or adapted or voiced):
        raise NativeLaunchRefused("inline_site_unavailable")
    if (any(type(v) is not bool for v in (control_catalog, opening_skip, control_drag, audio_starts, logical_motion, audio_roles, audio_bgm_current))
            or (audio_roles or audio_bgm_current) and not audio_starts
            or (opening_skip or control_drag or audio_starts or logical_motion) and not control_catalog):
        raise NativeLaunchRefused("inline_site_unavailable")
    if control_catalog:
        if not (ui_only and not (pointer_title or title_census or adapted or voiced or natural is not None)):
            raise NativeLaunchRefused("inline_site_unavailable")
        try:
            if verified_game(cwd) != (cwd, exe):
                raise ValueError("unsupported_native_build")
        except (ValueError, OSError):
            raise NativeLaunchRefused("unsupported_native_build") from None
    start = monotonic_ns()
    inbox, overflow, detached, exited = Queue(maxsize=256), Event(), Event(), Event()
    progress("spawn")
    child = device.spawn([str(exe)], cwd=str(cwd), stdio="pipe")
    session = None

    def host_usec():
        return (monotonic_ns() - start) // 1000

    def received(channel, message, data):
        try:
            inbox.put_nowait((channel, message, data, host_usec()))
        except Full:
            overflow.set()

    def disconnected(reason, *_):
        if reason == "process-terminated":
            exited.set()
        detached.set()

    try:
        progress("attach")
        session = device.attach(child)
        session.on("detached", disconnected)
        scripts = []
        providers = ((ui, "ui"),) if ui_only else ((ui, "ui"), (vm, "vm"))
        for provider, name in providers:
            progress("load_" + name)
            source = provider.SCRIPT.read_text(encoding="utf-8")
            if control_catalog:
                for script_name in ("hy_sr_control_catalog.js", "hy_sr_semantic_profile.js",
                                    "hy_sr_story_wait.js", "hy_sr_dispatch.js", "hy_sr_rhythm_view.js"):
                    source += "\n" + ui.SCRIPT.with_name(script_name).read_text(encoding="utf-8")
                if audio_starts:
                    source += "\n" + ui.SCRIPT.with_name("hy_sr_audio_transport.js").read_text(encoding="utf-8")
            if opening_skip:
                source += "\n" + ui.SCRIPT.with_name("hy_sr_opening_skip.js").read_text(encoding="utf-8")
            if logical_motion:
                for script_name in ("hy_sr_canvas.js", "hy_sr_motion.js"):
                    source += "\n" + ui.SCRIPT.with_name(script_name).read_text(encoding="utf-8")
            if pointer_title:
                source += "\n" + ui.SCRIPT.with_name("hy_sr_title_pointer.js").read_text(encoding="utf-8")
                if natural is not None:
                    source += "\n" + ui.SCRIPT.with_name("hy_sr_freeplay_probe.js").read_text(encoding="utf-8")
            script = session.create_script(source)
            script.on("message", lambda m, d, p=provider: received(p, m, d))
            script.load()
            progress("install_" + name)
            if control_catalog:
                if audio_bgm_current:
                    installed = script.exports_sync.install_controls(str(exe), control_drag, True, audio_roles, True)
                elif audio_starts:
                    installed = (script.exports_sync.install_controls(str(exe), control_drag, True, True) if audio_roles
                                 else script.exports_sync.install_controls(str(exe), control_drag, True))
                else:
                    installed = (script.exports_sync.install_controls(str(exe), True) if control_drag
                                 else script.exports_sync.install_controls(str(exe)))
            elif provider is ui:
                # Frida appends the binary payload to RPC arguments. Fill
                # the optional chart and every UI mode flag explicitly.
                installed = script.exports_sync.install(str(exe), "SR01" if natural is not None else None,
                                                         False, natural is not None, title_census, pointer_title)
            else:
                installed = script.exports_sync.install(str(exe))
            if installed is not True:
                raise NativeLaunchRefused("inline_site_unavailable")
            if opening_skip and script.exports_sync.install_opening_skip() is not True:
                raise NativeLaunchRefused("inline_site_unavailable")
            if logical_motion:
                # A missing independent logical observer cannot veto the
                # existing semantic action path; requests remain unverified.
                available=script.exports_sync.enable_control_motion()
                if type(available) is not bool:
                    raise NativeLaunchRefused("inline_site_unavailable")
            scripts.append(script)
        if natural is not None:
            progress("install_rhythm")
            if not natural.install(session, exe):
                progress(natural.install_failure)
                # The title provider is independent. Continue only if the
                # optional failed provider is actually gone before resume.
                if not natural.disable_failed_provider():
                    progress("rhythm_disable_unverified")
                    raise NativeLaunchRefused("inline_site_unavailable")
                progress("rhythm_disabled")
        compat = None
        if adapted:
            progress("load_compatibility")
            compat = session.create_script(cp.SCRIPT.read_text(encoding="utf-8"))
            compat.load()
            progress("install_compatibility")
            if compat.exports_sync.install(str(exe)) is not True:
                raise NativeLaunchRefused("inline_compatibility_site_unavailable")
        ink = TextInk() if voiced else None
        if ink is not None:
            ink.install(session, exe, host_usec)
        progress("resume")
        device.resume(child)
        progress("wait_title")
        yield SimpleNamespace(pid=child, ui=scripts[0], inbox=inbox,
                              overflow=overflow, detached=detached, host_usec=host_usec,
                              compat=compat, ink=ink,
                              **({"logical_motion_available": available} if logical_motion else {}))
    finally:
        progress("stop_child")
        try:
            if not exited.is_set():
                device.kill(child)
        except already_exited:
            pass
        finally:
            if session is not None and not session.is_detached:
                progress("detach")
                session.detach()
        if natural is not None and not natural.reap_after_close():
            raise NativeLaunchRefused("inline_site_unavailable")
        progress("closed")


def observe(device, cwd, exe, profile, already_exited, *, timeout=TITLE_TIMEOUT,
            progress=lambda _phase: None, adapted=False, title_census=False, title_action=None):
    pointer_title = title_action is not None
    if pointer_title and (type(title_action) is not str or title_action not in SUPPORTED_ACTIONS
                          or title_census or profile is not None or adapted):
        return None, "inline_title_action_scope"
    ui_only = title_census or pointer_title
    if title_census and (profile is not None or adapted):
        return None, "inline_title_census_scope"
    route = () if ui_only else profile["route"]
    voiced = not ui_only and profile["id"] == VOICED_PROFILE
    allowed_lengths = (len(VOICED_STOPS),) if voiced else (1, 2)
    if not ui_only and len(route) not in allowed_lengths:
        return None, "inline_unexpected_checkpoint"
    if voiced and not adapted:
        return None, "inline_compatibility_unverified"
    owners = ExitStack()
    try:
        live = owners.enter_context(owned_hy_child(
            device, cwd, exe, already_exited, progress=progress, ui_only=ui_only,
            pointer_title=pointer_title, title_census=title_census, adapted=adapted, voiced=voiced))
        child, inbox = live.pid, live.inbox
        overflow, detached, host_usec = live.overflow, live.detached, live.host_usec
        compat, ink = live.compat, live.ink
        if pointer_title:
            return run_title_action(child, live.ui.exports_sync, title_action, timeout, WAIT_TIMEOUT,
                                    lambda: not (overflow.is_set() or detached.is_set() or not inbox.empty()),
                                    progress)
        deadline = monotonic() + timeout
        pressed = False
        press_at = None
        checkpoints = []
        origin = None
        next_window_check = monotonic() + 1
        last_window = None
        window_reports = 0
        while monotonic() < deadline:
            if overflow.is_set() or detached.is_set():
                return None, "inline_stream_unavailable"
            try:
                channel, msg, data, t_us = inbox.get(timeout=max(0, min(.1, deadline-monotonic())))
            except Empty:
                if not pressed and monotonic() >= next_window_check and window_reports < 8:
                    window = observe_owned_window(child, size=(640, 480))
                    next_window_check = monotonic() + 2
                    if window != last_window:
                        progress("window_" + window)
                        last_window = window
                        window_reports += 1
                continue
            if title_census:
                result = ui.decode_title_census(msg, data, t_us)
                if (channel is not ui or overflow.is_set() or detached.is_set() or not inbox.empty()
                        or observe_owned_window(child, size=(640, 480)) != "foreground_expected"):
                    return None, "inline_title_census_window_unverified"
                progress("title_candidates")
                return result, None
            row = channel.decode_message(msg, data, t_us)

            def arm():
                nonlocal press_at
                if overflow.is_set() or detached.is_set() or not inbox.empty():
                    return False
                # Only the last gesture leaves the selected voiced letter's
                # penultimate wait. Arm outside the native hook's scene data.
                target_edge = (ink is not None and len(checkpoints) == len(route) - 1
                               and checkpoints[-1]["fields"].get("checkpoint") == VOICED_STOPS[-2][1])
                measure_edge = target_edge and ink.arm()
                if target_edge and (overflow.is_set() or detached.is_set() or not inbox.empty()):
                    return False
                press_at = host_usec()
                if measure_edge:
                    ink.grant(press_at)
                return True

            if channel is ui:
                if row["event"] != ui.RAW_EVENT or row["fields"] != {"surface": "title", "start_ready": True} or pressed:
                    return None, "inline_input_anchor_unavailable"
                progress("title_ready")
                error = tap_owned_client(child, size=(640, 480), point=(103, 48), before_press=arm)
                if error:
                    return None, error
                pressed = True
                deadline = monotonic() + WAIT_TIMEOUT
                progress("wait_script")
            else:
                fields = row["fields"]
                # Host-qualification fields are not normalized game state.
                source = {**row, "fields": {key: value for key, value in fields.items()
                                            if key not in ("dbcs_enabled", "cp932_lead_table")}}
                selected = normalize_state(profile, "left", source)
                if selected is not None:
                    if not pressed or press_at is None or t_us < press_at:
                        return None, "inline_unexpected_prior_event"
                    expected = route[len(checkpoints)]
                    if selected["event"] != expected["expect"] or selected["fields"] != expected["where"]:
                        return None, "inline_unexpected_checkpoint"
                    if compat is not None:
                        receipt = compat.exports_sync.receipt()
                        if receipt not in ("adapter_applied", "metric_unchanged"):
                            return None, "inline_compatibility_unverified"
                        if origin is None:
                            print("HY_COMPATIBILITY_METRIC=" + receipt, file=sys.stderr, flush=True)
                    if origin is None:
                        tag = "HY_COMPATIBILITY_TEXT_HOST" if adapted else "HY_ORIGINAL_TEXT_HOST"
                        print(
                            f"{tag} dbcs_enabled={int(fields['dbcs_enabled'])} "
                            f"cp932_lead_table={int(fields['cp932_lead_table'])}",
                            file=sys.stderr, flush=True,
                        )
                    if not fields["dbcs_enabled"] or not fields["cp932_lead_table"]:
                        return None, "inline_text_host_incompatible"
                    if expected["where"]["style"] == "message":
                        tag = "HY_COMPATIBILITY_PACING" if adapted else "HY_ORIGINAL_PACING"
                        print(
                            f"{tag} cell_delay_units={fields['message_cell_delay_units']} "
                            f"user_delay_percent={fields['user_delay_percent']} "
                            f"added_cells={fields['message_added_cells']} "
                            f"skip_at_wait={int(fields['message_skip_at_observation'])}",
                            file=sys.stderr, flush=True,
                        )
                        # Only the ordinary-message milestone has this span.
                        if fields["message_added_cells"] <= 0:
                            return None, "inline_expected_message_unobserved"
                    if origin is None:
                        origin = selected["t_us"]
                    selected["t_us"] -= origin
                    checkpoints.append(selected)
                    progress("wait_observed")
                    if len(checkpoints) == len(route):
                        if ink is not None:
                            print(ink.finish(t_us), file=sys.stderr, flush=True)
                        return checkpoints, None
                    # Exactly one owned gesture after each authenticated
                    # semantic wait, no retry and none at the final wait.
                    point = (370, 270) if voiced else (320, 240)
                    error = tap_owned_client(child, size=(640, 480), point=point, before_press=arm)
                    if error:
                        return None, error
                    deadline = monotonic() + WAIT_TIMEOUT
                    progress("wait_after_advance")
        if title_census:
            try:
                reason = live.ui.exports_sync.title_census_progress()
                if type(reason) is not str or reason not in ui.CENSUS_REASONS:
                    reason = "unknown"
            except Exception:
                reason = "unknown"
            return None, "inline_title_census_" + reason
        if not pressed:
            progress("query_ui")
            try:
                furthest = live.ui.exports_sync.progress()
                if type(furthest) is not str or furthest not in ui.PROGRESS:
                    furthest = "unknown"
            except Exception:
                furthest = "unknown"
            progress("ui_" + furthest)
        return None, "inline_wait_timeout" if pressed else "inline_title_timeout"
    except NativeLaunchRefused as err:
        return None, str(err)
    finally:
        owners.close()


def verified_runtime(game, *, progress, adapted=False):
    """Authenticate the installed game and exact native provider."""
    if os.name != "nt" or struct.calcsize("P") != 8:
        raise NativeLaunchRefused("native_host_unavailable")
    progress("verify")
    try:
        cwd, exe = verified_game(game, adapted=adapted)
    except (OSError, ValueError):
        raise NativeLaunchRefused("unsupported_native_build")
    try:
        import frida
    except ImportError:
        raise NativeLaunchRefused("inline_dependency_unavailable")
    if frida.__version__ != VERSION:
        raise NativeLaunchRefused("inline_dependency_unavailable")
    progress("provider")
    return frida.get_local_device(), cwd, exe, frida.ProcessNotFoundError


def capture(game, profile, *, progress=lambda _phase: None, adapted=False, title_census=False, title_action=None):
    try:
        device, cwd, exe, already_exited = verified_runtime(game, progress=progress, adapted=adapted)
        return observe(device, cwd, exe, profile, already_exited, progress=progress, adapted=adapted,
                       title_census=title_census, title_action=title_action)
    except NativeLaunchRefused as err:
        return None, str(err)
    except vm.DispatchUnavailable as err:
        reason = str(err)
        if reason in ("inline_message_unavailable", "inline_state_unavailable", "inline_context_unavailable"):
            return None, reason
        return None, "inline_state_unavailable"
    except Exception:
        return None, "inline_host_unavailable"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path)
    parser.add_argument("verified_port_tree", nargs="?")
    parser.add_argument("--title-census", action="store_true",
                        help="observe bounded live Title controls; never send input")
    parser.add_argument("--advance-once", action="store_true")
    parser.add_argument(cp.FLAG, action="store_true")
    parser.add_argument(VOICED_FLAG, action="store_true")
    args = parser.parse_args()
    adapted = args.ja_jp_compatibility
    if args.title_census:
        if adapted or args.advance_once or args.voiced_letter or args.verified_port_tree is not None:
            parser.error("--title-census does not take route or compatibility arguments")
    elif args.verified_port_tree is None:
        parser.error("the route requires verified_port_tree")
    if adapted and not args.advance_once:
        parser.error("the compatibility experiment requires --advance-once")
    if args.voiced_letter and not adapted:
        parser.error("the voiced route requires the explicit compatibility flag")
    p = None if args.title_census else load_profile(io.BytesIO(json.dumps(bind_port_tree(args.verified_port_tree, advance=args.advance_once,
                                                         adapted=adapted, voiced=args.voiced_letter)).encode()))
    closed = False

    def report(phase):
        nonlocal closed
        closed = phase == "closed"
        tag = "HY_COMPATIBILITY_NATIVE_PHASE=" if adapted else "HY_NATIVE_PHASE="
        print(tag + phase, file=sys.stderr, flush=True)

    rows, reason = capture(args.game, p, progress=report, adapted=adapted, title_census=args.title_census)
    if args.title_census:
        print(json.dumps(rows if rows is not None else {"status": "unavailable", "reason": reason},
                         separators=(",", ":")), flush=True)
        rc = 2 if rows is None else 0
        if closed and os.name == "nt":
            os._exit(rc)
        return rc
    adapter = cp.ADAPTER if adapted else vm.ADAPTER
    print(json.dumps({"schema":1, "adapter":adapter, "fingerprint":vm.FINGERPRINT,
                      "status":"ready" if rows is not None else "unavailable"}, separators=(",", ":")))
    rc = 2 if rows is None else 0
    if rows is None:
        print(reason, file=sys.stderr, flush=True)
    else:
        for row in rows:
            print(json.dumps(row, separators=(",", ":")))
        print('{"end":true}')
    sys.stdout.flush()
    # The capture child is a dedicated CLI. Only after our game process
    # has been stopped and its session detached, avoid Frida's Windows
    # interpreter-shutdown threads delaying delivery of the completed result.
    if closed and os.name == "nt":
        os._exit(rc)
    return rc


if __name__ == "__main__":
    sys.exit(main())
