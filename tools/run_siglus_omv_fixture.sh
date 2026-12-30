#!/usr/bin/env bash
set -euo pipefail
if [[ $# -ne 3 ]]; then
    echo 'Usage: run_siglus_omv_fixture.sh <fixture-generator> <Godot> <temporary-root>' >&2
    exit 2
fi
fixture_gen="$1"
godot="$2"
scratch="$3"
command -v ffmpeg >/dev/null
author() {
    local name="$1" video_duration="$2" audio_duration="$3" red_at="$4" frames="$5" engine="$6"
    local game="$scratch/$name"
    "$fixture_gen" --engine "$engine" --out "$game"
    local audio=(-an)
    if [[ "$audio_duration" != 0 ]]; then
        audio=(-f lavfi -i "sine=frequency=641:sample_rate=48000:duration=$audio_duration" -c:a libvorbis -ac 2)
    fi
    timeout --kill-after=5s 30s ffmpeg -v error -nostdin \
        -f lavfi -i "testsrc2=s=160x120:r=25:d=$video_duration,drawbox=x=40:y=30:w=80:h=60:color=green:t=fill,drawbox=x=40:y=30:w=80:h=60:color=red:t=fill:enable='gte(t,$red_at)'" \
        "${audio[@]}" -c:v libtheora -pix_fmt yuv420p -g 8 -threads 1 \
        -f ogg "$game/generated.ogg"
    python3 -B tools/write_generated_omv_fixture.py "$game/generated.ogg" "$game/mov/generated-cue.omv" "$frames"
    rm "$game/generated.ogg"
}
author audible 1.2 1.2 0.55 30 siglus_mpeg_movie
author silent 1.2 0 0.55 30 siglus_mpeg_movie
author short-audio 1.6 0.45 0.8 40 siglus_mpeg_movie
author long-audio 0.8 1.6 0.35 20 siglus_mpeg_movie
author restart 1.2 1.2 0.55 30 siglus_movie_twice
# A late red video frame proves short audio cannot close the movie early.
# The long-audio case also requires nearly its independently authored PCM length.
timeout --kill-after=5s 80s "$godot" --headless --audio-driver Dummy --path . \
    --script res://tests/siglus/normal_native_movie_playback.gd -- \
    "$scratch/audible" "$scratch/silent" "$scratch/saves" \
    "$scratch/short-audio" 20000 1 "$scratch/long-audio" 76000 1 "$scratch/restart" 110000 2
