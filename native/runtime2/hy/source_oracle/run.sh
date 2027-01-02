#!/usr/bin/env bash
# Actual unchanged old SR01 source and independently generated native probes.
# Test only: no game resources, no native production Godot dependency.
set -euo pipefail
root="$(cd -- "$(dirname -- "$0")/../../../.." && pwd -P)"
src="$root/native/runtime2/hy/source_oracle"
[[ $# == 2 && -x "$1" && -x "$2" && -d "${RUNNER_TEMP:?runner temp required}" ]]
godot="$(realpath -- "$1")"
godot48="$(realpath -- "$2")"
[[ "$("$godot" --version)" == 4.7.stable.official.5b4e0cb0f ]]
[[ "$("$godot48" --version)" == 4.8.stable.official.6b1d9928d ]]
[[ "$(rustc +1.101.0 --version)" == rustc\ 1.101.0\ * ]]
work="$(mktemp -d -- "$RUNNER_TEMP/native2-hy-oracle.XXXXXXXX")"
# Existing Godot import is test-only, once for the entire old-source corpus.
# The predecessor's optional GDExtension need not be built. The individual
# exact summary and complete receipt comparison fail if an oracle cannot run.
timeout --kill-after=5s 180s "$godot" --headless --audio-driver Dummy --editor --path "$root" --import >"$work/import.log" 2>&1 || {
  cat "$work/import.log" >&2
  exit 1
}
run_pair() {
  local family="$1" count="$2" records="$3" summary="$4"
  shift 4
  local input="$work/$family.tsv" native="$work/$family-native.log"
  local old="$work/$family-old.log" raw="$work/$family-godot.log"
  python3 -B "$src/generate_$family.py" "$input"
  [[ "$(wc -l < "$input")" == "$count" ]]
  rustc +1.101.0 --edition 2024 "$src/$family.rs" -o "$work/$family-probe"
  timeout --kill-after=5s 90s "$work/$family-probe" "$input" "$@" >"$native"
  timeout --kill-after=5s 90s "$godot" --headless --audio-driver Dummy --path "$root" \
    --script "$src/$family.gd" -- "$input" "$@" >"$raw" 2>&1 || { cat "$raw" >&2; exit 1; }
  grep -E "^($records|$summary=)" "$raw" >"$old"
  [[ "$(grep -Fxc "$summary=$count" "$old")" == 1 ]]
  [[ "$(tail -n 1 "$old")" == "$summary=$count" ]]
  [[ "$(grep -Fxc "$summary=$count" "$native")" == 1 ]]
  [[ "$(tail -n 1 "$native")" == "$summary=$count" ]]
  # Require at least one actual event per authored case plus terminal summary.
  (( $(wc -l < "$native") > count ))
  cmp "$native" "$old"
  printf 'HY_SOURCE_PAIR=PASS family=%s cases=%s receipts=%s\n' "$family" "$count" "$(wc -l < "$native")"
}
# Keep both exact legacy engine profiles. All 4.7-defined arithmetic
# cases and both actual isolated overflow crashes are mandatory; the full
# 4.8-defined corpus runs last, after all pinned 4.7 source comparisons.
python3 -B -m unittest discover -s "$src" -p test_arithmetic_profiles.py
python3 -B "$src/generate_arithmetic.py" "$work/arithmetic.tsv"
python3 -B "$src/arithmetic_profiles.py" legacy47 "$godot" "$root" "$work/arithmetic.tsv" "$work"
run_pair calendar 128 'CALENDAR|DISPLAY|RESET' HY_CALENDAR_ORACLE --display
run_pair text 80 TEXT HY_TEXT_ORACLE
run_pair named 146 NAMED HY_NAMED_ORACLE
run_pair banks 98 BANKS HY_BANKS_ORACLE
run_pair system 98 SYSTEM HY_SYSTEM_ORACLE
run_pair strings 123 STRINGS HY_STRINGS_ORACLE
run_pair cross 105 CROSS HY_CROSS_ORACLE
run_pair cross_text 80 CROSS_TEXT HY_CROSS_TEXT_ORACLE
run_pair choice 98 CHOICE HY_CHOICE_ORACLE
run_pair timer 96 TIMER HY_TIMER_ORACLE
run_pair presentation 128 PRESENT HY_PRESENT_ORACLE
run_pair audio 98 AUDIO HY_AUDIO_ORACLE
run_pair stage 99 STAGE HY_STAGE_ORACLE
run_pair world 99 WORLD HY_WORLD_ORACLE
run_pair flow 100 FLOW HY_FLOW_ORACLE
run_pair extended 98 EXTENDED HY_EXTENDED_ORACLE
run_pair scene 96 SCENE HY_SCENE_ORACLE
run_pair session 96 SESSION HY_SESSION_ORACLE
run_pair view 120 VIEW HY_VIEW_ORACLE
run_pair avg 64 AVG HY_AVG_ORACLE

# Reuse the same actual test-only Godot import. Both independent authored
# branch receipts come from the unchanged old native source and new owner.
fixture="$root/native/runtime2/hy/generated_fixture"
python3 -B "$fixture/generate.py" --choice-out "$work/choice-owner.bin"
printf '%s  %s\n' '30fe56746ac7c484f2103f5e7106f99eab066f22486067d5910f2d39d0183b1c' "$work/choice-owner.bin" | sha256sum -c --strict
rustc +1.101.0 --edition 2024 -D warnings "$fixture/choice_owner.rs" -o "$work/choice-owner-probe"
timeout --kill-after=5s 30s "$work/choice-owner-probe" >"$work/choice-owner-native.log"
timeout --kill-after=5s 30s "$godot" --headless --audio-driver Dummy --path "$root" \
  --script "$fixture/choice_owner.gd" -- "$work/choice-owner.bin" >"$work/choice-owner-godot.log" 2>&1 || {
  cat "$work/choice-owner-godot.log" >&2
  exit 1
}
grep -E '^HY_GENERATED_BRANCH ' "$work/choice-owner-godot.log" >"$work/choice-owner-old.log"
printf '%s\n' \
  'HY_GENERATED_BRANCH selected=0 asset=110 text=ONE actor=0' \
  'HY_GENERATED_BRANCH selected=2 asset=120 text=NEXT actor=1' >"$work/choice-owner-expected.log"
cmp "$work/choice-owner-native.log" "$work/choice-owner-old.log"
cmp "$work/choice-owner-expected.log" "$work/choice-owner-native.log"
cat "$work/choice-owner-native.log"
printf '%s\n' 'HY_GENERATED_CHOICE_DIFFERENTIAL=PASS branches=2 receipts=2'

# Reimport the same unchanged source once for its second exact official
# execution profile, only after all 4.7 tests and branch receipts completed.
timeout --kill-after=5s 180s "$godot48" --headless --audio-driver Dummy --editor --path "$root" --import >"$work/import-48.log" 2>&1 || {
  cat "$work/import-48.log" >&2
  exit 1
}
python3 -B "$src/arithmetic_profiles.py" defined48 "$godot48" "$root" "$work/arithmetic.tsv" "$work"
printf '%s\n' 'HY_SOURCE_PAIR=PASS family=arithmetic cases=6933 independent_expected=1'
printf '%s\n' 'HY_SOURCE_DIFFERENTIAL=PASS families=21 cases=8983'
