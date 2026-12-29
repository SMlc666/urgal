#!/usr/bin/env bash
# Run the already audited ordinary ARM64 preview on a fresh hosted emulator.
# Never use a connected physical device or install a diagnostic APK.
set -euo pipefail

test "$#" -eq 4 || { echo "usage: $0 <apk> <apk sha256> <generated folder> <evidence dir>" >&2; exit 2; }
apk="$(realpath "$1")"
digest="$2"
fixture="$(realpath "$3")"
evidence="$4"
script_dir="$(cd "$(dirname "$0")" && pwd -P)"
: "${ANDROID_HOME:?Android SDK required}"
: "${RUNNER_TEMP:?disposable hosted runner temporary directory required}"
sdkmanager="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"
avdmanager="$ANDROID_HOME/cmdline-tools/latest/bin/avdmanager"
adb="$ANDROID_HOME/platform-tools/adb"
emulator="$ANDROID_HOME/emulator/emulator"
image='system-images;android-30;google_apis;x86_64'
serial='emulator-5554'
name='urgal-preview-device-ci'
export ANDROID_AVD_HOME="$RUNNER_TEMP/urgal-preview-avd"

if [[ ! -r /dev/kvm || ! -w /dev/kvm ]]; then
    echo 'ANDROID_DEVICE_WITNESS=NOT_RUN KVM is unavailable to this hosted runner' >&2
    exit 2
fi
# Official SDK image with ARM translation support; the Python witness still
# requires the running device's actual ABI list to include arm64-v8a.
timeout 12m "$sdkmanager" --install 'emulator' "$image"
"$emulator" -accel-check
mkdir "$ANDROID_AVD_HOME"
printf 'no\n' | "$avdmanager" create avd --name "$name" --package "$image"
"$emulator" -avd "$name" -port 5554 -no-window -no-snapshot -no-boot-anim \
    -gpu swiftshader_indirect -accel on -memory 2048 -cores 2 \
    >"$RUNNER_TEMP/eth-preview-device-bootstrap.log" 2>&1 &
pid=$!
cleanup() {
    # Port and process belong only to this newly created disposable AVD.
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
}
trap cleanup EXIT

timeout 180s "$adb" -s "$serial" wait-for-device
ready=false
for _ in $(seq 1 90); do
    kill -0 "$pid" 2>/dev/null || { echo "Emulator exited before boot" >&2; exit 2; }
    if [[ "$("$adb" -s "$serial" shell getprop sys.boot_completed | tr -d '\r')" == 1 ]]; then
        ready=true
        break
    fi
    sleep 2
done
if [[ "$ready" != true ]]; then
    echo 'ANDROID_DEVICE_WITNESS=NOT_RUN Android emulator did not boot in time' >&2
    exit 2
fi
"$adb" -s "$serial" shell wm dismiss-keyguard
"$adb" -s "$serial" shell wm size 720x1280
"$adb" -s "$serial" shell wm density 280
"$adb" -s "$serial" shell getprop ro.product.cpu.abilist
# No package permission grants are injected. The actual ordinary Android
# file picker and preview app own permission selection and playback.
python3 "$script_dir/run_ethornell_playable_preview.py" \
    --adb "$adb" --serial "$serial" --apk "$apk" --apk-sha256 "$digest" \
    --fixture "$fixture" --evidence "$evidence"
