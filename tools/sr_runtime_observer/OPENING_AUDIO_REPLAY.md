# #51: Prepared opening audio replay

This opt-in, offline replay joins recordings to the **existing** validated
Title → Start → loading → rain → letter → visible first pause comparison.
It detects one missing behavior: sustained absent/near-silent audio on the
port when the original recording has sustained audio inside the same
visually recognized stage. Public tests use generated visual frames and
generated PCM. This is not a live capture, native equivalence claim, or
evidence that the existing hosted opening run has audio: its separate audio
status remains NOT_RUN. Nothing provisions a sink, launches a process,
opens a device, uploads media, or changes workflow authorization here.

## Prepared private inputs

Run only on a previously authorized and independently collected pair.
The existing opening receipts/references remain mandatory. In each private
`opening/<role>/` folder, put an owner-only `audio.wav` and `audio.json`.
The WAV must be a complete, bounded, uncompressed stereo signed int16
little-endian 44,100 Hz recording (at most 30 seconds); audio from an unknown
or default sink is not suitable. Neither audio nor the receipt belongs in Git,
public workflow logs, or uploaded artifacts.

Private receipt fields (exact keys):

- `version`: integer 1; `role`: original or port; `visual_run`: that role's
  existing visual manifest's run ID.
- `audio_take`: distinct 24 lowercase hexadecimal characters per independent
  recording. Matching PCM is refused even when repackaged. Distinct hashes
  and records still cannot establish provenance independently.
- `clock`: `declared_release_relative_pcm_v1`; `sample0_rel_ns`: signed time of
  the first PCM sample relative to the role's actual observed Start release,
  in −5 seconds through zero; `uncertainty_ns`: calibrated error, 0–20 ms.
  Do not use the timestamp at which a buffered read returned as a sample
  time. Every result carries `alignment: declared_unverified`. This tool
  validates bounds and linkage, **not** actual timing, its calibration,
  or sink ownership. A plausible-looking but wrong sample-zero offset can
  give a wrong match or difference. Supply separately calibrated
  sample-time correlation or leave this witness NOT_RUN; do not invent a
  plausible receipt or report native parity.
- `wav_sha256`: SHA-256 of the complete WAV.

Use the existing private path convention:
```sh
python3 -B tools/sr_runtime_observer/opening_audio_replay.py compare
```
The environment must already supply `SR_PRIVATE_PAIR_ROOT`. Output contains
only an allowlisted status, stage and first comparison window; no waveform,
manifest, image, local filename, or hash.

## Interpretation

For rain, letter and visible pause in order, the gate evaluates six 50 ms
audio windows starting 100 ms after each role's first sampled stage frame.
Windows must fit inside both visual spans and both recordings, including the
declared error bounds. Full-stage render or wall-clock times need not match
exactly; an output offset is from the first sampled frame in that stage, not
the original's exact display onset. If three consecutive windows have
strong original signal (RMS ≥ 256 out of signed 16-bit scale), but port is
near silent (RMS ≤ 48), report the earliest such stage/window as a 150 ms
witness. Each window uses the minimum/maximum over every fixed-length
window shifted within ±declared error, not the mean of an expanded
window. A strong reading must survive all shifts; near silence must
also survive all shifts. In particular, nearby loud samples cannot
turn a quiet nominal window into PASS. In-between/lower-confidence data
remain NOT_RUN. The two role windows need not have identical PCM.

- Exit 0, `REPLAY_AUDIO_PASS`: at least one sampled stage had sustained and
  independently witnessed activity on both sides. Only those stages are
  listed. This means presence in sampled windows, not the same music/effect.
- Exit 1, `REPLAY_AUDIO_DIFFERENCE`: sustained original activity and
  missing/near-silent port audio within the admitted windows.
- Exit 2, `NOT_RUN` or `ENVIRONMENT_BLOCKED`: missing source/landmarks,
  insufficient coverage, uncertain signal, invalid receipts or incomplete
  evidence. A short or absent recording is never classified as silence.

This witness does not distinguish layers if another sound masks a missing
one, short hover/click cues, timbre/pitch, sub-window time alignment, or
hardware timing. Proving those requires a separate calibrated source or
real independently authorized capture, not relaxed thresholds.
