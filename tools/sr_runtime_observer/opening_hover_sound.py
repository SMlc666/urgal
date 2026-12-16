"""Exploratory classifier for a private owned hover-audio exposure, not a sample clock."""
import array
import sys

from title_mix_signal import RATE, STEREO_FRAME


QUIET, BURST, UNOBSERVED = "NEAR_QUIET", "SHORT_BURST", "UNOBSERVED"
BLOCK = RATE // 100
QUIET_LIMIT, ENERGY = 8, 32


def classify(pcm, pre_bytes):
    if (type(pre_bytes) is not int or pre_bytes % STEREO_FRAME or len(pcm) % STEREO_FRAME
            or not RATE * 3 <= pre_bytes <= RATE * 6
            or not RATE * 8 <= len(pcm) - pre_bytes <= RATE * 16):
        return UNOBSERVED
    samples = array.array("h", pcm)
    if sys.byteorder != "little":
        samples.byteswap()
    pre = pre_bytes // 2
    if any(abs(v) > QUIET_LIMIT for v in samples[:pre]):
        return UNOBSERVED
    active = []
    consecutive = longest = 0
    block = 2*BLOCK
    for offset in range(pre, len(samples)-block+1, block):
        stereo = samples[offset:offset+block]
        if all(abs(x) <= QUIET_LIMIT for x in stereo):
            consecutive = 0
            continue
        active.append((offset-pre)//block)
        pulses = False
        for side in (0, 1):
            v = stereo[side::2]
            if (min(v) <= -ENERGY and max(v) >= ENERGY
                    and sum(abs(x) >= ENERGY for x in v) >= BLOCK // 8
                    and sum(x*x for x in v) >= (ENERGY*ENERGY)*BLOCK):
                pulses = True
        consecutive = consecutive+1 if pulses else 0
        longest = max(longest, consecutive)
    if not active:
        return QUIET if all(abs(x) <= QUIET_LIMIT for x in samples[pre:]) else UNOBSERVED
    trailing = (len(samples)-pre)//block - active[-1]-1
    return (BURST if longest >= 3 and trailing >= 15 and active[-1]-active[0] < 100
            and all(b-a < 10 for a,b in zip(active, active[1:]))
            and not any(abs(x)>QUIET_LIMIT for x in samples[pre + ((len(samples)-pre)//block)*block:])
            else UNOBSERVED)


def paired(rows):
    # Caller must independently prove both true hovers and quiet no-op
    # title states with matching condition-specific owner/config evidence.
    if type(rows) is not dict or set(rows) != {"original", "port"}:
        return "NOT_RUN"
    for role in ("original", "port"):
        arm = rows[role]
        if (type(arm) is not dict or set(arm) != {"enabled_hover", "enabled_idle", "muted_hover"}
                or arm["enabled_idle"] != QUIET or arm["muted_hover"] != QUIET):
            return "NOT_RUN"
    if rows["original"]["enabled_hover"] != BURST:
        return "NOT_RUN"
    if rows["port"]["enabled_hover"] == BURST:
        return "BOTH_HOVER_BURSTS_OBSERVED"
    if rows["port"]["enabled_hover"] == QUIET:
        return "NO_PORT_BURST_OBSERVED_IN_WINDOW"
    return "NOT_RUN"
