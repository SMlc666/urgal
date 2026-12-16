"""Thresholded mix presence, not a track identity or latency oracle."""
import array
import sys


RATE = 44100
STEREO_FRAME = 4
BLOCK = RATE // 20
MIN_CAPTURE = 3 * RATE * STEREO_FRAME
MAX_CAPTURE = 6 * RATE * STEREO_FRAME
UNOBSERVED = "UNOBSERVED"
QUIET = "QUIET"
SIGNAL = "SIGNAL"


def classify_pcm(raw):
    """Use only a capture already proved continuous and title-owned."""
    if (len(raw) % STEREO_FRAME or not MIN_CAPTURE <= len(raw) <= MAX_CAPTURE):
        return UNOBSERVED
    samples = array.array("h", raw)
    if sys.byteorder != "little":
        samples.byteswap()
    if not any(samples):
        return QUIET
    consecutive = 0
    # Broad presence only: sustained energy above the noise floor in either
    # channel. An impulse, a short UI sound, or a single loud DC offset
    # is not credible as sustained mix. Ambiguous quiet is not absence.
    window = 2 * BLOCK
    for start in range(0, len(samples) - window + 1, window):
        stereo = samples[start:start+window]
        moving = False
        for side in (0, 1):
            channel = stereo[side::2]
            if (max(channel) >= 112 and min(channel) <= -112 and
                    sum(1 for value in channel if abs(value) >= 112) >= BLOCK // 5):
                moving = True
                break
        consecutive = consecutive + 1 if moving else 0
        if consecutive >= 12:
            return SIGNAL
    return UNOBSERVED


def paired_status(native, port):
    if native == SIGNAL and port == SIGNAL:
        return "BOTH_SIGNAL"
    if native == SIGNAL and port == QUIET:
        return "PORT_QUIET_WHILE_NATIVE_SIGNAL"
    return "NOT_RUN"
