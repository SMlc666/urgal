#!/usr/bin/env python3
"""Private replay of one previously recorded opening; no acquisition or native claim."""
import array
from dataclasses import dataclass
import hashlib
import io
import json
import os
from pathlib import Path
import re
import stat
import sys
import wave

import opening_first_route
import opening_pair
from option_pair import ROLES, require


SCOPE = "prepared_opening_audio_presence_replay"
CLOCK = "declared_release_relative_pcm_v1"
RATE = 44_100
CHANNELS = 2
NS = 1_000_000_000
MS = 1_000_000
FRAME_BYTES = 4  # two signed int16 channels per frame
TAKE_MAX = 30 * RATE
WAV_MAX = TAKE_MAX * FRAME_BYTES + 4096
SLICE_MS = 50
FIRST_MS = 100
SLICES = 6
RUN_LENGTH = 3
REFERENCE_RMS = 256
QUIET_RMS = 48
ID = re.compile("[a-f0-9]{24}")
SHA = re.compile("[a-f0-9]{64}")
RECEIPT = {"version", "role", "visual_run", "audio_take", "clock", "sample0_rel_ns",
           "uncertainty_ns", "wav_sha256"}


class NoEvidence(Exception):
    pass


@dataclass(frozen=True)
class Clip:
    receipt: dict
    pcm: array.array
    pcm_id: str

    @property
    def uncertainty(self):
        return self.receipt["uncertainty_ns"]

    def energy_bounds(self, nominal_start):
        """Min/max energy of a fixed 50 ms window for all declared origins.

        Round outward to conservatively include the two boundary samples.
        Do not average the expanded union: loud audio immediately outside
        a silent nominal bin can otherwise manufacture apparent activity.
        """
        start = self.receipt["sample0_rel_ns"]
        relative = nominal_start - start
        first = (relative - self.uncertainty) * RATE // NS
        last = ((relative + self.uncertainty) * RATE + NS - 1) // NS
        length = SLICE_MS * RATE // 1000
        if first < 0 or (last + length) * CHANNELS > len(self.pcm):
            raise NoEvidence("audio_window_outside_clip")

        count = length * CHANNELS
        left = first * CHANNELS
        right = left + count
        energy = sum(v * v for v in self.pcm[left:right])
        smallest = largest = energy
        for left in range(left, last * CHANNELS, CHANNELS):
            # Shift one complete stereo frame, not an individual channel.
            for channel in range(CHANNELS):
                entering = self.pcm[right + channel]
                leaving = self.pcm[left + channel]
                energy += entering * entering - leaving * leaving
            right += CHANNELS
            smallest = min(smallest, energy)
            largest = max(largest, energy)
        return smallest, largest, count


def private_file(path, limit):
    # Do not follow a replacement symlink or block opening a FIFO. Enforce the
    # byte cap even if the descriptor's file changes while it is being read.
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as stream:
        info = os.fstat(stream.fileno())
        require(stat.S_ISREG(info.st_mode) and info.st_uid == os.getuid()
                and not (info.st_mode & 0o077) and info.st_size <= limit, "unsafe_audio_file")
        result = stream.read(limit + 1)
        require(len(result) <= limit, "unsafe_audio_file")
        return result


def unique_object(items):
    record = dict(items)
    require(len(record) == len(items), "unbound_audio_receipt")
    return record


def checked_receipt(data, role, visual_run):
    record = json.loads(data, object_pairs_hook=unique_object)
    require(isinstance(record, dict) and set(record) == RECEIPT and
            type(record["version"]) is int and record["version"] == 1 and
            record["role"] == role and record["visual_run"] == visual_run and
            record["clock"] == CLOCK and isinstance(record["audio_take"], str) and
            ID.fullmatch(record["audio_take"]) is not None and
            isinstance(record["wav_sha256"], str) and
            SHA.fullmatch(record["wav_sha256"]) is not None and
            type(record["sample0_rel_ns"]) is int and -5 * NS <= record["sample0_rel_ns"] <= 0 and
            type(record["uncertainty_ns"]) is int and 0 <= record["uncertainty_ns"] <= 20 * MS,
            "unbound_audio_receipt")
    return record


def read_clip(folder, role, visual_run):
    meta, wav = (folder / p for p in ("audio.json", "audio.wav"))
    require(not folder.is_symlink() and not meta.is_symlink() and not wav.is_symlink(),
            "unsafe_audio_file")
    if not meta.exists() or not wav.exists():
        raise NoEvidence("missing_role_audio")
    record = checked_receipt(private_file(meta, 4096), role, visual_run)
    payload = private_file(wav, WAV_MAX)
    require(hashlib.sha256(payload).hexdigest() == record["wav_sha256"], "changed_audio")
    with wave.open(io.BytesIO(payload), "rb") as stream:
        frames = stream.getnframes()
        require(stream.getframerate() == RATE and stream.getnchannels() == CHANNELS
                and stream.getsampwidth() == 2 and stream.getcomptype() == "NONE"
                and 0 < frames <= TAKE_MAX, "unsupported_audio_encoding")
        raw = stream.readframes(frames)
        require(len(raw) == frames * FRAME_BYTES, "truncated_audio")
    pcm = array.array("h")
    pcm.frombytes(raw)
    if sys.byteorder != "little":
        pcm.byteswap()
    return Clip(record, pcm, hashlib.sha256(raw).hexdigest())


