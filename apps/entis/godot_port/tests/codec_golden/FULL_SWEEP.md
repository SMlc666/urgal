# Full active-archive MIO comparison

The pinned active `sound.noa` and `voice.noa` were exhaustively compared using
the independent ERISA-Library 1.07e portable audio build documented in
[README.md](README.md). On port revision `d10845348397156f5d3074dd1dee748f1ca3300f`,
18,174/18,174 standalone MIOs were byte-equivalent to the oracle: 126,193
SoundStm chunks, 3,837,100,277 sample frames and 8,037,244,288 PCM bytes.

| Original archive | Files exact | SoundStm chunks | PCM bytes compared |
| --- | ---: | ---: | ---: |
| `sound.noa` | 142 | 6,084 | 757,134,078 |
| `voice.noa` | 18,032 | 120,109 | 7,280,110,210 |

The SHA-256 of the deterministic private per-file JSONL is
`60ed3721cd0c2a9679badd4bdb7ac78fdf0fd75558e2f4dcf59dfe6c2e07f81e`.
`reference_full_mio_v1.json` records the source archive and executable hashes,
codec and Godot build hashes, format census and aggregate results. The JSONL
contains no PCM, but it remains local. Audio from the separately tested MEI
is not included in these standalone MIO counts. Other archives or formats,
ERI alpha and animation, and official MEI video remain separate work.

## Reproduce

Build the independent audio executable as in [README.md](README.md), then
from `godot_port/tests/codec_golden` run:

```sh
python3 -B sweep_audio.py --committed-reference \
  --game-root "$GAME_ROOT" --work-root "$WORK_ROOT" --output "$WORK_ROOT/mio-sweep" \
  --godot "$GODOT" --port-codec "$PORT_CODEC" --port-commit "$PORT_COMMIT" \
  --oracle "$WORK_ROOT/oracle-mio" --oracle-metadata "$WORK_ROOT/oracle-mio.json"
```

The command verifies both input archive hashes before processing. Each
batch uses a private temporary directory, never writes into the original
assets, and releases all extracted files/pixels/audio when the batch ends.
Allow at least 1 GiB free private scratch with the default three workers.
The sweep took 294 seconds on the first validated run; runtime varies by
hardware and SSD. The optional `--workers 1` lowers throughput and disk
use without changing the ordered evidence digest.

`--committed-reference` requires both a complete exact comparison and the
recorded root hash. The final output directory contains only
`cases.jsonl` and `summary.json`, unless interrupted while a batch is live.
