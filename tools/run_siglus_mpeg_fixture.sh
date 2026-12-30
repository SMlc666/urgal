#!/usr/bin/env bash
set -euo pipefail
if [[ $# -ne 3 ]]; then
    echo 'Usage: run_siglus_mpeg_fixture.sh <fixture-generator> <Godot> <temporary-root>' >&2
    exit 2
fi
fixture_gen="$1"
godot="$2"
scratch="$3"
command -v ffmpeg >/dev/null
for kind in audible silent; do
    game="$scratch/$kind"
    "$fixture_gen" --engine siglus_mpeg_movie --out "$game"
    audio=(-an)
    if [[ "$kind" == audible ]]; then
        audio=(-f lavfi -i 'sine=frequency=641:sample_rate=48000:duration=1.2' -c:a mp2 -b:a 192k -ac 2)
    fi
    timeout --kill-after=5s 30s ffmpeg -v error -nostdin \
        -f lavfi -i "color=c=green:s=160x120:r=25:d=1.2,drawbox=x=0:y=0:w=160:h=120:color=red:t=fill:enable='gte(t,0.55)'" \
        "${audio[@]}" -c:v mpeg2video -pix_fmt yuv420p -g 12 -threads 1 \
        -f mpeg "$game/mov/generated-cue.mpg"
done
timeout --kill-after=5s 60s "$godot" --headless --audio-driver Dummy --path . \
    --script res://tests/siglus/normal_native_movie_playback.gd -- \
    "$scratch/audible" "$scratch/silent" "$scratch/saves"