def evidence(run, clips, spans):
    left, right = clips
    require(run[0] != run[1] and left.receipt["audio_take"] != right.receipt["audio_take"] and
            left.pcm_id != right.pcm_id, "reused_audio_evidence")
    active, unconfirmed, deficits = [], [], []
    # A deficit is published only after all stages in both recordings have
    # sufficient frames and calibrated interior coverage. Bad collection can
    # never masquerade as silence.
    for stage in opening_pair.STAGES:
        anchors = tuple(obj[stage] for obj in spans)
        energies = []
        for clip, (start, end) in zip(clips, anchors):
            limit = start + (FIRST_MS + SLICE_MS * SLICES) * MS + clip.uncertainty
            if limit > end:
                raise NoEvidence("insufficient_stage_interior")
            energies.append([clip.energy_bounds(start + ms * MS)
                             for ms in range(FIRST_MS, FIRST_MS + SLICES * SLICE_MS, SLICE_MS)])
        original, port = energies
        # Every plausible alignment must support the claimed level.
        baseline = [minimum >= count * REFERENCE_RMS**2 for minimum, _, count in original]
        weak = [maximum <= count * QUIET_RMS**2 for _, maximum, count in port]
        confirmed = [minimum >= count * REFERENCE_RMS**2 for minimum, _, count in port]
        expected = any(all(baseline[i:i + RUN_LENGTH]) for i in range(SLICES - RUN_LENGTH + 1))
        if not expected:
            continue
        active.append(stage)
        for i in range(SLICES - RUN_LENGTH + 1):
            if all(baseline[i:i + RUN_LENGTH]) and all(weak[i:i + RUN_LENGTH]):
                deficits.append((stage, FIRST_MS + i * SLICE_MS))
                break
        else:
            if not all((not expected_here or seen) for expected_here, seen in zip(baseline, confirmed)):
                unconfirmed.append(stage)
    if deficits:
        stage, offset = deficits[0]
        return {"status": "REPLAY_AUDIO_DIFFERENCE", "first": "missing_or_near_silent_audio",
                "side": "port", "stage": stage, "offset_after_stage_ms": offset,
                "span_ms": SLICE_MS * RUN_LENGTH}
    if not active:
        return {"status": "NOT_RUN", "first": "no_sustained_original_audio"}
    if unconfirmed:
        return {"status": "NOT_RUN", "first": "inconclusive_audio_level", "stage": unconfirmed[0]}
    return {"status": "REPLAY_AUDIO_PASS", "witnessed_stages": active}


def compare(root):
    root = opening_first_route.private_root(root)
    # The opening wrapper proves both Title→Start→Wait→rain→letter→pause
    # visual sequences, not process provenance or sample-clock alignment.
    visual = opening_first_route.compare(root)
    if visual["status"] != "OBSERVED_VISUAL_PASS":
        return {"status": "NOT_RUN", "first": "visual_pair_not_passed"}
    refs = opening_first_route.opening_refs(root)
    clips, runs, spans = [], [], []
    for role in ROLES:
        folder = root / "opening" / role
        run, observation = opening_pair.inspect(folder, role, refs)
        runs.append(run)
        try:
            clips.append(read_clip(folder, role, run))
        except NoEvidence as exc:
            return {"status": "NOT_RUN", "first": str(exc), "side": role}
        spans.append(observation["spans_ns"])
    return evidence(runs, clips, spans)


BLOCKED = {"unsafe_audio_file", "unbound_audio_receipt", "changed_audio", "truncated_audio",
           "unsupported_audio_encoding", "reused_audio_evidence"}
UNOBSERVED = {"audio_window_outside_clip", "insufficient_stage_interior"}


def main(argv=None, env=None):
    argv = sys.argv[1:] if argv is None else argv
    env = os.environ if env is None else env
    result = {"status": "NOT_RUN", "first": "usage_or_missing_private_root"}
    if argv == ["compare"] and env.get("SR_PRIVATE_PAIR_ROOT"):
        try:
            result = compare(Path(env["SR_PRIVATE_PAIR_ROOT"]))
        except NoEvidence as exc:
            result = {"status": "NOT_RUN", "first": str(exc) if str(exc) in UNOBSERVED
                      else "audio_unobserved"}
        except (OSError, ValueError, TypeError, KeyError, IndexError, EOFError, wave.Error,
                RecursionError, RuntimeError) as exc:
            result = {"status": "ENVIRONMENT_BLOCKED",
                      "first": str(exc) if str(exc) in BLOCKED else "invalid_private_replay"}
    # Receipt fields identify a replay input, not a proof that a human
    # or acquisition adapter measured these offsets honestly.
    print(json.dumps({"scope": SCOPE, "alignment": "declared_unverified", **result},
                     allow_nan=False))
    return {"REPLAY_AUDIO_PASS": 0, "REPLAY_AUDIO_DIFFERENCE": 1}.get(result["status"], 2)


if __name__ == "__main__":
    raise SystemExit(main())
