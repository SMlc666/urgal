"""Windowed diagnostic, with no ordinary-capture or parity privileges."""
import json
import os
import subprocess
import time

import native_opening_calibration as cal
from hosted_present_trace import verify_wine9
from windowed_crop import (CROP_UNRETAINED_REASONS, STARTUP_REASONS, LiveGeometry,
                           WideStartupError, owned_view, valid_crop_shape)


PHASES = ("fixture", "wine9_verified", "window_setting_applied", "receiver_bound",
          "crop_bound", "title_ready", "start_released", "exact_wait", "observed")
MAX_EXACT = 48


def diagnose(role, set_setting, obs, run, godot, game, common, report):
    phase = "fixture"
    exact = black = 0
    stable = False
    startup = crop_shape = crop_unretained = None
    checkpoint = obs.STOP.checkpoint
    try:
        if verify_wine9(common):
            phase = "wine9_verified"
            set_setting(game)
            phase = "window_setting_applied"
            geometry = LiveGeometry()
            with role(obs, run, "windowed-large-diagnostic", "original", godot, game, common,
                      virtual=True, windowed_geometry=geometry) as (process, xid):
                phase = "receiver_bound"
                with owned_view(obs, process, xid, geometry, os.environ) as window:
                    phase = "crop_bound"
                    window.command("mousemove", "639", "479")
                    with cal.owned_wait(process.pid, game/"SR.exe") as vm:
                        if vm is not None:
                            title = cal.observe_title(window, checkpoint)
                            phase = "title_ready"
                            cal.start_verified(window, checkpoint)
                            phase = "start_released"
                            deadline = time.monotonic() + 24
                            anchor, first, count = None, 0., 0
                            while time.monotonic() < deadline and exact < MAX_EXACT:
                                checkpoint()
                                window.check()
                                if vm() is not cal.WaitSample.EXACT_WAIT:
                                    anchor, count = None, 0
                                    time.sleep(.10)
                                    continue
                                phase = "exact_wait"
                                image = window.grab()
                                if vm() is not cal.WaitSample.EXACT_WAIT:
                                    break
                                exact += 1
                                is_black = image.getbbox() is None
                                black += int(is_black)
                                if not stable and not is_black and cal.calibrated_pause(title, image):
                                    now = time.monotonic()
                                    pixels = cal.grid(image)
                                    if anchor is None or not cal.scene_close(anchor, pixels):
                                        anchor, first, count = pixels, now, 1
                                    else:
                                        count += 1
                                        stable = count >= 4 and now - first >= .50
                                else:
                                    anchor, count = None, 0
                                time.sleep(.10)
            if exact:
                phase = "observed"
    except WideStartupError as err:
        if phase == "window_setting_applied":
            startup = err.reason
            crop_shape = err.crop_shape
            crop_unretained = err.crop_unretained
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError):
        if phase == "window_setting_applied":
            startup = "startup_io"
    row = {"status": "NOT_RUN", "phase": phase, "exact": exact, "black": black,
           "stable": stable, "startup": startup, "crop_shape": crop_shape}
    if crop_unretained is not None:
        row["crop_unretained"] = crop_unretained
    report.write(json.dumps(row, allow_nan=False).encode("ascii"))
    return 2


def published(rc, path, read_report):
    if rc != 2:
        return None
    try:
        with path.open("rb") as fd:
            row = read_report(fd)
        allowed = {"status", "phase", "exact", "black", "stable", "startup", "crop_shape"}
        if row.get("startup") == "crop_geometry_mismatch" and row.get("crop_shape") is None:
            allowed.add("crop_unretained")
        if set(row) != allowed or row["status"] != "NOT_RUN":
            return None
        phase, exact, black, stable = (row[k] for k in ("phase", "exact", "black", "stable"))
        if (phase not in PHASES or type(exact) is not int or type(black) is not int or type(stable) is not bool
                or not 0 <= black <= exact <= MAX_EXACT or (stable and exact - black < 4)
                or (phase == "observed" and not exact) or (exact and phase not in ("exact_wait", "observed"))):
            return None
        startup = row["startup"]
        if phase == "window_setting_applied":
            if type(startup) is not str or startup not in STARTUP_REASONS:
                return None
        elif startup is not None:
            return None
        shape = row["crop_shape"]
        if shape is not None and (startup != "crop_geometry_mismatch" or not valid_crop_shape(shape)):
            return None
        unretained = row.get("crop_unretained")
        if "crop_unretained" in allowed and (type(unretained) is not str or unretained not in CROP_UNRETAINED_REASONS):
            return None
        details = f"exact={exact} black={black} stable={int(stable)}"
        if startup:
            details += f" startup={startup}"
        if unretained is not None:
            details += f" crop_unretained={unretained}"
        if shape is not None:
            details += " crop_shape=" + json.dumps(shape, separators=(",", ":"), sort_keys=True)
        return "windowed_large_" + phase, details
    except (OSError, ValueError, TypeError, RecursionError):
        return None
