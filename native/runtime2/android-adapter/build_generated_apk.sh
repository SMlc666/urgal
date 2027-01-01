#!/usr/bin/env bash
# Build a generated-only Flutter Android APK in an isolated stage. No publish.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd -P)"
root="$(cd "$here/../../.." && pwd -P)"
shell="$root/apps/urgal2_flutter"
out="${1:?expected absolute scratch output directory}"
[[ $# -eq 1 ]]
: "${ANDROID_HOME:?Set official Android SDK root}"
: "${FLUTTER_SDK_ARCHIVE:?Specify the locally verified Flutter SDK archive}"
[[ "$(sha256sum < "$FLUTTER_SDK_ARCHIVE" | cut -d' ' -f1)" == 42e2c5ae1fb14b1653570b17d5f7b30d11cc3fb412d03e695ef8150bb8abf468 ]]
flutter --version --machine | python3 -c 'import json,sys; x=json.load(sys.stdin); assert (x["frameworkVersion"],x["dartSdkVersion"],x["frameworkRevision"])==("3.50.4","3.14.4","fd84ba6db81a704a5cc59ea539c3ecc244c930b3"), x.get("frameworkRevision")'
java -version 2>&1 | grep -Eq 'version "17[.]'
export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/28.2.13676358"
test -f "$ANDROID_HOME/platforms/android-36/android.jar"
test -x "$ANDROID_HOME/build-tools/36.0.0/apksigner"
# Use only tracked reviewed source, no game/resource or local build overlays.
for path in apps/urgal2_flutter/pubspec.yaml apps/urgal2_flutter/pubspec.lock apps/urgal2_flutter/lib/android_generated.dart apps/urgal2_flutter/android_host/test/generated_reconcile_test.dart; do
  git -C "$root" ls-files --error-unmatch "$path" >/dev/null
  git -C "$root" diff --quiet HEAD -- "$path"
done
for file in MainActivity GeneratedNativePlugin NativeGeneratedBridge; do
  path="apps/urgal2_flutter/android_host/app/src/main/kotlin/org/urgal/player/preview/native2/$file.kt"
  git -C "$root" ls-files --error-unmatch "$path" >/dev/null
  git -C "$root" diff --quiet HEAD -- "$path"
done
mkdir -p "$out"
out="$(cd "$out" && pwd -P)"
stage="$(mktemp -d -- "$out/android.XXXXXXXX")"
flutter create --no-pub --platforms=android --org org.urgal.player.preview --project-name=native2 "$stage"
cp -- "$shell/pubspec.yaml" "$shell/pubspec.lock" "$stage/"
rm -f -- "$stage/analysis_options.yaml" "$stage/test/widget_test.dart" "$stage/lib/main.dart"
# Explicit Android entrypoint and its separate generated reconciliation test.
cp -- "$shell/lib/android_generated.dart" "$stage/lib/"
cp -- "$shell/android_host/test/generated_reconcile_test.dart" "$stage/test/"
for file in MainActivity GeneratedNativePlugin NativeGeneratedBridge; do
  cp -- "$shell/android_host/app/src/main/kotlin/org/urgal/player/preview/native2/$file.kt" \
    "$stage/android/app/src/main/kotlin/org/urgal/player/preview/native2/"
done
# Flutter's official pinned scaffold supplies the wrapper/JDK/AGP integration.
# Exact framework fd84ba6d gradle_utils.dart and create.dart select AGP 9.3.1,
# Kotlin 2.4.20 and Gradle 9.5.0. Pin the official Gradle distribution SHA.
python3 -B - "$stage/android/gradle/wrapper/gradle-wrapper.properties" "$stage/android/settings.gradle.kts" <<'PY_GRADLE'
from pathlib import Path
import re,sys
props=Path(sys.argv[1]); settings=Path(sys.argv[2]).read_text()
# Reject missing, modified, or duplicate generated plugin declarations.
for plugin, version, suffix in (
    ("dev.flutter.flutter-plugin-loader", "1.0.0", ""),
    ("com.android.application", "9.3.1", " apply false"),
    ("org.jetbrains.kotlin.android", "2.4.20", " apply false"),
):
    lines=re.findall(r'^[ \t]*id\("'+re.escape(plugin)+r'"\).*$',settings,re.M)
    assert len(lines)==1 and re.fullmatch(
        r'[ \t]*id\("'+re.escape(plugin)+r'"\) version "'+re.escape(version)+r'"'+suffix+r'[ \t]*',lines[0]
    ), "unexpected pinned Flutter plugin: "+plugin
text=props.read_text()
urls=re.findall(r'^distributionUrl=.*$',text,re.M)
assert len(urls)==1, "unexpected distributionUrl count"
url=re.fullmatch(r'distributionUrl=https\\://services\.gradle\.org/distributions/gradle-9\.5\.0-(bin|all)\.zip',urls[0])
assert url, "unexpected Gradle distribution in pinned Flutter scaffold"
hashes={"bin":"553c78f50dafcd54d65b9a444649057857469edf836431389695608536d6b746","all":"a3c4ba4aca8f0075688b9c5b18939fd28e8cb4357c227da5c1d9f38343791439"}
expected=hashes[url.group(1)]
existing=re.findall(r"^distributionSha256Sum=(.*)$",text,re.M)
assert not existing or existing==[expected], "unexpected Gradle distribution checksum"
if not existing:
    props.write_text(text.rstrip()+"\ndistributionSha256Sum="+expected+"\n")
PY_GRADLE
# Match the exact SDK/NDK profile; retain the already-audited native .so bytes
# rather than allowing the packaging step to silently strip/rebuild them.
cat >> "$stage/android/app/build.gradle.kts" <<'GRADLE'

android {
    compileSdk = 36
    ndkVersion = "28.2.13676358"
    defaultConfig {
        minSdk = 24
        targetSdk = 36
    }
    packaging {
        jniLibs {
            keepDebugSymbols += "**/liburgal_android_adapter.so"
        }
    }
}
GRADLE
export CARGO_TARGET_DIR="$stage/native-target"
for abi in arm64-v8a x86_64; do
  "$here/build_android.sh" "$abi" "$stage/android/app/src/main/jniLibs" ethornell-generated
done
(
  cd "$stage"
  flutter pub get --enforce-lockfile
  flutter analyze --no-pub
  flutter test --no-pub --reporter expanded --timeout 30s | tee "$stage/flutter-android-tests.txt"
  grep -E '^[0-9]+:[0-9]+ \+7: All tests passed!$' "$stage/flutter-android-tests.txt"
  flutter build apk --release --target-platform android-arm64,android-x64 --target lib/android_generated.dart --no-pub
)
apk="$stage/build/app/outputs/flutter-apk/app-release.apk"
test -s "$apk"
python3 -B "$here/check_generated_apk.py" --apk "$apk" --libs "$stage/android/app/src/main/jniLibs" --sdk "$ANDROID_HOME" --profile ethornell-generated
printf 'ANDROID_GENERATED_APK_PATH=%s\n' "$apk"
