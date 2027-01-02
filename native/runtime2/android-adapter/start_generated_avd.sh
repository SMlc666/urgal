#!/usr/bin/env bash
# Fresh dedicated API36 software-Vulkan guest, never select a personal device.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
: "${ANDROID_HOME:?Set official Android SDK root}"
apk="${1:?expected verified generated APK}"; out="${2:?expected scratch output directory}"
[[ $# -eq 2 && -f "$apk" && -r /dev/kvm && -w /dev/kvm ]]
mkdir -p "$out"
out="$(cd "$out" && pwd -P)"
export ANDROID_AVD_HOME="$(mktemp -d -- "$out/avd.XXXXXXXX")"
export ANDROID_USER_HOME="$ANDROID_AVD_HOME/user"
mkdir "$ANDROID_USER_HOME"
adb="$ANDROID_HOME/platform-tools/adb"
emulator="$ANDROID_HOME/emulator/emulator"
avdmanager="$ANDROID_HOME/cmdline-tools/latest/bin/avdmanager"
serial=emulator-5556
avd_name="urgal2-generated-${ANDROID_AVD_HOME##*.}"
"$adb" start-server
existing="$("$adb" devices)"
! grep -Eq "^$serial[[:space:]]" <<< "$existing"
# Unique fresh AVD path, no existing-user AVD modification.
printf 'no\n' | "$avdmanager" create avd -n "$avd_name" -k 'system-images;android-36;google_apis;x86_64'
"$emulator" -avd "$avd_name" -port 5556 -no-window -no-audio -no-snapshot -no-boot-anim -gpu swiftshader -feature Vulkan -accel on > "$out/emulator.txt" 2>&1 &
owner=$!
cleanup() {
  kill -TERM "$owner" 2>/dev/null || :
  for ((i=0;i<30;i++)); do
    if ! kill -0 "$owner" 2>/dev/null; then wait "$owner" 2>/dev/null || :; return; fi
    sleep .2
  done
  kill -KILL "$owner" 2>/dev/null || :
  for ((i=0;i<15;i++)); do
    if ! kill -0 "$owner" 2>/dev/null; then wait "$owner" 2>/dev/null || :; return; fi
    sleep .2
  done
  echo 'Owned emulator process failed to terminate' >&2
  exit 1
}
trap cleanup EXIT
timeout 150 "$adb" -s "$serial" wait-for-device
ready=0
for ((i=0;i<90;i++)); do
  kill -0 "$owner"
  if [[ "$(timeout 5 "$adb" -s "$serial" shell getprop sys.boot_completed | tr -d '\r')" == 1 ]]; then ready=1; break; fi
  sleep 2
done
[[ "$ready" == 1 ]]
# Explicitly identify the uniquely named owned guest before mutation.
actual="$(timeout 5 "$adb" -s "$serial" emu avd name | tr -d '\r')"
[[ "$actual" == "$avd_name"$'\nOK' ]]
# No hardware GPU claim.
"$adb" -s "$serial" shell getprop ro.kernel.qemu
"$adb" -s "$serial" shell getprop ro.build.version.sdk
"$adb" -s "$serial" shell getprop ro.product.cpu.abi
timeout 20m /usr/bin/python3 -B "$here/observe_generated_avd.py" --adb "$adb" --serial "$serial" --avd-name "$avd_name" --apk "$apk" --output "$out" --cycles 20 | tee "$out/avd-witness.txt"
grep -Eq '^ANDROID_AVD_GENERATED_VULKAN=PASS api=36 abi=x86_64 cycles=20 receipts=[0-9]+$' "$out/avd-witness.txt"

# Same exact verified APK and owned AVD, separate process/log scope; preserve
# all twenty original Demo cycles before independently requiring direct Ethornell.
timeout 5m /usr/bin/python3 -B "$here/observe_generated_avd.py" --adb "$adb" --serial "$serial" --avd-name "$avd_name" --apk "$apk" --output "$out/ethornell" --engine ethornell --cycles 2 | tee -a "$out/avd-witness.txt"
grep -Eq '^ANDROID_AVD_ETHORNELL_GENERATED_VULKAN=PASS api=36 abi=x86_64 cycles=2 receipts=[0-9]+$' "$out/avd-witness.txt"

# Independent native Entis VM stage/pixel sequence, same admitted APK and AVD.
timeout 5m /usr/bin/python3 -B "$here/observe_generated_avd.py" --adb "$adb" --serial "$serial" --avd-name "$avd_name" --apk "$apk" --output "$out/entis" --engine entis --cycles 2 | tee -a "$out/avd-witness.txt"
grep -Eq '^ANDROID_AVD_ENTIS_GENERATED_VULKAN=PASS api=36 abi=x86_64 cycles=2 receipts=[0-9]+ screen_frames=10 logical_cells=480$' "$out/avd-witness.txt"
