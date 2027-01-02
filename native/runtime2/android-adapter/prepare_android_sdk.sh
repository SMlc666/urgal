#!/usr/bin/env bash
# Hosted official SDK provisioning only. Requires preinstalled sdkmanager and
# accepted Android SDK licenses (the existing runner's official setup).
set -euo pipefail
: "${ANDROID_HOME:?Set official Android SDK root}"
sdkmanager="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"
test -x "$sdkmanager"
"$sdkmanager" --channel=0 --install 'ndk;28.2.13676358' 'platforms;android-36' 'build-tools;36.0.0' 'platform-tools' 'emulator' 'system-images;android-36;google_apis;x86_64'
grep -Eq '^Pkg.Revision[[:space:]]*=[[:space:]]*28\.2\.13676358[[:space:]]*$' "$ANDROID_HOME/ndk/28.2.13676358/source.properties"
for path in "$ANDROID_HOME/emulator/source.properties" "$ANDROID_HOME/platform-tools/source.properties" "$ANDROID_HOME/system-images/android-36/google_apis/x86_64/source.properties"; do
  test -s "$path"
  grep -E '^(Pkg.Revision|AndroidVersion.ApiLevel|SystemImage.Abi)=' "$path" || true
done
rustup target add --toolchain 1.101.0 aarch64-linux-android x86_64-linux-android
